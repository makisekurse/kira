#ifndef KIRA_RESTORE_INTERNAL_H
#define KIRA_RESTORE_INTERNAL_H

#include "kira_restore.h"
#include "vk_loader.h"

#include <cstdint>
#include <deque>
#include <string>
#include <unordered_map>
#include <vector>

namespace kira_restore {

constexpr uint32_t kMaxCachedModels = 2;
constexpr uint32_t kMaxHalo = 32;
constexpr uint32_t kMaxInputsPerStage = 16;

struct TileBoundsPushConstants {
  int32_t extent_x;
  int32_t extent_y;
  int32_t origin_x;
  int32_t origin_y;
  int32_t full_w;
  int32_t full_h;
  int32_t pool_dim;
  int32_t out_scale;
};

struct GpuImage {
  VkImage image = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  VkImageView view = VK_NULL_HANDLE;
  VkFormat format = VK_FORMAT_UNDEFINED;
};

struct GpuStagingBuffer {
  VkBuffer buffer = VK_NULL_HANDLE;
  VkDeviceMemory memory = VK_NULL_HANDLE;
  void* mapped = nullptr;
  VkDeviceSize size = 0;
  bool coherent = true;
};

struct CompiledStage {
  uint32_t target_slot = 0;
  uint32_t wg_x = 8;
  uint32_t wg_y = 8;
  uint32_t dispatch_scale_x = 1;
  uint32_t dispatch_scale_y = 1;
  std::vector<uint32_t> input_slots;
  std::vector<uint32_t> input_filters;  // 0 = nearest, 1 = linear
  VkDescriptorSetLayout ds_layout = VK_NULL_HANDLE;
  VkPipelineLayout pipe_layout = VK_NULL_HANDLE;
  VkPipeline pipeline = VK_NULL_HANDLE;
  VkDescriptorSet descriptor_set = VK_NULL_HANDLE;
};

struct LoadedModel {
  int32_t model_id = -1;
  uint32_t output_scale = 1;
  uint32_t halo = 0;
  uint32_t slot_count = 0;
  std::vector<uint32_t> slot_scales;        // 1 or 2 for each slot
  std::vector<uint32_t> slot_pool_indices;  // pool index for intermediate slots
  VkDescriptorPool ds_pool = VK_NULL_HANDLE;
  std::vector<CompiledStage> stages;
};

class Engine {
 public:
  Engine() = default;
  ~Engine();

  Engine(const Engine&) = delete;
  Engine& operator=(const Engine&) = delete;

  bool init(bool allow_software, std::string& err);
  bool setCacheDir(const char* cache_dir);
  bool loadModel(int32_t model_id,
                 const uint8_t* pack_bytes,
                 size_t pack_len,
                 std::string& err);
  int32_t modelScale(int32_t model_id) const;
  bool runTile(int32_t model_id,
               const uint8_t* src_rgba,
               int32_t width,
               int32_t height,
               uint8_t* dst_rgba,
               int32_t tile_x,
               int32_t tile_y,
               std::string& err);
  int32_t runImage(int32_t model_id,
                   const uint8_t* src_rgba,
                   int32_t width,
                   int32_t height,
                   uint8_t* dst_rgba,
                   int32_t tile_size,
                   int32_t expected_gen,
                   std::string& err);

  const std::string& deviceName() const { return device_name_; }

 private:
  bool selectPhysicalDevice(bool allow_software, std::string& err);
  bool findMemoryType(uint32_t type_bits,
                      VkMemoryPropertyFlags required,
                      uint32_t& out_index) const;
  bool createStagingBuffer(VkDeviceSize size,
                           VkBufferUsageFlags usage,
                           bool prefer_cached,
                           GpuStagingBuffer& out,
                           std::string& err);
  void destroyStagingBuffer(GpuStagingBuffer& buf);
  bool createGpuImage(uint32_t dim,
                      VkFormat format,
                      VkImageUsageFlags usage,
                      GpuImage& out,
                      std::string& err);
  void destroyGpuImage(GpuImage& img);
  bool ensureSlotPool(uint32_t required_dim,
                      uint32_t required_out_scale,
                      uint32_t required_inter_1x,
                      uint32_t required_inter_2x,
                      std::string& err);
  void destroySlotPool();
  void destroyModel(LoadedModel& model);
  void refreshAllModelDescriptors();
  void updateModelDescriptors(LoadedModel& model);
  void savePipelineCache() const;
  bool runTileWithSize(const LoadedModel& model,
                       const uint8_t* src_rgba,
                       int32_t width,
                       int32_t height,
                       uint8_t* dst_rgba,
                       int32_t tile_x,
                       int32_t tile_y,
                       int32_t tile_size,
                       std::string& err);
  VkImageView viewForSlot(const LoadedModel& model, uint32_t slot) const;
  VkImage imageForSlot(const LoadedModel& model, uint32_t slot) const;

  VkFuncs vk_;
  VkInstance instance_ = VK_NULL_HANDLE;
  VkPhysicalDevice physical_device_ = VK_NULL_HANDLE;
  VkPhysicalDeviceMemoryProperties mem_props_{};
  uint32_t compute_queue_family_ = 0;
  std::string device_name_;

  VkDevice device_ = VK_NULL_HANDLE;
  VkQueue queue_ = VK_NULL_HANDLE;
  VkCommandPool cmd_pool_ = VK_NULL_HANDLE;
  VkCommandBuffer cmd_buf_ = VK_NULL_HANDLE;
  VkFence fence_ = VK_NULL_HANDLE;
  VkSampler sampler_nearest_ = VK_NULL_HANDLE;
  VkSampler sampler_linear_ = VK_NULL_HANDLE;
  VkPipelineCache pipeline_cache_ = VK_NULL_HANDLE;
  std::string pipeline_cache_path_;

  uint32_t pool_dim_ = 0;
  uint32_t out_scale_cap_ = 1;
  GpuImage input_image_;
  std::vector<GpuImage> inter_images_1x_;
  std::vector<GpuImage> inter_images_2x_;
  GpuImage output_image_;
  GpuStagingBuffer upload_buf_;
  GpuStagingBuffer download_buf_;

  std::unordered_map<int32_t, LoadedModel> models_;
  std::deque<int32_t> model_lru_;
};

}  // namespace kira_restore

#endif  // KIRA_RESTORE_INTERNAL_H
