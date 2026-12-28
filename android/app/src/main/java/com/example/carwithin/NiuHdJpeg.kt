package com.example.carwithin

/**
 * HD mode uses the ordinary system JPEG encoder with a bounded higher-quality search.
 * The bundled JPEGli native library is intentionally not loaded or called here.
 */
internal object NiuHdJpeg {
    internal const val maximumAttempts = 9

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
)

/** HD tries bounded system JPEG first; ordinary mode keeps the original sizer unchanged. */
internal fun niuBleSelectAdaptiveJpeg(
    hdEnabled: Boolean,
    maxBytes: Int,
    startQuality: Int,
    previousHdQuality: Int?,
    adaptive: Boolean,
    encode: (Int) -> ByteArray?,
    accept: (ByteArray) -> Boolean = { true },
): NiuBleAdaptiveJpegSelection {
    if (hdEnabled) {
        val hd = NiuHdJpeg.search(
            maxBytes = maxBytes,
            startQuality = startQuality,
            previousQuality = previousHdQuality,
            adaptive = adaptive,
            encode = encode,
            accept = accept,
        )
        if (hd.bytes != null) return NiuBleAdaptiveJpegSelection(hd, hd = true)
    }
    return NiuBleAdaptiveJpegSelection(
        niuBleAdaptiveJpeg(maxBytes = maxBytes, startQuality = startQuality, encode = encode),
        hd = false,
    )
}
