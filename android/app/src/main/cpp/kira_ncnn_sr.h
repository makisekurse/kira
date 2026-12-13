#ifndef KIRA_NCNN_SR_H
#define KIRA_NCNN_SR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define KIRA_NCNN_EXPORT __declspec(dllexport)
#else
#define KIRA_NCNN_EXPORT __attribute__((visibility("default")))
#endif

#define KIRA_NCNN_OK 0
#define KIRA_NCNN_ERR -1
#define KIRA_NCNN_CANCELLED 1

typedef struct KiraNcnnEngine KiraNcnnEngine;

KIRA_NCNN_EXPORT void* kira_ncnn_alloc(size_t size);
KIRA_NCNN_EXPORT void kira_ncnn_free(void* ptr);

// use_gpu:
//   0 = CPU only
//   1 = prefer hardware Vulkan GPU, automatically fall back to CPU if unavailable
//   2 = allow software Vulkan devices too (intended for Linux host tests)
KIRA_NCNN_EXPORT KiraNcnnEngine* kira_ncnn_create(
    int32_t use_gpu,
    const char* cache_dir,
    char* err_buf,
    size_t err_cap);

KIRA_NCNN_EXPORT void kira_ncnn_destroy(KiraNcnnEngine* engine);

KIRA_NCNN_EXPORT const char* kira_ncnn_backend_name(
    const KiraNcnnEngine* engine);

KIRA_NCNN_EXPORT int32_t kira_ncnn_is_gpu(const KiraNcnnEngine* engine);

KIRA_NCNN_EXPORT int32_t kira_ncnn_heap_budget_mb(
    const KiraNcnnEngine* engine);

KIRA_NCNN_EXPORT int32_t kira_ncnn_last_tile_size(
    const KiraNcnnEngine* engine);

// Returns 1 if the last upscale input contained any translucent pixels,
// 0 if fully opaque, or -1 if unavailable.
KIRA_NCNN_EXPORT int32_t kira_ncnn_last_has_alpha(
    const KiraNcnnEngine* engine);

// Process-wide atomic generation counter for lock-free, UAF-proof cancellation
// across Isolates. Callers may pass cancel_gen_ptr = NULL and expected_gen > 0
// to kira_ncnn_upscale_rgba to check against this atomic slot.
KIRA_NCNN_EXPORT int32_t kira_ncnn_bump_generation(void);
KIRA_NCNN_EXPORT int32_t kira_ncnn_current_generation(void);

// Process-wide UI interaction yield gate: while non-zero (e.g. during 120Hz
// page turns or manual scrolling), tiled inference pauses cleanly at tile
// boundaries without cancelling progress so Flutter Impeller owns the GPU.
KIRA_NCNN_EXPORT void kira_ncnn_set_ui_busy(int32_t busy);
KIRA_NCNN_EXPORT int32_t kira_ncnn_is_ui_busy(void);

// Releases pooled temporary GPU staging/blob allocations while keeping the
// loaded model and Vulkan pipelines warm.
KIRA_NCNN_EXPORT void kira_ncnn_trim_memory(KiraNcnnEngine* engine);

// Loads an ncnn .param + .bin model from filesystem paths.
// input_blob / output_blob may be NULL or empty to auto-detect from the graph.
KIRA_NCNN_EXPORT int32_t kira_ncnn_load_model(
    KiraNcnnEngine* engine,
    const char* param_path,
    const char* bin_path,
    const char* input_blob,
    const char* output_blob,
    int32_t scale,
    int32_t prepadding,
    int32_t sync_gap,
    char* err_buf,
    size_t err_cap);

// Upscales an RGBA8888 image (width x height) into dst_rgba
// ((width * scale) x (height * scale) x 4 bytes).
// When cancel_gen_ptr is non-null, checks *cancel_gen_ptr != expected_gen before
// each tile. When cancel_gen_ptr is null and expected_gen > 0, checks the
// process-wide atomic generation slot instead.
KIRA_NCNN_EXPORT int32_t kira_ncnn_upscale_rgba(
    KiraNcnnEngine* engine,
    const uint8_t* src_rgba,
    int32_t width,
    int32_t height,
    uint8_t* dst_rgba,
    int32_t tile_size,
    const int32_t* cancel_gen_ptr,
    int32_t expected_gen,
    char* err_buf,
    size_t err_cap);

#ifdef __cplusplus
}
#endif

#endif  // KIRA_NCNN_SR_H
