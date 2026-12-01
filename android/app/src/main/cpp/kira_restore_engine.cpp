#include "kira_restore_internal.h"

#include <algorithm>
#include <cstring>

namespace kira_restore {

namespace {

int scoreDeviceType(VkPhysicalDeviceType type) {
  switch (type) {
    case VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU:
      return 500;
    case VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU:
      return 400;
    case VK_PHYSICAL_DEVICE_TYPE_VIRTUAL_GPU:
      return 300;
    case VK_PHYSICAL_DEVICE_TYPE_OTHER:
      return 200;
    case VK_PHYSICAL_DEVICE_TYPE_CPU:
      return 100;
    default:
      return 0;
  }
}

bool checkFormatFeature(const VkFuncs& vk,
                        VkPhysicalDevice dev,
                        VkFormat fmt,
                        VkFormatFeatureFlags required) {
  VkFormatProperties props{};
  vk.GetPhysicalDeviceFormatProperties(dev, fmt, &props);
  return (props.optimalTilingFeatures & required) == required;
}

}  // namespace

Engine::~Engine() {
  if (device_ != VK_NULL_HANDLE) {
    vk_.DeviceWaitIdle(device_);
    for (auto& kv : models_) {
      destroyModel(kv.second);
    }
    models_.clear();
    model_lru_.clear();
    destroySlotPool();
    if (sampler_nearest_ != VK_NULL_HANDLE) {
      vk_.DestroySampler(device_, sampler_nearest_, nullptr);
    }
    if (sampler_linear_ != VK_NULL_HANDLE) {
      vk_.DestroySampler(device_, sampler_linear_, nullptr);
    }
    if (pipeline_cache_ != VK_NULL_HANDLE) {
      savePipelineCache();
      vk_.DestroyPipelineCache(device_, pipeline_cache_, nullptr);
      pipeline_cache_ = VK_NULL_HANDLE;
    }
    if (fence_ != VK_NULL_HANDLE) {
      vk_.DestroyFence(device_, fence_, nullptr);
    }
    if (cmd_pool_ != VK_NULL_HANDLE) {
      vk_.DestroyCommandPool(device_, cmd_pool_, nullptr);
    }
    vk_.DestroyDevice(device_, nullptr);
  }
  if (instance_ != VK_NULL_HANDLE) {
    vk_.DestroyInstance(instance_, nullptr);
  }
  vk_.unload();
}

bool Engine::init(bool allow_software, std::string& err) {
  if (!vk_.loadLibrary(err)) return false;

  VkApplicationInfo app_info{};
  app_info.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO;
  app_info.pApplicationName = "kira_restore";
  app_info.applicationVersion = VK_MAKE_VERSION(2, 0, 0);
  app_info.pEngineName = "kira_restore";
  app_info.engineVersion = VK_MAKE_VERSION(2, 0, 0);
  app_info.apiVersion = VK_API_VERSION_1_0;

  VkInstanceCreateInfo inst_ci{};
  inst_ci.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO;
  inst_ci.pApplicationInfo = &app_info;

  if (vk_.CreateInstance(&inst_ci, nullptr, &instance_) != VK_SUCCESS) {
    err = "vkCreateInstance failed";
    return false;
  }
  if (!vk_.loadInstance(instance_, err)) return false;
  if (!selectPhysicalDevice(allow_software, err)) return false;

  float queue_priority = 1.0f;
  VkDeviceQueueCreateInfo queue_ci{};
  queue_ci.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
  queue_ci.queueFamilyIndex = compute_queue_family_;
  queue_ci.queueCount = 1;
  queue_ci.pQueuePriorities = &queue_priority;

  VkDeviceCreateInfo dev_ci{};
  dev_ci.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO;
  dev_ci.queueCreateInfoCount = 1;
  dev_ci.pQueueCreateInfos = &queue_ci;

  if (vk_.CreateDevice(physical_device_, &dev_ci, nullptr, &device_) !=
      VK_SUCCESS) {
    err = "vkCreateDevice failed";
    return false;
  }
  if (!vk_.loadDevice(device_, err)) return false;

  vk_.GetDeviceQueue(device_, compute_queue_family_, 0, &queue_);

  VkCommandPoolCreateInfo pool_ci{};
  pool_ci.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
  pool_ci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
  pool_ci.queueFamilyIndex = compute_queue_family_;
  if (vk_.CreateCommandPool(device_, &pool_ci, nullptr, &cmd_pool_) !=
      VK_SUCCESS) {
    err = "vkCreateCommandPool failed";
    return false;
  }

  VkCommandBufferAllocateInfo cb_ai{};
  cb_ai.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
  cb_ai.commandPool = cmd_pool_;
  cb_ai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
  cb_ai.commandBufferCount = 1;
  if (vk_.AllocateCommandBuffers(device_, &cb_ai, &cmd_buf_) != VK_SUCCESS) {
    err = "vkAllocateCommandBuffers failed";
    return false;
  }

  VkFenceCreateInfo fence_ci{};
  fence_ci.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
  if (vk_.CreateFence(device_, &fence_ci, nullptr, &fence_) != VK_SUCCESS) {
    err = "vkCreateFence failed";
    return false;
  }

  VkSamplerCreateInfo sampler_ci{};
  sampler_ci.sType = VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
  sampler_ci.magFilter = VK_FILTER_NEAREST;
  sampler_ci.minFilter = VK_FILTER_NEAREST;
  sampler_ci.mipmapMode = VK_SAMPLER_MIPMAP_MODE_NEAREST;
  sampler_ci.addressModeU = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
  sampler_ci.addressModeV = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
  sampler_ci.addressModeW = VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
  sampler_ci.maxLod = 0.0f;
  if (vk_.CreateSampler(device_, &sampler_ci, nullptr, &sampler_nearest_) !=
      VK_SUCCESS) {
    err = "vkCreateSampler(nearest) failed";
    return false;
  }

  sampler_ci.magFilter = VK_FILTER_LINEAR;
  sampler_ci.minFilter = VK_FILTER_LINEAR;
  if (vk_.CreateSampler(device_, &sampler_ci, nullptr, &sampler_linear_) !=
      VK_SUCCESS) {
    err = "vkCreateSampler(linear) failed";
    return false;
  }

  return true;
}

bool Engine::selectPhysicalDevice(bool allow_software, std::string& err) {
  uint32_t count = 0;
  if (vk_.EnumeratePhysicalDevices(instance_, &count, nullptr) != VK_SUCCESS ||
      count == 0) {
    err = "No Vulkan physical devices available";
    return false;
  }
  std::vector<VkPhysicalDevice> devices(count);
  if (vk_.EnumeratePhysicalDevices(instance_, &count, devices.data()) !=
      VK_SUCCESS) {
    err = "Failed to enumerate Vulkan physical devices";
    return false;
  }

  const VkFormatFeatureFlags rgba8_req =
      VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT |
      VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT |
      VK_FORMAT_FEATURE_TRANSFER_SRC_BIT |
      VK_FORMAT_FEATURE_TRANSFER_DST_BIT;
  const VkFormatFeatureFlags rgba16f_req =
      VK_FORMAT_FEATURE_SAMPLED_IMAGE_BIT | VK_FORMAT_FEATURE_STORAGE_IMAGE_BIT;

  int best_score = -1;
  VkPhysicalDevice best_dev = VK_NULL_HANDLE;
  uint32_t best_family = 0;
  std::string best_name;

  for (VkPhysicalDevice dev : devices) {
    VkPhysicalDeviceProperties props{};
    vk_.GetPhysicalDeviceProperties(dev, &props);
    if (!allow_software && props.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU) {
      continue;
    }

    const auto& lim = props.limits;
    if (lim.maxPerStageDescriptorSamplers < kMaxInputsPerStage ||
        lim.maxPerStageDescriptorSampledImages < kMaxInputsPerStage ||
        lim.maxPerStageDescriptorStorageImages < 1 ||
        lim.maxPushConstantsSize < sizeof(TileBoundsPushConstants) ||
        lim.maxComputeWorkGroupInvocations < 64 ||
        lim.maxComputeWorkGroupSize[0] < 8 ||
        lim.maxComputeWorkGroupSize[1] < 8) {
      continue;
    }
    if (!checkFormatFeature(vk_, dev, VK_FORMAT_R8G8B8A8_UNORM, rgba8_req) ||
        !checkFormatFeature(vk_, dev, VK_FORMAT_R16G16B16A16_SFLOAT,
                            rgba16f_req)) {
      continue;
    }

    uint32_t q_count = 0;
    vk_.GetPhysicalDeviceQueueFamilyProperties(dev, &q_count, nullptr);
    std::vector<VkQueueFamilyProperties> q_props(q_count);
    vk_.GetPhysicalDeviceQueueFamilyProperties(dev, &q_count, q_props.data());

    uint32_t found_family = UINT32_MAX;
    for (uint32_t q = 0; q < q_count; ++q) {
      if ((q_props[q].queueFlags & VK_QUEUE_COMPUTE_BIT) != 0) {
        found_family = q;
        // Prefer dedicated compute queue if available; otherwise accept first.
        if ((q_props[q].queueFlags & VK_QUEUE_GRAPHICS_BIT) == 0) break;
      }
    }
    if (found_family == UINT32_MAX) continue;

    int score = scoreDeviceType(props.deviceType);
    if (score > best_score) {
      best_score = score;
      best_dev = dev;
      best_family = found_family;
      best_name = props.deviceName;
    }
  }

  if (best_dev == VK_NULL_HANDLE) {
    err = "No compatible hardware Vulkan compute GPU found";
    return false;
  }

  physical_device_ = best_dev;
  compute_queue_family_ = best_family;
  device_name_ = best_name;
  vk_.GetPhysicalDeviceMemoryProperties(physical_device_, &mem_props_);
  return true;
}

bool Engine::findMemoryType(uint32_t type_bits,
                            VkMemoryPropertyFlags required,
                            uint32_t& out_index) const {
  for (uint32_t i = 0; i < mem_props_.memoryTypeCount; ++i) {
    if ((type_bits & (1u << i)) != 0 &&
        (mem_props_.memoryTypes[i].propertyFlags & required) == required) {
      out_index = i;
      return true;
    }
  }
  return false;
}

bool Engine::createStagingBuffer(VkDeviceSize size,
                                 VkBufferUsageFlags usage,
                                 bool prefer_cached,
                                 GpuStagingBuffer& out,
                                 std::string& err) {
  VkBufferCreateInfo b_ci{};
  b_ci.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
  b_ci.size = size;
  b_ci.usage = usage;
  b_ci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
  if (vk_.CreateBuffer(device_, &b_ci, nullptr, &out.buffer) != VK_SUCCESS) {
    err = "vkCreateBuffer failed";
    return false;
  }
  VkMemoryRequirements req{};
  vk_.GetBufferMemoryRequirements(device_, out.buffer, &req);
  uint32_t mem_idx = 0;
  bool coherent = true;
  bool found = false;
  if (prefer_cached) {
    if (findMemoryType(req.memoryTypeBits,
                       VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                           VK_MEMORY_PROPERTY_HOST_COHERENT_BIT |
                           VK_MEMORY_PROPERTY_HOST_CACHED_BIT,
                       mem_idx)) {
      found = true;
      coherent = true;
    } else if (findMemoryType(req.memoryTypeBits,
                              VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                                  VK_MEMORY_PROPERTY_HOST_CACHED_BIT,
                              mem_idx)) {
      found = true;
      coherent = false;
    }
  }
  if (!found &&
      findMemoryType(req.memoryTypeBits,
                     VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT |
                         VK_MEMORY_PROPERTY_HOST_COHERENT_BIT,
                     mem_idx)) {
    found = true;
    coherent = true;
  }
  if (!found) {
    err = "No host-visible Vulkan memory type found";
    destroyStagingBuffer(out);
    return false;
  }
  VkMemoryAllocateInfo ai{};
  ai.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
  ai.allocationSize = req.size;
  ai.memoryTypeIndex = mem_idx;
  if (vk_.AllocateMemory(device_, &ai, nullptr, &out.memory) != VK_SUCCESS) {
    err = "vkAllocateMemory failed for staging buffer";
    destroyStagingBuffer(out);
    return false;
  }
  if (vk_.BindBufferMemory(device_, out.buffer, out.memory, 0) != VK_SUCCESS) {
    err = "vkBindBufferMemory failed";
    destroyStagingBuffer(out);
    return false;
  }
  if (vk_.MapMemory(device_, out.memory, 0, size, 0, &out.mapped) !=
      VK_SUCCESS) {
    err = "vkMapMemory failed";
    destroyStagingBuffer(out);
    return false;
  }
  out.size = size;
  out.coherent = coherent;
  return true;
}

void Engine::destroyStagingBuffer(GpuStagingBuffer& buf) {
  if (buf.mapped && buf.memory != VK_NULL_HANDLE) {
    vk_.UnmapMemory(device_, buf.memory);
    buf.mapped = nullptr;
  }
  if (buf.buffer != VK_NULL_HANDLE) {
    vk_.DestroyBuffer(device_, buf.buffer, nullptr);
    buf.buffer = VK_NULL_HANDLE;
  }
  if (buf.memory != VK_NULL_HANDLE) {
    vk_.FreeMemory(device_, buf.memory, nullptr);
    buf.memory = VK_NULL_HANDLE;
  }
  buf.size = 0;
  buf.coherent = true;
}

bool Engine::createGpuImage(uint32_t dim,
                            VkFormat format,
                            VkImageUsageFlags usage,
                            GpuImage& out,
                            std::string& err) {
  VkImageCreateInfo i_ci{};
  i_ci.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
  i_ci.imageType = VK_IMAGE_TYPE_2D;
  i_ci.format = format;
  i_ci.extent = {dim, dim, 1};
  i_ci.mipLevels = 1;
  i_ci.arrayLayers = 1;
  i_ci.samples = VK_SAMPLE_COUNT_1_BIT;
  i_ci.tiling = VK_IMAGE_TILING_OPTIMAL;
  i_ci.usage = usage;
  i_ci.sharingMode = VK_SHARING_MODE_EXCLUSIVE;
  i_ci.initialLayout = VK_IMAGE_LAYOUT_UNDEFINED;

  if (vk_.CreateImage(device_, &i_ci, nullptr, &out.image) != VK_SUCCESS) {
    err = "vkCreateImage failed";
    return false;
  }
  VkMemoryRequirements req{};
  vk_.GetImageMemoryRequirements(device_, out.image, &req);
  uint32_t mem_idx = 0;
  if (!findMemoryType(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT,
                      mem_idx) &&
      !findMemoryType(req.memoryTypeBits, 0, mem_idx)) {
    err = "No compatible Vulkan image memory type found";
    destroyGpuImage(out);
    return false;
  }
  VkMemoryAllocateInfo ai{};
  ai.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
  ai.allocationSize = req.size;
  ai.memoryTypeIndex = mem_idx;
  if (vk_.AllocateMemory(device_, &ai, nullptr, &out.memory) != VK_SUCCESS) {
    err = "vkAllocateMemory failed for GPU image";
    destroyGpuImage(out);
    return false;
  }
  if (vk_.BindImageMemory(device_, out.image, out.memory, 0) != VK_SUCCESS) {
    err = "vkBindImageMemory failed";
    destroyGpuImage(out);
    return false;
  }

  VkImageViewCreateInfo v_ci{};
  v_ci.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
  v_ci.image = out.image;
  v_ci.viewType = VK_IMAGE_VIEW_TYPE_2D;
  v_ci.format = format;
  v_ci.subresourceRange.aspectMask = VK_IMAGE_ASPECT_COLOR_BIT;
  v_ci.subresourceRange.levelCount = 1;
  v_ci.subresourceRange.layerCount = 1;
  if (vk_.CreateImageView(device_, &v_ci, nullptr, &out.view) != VK_SUCCESS) {
    err = "vkCreateImageView failed";
    destroyGpuImage(out);
    return false;
  }
  out.format = format;
  return true;
}

void Engine::destroyGpuImage(GpuImage& img) {
  if (img.view != VK_NULL_HANDLE) {
    vk_.DestroyImageView(device_, img.view, nullptr);
    img.view = VK_NULL_HANDLE;
  }
  if (img.image != VK_NULL_HANDLE) {
    vk_.DestroyImage(device_, img.image, nullptr);
    img.image = VK_NULL_HANDLE;
  }
  if (img.memory != VK_NULL_HANDLE) {
    vk_.FreeMemory(device_, img.memory, nullptr);
    img.memory = VK_NULL_HANDLE;
  }
  img.format = VK_FORMAT_UNDEFINED;
}

bool Engine::ensureSlotPool(uint32_t required_dim,
                            uint32_t required_out_scale,
                            uint32_t required_inter_1x,
                            uint32_t required_inter_2x,
                            std::string& err) {
  const uint32_t clamped_scale = required_out_scale >= 2u ? 2u : 1u;
  const bool need_dim_rebuild = required_dim > pool_dim_;
  const bool need_out_rebuild = !need_dim_rebuild &&
                                (clamped_scale > out_scale_cap_);
  const bool need_more_1x = required_inter_1x > inter_images_1x_.size();
  const bool need_more_2x = required_inter_2x > inter_images_2x_.size();
  if (!need_dim_rebuild && !need_out_rebuild && !need_more_1x &&
      !need_more_2x) {
    return true;
  }

  vk_.DeviceWaitIdle(device_);

  const uint32_t next_dim = std::max(pool_dim_, required_dim);
  const uint32_t next_out_scale = std::max(out_scale_cap_, clamped_scale);
  const uint32_t next_inter_1x =
      std::max<uint32_t>(static_cast<uint32_t>(inter_images_1x_.size()),
                         required_inter_1x);
  const uint32_t next_inter_2x =
      std::max<uint32_t>(static_cast<uint32_t>(inter_images_2x_.size()),
                         required_inter_2x);

  if (need_dim_rebuild) {
    destroySlotPool();
    const VkDeviceSize in_bytes =
        static_cast<VkDeviceSize>(next_dim) * next_dim * 4u;
    const uint32_t out_dim = next_dim * next_out_scale;
    const VkDeviceSize out_bytes =
        static_cast<VkDeviceSize>(out_dim) * out_dim * 4u;
    if (!createStagingBuffer(in_bytes, VK_BUFFER_USAGE_TRANSFER_SRC_BIT, false,
                             upload_buf_, err) ||
        !createStagingBuffer(out_bytes, VK_BUFFER_USAGE_TRANSFER_DST_BIT, true,
                             download_buf_, err) ||
        !createGpuImage(next_dim, VK_FORMAT_R8G8B8A8_UNORM,
                        VK_IMAGE_USAGE_TRANSFER_DST_BIT |
                            VK_IMAGE_USAGE_SAMPLED_BIT,
                        input_image_, err) ||
        !createGpuImage(out_dim, VK_FORMAT_R8G8B8A8_UNORM,
                        VK_IMAGE_USAGE_STORAGE_BIT |
                            VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
                        output_image_, err)) {
      destroySlotPool();
      return false;
    }
    pool_dim_ = next_dim;
    out_scale_cap_ = next_out_scale;
  } else if (need_out_rebuild) {
    destroyStagingBuffer(download_buf_);
    destroyGpuImage(output_image_);
    const uint32_t out_dim = pool_dim_ * next_out_scale;
    const VkDeviceSize out_bytes =
        static_cast<VkDeviceSize>(out_dim) * out_dim * 4u;
    if (!createStagingBuffer(out_bytes, VK_BUFFER_USAGE_TRANSFER_DST_BIT, true,
                             download_buf_, err) ||
        !createGpuImage(out_dim, VK_FORMAT_R8G8B8A8_UNORM,
                        VK_IMAGE_USAGE_STORAGE_BIT |
                            VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
                        output_image_, err)) {
      destroySlotPool();
      return false;
    }
    out_scale_cap_ = next_out_scale;
  }

  while (inter_images_1x_.size() < next_inter_1x) {
    GpuImage slot{};
    if (!createGpuImage(pool_dim_, VK_FORMAT_R16G16B16A16_SFLOAT,
                        VK_IMAGE_USAGE_STORAGE_BIT |
                            VK_IMAGE_USAGE_SAMPLED_BIT,
                        slot, err)) {
      destroySlotPool();
      return false;
    }
    inter_images_1x_.push_back(slot);
  }

  const uint32_t dim_2x = pool_dim_ * 2u;
  while (inter_images_2x_.size() < next_inter_2x) {
    GpuImage slot{};
    if (!createGpuImage(dim_2x, VK_FORMAT_R16G16B16A16_SFLOAT,
                        VK_IMAGE_USAGE_STORAGE_BIT |
                            VK_IMAGE_USAGE_SAMPLED_BIT,
                        slot, err)) {
      destroySlotPool();
      return false;
    }
    inter_images_2x_.push_back(slot);
  }

  refreshAllModelDescriptors();
  return true;
}

void Engine::destroySlotPool() {
  destroyStagingBuffer(upload_buf_);
  destroyStagingBuffer(download_buf_);
  destroyGpuImage(input_image_);
  destroyGpuImage(output_image_);
  for (auto& img : inter_images_1x_) {
    destroyGpuImage(img);
  }
  inter_images_1x_.clear();
  for (auto& img : inter_images_2x_) {
    destroyGpuImage(img);
  }
  inter_images_2x_.clear();
  pool_dim_ = 0;
  out_scale_cap_ = 1;
}

}  // namespace kira_restore
