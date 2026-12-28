#include "include/NavigationJPEG.h"

#include <android/bitmap.h>
#include <jni.h>

#include <cstdlib>

extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_example_carwithin_NiuHdJpeg_encodeSelected(JNIEnv *env, jobject,
                                                    jobject bitmap, jint codec,
                                                    jint quality, jint limit) {
  if (env == nullptr || bitmap == nullptr || codec < 1 || codec > 3 ||
      quality < 1 || quality > 100 || limit <= 0) {
    return nullptr;
  }

  AndroidBitmapInfo info{};
  if (AndroidBitmap_getInfo(env, bitmap, &info) !=
      ANDROID_BITMAP_RESULT_SUCCESS) {
    return nullptr;
  }
  if (info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || info.width < 1 ||
      info.height < 1 || info.width > 65500 || info.height > 65500 ||
      info.width > 0x7fffffffU || info.height > 0x7fffffffU ||
      info.stride > 0x7fffffffU || info.stride < info.width * 4U) {
    return nullptr;
  }

  auto *output = static_cast<uint8_t *>(std::malloc(static_cast<size_t>(limit)));
  if (output == nullptr) return nullptr;

  void *pixels = nullptr;
  if (AndroidBitmap_lockPixels(env, bitmap, &pixels) !=
          ANDROID_BITMAP_RESULT_SUCCESS ||
      pixels == nullptr) {
    std::free(output);
    return nullptr;
  }

  const int size = cw_encode_selected_jpeg(
      static_cast<const uint8_t *>(pixels), static_cast<int>(info.width),
      static_cast<int>(info.height), static_cast<int>(info.stride), codec,
      quality, output, limit);

  // Always release the bitmap before allocating or returning anything else.
  AndroidBitmap_unlockPixels(env, bitmap);

  if (size <= 0 || size > limit) {
    std::free(output);
    return nullptr;
  }

  jbyteArray result = env->NewByteArray(size);
  if (result != nullptr) {
    env->SetByteArrayRegion(result, 0, size,
                            reinterpret_cast<const jbyte *>(output));
  }
  std::free(output);
  return result;
}
