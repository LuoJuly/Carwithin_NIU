// sjpeg (webmproject/sjpeg 35765e9) adapter.
#include "../sjpeg/sjpeg.h"

#include <climits>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>

#include "JPEGCodecs.h"

namespace cwjpeg {

int encode_sjpeg(const uint8_t *rgba, int width, int height, int stride,
                 int quality, uint8_t *output, int capacity) noexcept {
  if (width < 1 || height < 1 || stride < width * 4 || capacity < 1) return 0;

  try {
    sjpeg::EncoderParam param;
    param.SetQuality(static_cast<float>(quality));
    // Sharp 4:2:0 conversion keeps luma edges crisp for navigation UI while
    // preserving mandatory 2x2 chroma subsampling in the bitstream.
    param.yuv_mode = SJPEG_YUV_SHARP;
    // Compression method 4: optimized Huffman tables + adaptive quantization.
    param.Huffman_compress = true;
    param.adaptive_quantization = true;
    param.use_trellis = false;
    param.use_rdo = false;
    param.fast_mode = false;
    param.target_mode = sjpeg::EncoderParam::TARGET_NONE;
    param.passes = 1;
    param.progressive_luma_split = 64;
    param.progressive_chroma_split = 64;
    param.restart_interval_rows = 0;
    param.num_threads = 1;

    std::string encoded;
    if (!sjpeg::EncodeRGBA(rgba, width, height, stride, param, &encoded)) {
      return 0;
    }
    if (encoded.empty() || encoded.size() > static_cast<size_t>(capacity) ||
        encoded.size() > static_cast<size_t>(INT_MAX)) {
      return 0;
    }
    std::memcpy(output, encoded.data(), encoded.size());
    return static_cast<int>(encoded.size());
  } catch (...) {
    return 0;
  }
}

}  // namespace cwjpeg
