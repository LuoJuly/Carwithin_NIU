#ifndef NAVIGATIONJPEG_H
#define NAVIGATIONJPEG_H

#include <stdint.h>

#if defined(_WIN32) && defined(CW_NAVIGATION_JPEG_BUILD)
#define CW_NAVIGATION_JPEG_API __declspec(dllexport)
#elif defined(__GNUC__) || defined(__clang__)
#define CW_NAVIGATION_JPEG_API __attribute__((visibility("default")))
#else
#define CW_NAVIGATION_JPEG_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Encode one RGBA8 frame as 8-bit baseline, single-scan, non-progressive JPEG
 * with 4:2:0 chroma sampling at quality 1..100.
 *
 * rgba:     width * height pixels, four bytes per pixel (R, G, B, A).
 * stride:   byte distance between consecutive rows; must be >= width * 4.
 * codec:    1 = libjpeg-turbo, 2 = sjpeg, 3 = MozJPEG.
 * output:   caller-owned buffer with room for `capacity` bytes.
 * capacity: must be positive.
 *
 * Returns the number of bytes written for this single encode attempt, or 0
 * when arguments are invalid, encoding fails, or the result exceeds capacity.
 * The function never writes past `output + capacity` and does not search for
 * a lower quality. The caller performs any bounded quality search and owns
 * the system-JPEG fallback.
 */
CW_NAVIGATION_JPEG_API int cw_encode_selected_jpeg(
    const uint8_t *rgba, int width, int height, int stride, int codec,
    int quality, uint8_t *output, int capacity);

#ifdef __cplusplus
}
#endif

#endif /* NAVIGATIONJPEG_H */
