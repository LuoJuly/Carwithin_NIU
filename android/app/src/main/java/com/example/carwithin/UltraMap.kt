package com.example.carwithin

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

internal enum class UltraQuality(val title: String, val factor: Float) {
    SMOOTH("流畅 · 2×", 2f), HD("高清 · 3×", 3f), SUPER("超清 · 4×", 4f), MAX("极清 · 4.5×", 4.5f)
}

internal enum class UltraMapMode(val title: String) {
    AUTO("自动裁掉菜单栏"), LEFT("手动裁左侧"), RIGHT("手动裁右侧"), BOTTOM("手动裁底部"),
    FULL("保留完整主屏"), FILL("居中裁切铺满");

    val manual get() = this == LEFT || this == RIGHT || this == BOTTOM
    val adaptive get() = manual || this == AUTO
}

// The dock is estimated in units of the source short side, never the 800×336 output.
// Round the map height first to keep the original layout aspect when adding the dock.
internal fun ultraCanvasSizes(map: UltraBox, options: UltraOptions): List<Pair<Int, Int>> {
    if (!options.mapMode.adaptive) return emptyList()
    val aspect = map.w / map.h
    val bottom = options.mapMode == UltraMapMode.BOTTOM
    val fraction = if (options.mapMode.manual) options.menuPercent / 100f else 2f / 15f
    // Solve dock = fraction * min(totalWidth, totalHeight).
    val dock = if (bottom) min(aspect, 1f / (1 - fraction)) * fraction
        else min(1f, aspect / (1 - fraction)) * fraction
    val x = aspect + if (bottom) 0f else dock
    val y = 1f + if (bottom) dock else 0f
    val maxW = if (x >= y) 1920 else 1080
    val maxH = if (x >= y) 1080 else 1920
    fun aligned(n: Float, limit: Int) = ((n / 8).roundToInt() * 8).coerceIn(320, limit)
    return UltraQuality.entries.take(options.quality.ordinal + 1).asReversed().map { q ->
        val desired = ceil(max(map.h * q.factor, 320f / min(x, y)) / 8f) * 8
        val height = min(desired, min(maxW / x, maxH / y))
        aligned(x * height, maxW) to aligned(y * height, maxH)
    }.plus(848 to 480).distinct()
}

internal data class UltraDock(val side: UltraMapMode, val fraction: Float)

internal data class UltraViewport(
    val window: UltraBox, val source: UltraBox, val destination: UltraBox, val width: Int, val height: Int,
    val cornerRadius: Float,
) {
    fun touch(x: Float, y: Float): Pair<Float, Float>? {
        if (x < window.x || y < window.y || x >= window.x + window.w || y >= window.y + window.h) return null
        // Exclude the four masked corners from instrument input. Phone input uses the full frame.
        val dx = cornerRadius - min(x - window.x, window.x + window.w - x)
        val dy = cornerRadius - min(y - window.y, window.y + window.h - y)
        if (dx > 0 && dy > 0 && dx * dx + dy * dy > cornerRadius * cornerRadius) return null
        // The visible window already bounds the hit. Centering FILL can shift its
        // source origin by one float ULP (e.g. 334.72 becomes 334.72003).
        val u = ((x - destination.x) / destination.w).coerceIn(0f, Math.nextDown(1f))
        val v = ((y - destination.y) / destination.h).coerceIn(0f, Math.nextDown(1f))
        return (source.x + u * source.w) / width to (source.y + v * source.h) / height
    }
}

internal fun ultraViewport(map: UltraBox, width: Int, height: Int, options: UltraOptions,
                           detected: UltraDock?): UltraViewport {
    val dock = when {
        options.mapMode.manual -> UltraDock(options.mapMode, options.menuPercent / 100f)
        options.mapMode == UltraMapMode.AUTO -> detected
        else -> null
    }
    val cut = (min(width, height) * (dock?.fraction ?: 0f)).roundToInt()
        .coerceIn(0, min(width, height) - 1)
    val left = if (dock?.side == UltraMapMode.LEFT) cut else 0
    val w = width - if (dock?.side == UltraMapMode.BOTTOM) 0 else cut
    val h = height - if (dock?.side == UltraMapMode.BOTTOM) cut else 0
    val fit = map.place(w, h, options.fill)
    // Video alignment can leave a fractional seam after the menu is removed.
    val destination = if (options.mapMode.adaptive && !options.style.single &&
        options.style != UltraStyle.MEDIA && abs(fit.w - map.w) <= 1f && abs(fit.h - map.h) <= 1f
    ) map else fit
    // Round the visible image even if the host returns a letterboxed aspect.
    val window = if (options.fill) map else destination
    // Match UltraSync.swift: 56 points in a 600×480 twin or 600×600 single zone.
    val radius = if (options.style == UltraStyle.MEDIA) 0f else
        56f * min(window.w / 600f, window.h / (if (options.style.single) 600f else 480f))
    return UltraViewport(window, UltraBox(left.toFloat(), 0f, w.toFloat(), h.toFloat()),
        destination, width, height, radius)
}

// Search a downsampled frame for a continuous edge and a recurring toolbar background
// interrupted by icons. A single road, blank strip or isolated card is insufficient.
internal class UltraDockDetector {
    private var candidate: UltraDock? = null
    private var stable: UltraDock? = null

    fun reset() {
        candidate = null
        stable = null
    }

    fun sample(pixels: IntArray, width: Int, height: Int): UltraDock? {
        val short = min(width, height)
        var best = 0
        var second = 0
        var match: UltraDock? = null
        for (side in listOf(UltraMapMode.LEFT, UltraMapMode.RIGHT, UltraMapMode.BOTTOM)) {
            val length = if (side == UltraMapMode.BOTTOM) width else height
            fun pixel(depth: Int, along: Int): Int = pixels[when (side) {
                UltraMapMode.LEFT -> along * width + depth
                UltraMapMode.RIGHT -> along * width + width - 1 - depth
                else -> (height - 1 - depth) * width + along
            }]
            var score = 0
            var boundary = 0
            for (d in max(4, short / 25)..(short * 28 / 100)) {
                var edges = 0
                var strength = 0
                var background = 0
                var icons = 0
                for (i in 1..48) {
                    val t = length * i / 49
                    val outer = pixel(1, t)
                    val inner = pixel(d - 2, t)
                    val contrast = distance(inner, pixel(d + 1, t))
                    if (contrast >= 64 && distance(pixel(d - 3, t), inner) < contrast / 2) {
                        edges++
                        // Prefer the actual seam over either edge of the three-pixel probe.
                        strength += min(contrast, 360) + min(distance(pixel(d - 1, t), pixel(d, t)), 360)
                    }
                    if (distance(outer, inner) < 90) background++
                    if (distance(outer, pixel(d / 2, t)) > 100) icons++
                }
                if (edges >= 33 && background >= 27 && icons in 4..40 && strength > score) {
                    score = strength
                    boundary = d
                }
            }
            if (score > best) {
                second = best
                best = score
                match = UltraDock(side, boundary.toFloat() / short)
            } else second = max(second, score)
        }
        val found = match?.takeIf { best > second * 1.25f }
        val previous = candidate
        candidate = found
        stable = if (found != null && previous != null && previous.side == found.side &&
            abs(previous.fraction - found.fraction) < .018f) {
            stable?.takeIf { it.side == found.side && abs(it.fraction - found.fraction) < .012f } ?: found
        } else null
        return stable
    }

    private fun distance(a: Int, b: Int) =
        abs((a and 255) - (b and 255)) + abs((a shr 8 and 255) - (b shr 8 and 255)) +
            abs((a shr 16 and 255) - (b shr 16 and 255))
}
