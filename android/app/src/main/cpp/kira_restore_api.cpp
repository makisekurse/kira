#include "kira_restore_internal.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <fstream>
#include <mutex>

#ifdef __ANDROID__
#include <sys/resource.h>
#endif

namespace kira_restore {

namespace {

constexpr int32_t kMinRestoreDimension = 8;
constexpr int64_t kMaxRestoreUiYieldMs = 600;
std::atomic<int32_t> g_restore_cancel_gen{0};
std::atomic<int32_t> g_restore_ui_busy{0};
std::mutex g_restore_ui_busy_mu;
std::condition_variable g_restore_ui_busy_cv;

void lowerRestoreWorkerThreadPriority() {
#ifdef __ANDROID__
  thread_local bool priority_lowered = false;
  if (!priority_lowered) {
    priority_lowered = true;
    setpriority(PRIO_PROCESS, 0, 10);
  }
#endif
}

bool isRestoreCancelled(int32_t expected_gen) {
  return expected_gen > 0 &&
         g_restore_cancel_gen.load(std::memory_order_acquire) != expected_gen;
}

bool waitWhileRestoreUiBusy(int32_t expected_gen) {
  if (g_restore_ui_busy.load(std::memory_order_acquire) == 0) {
    return isRestoreCancelled(expected_gen);
  }
  const auto deadline = std::chrono::steady_clock::now() +
                        std::chrono::milliseconds(kMaxRestoreUiYieldMs);
  std::unique_lock<std::mutex> lock(g_restore_ui_busy_mu);
  while (g_restore_ui_busy.load(std::memory_order_acquire) != 0) {
    if (isRestoreCancelled(expected_gen)) return true;
    const auto now = std::chrono::steady_clock::now();
    if (now >= deadline) break;
    const auto step = std::min(deadline, now + std::chrono::milliseconds(25));
    g_restore_ui_busy_cv.wait_until(lock, step);
  }
  return isRestoreCancelled(expected_gen);
}

void copyError(const std::string& msg, char* buf, size_t cap) {
  if (!buf || cap == 0) return;
  const size_t n = std::min(msg.size(), cap - 1);
  std::memcpy(buf, msg.data(), n);
  buf[n] = '\0';
}

struct PackReader {
  const uint8_t* data;
  size_t len;
  size_t offset = 0;

  bool readU32(uint32_t& out) {
    if (offset + 4 > len) return false;
    out = static_cast<uint32_t>(data[offset]) |
          (static_cast<uint32_t>(data[offset + 1]) << 8) |
          (static_cast<uint32_t>(data[offset + 2]) << 16) |
          (static_cast<uint32_t>(data[offset + 3]) << 24);
    offset += 4;
    return true;
  }

  bool readBytes(void* dst, size_t count) {
    if (offset + count > len) return false;
    std::memcpy(dst, data + offset, count);
    offset += count;
    return true;
  }
};

void cmdImageBarrier(const VkFuncs& vk,
                     VkCommandBuffer cb,
                     VkImage image,
                     VkImageLayout old_layout,
                     VkImageLayout new_layout,
                     VkAccessFlags src_access,
                     VkAccessFlags dst_access,
                     VkPipelineStageFlags src_stage,
                     VkPipelineStageFlags dst_stage) {
  VkImageMemoryBarrier barrier{};
  barrier.sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
  barrier.srcAccessMask = src_access;
  barrier.dstAccessMask = dst_access;
  barrier.oldLayout = old_layout;
  barrier.newLayout = new_layout;
  barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  barrier.image = image;
  barrier.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
  barrier.subresourceRange.levelCount = 1;
  barrier.subresourceRange.layerCount = 1;
  vk.CmdPipelineBarrier(cb, src_stage, dst_stage, 0, 0, nullptr, 0, nullptr, 1,
                        &barrier);
}

}  // namespace

bool Engine::setCacheDir(const char* cache_dir) {
  if (device_ == VK_NULL_HANDLE || !cache_dir || cache_dir[0] == '\0') {
    return false;
  }
  pipeline_cache_path_ =
      std::string(cache_dir) + "/kira_restore_vk_pipeline.cache";
  if (pipeline_cache_ != VK_NULL_HANDLE) {
    vk_.DestroyPipelineCache(device_, pipeline_cache_, nullptr);
    pipeline_cache_ = VK_NULL_HANDLE;
  }

  std::vector<uint8_t> initial_data;
  std::ifstream ifs(pipeline_cache_path_, std::ios::binary | std::ios::ate);
  if (ifs) {
    const std::streamsize sz = ifs.tellg();
    if (sz > 0 && sz < 16 * 1024 * 1024) {
      initial_data.resize(static_cast<size_t>(sz));
      ifs.seekg(0, std::ios::beg);
      if (!ifs.read(reinterpret_cast<char*>(initial_data.data()), sz)) {
        initial_data.clear();
      }
    }
  }

  VkPipelineCacheCreateInfo ci{};
  ci.sType = VK_STRUCTURE_TYPE_PIPELINE_CACHE_CREATE_INFO;
  ci.initialDataSize = initial_data.size();
  ci.pInitialData = initial_data.empty() ? nullptr : initial_data.data();
  if (vk_.CreatePipelineCache(device_, &ci, nullptr, &pipeline_cache_) !=
      VK_SUCCESS) {
    pipeline_cache_ = VK_NULL_HANDLE;
    return false;
  }
  return true;
}

void Engine::savePipelineCache() const {
  if (device_ == VK_NULL_HANDLE || pipeline_cache_ == VK_NULL_HANDLE ||
      pipeline_cache_path_.empty()) {
    return;
  }
  size_t data_size = 0;
  if (vk_.GetPipelineCacheData(device_, pipeline_cache_, &data_size, nullptr) !=
          VK_SUCCESS ||
      data_size == 0 || data_size > 16 * 1024 * 1024) {
    return;
  }
  std::vector<uint8_t> data(data_size);
  if (vk_.GetPipelineCacheData(device_, pipeline_cache_, &data_size,
                               data.data()) != VK_SUCCESS) {
    return;
  }
  const std::string tmp_path = pipeline_cache_path_ + ".tmp";
  std::ofstream ofs(tmp_path, std::ios::binary | std::ios::trunc);
  if (!ofs) return;
  ofs.write(reinterpret_cast<const char*>(data.data()),
            static_cast<std::streamsize>(data_size));
  ofs.close();
  if (ofs.good()) {
    std::rename(tmp_path.c_str(), pipeline_cache_path_.c_str());
  } else {
    std::remove(tmp_path.c_str());
  }
}

VkImageView Engine::viewForSlot(const LoadedModel& model, uint32_t slot) const {
  if (slot == 0) return input_image_.view;
  if (slot == model.slot_count - 1) return output_image_.view;
  const uint32_t pool_idx = model.slot_pool_indices[slot];
  return model.slot_scales[slot] == 2u ? inter_images_2x_[pool_idx].view
                                       : inter_images_1x_[pool_idx].view;
}

VkImage Engine::imageForSlot(const LoadedModel& model, uint32_t slot) const {
  if (slot == 0) return input_image_.image;
  if (slot == model.slot_count - 1) return output_image_.image;
  const uint32_t pool_idx = model.slot_pool_indices[slot];
  return model.slot_scales[slot] == 2u ? inter_images_2x_[pool_idx].image
                                       : inter_images_1x_[pool_idx].image;
}

void Engine::destroyModel(LoadedModel& model) {
  for (auto& st : model.stages) {
    if (st.pipeline != VK_NULL_HANDLE) {
      vk_.DestroyPipeline(device_, st.pipeline, nullptr);
    }
    if (st.pipe_layout != VK_NULL_HANDLE) {
      vk_.DestroyPipelineLayout(device_, st.pipe_layout, nullptr);
    }
    if (st.ds_layout != VK_NULL_HANDLE) {
      vk_.DestroyDescriptorSetLayout(device_, st.ds_layout, nullptr);
    }
  }
  model.stages.clear();
  if (model.ds_pool != VK_NULL_HANDLE) {
    vk_.DestroyDescriptorPool(device_, model.ds_pool, nullptr);
    model.ds_pool = VK_NULL_HANDLE;
  }
}

void Engine::updateModelDescriptors(LoadedModel& model) {
  for (auto& st : model.stages) {
    std::vector<VkDescriptorImageInfo> infos;
    infos.reserve(st.input_slots.size() + 1);
    std::vector<VkWriteDescriptorSet> writes;
    writes.reserve(st.input_slots.size() + 1);

    for (uint32_t i = 0; i < st.input_slots.size(); ++i) {
      VkDescriptorImageInfo info{};
      const bool use_linear =
          i < st.input_filters.size() && st.input_filters[i] == 1u;
      info.sampler = use_linear ? sampler_linear_ : sampler_nearest_;
      info.imageView = viewForSlot(model, st.input_slots[i]);
      info.imageLayout = VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
      infos.push_back(info);
    }
    VkDescriptorImageInfo out_info{};
    out_info.imageView = viewForSlot(model, st.target_slot);
    out_info.imageLayout = VK_IMAGE_LAYOUT_GENERAL;
    infos.push_back(out_info);

    for (uint32_t i = 0; i < st.input_slots.size(); ++i) {
      VkWriteDescriptorSet w{};
      w.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
      w.dstSet = st.descriptor_set;
      w.dstBinding = i;
      w.descriptorCount = 1;
      w.descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
      w.pImageInfo = &infos[i];
      writes.push_back(w);
    }
    VkWriteDescriptorSet out_w{};
    out_w.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    out_w.dstSet = st.descriptor_set;
    out_w.dstBinding = static_cast<uint32_t>(st.input_slots.size());
    out_w.descriptorCount = 1;
    out_w.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    out_w.pImageInfo = &infos.back();
    writes.push_back(out_w);

    vk_.UpdateDescriptorSets(device_, static_cast<uint32_t>(writes.size()),
                             writes.data(), 0, nullptr);
  }
}

void Engine::refreshAllModelDescriptors() {
  for (auto& kv : models_) {
    updateModelDescriptors(kv.second);
  }
}

int32_t Engine::modelScale(int32_t model_id) const {
  auto it = models_.find(model_id);
  if (it == models_.end()) return -1;
  return static_cast<int32_t>(it->second.output_scale);
}

bool Engine::loadModel(int32_t model_id,
                       const uint8_t* pack_bytes,
                       size_t pack_len,
                       std::string& err) {
  auto existing = models_.find(model_id);
  if (existing != models_.end()) {
    auto it = std::find(model_lru_.begin(), model_lru_.end(), model_id);
    if (it != model_lru_.end()) model_lru_.erase(it);
    model_lru_.push_back(model_id);
    return true;
  }

  if (!pack_bytes || pack_len < 20) {
    err = "Model pack too short";
    return false;
  }

  PackReader reader{pack_bytes, pack_len, 0};
  char magic[4]{};
  uint32_t version = 0, output_scale = 1, halo = 0, stage_count = 0,
           slot_count = 0;
  if (!reader.readBytes(magic, 4) || std::memcmp(magic, "KAKV", 4) != 0 ||
      !reader.readU32(version) || (version != 1 && version != 2)) {
    err = "Invalid KAKV model header";
    return false;
  }
  if (version == 2) {
    if (!reader.readU32(output_scale) ||
        (output_scale != 1 && output_scale != 2)) {
      err = "Unsupported KAKV v2 output scale";
      return false;
    }
  }
  if (!reader.readU32(halo) || !reader.readU32(stage_count) ||
      !reader.readU32(slot_count)) {
    err = "Invalid KAKV model geometry header";
    return false;
  }
  if (halo > kMaxHalo || stage_count == 0 || slot_count < 2 ||
      slot_count > stage_count + 1) {
    err = "Unsupported KAKV model geometry";
    return false;
  }

  LoadedModel model;
  model.model_id = model_id;
  model.output_scale = output_scale;
  model.halo = halo;
  model.slot_count = slot_count;
  model.slot_scales.resize(slot_count, 1u);
  model.slot_pool_indices.resize(slot_count, 0u);

  if (version == 2) {
    for (uint32_t i = 0; i < slot_count; ++i) {
      uint32_t s = 1;
      if (!reader.readU32(s) || (s != 1 && s != 2)) {
        err = "Invalid KAKV v2 slot scale";
        return false;
      }
      model.slot_scales[i] = s;
    }
    if (model.slot_scales[0] != 1u ||
        model.slot_scales[slot_count - 1] != output_scale) {
      err = "Mismatched KAKV v2 boundary slot scales";
      return false;
    }
  }

  uint32_t req_inter_1x = 0;
  uint32_t req_inter_2x = 0;
  for (uint32_t i = 1; i + 1 < slot_count; ++i) {
    if (model.slot_scales[i] == 2u) {
      model.slot_pool_indices[i] = req_inter_2x++;
    } else {
      model.slot_pool_indices[i] = req_inter_1x++;
    }
  }

  const uint32_t req_dim = KIRA_RESTORE_TILE_SIZE + 2u * halo;
  if (!ensureSlotPool(req_dim, output_scale, req_inter_1x, req_inter_2x, err)) {
    return false;
  }

  // Evict least-recently-used cached model if at limit.
  while (model_lru_.size() >= kMaxCachedModels) {
    vk_.DeviceWaitIdle(device_);
    int32_t evict_id = model_lru_.front();
    model_lru_.pop_front();
    auto it = models_.find(evict_id);
    if (it != models_.end()) {
      destroyModel(it->second);
      models_.erase(it);
    }
  }

  model.stages.reserve(stage_count);

  uint32_t total_samplers = 0;
  std::vector<std::vector<uint32_t>> stage_spirv(stage_count);

  for (uint32_t s = 0; s < stage_count; ++s) {
    CompiledStage st;
    uint32_t target_slot = 0, input_count = 0;
    if (!reader.readU32(target_slot)) {
      err = "Corrupt stage target in KAKV pack";
      return false;
    }
    if (version == 2) {
      if (!reader.readU32(st.wg_x) || !reader.readU32(st.wg_y) ||
          !reader.readU32(st.dispatch_scale_x) ||
          !reader.readU32(st.dispatch_scale_y) || st.wg_x == 0 ||
          st.wg_y == 0 ||
          (st.dispatch_scale_x != 1 && st.dispatch_scale_x != 2) ||
          (st.dispatch_scale_y != 1 && st.dispatch_scale_y != 2)) {
        err = "Corrupt v2 stage dispatch metadata";
        return false;
      }
    }
    if (!reader.readU32(input_count) || input_count == 0 ||
        input_count > kMaxInputsPerStage || target_slot == 0 ||
        target_slot >= slot_count) {
      err = "Corrupt stage metadata in KAKV pack";
      return false;
    }
    st.target_slot = target_slot;
    st.input_slots.resize(input_count);
    for (uint32_t i = 0; i < input_count; ++i) {
      if (!reader.readU32(st.input_slots[i]) ||
          st.input_slots[i] >= slot_count) {
        err = "Invalid input slot index in KAKV pack";
        return false;
      }
    }
    st.input_filters.resize(input_count, 0u);
    if (version == 2) {
      for (uint32_t i = 0; i < input_count; ++i) {
        if (!reader.readU32(st.input_filters[i]) || st.input_filters[i] > 1u) {
          err = "Invalid input filter mode in KAKV v2 pack";
          return false;
        }
      }
    }
    uint32_t spv_bytes = 0;
    if (!reader.readU32(spv_bytes) || spv_bytes == 0 || (spv_bytes % 4) != 0) {
      err = "Invalid SPIR-V length in KAKV pack";
      return false;
    }
    stage_spirv[s].resize(spv_bytes / 4);
    if (!reader.readBytes(stage_spirv[s].data(), spv_bytes)) {
      err = "Truncated SPIR-V payload in KAKV pack";
      return false;
    }
    total_samplers += input_count;
    model.stages.push_back(std::move(st));
  }

  VkDescriptorPoolSize pool_sizes[2]{};
  pool_sizes[0].type = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
  pool_sizes[0].descriptorCount = total_samplers;
  pool_sizes[1].type = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
  pool_sizes[1].descriptorCount = stage_count;

  VkDescriptorPoolCreateInfo dp_ci{};
  dp_ci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
  dp_ci.maxSets = stage_count;
  dp_ci.poolSizeCount = 2;
  dp_ci.pPoolSizes = pool_sizes;
  if (vk_.CreateDescriptorPool(device_, &dp_ci, nullptr, &model.ds_pool) !=
      VK_SUCCESS) {
    err = "vkCreateDescriptorPool failed";
    destroyModel(model);
    return false;
  }

  for (uint32_t s = 0; s < stage_count; ++s) {
    auto& st = model.stages[s];
    const uint32_t n_in = static_cast<uint32_t>(st.input_slots.size());
    std::vector<VkDescriptorSetLayoutBinding> bindings(n_in + 1);
    for (uint32_t i = 0; i < n_in; ++i) {
      bindings[i].binding = i;
      bindings[i].descriptorType = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
      bindings[i].descriptorCount = 1;
      bindings[i].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    }
    bindings[n_in].binding = n_in;
    bindings[n_in].descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_IMAGE;
    bindings[n_in].descriptorCount = 1;
    bindings[n_in].stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;

    VkDescriptorSetLayoutCreateInfo dsl_ci{};
    dsl_ci.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    dsl_ci.bindingCount = static_cast<uint32_t>(bindings.size());
    dsl_ci.pBindings = bindings.data();
    if (vk_.CreateDescriptorSetLayout(device_, &dsl_ci, nullptr,
                                      &st.ds_layout) != VK_SUCCESS) {
      err = "vkCreateDescriptorSetLayout failed";
      destroyModel(model);
      return false;
    }

    VkPushConstantRange pcr{};
    pcr.stageFlags = VK_SHADER_STAGE_COMPUTE_BIT;
    pcr.offset = 0;
    pcr.size = sizeof(TileBoundsPushConstants);

    VkPipelineLayoutCreateInfo pl_ci{};
    pl_ci.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    pl_ci.setLayoutCount = 1;
    pl_ci.pSetLayouts = &st.ds_layout;
    pl_ci.pushConstantRangeCount = 1;
    pl_ci.pPushConstantRanges = &pcr;
    if (vk_.CreatePipelineLayout(device_, &pl_ci, nullptr, &st.pipe_layout) !=
        VK_SUCCESS) {
      err = "vkCreatePipelineLayout failed";
      destroyModel(model);
      return false;
    }

    VkShaderModuleCreateInfo sm_ci{};
    sm_ci.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    sm_ci.codeSize = stage_spirv[s].size() * sizeof(uint32_t);
    sm_ci.pCode = stage_spirv[s].data();
    VkShaderModule mod = VK_NULL_HANDLE;
    if (vk_.CreateShaderModule(device_, &sm_ci, nullptr, &mod) != VK_SUCCESS) {
      err = "vkCreateShaderModule failed";
      destroyModel(model);
      return false;
    }

    VkComputePipelineCreateInfo cp_ci{};
    cp_ci.sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO;
    cp_ci.stage.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    cp_ci.stage.stage = VK_SHADER_STAGE_COMPUTE_BIT;
    cp_ci.stage.module = mod;
    cp_ci.stage.pName = "main";
    cp_ci.layout = st.pipe_layout;

    VkResult pipe_res = vk_.CreateComputePipelines(
        device_, pipeline_cache_, 1, &cp_ci, nullptr, &st.pipeline);
    vk_.DestroyShaderModule(device_, mod, nullptr);
    if (pipe_res != VK_SUCCESS) {
      err = "vkCreateComputePipelines failed";
      destroyModel(model);
      return false;
    }

    VkDescriptorSetAllocateInfo ds_ai{};
    ds_ai.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    ds_ai.descriptorPool = model.ds_pool;
    ds_ai.descriptorSetCount = 1;
    ds_ai.pSetLayouts = &st.ds_layout;
    if (vk_.AllocateDescriptorSets(device_, &ds_ai, &st.descriptor_set) !=
        VK_SUCCESS) {
      err = "vkAllocateDescriptorSets failed";
      destroyModel(model);
      return false;
    }
  }

  updateModelDescriptors(model);
  models_.emplace(model_id, std::move(model));
  model_lru_.push_back(model_id);
  savePipelineCache();
  return true;
}

bool Engine::runTileWithSize(const LoadedModel& model,
                             const uint8_t* src_rgba,
                             int32_t width,
                             int32_t height,
                             uint8_t* dst_rgba,
                             int32_t tile_x,
                             int32_t tile_y,
                             int32_t tile_size,
                             std::string& err) {
  const int32_t scale = static_cast<int32_t>(model.output_scale);
  const int32_t halo = static_cast<int32_t>(model.halo);
  const int32_t tile_w = std::min<int32_t>(tile_size, width - tile_x);
  const int32_t tile_h = std::min<int32_t>(tile_size, height - tile_y);

  const int32_t pad_x0 = std::max<int32_t>(0, tile_x - halo);
  const int32_t pad_y0 = std::max<int32_t>(0, tile_y - halo);
  const int32_t pad_x1 = std::min<int32_t>(width, tile_x + tile_w + halo);
  const int32_t pad_y1 = std::min<int32_t>(height, tile_y + tile_h + halo);
  const int32_t ext_w = pad_x1 - pad_x0;
  const int32_t ext_h = pad_y1 - pad_y0;

  if (!upload_buf_.mapped || !download_buf_.mapped ||
      input_image_.image == VK_NULL_HANDLE ||
      output_image_.image == VK_NULL_HANDLE) {
    err = "Vulkan slot pool is not initialized";
    return false;
  }
  if (static_cast<uint32_t>(ext_w) > pool_dim_ ||
      static_cast<uint32_t>(ext_h) > pool_dim_) {
    err = "Tile patch exceeds allocated GPU pool dimension";
    return false;
  }

  // Pack padded source patch tightly into upload staging buffer.
  auto* upload_ptr = static_cast<uint8_t*>(upload_buf_.mapped);
  const size_t patch_row_bytes = static_cast<size_t>(ext_w) * 4u;
  const size_t full_row_bytes = static_cast<size_t>(width) * 4u;
  for (int32_t y = 0; y < ext_h; ++y) {
    const uint8_t* src_row =
        src_rgba + static_cast<size_t>(pad_y0 + y) * full_row_bytes +
        static_cast<size_t>(pad_x0) * 4u;
    std::memcpy(upload_ptr + static_cast<size_t>(y) * patch_row_bytes, src_row,
                patch_row_bytes);
  }

  vk_.ResetCommandBuffer(cmd_buf_, 0);
  VkCommandBufferBeginInfo begin_info{};
  begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
  begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
  if (vk_.BeginCommandBuffer(cmd_buf_, &begin_info) != VK_SUCCESS) {
    err = "vkBeginCommandBuffer failed";
    return false;
  }

  // Upload patch to input_image_.
  cmdImageBarrier(vk_, cmd_buf_, input_image_.image, VK_IMAGE_LAYOUT_UNDEFINED,
                  VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 0,
                  VK_ACCESS_TRANSFER_WRITE_BIT,
                  VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                  VK_PIPELINE_STAGE_TRANSFER_BIT);

  VkBufferImageCopy upload_region{};
  upload_region.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
  upload_region.imageSubresource.layerCount = 1;
  upload_region.imageExtent = {static_cast<uint32_t>(ext_w),
                               static_cast<uint32_t>(ext_h), 1};
  vk_.CmdCopyBufferToImage(cmd_buf_, upload_buf_.buffer, input_image_.image,
                           VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1,
                           &upload_region);

  cmdImageBarrier(vk_, cmd_buf_, input_image_.image,
                  VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
                  VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                  VK_ACCESS_TRANSFER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
                  VK_PIPELINE_STAGE_TRANSFER_BIT,
                  VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);

  const TileBoundsPushConstants pc{ext_w,
                                   ext_h,
                                   pad_x0,
                                   pad_y0,
                                   width,
                                   height,
                                   static_cast<int32_t>(pool_dim_),
                                   scale};

  const size_t total_stages = model.stages.size();
  for (size_t s = 0; s < total_stages; ++s) {
    const auto& st = model.stages[s];
    const bool is_final = (s + 1 == total_stages);
    VkImage target_img = imageForSlot(model, st.target_slot);

    // Establish a WAR execution dependency against prior compute stage reads
    // whenever a multi-stage model reuses an intermediate slot.
    cmdImageBarrier(vk_, cmd_buf_, target_img, VK_IMAGE_LAYOUT_UNDEFINED,
                    VK_IMAGE_LAYOUT_GENERAL, 0, VK_ACCESS_SHADER_WRITE_BIT,
                    s == 0 ? VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT
                           : VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                    VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);

    const uint32_t span_x = static_cast<uint32_t>(ext_w) * st.dispatch_scale_x;
    const uint32_t span_y = static_cast<uint32_t>(ext_h) * st.dispatch_scale_y;
    const uint32_t gx = (span_x + st.wg_x - 1u) / st.wg_x;
    const uint32_t gy = (span_y + st.wg_y - 1u) / st.wg_y;

    vk_.CmdBindPipeline(cmd_buf_, VK_PIPELINE_BIND_POINT_COMPUTE, st.pipeline);
    vk_.CmdBindDescriptorSets(cmd_buf_, VK_PIPELINE_BIND_POINT_COMPUTE,
                              st.pipe_layout, 0, 1, &st.descriptor_set, 0,
                              nullptr);
    vk_.CmdPushConstants(cmd_buf_, st.pipe_layout, VK_SHADER_STAGE_COMPUTE_BIT,
                         0, sizeof(pc), &pc);
    vk_.CmdDispatch(cmd_buf_, gx, gy, 1);

    if (is_final) {
      cmdImageBarrier(vk_, cmd_buf_, target_img, VK_IMAGE_LAYOUT_GENERAL,
                      VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                      VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_TRANSFER_READ_BIT,
                      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                      VK_PIPELINE_STAGE_TRANSFER_BIT);
    } else {
      cmdImageBarrier(vk_, cmd_buf_, target_img, VK_IMAGE_LAYOUT_GENERAL,
                      VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
                      VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT,
                      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT,
                      VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT);
    }
  }

  const int32_t out_ext_w = ext_w * scale;
  const int32_t out_ext_h = ext_h * scale;
  VkBufferImageCopy download_region{};
  download_region.imageSubresource.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
  download_region.imageSubresource.layerCount = 1;
  download_region.imageExtent = {static_cast<uint32_t>(out_ext_w),
                                 static_cast<uint32_t>(out_ext_h), 1};
  vk_.CmdCopyImageToBuffer(cmd_buf_, output_image_.image,
                           VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                           download_buf_.buffer, 1, &download_region);

  VkBufferMemoryBarrier buf_barrier{};
  buf_barrier.sType = VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER;
  buf_barrier.srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT;
  buf_barrier.dstAccessMask = VK_ACCESS_HOST_READ_BIT;
  buf_barrier.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  buf_barrier.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
  buf_barrier.buffer = download_buf_.buffer;
  buf_barrier.offset = 0;
  buf_barrier.size = static_cast<VkDeviceSize>(out_ext_w) * out_ext_h * 4u;
  vk_.CmdPipelineBarrier(cmd_buf_, VK_PIPELINE_STAGE_TRANSFER_BIT,
                         VK_PIPELINE_STAGE_HOST_BIT, 0, 0, nullptr, 1,
                         &buf_barrier, 0, nullptr);

  if (vk_.EndCommandBuffer(cmd_buf_) != VK_SUCCESS) {
    err = "vkEndCommandBuffer failed";
    return false;
  }

  vk_.ResetFences(device_, 1, &fence_);
  VkSubmitInfo submit{};
  submit.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
  submit.commandBufferCount = 1;
  submit.pCommandBuffers = &cmd_buf_;
  if (vk_.QueueSubmit(queue_, 1, &submit, fence_) != VK_SUCCESS) {
    vk_.DeviceWaitIdle(device_);
    err = "vkQueueSubmit failed";
    return false;
  }
  if (vk_.WaitForFences(device_, 1, &fence_, VK_TRUE, UINT64_MAX) !=
      VK_SUCCESS) {
    vk_.DeviceWaitIdle(device_);
    err = "vkWaitForFences failed";
    return false;
  }

  if (!download_buf_.coherent) {
    VkMappedMemoryRange range{};
    range.sType = VK_STRUCTURE_TYPE_MAPPED_MEMORY_RANGE;
    range.memory = download_buf_.memory;
    range.offset = 0;
    range.size = VK_WHOLE_SIZE;
    vk_.InvalidateMappedMemoryRanges(device_, 1, &range);
  }

  // Copy only the valid interior region (excluding halo) into scaled dst_rgba.
  const auto* download_ptr = static_cast<const uint8_t*>(download_buf_.mapped);
  const int32_t valid_x = (tile_x - pad_x0) * scale;
  const int32_t valid_y = (tile_y - pad_y0) * scale;
  const int32_t dst_tile_x = tile_x * scale;
  const int32_t dst_tile_y = tile_y * scale;
  const int32_t dst_tile_w = tile_w * scale;
  const int32_t dst_tile_h = tile_h * scale;
  const size_t out_patch_row_bytes = static_cast<size_t>(out_ext_w) * 4u;
  const size_t dst_full_row_bytes = static_cast<size_t>(width * scale) * 4u;
  const size_t valid_row_bytes = static_cast<size_t>(dst_tile_w) * 4u;
  for (int32_t y = 0; y < dst_tile_h; ++y) {
    const uint8_t* src_row =
        download_ptr +
        static_cast<size_t>(valid_y + y) * out_patch_row_bytes +
        static_cast<size_t>(valid_x) * 4u;
    uint8_t* dst_row = dst_rgba +
                       static_cast<size_t>(dst_tile_y + y) * dst_full_row_bytes +
                       static_cast<size_t>(dst_tile_x) * 4u;
    std::memcpy(dst_row, src_row, valid_row_bytes);
  }
  return true;
}

bool Engine::runTile(int32_t model_id,
                     const uint8_t* src_rgba,
                     int32_t width,
                     int32_t height,
                     uint8_t* dst_rgba,
                     int32_t tile_x,
                     int32_t tile_y,
                     std::string& err) {
  auto it = models_.find(model_id);
  if (it == models_.end()) {
    err = "Requested restore model is not loaded";
    return false;
  }
  if (!src_rgba || !dst_rgba || width <= 0 || height <= 0 || tile_x < 0 ||
      tile_y < 0 || tile_x >= width || tile_y >= height) {
    err = "Invalid tile dimensions or pointers";
    return false;
  }
  return runTileWithSize(it->second, src_rgba, width, height, dst_rgba, tile_x,
                         tile_y, KIRA_RESTORE_TILE_SIZE, err);
}

int32_t Engine::runImage(int32_t model_id,
                         const uint8_t* src_rgba,
                         int32_t width,
                         int32_t height,
                         uint8_t* dst_rgba,
                         int32_t tile_size,
                         int32_t expected_gen,
                         std::string& err) {
  lowerRestoreWorkerThreadPriority();
  auto it = models_.find(model_id);
  if (it == models_.end()) {
    err = "Requested restore model is not loaded";
    return KIRA_RESTORE_ERR;
  }
  if (!src_rgba || !dst_rgba || width < kMinRestoreDimension ||
      height < kMinRestoreDimension) {
    err = "Invalid image dimensions or pointers";
    return KIRA_RESTORE_ERR;
  }
  if (isRestoreCancelled(expected_gen)) {
    return KIRA_RESTORE_CANCELLED;
  }

  const LoadedModel& model = it->second;
  const int32_t max_safe_tile = model.output_scale >= 2u ? 384 : 512;
  int32_t effective_tile = tile_size > 0 ? tile_size : 320;
  effective_tile =
      std::max<int32_t>(128, std::min<int32_t>(max_safe_tile, effective_tile));
  effective_tile = (effective_tile + 15) & ~15;

  const uint32_t req_dim =
      static_cast<uint32_t>(effective_tile) + 2u * model.halo;
  if (req_dim > pool_dim_) {
    uint32_t req_inter_1x = 0;
    uint32_t req_inter_2x = 0;
    for (uint32_t i = 1; i + 1 < model.slot_count; ++i) {
      if (model.slot_scales[i] == 2u) {
        ++req_inter_2x;
      } else {
        ++req_inter_1x;
      }
    }
    if (!ensureSlotPool(req_dim, model.output_scale, req_inter_1x, req_inter_2x,
                        err)) {
      // Fallback to baseline 256 tile if larger pool allocation fails.
      effective_tile = KIRA_RESTORE_TILE_SIZE;
      const uint32_t fallback_dim =
          static_cast<uint32_t>(effective_tile) + 2u * model.halo;
      if (!ensureSlotPool(fallback_dim, model.output_scale, req_inter_1x,
                          req_inter_2x, err)) {
        return KIRA_RESTORE_ERR;
      }
    }
  }

  for (int32_t ty = 0; ty < height; ty += effective_tile) {
    for (int32_t tx = 0; tx < width; tx += effective_tile) {
      if (waitWhileRestoreUiBusy(expected_gen)) {
        return KIRA_RESTORE_CANCELLED;
      }
      if (!runTileWithSize(model, src_rgba, width, height, dst_rgba, tx, ty,
                           effective_tile, err)) {
        return KIRA_RESTORE_ERR;
      }
    }
  }
  return KIRA_RESTORE_OK;
}

}  // namespace kira_restore

struct KiraRestoreEngine {
  kira_restore::Engine impl;
};

extern "C" {

void* kira_restore_alloc(size_t size) {
  return std::malloc(size == 0 ? 1 : size);
}

void kira_restore_free(void* ptr) { std::free(ptr); }

KiraRestoreEngine* kira_restore_create(int32_t allow_software,
                                       char* err_buf,
                                       size_t err_cap) {
  try {
    auto* engine = new KiraRestoreEngine();
    std::string err;
    if (!engine->impl.init(allow_software != 0, err)) {
      kira_restore::copyError(err, err_buf, err_cap);
      delete engine;
      return nullptr;
    }
    return engine;
  } catch (const std::exception& e) {
    kira_restore::copyError(e.what(), err_buf, err_cap);
    return nullptr;
  } catch (...) {
    kira_restore::copyError("Unknown native exception in kira_restore_create",
                            err_buf, err_cap);
    return nullptr;
  }
}

void kira_restore_destroy(KiraRestoreEngine* engine) { delete engine; }

const char* kira_restore_device_name(const KiraRestoreEngine* engine) {
  return engine ? engine->impl.deviceName().c_str() : "";
}

int32_t kira_restore_set_cache_dir(KiraRestoreEngine* engine,
                                   const char* cache_dir) {
  if (!engine) return -1;
  try {
    return engine->impl.setCacheDir(cache_dir) ? 0 : -1;
  } catch (...) {
    return -1;
  }
}

int32_t kira_restore_bump_generation(void) {
  const int32_t next = kira_restore::g_restore_cancel_gen.fetch_add(
                           1, std::memory_order_acq_rel) +
                       1;
  {
    std::lock_guard<std::mutex> lock(kira_restore::g_restore_ui_busy_mu);
  }
  kira_restore::g_restore_ui_busy_cv.notify_all();
  return next;
}

int32_t kira_restore_current_generation(void) {
  return kira_restore::g_restore_cancel_gen.load(std::memory_order_acquire);
}

void kira_restore_set_ui_busy(int32_t busy) {
  const int32_t normalized = busy != 0 ? 1 : 0;
  const int32_t prev = kira_restore::g_restore_ui_busy.exchange(
      normalized, std::memory_order_acq_rel);
  if (prev != 0 && normalized == 0) {
    {
      std::lock_guard<std::mutex> lock(kira_restore::g_restore_ui_busy_mu);
    }
    kira_restore::g_restore_ui_busy_cv.notify_all();
  }
}

int32_t kira_restore_is_ui_busy(void) {
  return kira_restore::g_restore_ui_busy.load(std::memory_order_acquire);
}

int32_t kira_restore_load_model(KiraRestoreEngine* engine,
                                int32_t model_id,
                                const uint8_t* pack_bytes,
                                size_t pack_len,
                                char* err_buf,
                                size_t err_cap) {
  if (!engine) {
    kira_restore::copyError("Engine is null", err_buf, err_cap);
    return -1;
  }
  try {
    std::string err;
    if (!engine->impl.loadModel(model_id, pack_bytes, pack_len, err)) {
      kira_restore::copyError(err, err_buf, err_cap);
      return -1;
    }
    return 0;
  } catch (const std::exception& e) {
    kira_restore::copyError(e.what(), err_buf, err_cap);
    return -1;
  } catch (...) {
    kira_restore::copyError(
        "Unknown native exception in kira_restore_load_model", err_buf,
        err_cap);
    return -1;
  }
}

int32_t kira_restore_get_model_scale(const KiraRestoreEngine* engine,
                                     int32_t model_id) {
  if (!engine) return -1;
  return engine->impl.modelScale(model_id);
}

int32_t kira_restore_run_tile(KiraRestoreEngine* engine,
                              int32_t model_id,
                              const uint8_t* src_rgba,
                              int32_t width,
                              int32_t height,
                              uint8_t* dst_rgba,
                              int32_t tile_x,
                              int32_t tile_y,
                              char* err_buf,
                              size_t err_cap) {
  if (!engine) {
    kira_restore::copyError("Engine is null", err_buf, err_cap);
    return -1;
  }
  try {
    std::string err;
    if (!engine->impl.runTile(model_id, src_rgba, width, height, dst_rgba,
                              tile_x, tile_y, err)) {
      kira_restore::copyError(err, err_buf, err_cap);
      return -1;
    }
    return 0;
  } catch (const std::exception& e) {
    kira_restore::copyError(e.what(), err_buf, err_cap);
    return -1;
  } catch (...) {
    kira_restore::copyError("Unknown native exception in kira_restore_run_tile",
                            err_buf, err_cap);
    return -1;
  }
}

int32_t kira_restore_run_image(KiraRestoreEngine* engine,
                               int32_t model_id,
                               const uint8_t* src_rgba,
                               int32_t width,
                               int32_t height,
                               uint8_t* dst_rgba,
                               int32_t tile_size,
                               int32_t expected_gen,
                               char* err_buf,
                               size_t err_cap) {
  if (!engine) {
    kira_restore::copyError("Engine is null", err_buf, err_cap);
    return KIRA_RESTORE_ERR;
  }
  try {
    std::string err;
    const int32_t rc = engine->impl.runImage(
        model_id, src_rgba, width, height, dst_rgba, tile_size, expected_gen,
        err);
    if (rc == KIRA_RESTORE_ERR) {
      kira_restore::copyError(err, err_buf, err_cap);
    }
    return rc;
  } catch (const std::exception& e) {
    kira_restore::copyError(e.what(), err_buf, err_cap);
    return KIRA_RESTORE_ERR;
  } catch (...) {
    kira_restore::copyError(
        "Unknown native exception in kira_restore_run_image", err_buf, err_cap);
    return KIRA_RESTORE_ERR;
  }
}

}  // extern "C"
