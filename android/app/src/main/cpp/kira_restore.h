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
#define KIRA_RESTORE_OK 0
#define KIRA_RESTORE_ERR -1
#define KIRA_RESTORE_CANCELLED 1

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

KIRA_RESTORE_EXPORT int32_t kira_restore_set_cache_dir(
    KiraRestoreEngine* engine,
    const char* cache_dir);

KIRA_RESTORE_EXPORT int32_t kira_restore_bump_generation(void);
KIRA_RESTORE_EXPORT int32_t kira_restore_current_generation(void);

// Process-wide UI interaction yield gate: pauses between tiles during active
// page turns/scrolling without losing progress so Flutter Impeller owns GPU.
KIRA_RESTORE_EXPORT void kira_restore_set_ui_busy(int32_t busy);
KIRA_RESTORE_EXPORT int32_t kira_restore_is_ui_busy(void);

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

// Runs all tiles for an entire image in a single FFI call using tile_size
// (clamped to [128, 512]). Checks atomic generation before each tile when
// expected_gen > 0 and returns KIRA_RESTORE_CANCELLED if superseded.
KIRA_RESTORE_EXPORT int32_t kira_restore_run_image(
    KiraRestoreEngine* engine,
    int32_t model_id,
    const uint8_t* src_rgba,
    int32_t width,
    int32_t height,
    uint8_t* dst_rgba,
    int32_t tile_size,
    int32_t expected_gen,
    char* err_buf,
    size_t err_cap);

#ifdef __cplusplus
}
#endif

#endif  // KIRA_RESTORE_H
