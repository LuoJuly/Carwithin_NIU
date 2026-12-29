package com.example.carwithin

import android.graphics.Bitmap
import androidx.annotation.Keep

/**
 * HD mode uses a selectable JPEG encoder with the bounded higher-quality search.
 * Codec 0 is the ordinary system JPEG encoder; 1..3 are the bundled native
 * selectable encoders. The former JPEGli library is never loaded or called.
 */
internal object NiuHdJpeg {
    internal const val maximumAttempts = 9
    internal const val systemEncoder = 0
    internal const val libjpegTurboEncoder = 1
    internal const val sjpegEncoder = 2
    internal const val mozJpegEncoder = 3
    internal const val defaultEncoder = sjpegEncoder
    internal val encoderCodes = 0..3

    fun normalizeEncoder(codec: Int): Int = if (codec in encoderCodes) codec else systemEncoder

    fun encoderTitle(codec: Int): String = when (normalizeEncoder(codec)) {
        libjpegTurboEncoder -> "libjpeg-turbo"
        sjpegEncoder -> "sjpeg"
        mozJpegEncoder -> "MozJPEG"
        else -> "系统 JPEG"
    }

    fun encoderDiagnostic(requested: Int, actual: Int, fallback: Boolean): String {
        val selected = NiuLoc.tr(encoderTitle(requested))
        val used = NiuLoc.tr(encoderTitle(actual))
        return if (fallback) {
            NiuLoc.template("高清图片编码器已回退：选择 {1}，实际使用 {2}", selected, used)
        } else {
            NiuLoc.template("高清图片编码器：选择 {1}，实际使用 {2}", selected, used)
        }
    }

    @Volatile
    private var nativeLoaded: Boolean? = null

    private fun loadNative(): Boolean {
        nativeLoaded?.let { return it }
        synchronized(this) {
            nativeLoaded?.let { return it }
            val loaded = try {
                System.loadLibrary("navigationjpeg")
                true
            } catch (_: LinkageError) {
                false
            } catch (_: RuntimeException) {
                false
            }
            nativeLoaded = loaded
            return loaded
        }
    }

    @Keep
    private external fun encodeSelected(bitmap: Bitmap, codec: Int, quality: Int, limit: Int): ByteArray?

    /** Only called when a native codec is actually selected; never loads for codec 0. */
    fun encodeNative(bitmap: Bitmap, codec: Int, quality: Int, limit: Int): ByteArray? {
        val normalized = normalizeEncoder(codec)
        if (normalized == systemEncoder || limit <= 0) return null
        if (!loadNative()) return null
        return try {
            encodeSelected(bitmap, normalized, quality.coerceIn(1, 100), limit)
                ?.takeIf { it.isNotEmpty() && it.size <= limit }
        } catch (_: LinkageError) {
            null
        } catch (_: RuntimeException) {
            null
        }
    }

    fun compatible(bytes: ByteArray, width: Int, height: Int): Boolean {
        if (bytes.isEmpty()) return false
        val header = niuBleInspectJpeg(bytes)
        return header.valid && header.baseline && header.precision == 8 &&
            header.componentCount == 3 && header.hasSos && header.hasEoi &&
            header.sampling == NiuBleJpegSampling.YUV420 &&
            header.width == width && header.height == height
    }

    fun search(
        maxBytes: Int,
        startQuality: Int,
        previousQuality: Int?,
        adaptive: Boolean,
        encode: (Int) -> ByteArray?,
        accept: (ByteArray) -> Boolean,
        maximumAttempts: Int = NiuHdJpeg.maximumAttempts,
    ): NiuBleAdaptiveJpegResult {
        if (maxBytes <= 0 || maximumAttempts <= 0) {
            return NiuBleAdaptiveJpegResult(null, null, 0, "高清 JPEG 参数无效")
        }
        val start = startQuality.coerceIn(NiuBleAdaptiveMinQuality, 100)
        val ceiling = if (adaptive) start else (start + 20).coerceAtMost(100)
        var low = NiuBleAdaptiveMinQuality
        var high = ceiling
        var quality = (previousQuality ?: start).coerceIn(low, high)
        var best: Pair<ByteArray, Int>? = null
        var attempts = 0
        while (low <= high && attempts < maximumAttempts) {
            attempts++
            val candidate = try {
                encode(quality)?.takeIf { it.isNotEmpty() }
            } catch (_: RuntimeException) {
                null
            } catch (_: LinkageError) {
                null
            }
            val accepted = candidate != null && candidate.size <= maxBytes && try {
                accept(candidate)
            } catch (_: RuntimeException) {
                false
            }
            if (accepted && candidate != null) {
                best = candidate to quality
                low = quality + 1
                quality = if (attempts == 1) low else (low + high) / 2
            } else {
                high = quality - 1
                quality = if (attempts == 1) high else (low + high) / 2
            }
        }
        best?.let { return NiuBleAdaptiveJpegResult(it.first, it.second, attempts) }
        return NiuBleAdaptiveJpegResult(null, null, attempts, "高清 JPEG 搜索未找到有效帧")
    }
}

internal data class NiuBleAdaptiveJpegSelection(
    val result: NiuBleAdaptiveJpegResult,
    val hd: Boolean,
    val requestedEncoder: Int = NiuHdJpeg.systemEncoder,
    val actualEncoder: Int = NiuHdJpeg.systemEncoder,
    val encoderFallback: Boolean = false,
)

/** HD uses the selected encoder first; a failed round falls back to system JPEG and says so. */
internal fun niuBleSelectAdaptiveJpeg(
    hdEnabled: Boolean,
    maxBytes: Int,
    startQuality: Int,
    previousHdQuality: Int?,
    adaptive: Boolean,
    encode: (Int) -> ByteArray?,
    accept: (ByteArray) -> Boolean = { true },
    hdEncoder: Int = if (hdEnabled) NiuHdJpeg.defaultEncoder else NiuHdJpeg.systemEncoder,
    nativeEncode: ((Int, Int) -> ByteArray?)? = null,
): NiuBleAdaptiveJpegSelection {
    val requested = NiuHdJpeg.normalizeEncoder(hdEncoder)
    if (!hdEnabled) {
        val ordinary = niuBleAdaptiveJpeg(maxBytes = maxBytes, startQuality = startQuality, encode = encode)
        return NiuBleAdaptiveJpegSelection(
            ordinary, hd = false,
            requestedEncoder = requested, actualEncoder = NiuHdJpeg.systemEncoder,
        )
    }
    if (requested != NiuHdJpeg.systemEncoder) {
        val nativeResult = if (nativeEncode != null) {
            NiuHdJpeg.search(
                maxBytes = maxBytes,
                startQuality = startQuality,
                previousQuality = previousHdQuality,
                adaptive = adaptive,
                encode = { quality ->
                    try {
                        nativeEncode(requested, quality)?.takeIf { it.isNotEmpty() && it.size <= maxBytes }
                    } catch (_: RuntimeException) {
                        null
                    } catch (_: LinkageError) {
                        null
                    }
                },
                accept = accept,
            )
        } else {
            null
        }
        if (nativeResult?.bytes != null) {
            return NiuBleAdaptiveJpegSelection(
                nativeResult, hd = true,
                requestedEncoder = requested, actualEncoder = requested, encoderFallback = false,
            )
        }
        val systemHD = NiuHdJpeg.search(
            maxBytes = maxBytes,
            startQuality = startQuality,
            previousQuality = previousHdQuality,
            adaptive = adaptive,
            encode = encode,
            accept = accept,
        )
        if (systemHD.bytes != null) {
            return NiuBleAdaptiveJpegSelection(
                systemHD, hd = true,
                requestedEncoder = requested, actualEncoder = NiuHdJpeg.systemEncoder,
                encoderFallback = true,
            )
        }
        val ordinary = niuBleAdaptiveJpeg(maxBytes = maxBytes, startQuality = startQuality, encode = encode)
        return NiuBleAdaptiveJpegSelection(
            ordinary, hd = false,
            requestedEncoder = requested, actualEncoder = NiuHdJpeg.systemEncoder,
            encoderFallback = true,
        )
    }
    val hd = NiuHdJpeg.search(
        maxBytes = maxBytes,
        startQuality = startQuality,
        previousQuality = previousHdQuality,
        adaptive = adaptive,
        encode = encode,
        accept = accept,
    )
    if (hd.bytes != null) {
        return NiuBleAdaptiveJpegSelection(
            hd, hd = true,
            requestedEncoder = NiuHdJpeg.systemEncoder, actualEncoder = NiuHdJpeg.systemEncoder,
        )
    }
    return NiuBleAdaptiveJpegSelection(
        niuBleAdaptiveJpeg(maxBytes = maxBytes, startQuality = startQuality, encode = encode),
        hd = false,
        requestedEncoder = NiuHdJpeg.systemEncoder, actualEncoder = NiuHdJpeg.systemEncoder,
    )
}
