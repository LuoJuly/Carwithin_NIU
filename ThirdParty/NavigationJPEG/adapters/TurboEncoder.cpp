// libjpeg-turbo 2.1.5.1 adapter. The jconfig.h hook applies cw_turbo_* symbol
// prefixes before any public or internal JPEG declaration is seen.
#include <stddef.h>
#include <stdio.h>

#include "../turbo/jpeglib.h"

#include <csetjmp>
#include <cstdint>
#include <new>

#include "JPEGCodecs.h"

namespace {

struct TurboError {
  jpeg_error_mgr pub;
  std::jmp_buf jump;
};

struct BoundedDestination {
  jpeg_destination_mgr pub;
  JOCTET *buffer;
  size_t capacity;
  size_t used;
};

struct TurboState {
  jpeg_compress_struct cinfo;
  TurboError error;
  BoundedDestination dest;

  TurboState() : cinfo{}, error{}, dest{} {}
  ~TurboState() { jpeg_destroy_compress(&cinfo); }
};

void UnixErrorExit(j_common_ptr cinfo) {
  auto *error = reinterpret_cast<TurboError *>(cinfo->err);
  std::longjmp(error->jump, 1);
}

void InitDestination(j_compress_ptr cinfo) {
  auto *dest = reinterpret_cast<BoundedDestination *>(cinfo->dest);
  dest->pub.next_output_byte = dest->buffer;
  dest->pub.free_in_buffer = dest->capacity;
}

boolean EmptyOutputBuffer(j_compress_ptr cinfo) {
  auto *dest = reinterpret_cast<BoundedDestination *>(cinfo->dest);
  // libjpeg calls this only when free_in_buffer is zero and another byte is
  // required, so there is no room in the caller-owned buffer.
  dest->used = dest->capacity;
  (*cinfo->err->error_exit)(reinterpret_cast<j_common_ptr>(cinfo));
  return FALSE;
}

void TermDestination(j_compress_ptr cinfo) {
  auto *dest = reinterpret_cast<BoundedDestination *>(cinfo->dest);
  dest->used = dest->capacity - dest->pub.free_in_buffer;
}

}  // namespace

namespace cwjpeg {

int encode_turbo(const uint8_t *rgba, int width, int height, int stride,
                 int quality, uint8_t *output, int capacity) noexcept {
  if (width < 1 || height < 1 || stride < width * 4 || capacity < 1) return 0;

  // Allocate the state first: after setjmp, longjmp only crosses C frames,
  // and the pointer value itself is never modified.
  TurboState *state = new (std::nothrow) TurboState();
  if (state == nullptr) return 0;

  state->cinfo.err = jpeg_std_error(&state->error.pub);
  state->error.pub.error_exit = UnixErrorExit;

  if (setjmp(state->error.jump) != 0) {
    delete state;
    return 0;
  }

  jpeg_create_compress(&state->cinfo);
  state->cinfo.image_width = static_cast<JDIMENSION>(width);
  state->cinfo.image_height = static_cast<JDIMENSION>(height);
  state->cinfo.input_components = 4;
  state->cinfo.in_color_space = JCS_EXT_RGBA;

  jpeg_set_defaults(&state->cinfo);
  jpeg_set_colorspace(&state->cinfo, JCS_YCbCr);
  jpeg_set_quality(&state->cinfo, quality, TRUE);

  // Force one baseline Huffman scan with 4:2:0 sampling. Never let the
  // encoder choose 4:4:4, arithmetic coding or progressive scans.
  state->cinfo.arith_code = FALSE;
  state->cinfo.progressive_mode = FALSE;
  state->cinfo.optimize_coding = FALSE;
  state->cinfo.scan_info = nullptr;
  state->cinfo.num_scans = 0;
  for (int i = 0; i < state->cinfo.num_components; ++i) {
    state->cinfo.comp_info[i].h_samp_factor = (i == 0) ? 2 : 1;
    state->cinfo.comp_info[i].v_samp_factor = (i == 0) ? 2 : 1;
  }

  state->dest.buffer = reinterpret_cast<JOCTET *>(output);
  state->dest.capacity = static_cast<size_t>(capacity);
  state->dest.used = 0;
  state->dest.pub.next_output_byte = state->dest.buffer;
  state->dest.pub.free_in_buffer = state->dest.capacity;
  state->dest.pub.init_destination = InitDestination;
  state->dest.pub.empty_output_buffer = EmptyOutputBuffer;
  state->dest.pub.term_destination = TermDestination;
  state->cinfo.dest = &state->dest.pub;

  jpeg_start_compress(&state->cinfo, TRUE);
  while (state->cinfo.next_scanline < state->cinfo.image_height) {
    JSAMPROW row = const_cast<JSAMPROW>(reinterpret_cast<const JSAMPLE *>(
        rgba + static_cast<size_t>(state->cinfo.next_scanline) *
                   static_cast<size_t>(stride)));
    if (jpeg_write_scanlines(&state->cinfo, &row, 1) != 1) {
      delete state;
      return 0;
    }
  }
  jpeg_finish_compress(&state->cinfo);

  const size_t size = state->dest.used;
  delete state;
  if (size == 0 || size > static_cast<size_t>(capacity) ||
      size > static_cast<size_t>(INT32_MAX)) {
    return 0;
  }
  return static_cast<int>(size);
}

}  // namespace cwjpeg
