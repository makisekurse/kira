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
// each tile and returns KIRA_NCNN_CANCELLED promptly if superseded.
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
