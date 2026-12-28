#include "include/NavigationJPEG.h"

#include <climits>
#include <cstddef>
#include <cstdint>

#include "adapters/JPEGCodecs.h"

namespace {

constexpr int kMaxJpegDimension = 65500;  // libjpeg JPEG_MAX_DIMENSION

bool valid_arguments(const uint8_t *rgba, int width, int height, int stride,
                     int codec, int quality, const uint8_t *output,
                     int capacity) {
  if (rgba == nullptr || output == nullptr) return false;
  if (width < 1 || height < 1 || width > kMaxJpegDimension ||
      height > kMaxJpegDimension) {
    return false;
  }
  if (codec < 1 || codec > 3 || quality < 1 || quality > 100 ||
      capacity < 1) {
    return false;
  }
  if (stride < width * 4) return false;

  // Reject layouts whose final row would wrap address arithmetic (32-bit
  // Android ABIs matter here even though the check is harmless on 64-bit).
  const size_t row_bytes = static_cast<size_t>(width) * 4u;
  const size_t stride_bytes = static_cast<size_t>(stride);
  const size_t rows_before_last = static_cast<size_t>(height - 1);
  if (rows_before_last > 0 &&
      stride_bytes > (SIZE_MAX - row_bytes) / rows_before_last) {
    return false;
  }
  return true;
}

}  // namespace

extern "C" CW_NAVIGATION_JPEG_API int cw_encode_selected_jpeg(
    const uint8_t *rgba, int width, int height, int stride, int codec,
    int quality, uint8_t *output, int capacity) {
  if (!valid_arguments(rgba, width, height, stride, codec, quality, output,
                       capacity)) {
    return 0;
  }

  int size = 0;
  try {
    switch (codec) {
      case 1:
        size = cwjpeg::encode_turbo(rgba, width, height, stride, quality,
                                    output, capacity);
        break;
      case 2:
        size = cwjpeg::encode_sjpeg(rgba, width, height, stride, quality,
                                    output, capacity);
        break;
      case 3:
        size = cwjpeg::encode_moz(rgba, width, height, stride, quality,
                                  output, capacity);
        break;
      default:
        return 0;
    }
  } catch (...) {
    return 0;
  }
  if (size <= 0 || size > capacity) return 0;
  return size;
}
