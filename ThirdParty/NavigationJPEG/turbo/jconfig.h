/*
 * jconfig.h -- self-contained 8-bit encoder configuration for bundled
 * libjpeg-turbo 2.1.5.1.  Derived from the upstream jconfig.h.in; only the
 * baseline Huffman encoder is enabled (no SIMD, no arithmetic coding).
 */
#include "cw_turbo_prefix.h"

#define JPEG_LIB_VERSION  62
#define LIBJPEG_TURBO_VERSION  2.1.5.1
#define LIBJPEG_TURBO_VERSION_NUMBER  2001005

/* SIMD and arithmetic coding are intentionally disabled. */
#define BITS_IN_JSAMPLE  8
