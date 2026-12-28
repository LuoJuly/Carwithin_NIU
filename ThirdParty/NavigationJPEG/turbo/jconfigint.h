/*
 * jconfigint.h -- portable build configuration for bundled libjpeg-turbo.
 * The upstream build system normally generates this file with configure_file;
 * this checked-in version lets CMake, SwiftPM and Xcode build without tools.
 */
#ifndef CW_JPEG_CONFIGINT_H
#define CW_JPEG_CONFIGINT_H

#define BUILD "20261229"
#define PACKAGE_NAME "NavigationJPEG libjpeg-turbo"
#define VERSION "2.1.5.1"

#if defined(__SIZEOF_SIZE_T__)
#define SIZEOF_SIZE_T __SIZEOF_SIZE_T__
#elif defined(_WIN64)
#define SIZEOF_SIZE_T 8
#else
#define SIZEOF_SIZE_T 4
#endif

#if defined(_MSC_VER)
#define INLINE __forceinline
#define THREAD_LOCAL __declspec(thread)
#else
#define INLINE inline __attribute__((always_inline))
#define THREAD_LOCAL __thread
#endif

#if !defined(_WIN32) && (defined(__GNUC__) || defined(__clang__))
#define HAVE_BUILTIN_CTZL 1
#endif

#if defined(_MSC_VER)
#define HAVE_INTRIN_H 1
#endif

#if defined(_MSC_VER) && defined(HAVE_INTRIN_H)
#if (SIZEOF_SIZE_T == 8)
#define HAVE_BITSCANFORWARD64
#elif (SIZEOF_SIZE_T == 4)
#define HAVE_BITSCANFORWARD
#endif
#endif

#if defined(__has_attribute)
#if __has_attribute(fallthrough)
#define FALLTHROUGH __attribute__((fallthrough));
#else
#define FALLTHROUGH
#endif
#else
#define FALLTHROUGH
#endif

#endif /* CW_JPEG_CONFIGINT_H */
