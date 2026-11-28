#ifndef KIRA_RESTORE_H
#define KIRA_RESTORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#define KIRA_RESTORE_EXPORT __declspec(dllexport)
#else
#define KIRA_RESTORE_EXPORT __attribute__((visibility("default")))
#endif

#define KIRA_RESTORE_TILE_SIZE 256

typedef struct KiraRestoreEngine KiraRestoreEngine;

KIRA_RESTORE_EXPORT void* kira_restore_alloc(size_t size);
KIRA_RESTORE_EXPORT void kira_restore_free(void* ptr);

KIRA_RESTORE_EXPORT KiraRestoreEngine* kira_restore_create(
    int32_t allow_software,
    char* err_buf,
    size_t err_cap);

KIRA_RESTORE_EXPORT void kira_restore_destroy(KiraRestoreEngine* engine);

KIRA_RESTORE_EXPORT const char* kira_restore_device_name(
    const KiraRestoreEngine* engine);

KIRA_RESTORE_EXPORT int32_t kira_restore_load_model(
    KiraRestoreEngine* engine,
    int32_t model_id,
    const uint8_t* pack_bytes,
    size_t pack_len,
    char* err_buf,
    size_t err_cap);

KIRA_RESTORE_EXPORT int32_t kira_restore_get_model_scale(
    const KiraRestoreEngine* engine,
    int32_t model_id);

// Runs one input tile (tile_x, tile_y in 1x source coordinates).
// dst_rgba must have dimensions (width * scale) x (height * scale) x 4 bytes,
// where scale is returned by kira_restore_get_model_scale (1 or 2).
KIRA_RESTORE_EXPORT int32_t kira_restore_run_tile(
    KiraRestoreEngine* engine,
    int32_t model_id,
    const uint8_t* src_rgba,
    int32_t width,
    int32_t height,
    uint8_t* dst_rgba,
    int32_t tile_x,
    int32_t tile_y,
    char* err_buf,
    size_t err_cap);

#ifdef __cplusplus
}
#endif

#endif  // KIRA_RESTORE_H
