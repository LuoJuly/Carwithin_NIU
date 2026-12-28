#ifndef CW_NAVIGATION_JPEG_ADAPTERS_H
#define CW_NAVIGATION_JPEG_ADAPTERS_H

#include <cstdint>

namespace cwjpeg {

// Each function encodes exactly one frame into output and returns its size, or
// 0 on error/budget overflow. Inputs are validated by the C ABI entry point.
int encode_turbo(const uint8_t *rgba, int width, int height, int stride,
                 int quality, uint8_t *output, int capacity) noexcept;
int encode_sjpeg(const uint8_t *rgba, int width, int height, int stride,
                 int quality, uint8_t *output, int capacity) noexcept;
int encode_moz(const uint8_t *rgba, int width, int height, int stride,
               int quality, uint8_t *output, int capacity) noexcept;

}  // namespace cwjpeg

#endif /* CW_NAVIGATION_JPEG_ADAPTERS_H */
