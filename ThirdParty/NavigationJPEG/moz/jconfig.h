/*
 * jconfig.h -- self-contained 8-bit encoder configuration for bundled
 * MozJPEG 4.1.5.  Derived from the upstream jconfig.h.in; only the baseline
 * Huffman encoder is enabled (no SIMD, no arithmetic coding).
 */
#include "cw_moz_prefix.h"

#define JPEG_LIB_VERSION  62
#define LIBJPEG_TURBO_VERSION  4.1.5
#define LIBJPEG_TURBO_VERSION_NUMBER  4001005

/* Needed by MozJPEG's internal scan-optimization path (jcmaster.c). */
#define MEM_SRCDST_SUPPORTED 1

/* SIMD and arithmetic coding are intentionally disabled. */
#define BITS_IN_JSAMPLE  8
