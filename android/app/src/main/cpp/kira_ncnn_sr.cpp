#include "kira_ncnn_sr.h"

#include <ncnn/allocator.h>
#include <ncnn/cpu.h>
#include <ncnn/gpu.h>
#include <ncnn/mat.h>
#include <ncnn/net.h>
#include <ncnn/pipelinecache.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <type_traits>
#include <vector>

#ifdef __ANDROID__
#include <sys/resource.h>
#endif

namespace kira_ncnn {

namespace {

constexpr int32_t kMinSrDimension = 16;
constexpr int64_t kMaxUiYieldMs = 600;

// Process-wide atomic generation counter; never freed, eliminating any raw
// pointer UAF across Isolate shutdown/restart races.
std::atomic<int32_t> g_cancel_generation{0};

// Process-wide UI interaction yield gate. Checked between tiles so active
// page turns / manual scrolls get exclusive Adreno GPU access without
// cancelling or losing in-flight super-resolution progress.
std::atomic<int32_t> g_ui_busy{0};
std::mutex g_ui_busy_mu;
std::condition_variable g_ui_busy_cv;

void lowerWorkerThreadPriority() {
#ifdef __ANDROID__
  thread_local bool priority_lowered = false;
  if (!priority_lowered) {
    priority_lowered = true;
    // On Linux/Android, PRIO_PROCESS with who=0 adjusts the calling thread's
    // nice value so tile pre/post-processing never preempts Flutter UI/Raster.
    setpriority(PRIO_PROCESS, 0, 10);
  }
#endif
}

void copyError(const std::string& msg, char* buf, size_t cap) {
  if (!buf || cap == 0) return;
  const size_t n = std::min(msg.size(), cap - 1);
  std::memcpy(buf, msg.data(), n);
  buf[n] = '\0';
}

bool isCancelled(const int32_t* cancel_gen_ptr, int32_t expected_gen) {
  if (cancel_gen_ptr) {
    return __atomic_load_n(cancel_gen_ptr, __ATOMIC_ACQUIRE) != expected_gen;
  }
  if (expected_gen > 0) {
    return g_cancel_generation.load(std::memory_order_acquire) != expected_gen;
  }
  return false;
}

// Returns true if the request was cancelled while yielding to UI interaction.
bool waitWhileUiBusy(const int32_t* cancel_gen_ptr, int32_t expected_gen) {
  if (g_ui_busy.load(std::memory_order_acquire) == 0) {
    return isCancelled(cancel_gen_ptr, expected_gen);
  }
  const auto deadline =
      std::chrono::steady_clock::now() + std::chrono::milliseconds(kMaxUiYieldMs);
  std::unique_lock<std::mutex> lock(g_ui_busy_mu);
  while (g_ui_busy.load(std::memory_order_acquire) != 0) {
    if (isCancelled(cancel_gen_ptr, expected_gen)) {
      return true;
    }
    const auto now = std::chrono::steady_clock::now();
    if (now >= deadline) {
      break;
    }
    const auto step =
        std::min(deadline, now + std::chrono::milliseconds(25));
    g_ui_busy_cv.wait_until(lock, step);
  }
  return isCancelled(cancel_gen_ptr, expected_gen);
}

inline int reflect101(int coord, int limit) {
  if (limit <= 1) return 0;
  while (coord < 0 || coord >= limit) {
    if (coord < 0) {
      coord = -coord;
    } else {
      coord = 2 * (limit - 1) - coord;
    }
  }
  return coord;
}

inline uint8_t clampToU8(float v) {
  const float scaled = v * 255.0f + 0.5f;
  if (scaled <= 0.0f) return 0;
  if (scaled >= 255.0f) return 255;
  return static_cast<uint8_t>(scaled);
}

#if NCNN_VULKAN
std::mutex g_vk_instance_mu;
bool g_vk_instance_initialized = false;
bool g_vk_instance_ok = false;

bool acquireVkInstance() {
  std::lock_guard<std::mutex> lock(g_vk_instance_mu);
  if (!g_vk_instance_initialized) {
    g_vk_instance_initialized = true;
    g_vk_instance_ok = (ncnn::create_gpu_instance() == 0);
  }
  return g_vk_instance_ok;
}

void releaseVkInstance() {
  // Intentionally keep the process-wide ncnn Vulkan/glslang instance alive.
  // Repeatedly calling ncnn::destroy_gpu_instance() + create_gpu_instance()
  // across reader sessions triggers glslang/driver SIGSEGV on Android GPUs.
}

int selectGpuDevice(int32_t use_gpu_mode) {
  const int count = ncnn::get_gpu_count();
  if (count <= 0) return -1;

  int best_idx = -1;
  int best_rank = -1;
  for (int i = 0; i < count; ++i) {
    const ncnn::GpuInfo& info = ncnn::get_gpu_info(i);
    const uint32_t type = info.type();
    // 0 = discrete, 1 = integrated, 2 = virtual, 3 = cpu
    if (type == 3 && use_gpu_mode != 2) {
      continue;
    }
    int rank = 0;
    if (type == 0) {
      rank = 400;
    } else if (type == 1) {
      rank = 300;
    } else if (type == 2) {
      rank = 200;
    } else if (type == 3) {
      rank = 100;
    }
    if (rank > best_rank) {
      best_rank = rank;
      best_idx = i;
    }
  }
  return best_idx;
}
#endif

// Build planar RGB [0, 1] ncnn::Mat for a padded tile region using reflect-101
// borders. Interior pixels take a branch-free linear path for ARM NEON speed.
ncnn::Mat buildPaddedTileMat(const uint8_t* src_rgba,
                             int width,
                             int height,
                             int tile_x,
                             int tile_y,
                             int tile_w,
                             int tile_h,
                             int pad_left,
                             int pad_top,
                             int pad_right,
                             int pad_bottom) {
  const int in_w = tile_w + pad_left + pad_right;
  const int in_h = tile_h + pad_top + pad_bottom;
  ncnn::Mat mat(in_w, in_h, 3, static_cast<size_t>(4u));
  float* ch_r = mat.channel(0);
  float* ch_g = mat.channel(1);
  float* ch_b = mat.channel(2);

  // Split each row into [0, fast_x0) reflect, [fast_x0, fast_x1) contiguous,
  // [fast_x1, in_w) reflect so 90%+ of pixels execute with zero branches.
  const int x_origin = tile_x - pad_left;
  const int fast_x0 = std::max(0, std::min(in_w, -x_origin));
  const int fast_x1 = std::max(fast_x0, std::min(in_w, width - x_origin));

  std::vector<int> left_sx(static_cast<size_t>(fast_x0));
  for (int x = 0; x < fast_x0; ++x) {
    left_sx[static_cast<size_t>(x)] = reflect101(x_origin + x, width);
  }
  std::vector<int> right_sx(static_cast<size_t>(in_w - fast_x1));
  for (int x = fast_x1; x < in_w; ++x) {
    right_sx[static_cast<size_t>(x - fast_x1)] = reflect101(x_origin + x, width);
  }

  constexpr float kInv255 = 1.0f / 255.0f;
  const size_t row_stride = static_cast<size_t>(width) * 4u;
  for (int y = 0; y < in_h; ++y) {
    const int sy = reflect101(tile_y + y - pad_top, height);
    const uint8_t* src_row = src_rgba + static_cast<size_t>(sy) * row_stride;
    const size_t dst_row_off = static_cast<size_t>(y) * static_cast<size_t>(in_w);
    float* dst_r = ch_r + dst_row_off;
    float* dst_g = ch_g + dst_row_off;
    float* dst_b = ch_b + dst_row_off;

    for (int x = 0; x < fast_x0; ++x) {
      const uint8_t* px =
          src_row + static_cast<size_t>(left_sx[static_cast<size_t>(x)]) * 4u;
      dst_r[x] = static_cast<float>(px[0]) * kInv255;
      dst_g[x] = static_cast<float>(px[1]) * kInv255;
      dst_b[x] = static_cast<float>(px[2]) * kInv255;
    }

    const uint8_t* interior_px =
        src_row + static_cast<size_t>(x_origin + fast_x0) * 4u;
    for (int x = fast_x0; x < fast_x1; ++x) {
      dst_r[x] = static_cast<float>(interior_px[0]) * kInv255;
      dst_g[x] = static_cast<float>(interior_px[1]) * kInv255;
      dst_b[x] = static_cast<float>(interior_px[2]) * kInv255;
      interior_px += 4;
    }

    for (int x = fast_x1; x < in_w; ++x) {
      const uint8_t* px =
          src_row +
          static_cast<size_t>(right_sx[static_cast<size_t>(x - fast_x1)]) * 4u;
      dst_r[x] = static_cast<float>(px[0]) * kInv255;
      dst_g[x] = static_cast<float>(px[1]) * kInv255;
      dst_b[x] = static_cast<float>(px[2]) * kInv255;
    }
  }
  return mat;
}

bool hasAnyTransparency(const uint8_t* src_rgba, int width, int height) {
  const size_t pixels = static_cast<size_t>(width) * static_cast<size_t>(height);
  for (size_t i = 0; i < pixels; ++i) {
    if (src_rgba[i * 4u + 3u] != 255u) return true;
  }
  return false;
}

bool isNonEmptyFile(const char* path) {
  if (!path || path[0] == '\0') return false;
  std::ifstream ifs(path, std::ios::binary | std::ios::ate);
  return static_cast<bool>(ifs) && ifs.tellg() > 0;
}

void writeScaledAlphaChannel(const uint8_t* src_rgba,
                             int width,
                             int height,
                             uint8_t* dst_rgba,
                             int scale) {
  const int out_w = width * scale;
  const int out_h = height * scale;
  const float inv_scale = 1.0f / static_cast<float>(scale);

  std::vector<int> x0_lut(static_cast<size_t>(out_w));
  std::vector<int> x1_lut(static_cast<size_t>(out_w));
  std::vector<float> wx_lut(static_cast<size_t>(out_w));
  for (int ox = 0; ox < out_w; ++ox) {
    const float fx = (static_cast<float>(ox) + 0.5f) * inv_scale - 0.5f;
    const int x0 =
        std::max(0, std::min(width - 1, static_cast<int>(std::floor(fx))));
    x0_lut[static_cast<size_t>(ox)] = x0;
    x1_lut[static_cast<size_t>(ox)] = std::min(width - 1, x0 + 1);
    wx_lut[static_cast<size_t>(ox)] =
        std::max(0.0f, std::min(1.0f, fx - static_cast<float>(x0)));
  }

  for (int oy = 0; oy < out_h; ++oy) {
    const float fy = (static_cast<float>(oy) + 0.5f) * inv_scale - 0.5f;
    const int y0 =
        std::max(0, std::min(height - 1, static_cast<int>(std::floor(fy))));
    const int y1 = std::min(height - 1, y0 + 1);
    const float wy = std::max(0.0f, std::min(1.0f, fy - static_cast<float>(y0)));

    const uint8_t* row0 =
        src_rgba + static_cast<size_t>(y0) * static_cast<size_t>(width) * 4u;
    const uint8_t* row1 =
        src_rgba + static_cast<size_t>(y1) * static_cast<size_t>(width) * 4u;
    uint8_t* out_row =
        dst_rgba + static_cast<size_t>(oy) * static_cast<size_t>(out_w) * 4u;

    for (int ox = 0; ox < out_w; ++ox) {
      const size_t x0 = static_cast<size_t>(x0_lut[static_cast<size_t>(ox)]);
      const size_t x1 = static_cast<size_t>(x1_lut[static_cast<size_t>(ox)]);
      const float wx = wx_lut[static_cast<size_t>(ox)];

      const float a00 = static_cast<float>(row0[x0 * 4u + 3u]);
      const float a10 = static_cast<float>(row0[x1 * 4u + 3u]);
      const float a01 = static_cast<float>(row1[x0 * 4u + 3u]);
      const float a11 = static_cast<float>(row1[x1 * 4u + 3u]);
      const float top = a00 + (a10 - a00) * wx;
      const float bot = a01 + (a11 - a01) * wx;
      const float a = top + (bot - top) * wy + 0.5f;
      out_row[static_cast<size_t>(ox) * 4u + 3u] =
          static_cast<uint8_t>(std::max(0.0f, std::min(255.0f, a)));
    }
  }
}

#if NCNN_VULKAN
template <typename T, typename = void>
struct HasDiskPipelineCache : std::false_type {};

template <typename T>
struct HasDiskPipelineCache<
    T,
    std::void_t<decltype(std::declval<T&>().load_cache(std::declval<const char*>())),
                decltype(std::declval<T&>().save_cache(std::declval<const char*>()))>>
    : std::true_type {};

template <typename T>
void tryLoadPipelineCache(T& cache, const char* path) {
  if constexpr (HasDiskPipelineCache<T>::value) {
    cache.load_cache(path);
  } else {
    (void)cache;
    (void)path;
  }
}

template <typename T>
int trySavePipelineCache(T& cache, const char* path) {
  if constexpr (HasDiskPipelineCache<T>::value) {
    return cache.save_cache(path);
  } else {
    (void)cache;
    (void)path;
    return -1;
  }
}
#endif

}  // namespace

class Engine {
 public:
  Engine() = default;
  ~Engine() { shutdown(); }

  Engine(const Engine&) = delete;
  Engine& operator=(const Engine&) = delete;

  bool init(int32_t use_gpu_mode, const char* cache_dir, std::string& err) {
    cpu_threads_ = std::max(2, std::min(6, ncnn::get_big_cpu_count()));
    if (cache_dir && cache_dir[0] != '\0') {
      cache_path_ = std::string(cache_dir) + "/kira_ncnn_vk_pipeline.cache";
    }

#if NCNN_VULKAN
    if (use_gpu_mode > 0 && acquireVkInstance()) {
      vk_instance_held_ = true;
      const int dev_idx = selectGpuDevice(use_gpu_mode);
      if (dev_idx >= 0) {
        vkdev_ = ncnn::get_gpu_device(dev_idx);
        if (vkdev_) {
          gpu_index_ = dev_idx;
          using_gpu_ = true;
          const ncnn::GpuInfo& info = vkdev_->info;
          backend_name_ = std::string("Vulkan (") + info.device_name() + ")";
          heap_budget_mb_ = static_cast<int32_t>(vkdev_->get_heap_budget());
          pipeline_cache_ = std::make_unique<ncnn::PipelineCache>(vkdev_);
          if (!cache_path_.empty() &&
              !info.bug_corrupted_online_pipeline_cache()) {
            tryLoadPipelineCache(*pipeline_cache_, cache_path_.c_str());
          }
          blob_vkallocator_ = vkdev_->acquire_blob_allocator();
          staging_vkallocator_ = vkdev_->acquire_staging_allocator();
          return true;
        }
      }
      // No eligible GPU found; release GPU instance cleanly and use CPU.
      releaseVkInstance();
      vk_instance_held_ = false;
    }
#else
    (void)use_gpu_mode;
#endif

    using_gpu_ = false;
    backend_name_ = "CPU (ARM/SIMD " + std::to_string(cpu_threads_) + "T)";
    (void)err;
    return true;
  }

  void trimMemory() {
    std::lock_guard<std::mutex> lock(mu_);
    clearScratchAllocatorsLocked();
  }

  void savePipelineCache() {
#if NCNN_VULKAN
    if (!using_gpu_ || !vkdev_ || !pipeline_cache_ || cache_path_.empty()) {
      return;
    }
    if (vkdev_->info.bug_corrupted_online_pipeline_cache()) {
      return;
    }
    const std::string tmp_path = cache_path_ + ".tmp";
    if (trySavePipelineCache(*pipeline_cache_, tmp_path.c_str()) == 0) {
      std::rename(tmp_path.c_str(), cache_path_.c_str());
    }
#endif
  }

  void shutdown() {
    std::lock_guard<std::mutex> lock(mu_);
    if (had_successful_gpu_run_ && !pipeline_cache_saved_) {
      savePipelineCache();
      pipeline_cache_saved_ = true;
    }
    net_.clear();
    model_loaded_ = false;
#if NCNN_VULKAN
    if (vkdev_) {
      if (blob_vkallocator_) {
        blob_vkallocator_->clear();
        vkdev_->reclaim_blob_allocator(blob_vkallocator_);
        blob_vkallocator_ = nullptr;
      }
      if (staging_vkallocator_) {
        staging_vkallocator_->clear();
        vkdev_->reclaim_staging_allocator(staging_vkallocator_);
        staging_vkallocator_ = nullptr;
      }
    }
    pipeline_cache_.reset();
    vkdev_ = nullptr;
    if (vk_instance_held_) {
      releaseVkInstance();
      vk_instance_held_ = false;
    }
#endif
  }

  bool loadModel(const char* param_path,
                 const char* bin_path,
                 const char* input_blob,
                 const char* output_blob,
                 int32_t scale,
                 int32_t prepadding,
                 int32_t sync_gap,
                 std::string& err) {
    std::lock_guard<std::mutex> lock(mu_);
    if (!param_path || !bin_path || param_path[0] == '\0' ||
        bin_path[0] == '\0') {
      err = "Invalid model param or bin path";
      return false;
    }
    if (!isNonEmptyFile(param_path) || !isNonEmptyFile(bin_path)) {
      err = "Model param or bin file is missing or empty";
      return false;
    }
    if (scale < 1 || scale > 4) {
      err = "Unsupported ncnn SR scale";
      return false;
    }

    param_path_ = param_path;
    bin_path_ = bin_path;
    requested_in_blob_ = input_blob ? input_blob : "";
    requested_out_blob_ = output_blob ? output_blob : "";
    scale_ = scale;
    prepadding_ = std::max(0, prepadding);
    sync_gap_requested_ = (sync_gap != 0);

    if (loadInternal(using_gpu_, err)) {
      return true;
    }

    // Automatic fallback from Vulkan GPU to CPU if GPU model creation failed.
    if (using_gpu_) {
      std::string cpu_err;
      if (loadInternal(false, cpu_err)) {
        using_gpu_ = false;
        backend_name_ =
            "CPU fallback (" + std::to_string(cpu_threads_) + "T)";
        return true;
      }
      err = "GPU load failed (" + err + "); CPU fallback failed (" + cpu_err + ")";
    }
    return false;
  }

  int32_t upscaleRgba(const uint8_t* src_rgba,
                      int32_t width,
                      int32_t height,
                      uint8_t* dst_rgba,
                      int32_t tile_size,
                      const int32_t* cancel_gen_ptr,
                      int32_t expected_gen,
                      std::string& err) {
    std::lock_guard<std::mutex> lock(mu_);
    if (!model_loaded_) {
      err = "No ncnn super-resolution model is loaded";
      return KIRA_NCNN_ERR;
    }
    if (!src_rgba || !dst_rgba || width < kMinSrDimension ||
        height < kMinSrDimension ||
        static_cast<int64_t>(width) * scale_ > 16384 ||
        static_cast<int64_t>(height) * scale_ > 16384) {
      err = "Invalid image dimensions or buffers";
      return KIRA_NCNN_ERR;
    }
    if (isCancelled(cancel_gen_ptr, expected_gen)) {
      return KIRA_NCNN_CANCELLED;
    }

    // Always reclaim temporary Vulkan activation slabs on exit so unified RAM
    // shared with Flutter Impeller never accumulates across manga pages.
    struct ScratchGuard {
      Engine* self;
      ~ScratchGuard() { self->clearScratchAllocatorsLocked(); }
    } scratch_guard{this};

    int32_t effective_tile = chooseEffectiveTileSize(tile_size);
    const bool has_alpha = hasAnyTransparency(src_rgba, width, height);

    // Retry automatically with halved tile size if a large tile hits Vulkan OOM,
    // and fall back to CPU cleanly if Vulkan still fails at the minimum tile.
    while (true) {
      last_tile_size_ = effective_tile;
      std::string attempt_err;
      const int32_t rc = runTiledInference(src_rgba, width, height, dst_rgba,
                                           effective_tile, has_alpha,
                                           cancel_gen_ptr, expected_gen,
                                           attempt_err);
      if (rc == KIRA_NCNN_OK || rc == KIRA_NCNN_CANCELLED) {
        return rc;
      }
      clearScratchAllocatorsLocked();
      if (using_gpu_ && effective_tile > 128) {
        effective_tile = std::max<int32_t>(128, (effective_tile / 2) & ~3);
        continue;
      }
      if (using_gpu_) {
        std::string cpu_err;
        if (loadInternal(false, cpu_err)) {
          using_gpu_ = false;
          backend_name_ =
              "CPU fallback (" + std::to_string(cpu_threads_) + "T)";
          effective_tile = chooseEffectiveTileSize(tile_size);
          continue;
        }
      }
      err = attempt_err;
      return KIRA_NCNN_ERR;
    }
  }

  const std::string& backendName() const { return backend_name_; }
  bool isGpu() const { return using_gpu_; }
  int32_t heapBudgetMb() const { return heap_budget_mb_; }
  int32_t lastTileSize() const { return last_tile_size_; }

 private:
  void clearScratchAllocatorsLocked() {
#if NCNN_VULKAN
    if (blob_vkallocator_) {
      blob_vkallocator_->clear();
    }
    if (staging_vkallocator_) {
      staging_vkallocator_->clear();
    }
#endif
  }

  int32_t chooseEffectiveTileSize(int32_t requested_tile) const {
    int32_t effective_tile =
        requested_tile > 0 ? requested_tile : (using_gpu_ ? 224 : 128);
    if (using_gpu_) {
      // Conservative caps keep Vulkan tile VRAM well below unified-memory and
      // Adreno/Mali GPU watchdog limits while Flutter Impeller renders concurrently.
      // 2-stage UNet models (Real-CUGAN, prepadding >= 16) allocate significantly
      // larger multi-scale activation tensors than compact ESRGAN models.
      int32_t budget_cap = prepadding_ >= 16 ? 256 : 320;
      if (heap_budget_mb_ > 0 && heap_budget_mb_ < 512) {
        budget_cap = 160;
      } else if (heap_budget_mb_ > 0 && heap_budget_mb_ < 1500) {
        budget_cap = prepadding_ >= 16 ? 192 : 224;
      } else if (heap_budget_mb_ > 0 && heap_budget_mb_ < 3000) {
        budget_cap = prepadding_ >= 16 ? 224 : 256;
      }
      effective_tile = std::min<int32_t>(effective_tile, budget_cap);
    } else {
      effective_tile = std::min<int32_t>(effective_tile, 160);
    }
    // Keep tile sizes 4-pixel aligned for 2-stage UNet models (Real-CUGAN).
    return std::max<int32_t>(64, (effective_tile + 3) & ~3);
  }

  void configureExtractorAllocators(ncnn::Extractor& ex) const {
#if NCNN_VULKAN
    if (using_gpu_) {
      if (blob_vkallocator_) {
        ex.set_blob_vkallocator(blob_vkallocator_);
        ex.set_workspace_vkallocator(blob_vkallocator_);
      }
      if (staging_vkallocator_) {
        ex.set_staging_vkallocator(staging_vkallocator_);
      }
    }
#else
    (void)ex;
#endif
  }

  int32_t runTiledInference(const uint8_t* src_rgba,
                            int32_t width,
                            int32_t height,
                            uint8_t* dst_rgba,
                            int32_t effective_tile,
                            bool has_alpha,
                            const int32_t* cancel_gen_ptr,
                            int32_t expected_gen,
                            std::string& err) {
    lowerWorkerThreadPriority();
    const int xtiles = (width + effective_tile - 1) / effective_tile;
    const int ytiles = (height + effective_tile - 1) / effective_tile;
    const int out_full_w = width * scale_;

    // Keep per-tile execution self-contained without cross-extractor gap blob
    // injection, which can trigger Vulkan allocator/shape faults on mobile GPUs.
    (void)use_sync_gap_;

    for (int yi = 0; yi < ytiles; ++yi) {
      const int tile_y = yi * effective_tile;
      const int tile_h = std::min<int>(effective_tile, height - tile_y);
      const int extra_bottom = (4 - (tile_h & 3)) & 3;

      for (int xi = 0; xi < xtiles; ++xi) {
        if (waitWhileUiBusy(cancel_gen_ptr, expected_gen)) {
          return KIRA_NCNN_CANCELLED;
        }

        const int tile_x = xi * effective_tile;
        const int tile_w = std::min<int>(effective_tile, width - tile_x);
        const int extra_right = (4 - (tile_w & 3)) & 3;

        const int pad_left = prepadding_;
        const int pad_top = prepadding_;
        const int pad_right = prepadding_ + extra_right;
        const int pad_bottom = prepadding_ + extra_bottom;

        ncnn::Mat in_tile =
            buildPaddedTileMat(src_rgba, width, height, tile_x, tile_y, tile_w,
                               tile_h, pad_left, pad_top, pad_right, pad_bottom);

        if (waitWhileUiBusy(cancel_gen_ptr, expected_gen)) {
          return KIRA_NCNN_CANCELLED;
        }

        ncnn::Mat out_tile;
        {
          ncnn::Extractor ex = net_.create_extractor();
          configureExtractorAllocators(ex);
          ex.input(input_blob_.c_str(), in_tile);
          if (ex.extract(output_blob_.c_str(), out_tile) != 0 ||
              out_tile.empty() || out_tile.dims < 3 || out_tile.c < 3 ||
              out_tile.elemsize != sizeof(float) || out_tile.elempack != 1) {
            err = "ncnn inference extraction failed";
            return KIRA_NCNN_ERR;
          }
        }

        const int out_tile_w = tile_w * scale_;
        const int out_tile_h = tile_h * scale_;
        if (out_tile.w < out_tile_w || out_tile.h < out_tile_h) {
          err = "ncnn output tile smaller than expected scaled region";
          return KIRA_NCNN_ERR;
        }

        // Automatically handle both padded-output networks (Real-ESRGAN) and
        // internally-cropped networks (Real-CUGAN).
        const int lost_x = in_tile.w * scale_ - out_tile.w;
        const int lost_y = in_tile.h * scale_ - out_tile.h;
        int crop_x = pad_left * scale_ - lost_x / 2;
        int crop_y = pad_top * scale_ - lost_y / 2;
        crop_x = std::max(0, std::min(crop_x, out_tile.w - out_tile_w));
        crop_y = std::max(0, std::min(crop_y, out_tile.h - out_tile_h));

        const float* out_r = out_tile.channel(0);
        const float* out_g = out_tile.channel(1);
        const float* out_b = out_tile.channel(2);

        const int dst_x0 = tile_x * scale_;
        const int dst_y0 = tile_y * scale_;
        for (int y = 0; y < out_tile_h; ++y) {
          const size_t src_row =
              static_cast<size_t>(crop_y + y) * static_cast<size_t>(out_tile.w) +
              static_cast<size_t>(crop_x);
          uint8_t* dst_row =
              dst_rgba +
              (static_cast<size_t>(dst_y0 + y) * static_cast<size_t>(out_full_w) +
               static_cast<size_t>(dst_x0)) *
                  4u;
          const float* sr = out_r + src_row;
          const float* sg = out_g + src_row;
          const float* sb = out_b + src_row;
          if (!has_alpha) {
            for (int x = 0; x < out_tile_w; ++x) {
              uint8_t* p = dst_row + static_cast<size_t>(x) * 4u;
              p[0] = clampToU8(sr[x]);
              p[1] = clampToU8(sg[x]);
              p[2] = clampToU8(sb[x]);
              p[3] = 255u;
            }
          } else {
            for (int x = 0; x < out_tile_w; ++x) {
              uint8_t* p = dst_row + static_cast<size_t>(x) * 4u;
              p[0] = clampToU8(sr[x]);
              p[1] = clampToU8(sg[x]);
              p[2] = clampToU8(sb[x]);
            }
          }
        }
      }
    }

    if (has_alpha) {
      writeScaledAlphaChannel(src_rgba, width, height, dst_rgba, scale_);
    }

    if (using_gpu_) {
      had_successful_gpu_run_ = true;
      if (!pipeline_cache_saved_) {
        savePipelineCache();
        pipeline_cache_saved_ = true;
      }
    }
    return KIRA_NCNN_OK;
  }

  bool loadInternal(bool try_gpu, std::string& err) {
    net_.clear();
    model_loaded_ = false;
    pipeline_cache_saved_ = false;

    ncnn::Option opt;
    opt.lightmode = true;
    opt.num_threads = cpu_threads_;
    opt.use_vulkan_compute = false;
    opt.use_fp16_packed = true;
    opt.use_fp16_storage = true;
    // Match official realcugan-ncnn-vulkan: disable fp16_arithmetic to avoid
    // Adreno/Mali driver crashes and NaN artifacts in SE / Deconv layers.
    opt.use_fp16_arithmetic = false;
    opt.use_int8_storage = false;
    opt.use_int8_arithmetic = false;

#if NCNN_VULKAN
    if (try_gpu && vkdev_) {
      const ncnn::GpuInfo& info = vkdev_->info;
      net_.set_vulkan_device(vkdev_);
      opt.use_vulkan_compute = true;
      opt.use_fp16_packed = info.support_fp16_packed();
      opt.use_fp16_storage = info.support_fp16_storage();
      opt.use_fp16_arithmetic = false;
      if (pipeline_cache_) {
        opt.pipeline_cache = pipeline_cache_.get();
      }
    } else {
      net_.set_vulkan_device(static_cast<const ncnn::VulkanDevice*>(nullptr));
    }
#else
    (void)try_gpu;
#endif

    net_.opt = opt;
    if (net_.load_param(param_path_.c_str()) != 0) {
      err = "ncnn::Net::load_param failed: " + param_path_;
      net_.clear();
      return false;
    }
    if (net_.load_model(bin_path_.c_str()) != 0) {
      err = "ncnn::Net::load_model failed: " + bin_path_;
      net_.clear();
      return false;
    }

    const auto& inputs = net_.input_names();
    const auto& outputs = net_.output_names();
    if (inputs.empty() || outputs.empty()) {
      err = "ncnn model has no input or output blobs";
      net_.clear();
      return false;
    }

    input_blob_ = requested_in_blob_.empty() ? std::string(inputs.front())
                                             : requested_in_blob_;
    output_blob_ = requested_out_blob_.empty() ? std::string(outputs.back())
                                               : requested_out_blob_;

    // Verify all 4 Real-CUGAN gap blobs exist if sync_gap is requested.
    int found_gaps = 0;
    for (const auto& blob : net_.blobs()) {
      if (blob.name == "gap0" || blob.name == "gap1" || blob.name == "gap2" ||
          blob.name == "gap3") {
        ++found_gaps;
      }
    }
    use_sync_gap_ = sync_gap_requested_ && (found_gaps == 4);

    model_loaded_ = true;
    return true;
  }

  std::mutex mu_;
  ncnn::Net net_;
  bool model_loaded_ = false;
  bool using_gpu_ = false;
  bool had_successful_gpu_run_ = false;
  int32_t cpu_threads_ = 4;
  int32_t heap_budget_mb_ = 0;
  int32_t last_tile_size_ = 0;
  std::string backend_name_;
  std::string cache_path_;
  bool pipeline_cache_saved_ = false;

  std::string param_path_;
  std::string bin_path_;
  std::string requested_in_blob_;
  std::string requested_out_blob_;
  std::string input_blob_;
  std::string output_blob_;
  int32_t scale_ = 2;
  int32_t prepadding_ = 10;
  bool sync_gap_requested_ = false;
  bool use_sync_gap_ = false;

#if NCNN_VULKAN
  bool vk_instance_held_ = false;
  int gpu_index_ = -1;
  ncnn::VulkanDevice* vkdev_ = nullptr;
  std::unique_ptr<ncnn::PipelineCache> pipeline_cache_;
  ncnn::VkAllocator* blob_vkallocator_ = nullptr;
  ncnn::VkAllocator* staging_vkallocator_ = nullptr;
#endif
};

}  // namespace kira_ncnn

struct KiraNcnnEngine {
  kira_ncnn::Engine impl;
};

extern "C" {

void* kira_ncnn_alloc(size_t size) { return std::malloc(size == 0 ? 1 : size); }

void kira_ncnn_free(void* ptr) { std::free(ptr); }

KiraNcnnEngine* kira_ncnn_create(int32_t use_gpu,
                                 const char* cache_dir,
                                 char* err_buf,
                                 size_t err_cap) {
  try {
    auto* engine = new KiraNcnnEngine();
    std::string err;
    if (!engine->impl.init(use_gpu, cache_dir, err)) {
      kira_ncnn::copyError(err, err_buf, err_cap);
      delete engine;
      return nullptr;
    }
    return engine;
  } catch (const std::exception& e) {
    kira_ncnn::copyError(e.what(), err_buf, err_cap);
    return nullptr;
  } catch (...) {
    kira_ncnn::copyError("Unknown native exception in kira_ncnn_create",
                         err_buf, err_cap);
    return nullptr;
  }
}

void kira_ncnn_destroy(KiraNcnnEngine* engine) { delete engine; }

const char* kira_ncnn_backend_name(const KiraNcnnEngine* engine) {
  return engine ? engine->impl.backendName().c_str() : "";
}

int32_t kira_ncnn_is_gpu(const KiraNcnnEngine* engine) {
  return (engine && engine->impl.isGpu()) ? 1 : 0;
}

int32_t kira_ncnn_heap_budget_mb(const KiraNcnnEngine* engine) {
  return engine ? engine->impl.heapBudgetMb() : 0;
}

int32_t kira_ncnn_last_tile_size(const KiraNcnnEngine* engine) {
  return engine ? engine->impl.lastTileSize() : 0;
}

int32_t kira_ncnn_bump_generation(void) {
  const int32_t next =
      kira_ncnn::g_cancel_generation.fetch_add(1, std::memory_order_acq_rel) +
      1;
  {
    std::lock_guard<std::mutex> lock(kira_ncnn::g_ui_busy_mu);
  }
  kira_ncnn::g_ui_busy_cv.notify_all();
  return next;
}

int32_t kira_ncnn_current_generation(void) {
  return kira_ncnn::g_cancel_generation.load(std::memory_order_acquire);
}

void kira_ncnn_set_ui_busy(int32_t busy) {
  const int32_t normalized = busy != 0 ? 1 : 0;
  const int32_t prev =
      kira_ncnn::g_ui_busy.exchange(normalized, std::memory_order_acq_rel);
  if (prev != 0 && normalized == 0) {
    {
      std::lock_guard<std::mutex> lock(kira_ncnn::g_ui_busy_mu);
    }
    kira_ncnn::g_ui_busy_cv.notify_all();
  }
}

int32_t kira_ncnn_is_ui_busy(void) {
  return kira_ncnn::g_ui_busy.load(std::memory_order_acquire);
}

void kira_ncnn_trim_memory(KiraNcnnEngine* engine) {
  if (!engine) return;
  try {
    engine->impl.trimMemory();
  } catch (...) {
  }
}

int32_t kira_ncnn_load_model(KiraNcnnEngine* engine,
                             const char* param_path,
                             const char* bin_path,
                             const char* input_blob,
                             const char* output_blob,
                             int32_t scale,
                             int32_t prepadding,
                             int32_t sync_gap,
                             char* err_buf,
                             size_t err_cap) {
  if (!engine) {
    kira_ncnn::copyError("Engine is null", err_buf, err_cap);
    return KIRA_NCNN_ERR;
  }
  try {
    std::string err;
    if (!engine->impl.loadModel(param_path, bin_path, input_blob, output_blob,
                                scale, prepadding, sync_gap, err)) {
      kira_ncnn::copyError(err, err_buf, err_cap);
      return KIRA_NCNN_ERR;
    }
    return KIRA_NCNN_OK;
  } catch (const std::exception& e) {
    kira_ncnn::copyError(e.what(), err_buf, err_cap);
    return KIRA_NCNN_ERR;
  } catch (...) {
    kira_ncnn::copyError("Unknown native exception in kira_ncnn_load_model",
                         err_buf, err_cap);
    return KIRA_NCNN_ERR;
  }
}

int32_t kira_ncnn_upscale_rgba(KiraNcnnEngine* engine,
                               const uint8_t* src_rgba,
                               int32_t width,
                               int32_t height,
                               uint8_t* dst_rgba,
                               int32_t tile_size,
                               const int32_t* cancel_gen_ptr,
                               int32_t expected_gen,
                               char* err_buf,
                               size_t err_cap) {
  if (!engine) {
    kira_ncnn::copyError("Engine is null", err_buf, err_cap);
    return KIRA_NCNN_ERR;
  }
  try {
    std::string err;
    const int32_t rc = engine->impl.upscaleRgba(
        src_rgba, width, height, dst_rgba, tile_size, cancel_gen_ptr,
        expected_gen, err);
    if (rc == KIRA_NCNN_ERR) {
      kira_ncnn::copyError(err, err_buf, err_cap);
    }
    return rc;
  } catch (const std::exception& e) {
    kira_ncnn::copyError(e.what(), err_buf, err_cap);
    return KIRA_NCNN_ERR;
  } catch (...) {
    kira_ncnn::copyError("Unknown native exception in kira_ncnn_upscale_rgba",
                         err_buf, err_cap);
    return KIRA_NCNN_ERR;
  }
}

}  // extern "C"
