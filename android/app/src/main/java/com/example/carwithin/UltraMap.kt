package com.example.carwithin

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

internal enum class UltraQuality(val title: String, val factor: Float) {
    SMOOTH("高清 · 2×", 2f), HD("高精 · 3×", 3f), SUPER("超清 · 4×", 4f), MAX("极清 · 4.5×", 4.5f)
}

internal enum class UltraBarLayout(val title: String) {
    AUTO("自动"), SIDE("优先侧栏"), BOTTOM("优先底栏")
}

internal enum class UltraMapMode(val title: String) {
    AUTO("自动"), LEFT("左侧"), RIGHT("右侧"), BOTTOM("底部"),
    FULL("不裁切"), FILL("居中裁切铺满");

    val manual get() = this == LEFT || this == RIGHT || this == BOTTOM
    val adaptive get() = manual || this == AUTO
}

// The dock is estimated in units of the source short side, never the 800×336 output.
// Round the map height first to keep the original layout aspect when adding the dock.
internal fun ultraCanvasSizes(
    map: UltraBox, options: UltraOptions, measurement: UltraDockMeasurement? = null, outputScaleX: Float = 1f,
): List<Pair<Int, Int>> {
    if (options.fill && !options.independentMap) return emptyList()
    val aspect = map.w / map.h
    val measured = measurement?.takeIf { it.matches(options) }
    val bottom = if (options.mapMode.manual) options.mapMode == UltraMapMode.BOTTOM else when (options.barLayout) {
        UltraBarLayout.SIDE -> false
        UltraBarLayout.BOTTOM -> true
        UltraBarLayout.AUTO -> measured?.bottom ?: (options.lastDock == UltraMapMode.BOTTOM)
    }
    val fraction = if (options.independentMap || !options.mapMode.adaptive) 0f
        else options.menuPercent.takeIf { it in 4..28 }?.let { it / 100f } ?: measured?.fraction ?: 2f / 15f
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
        val original = aligned(x * height, maxW) to aligned(y * height, maxH)
        if (measured == null) return@map original
        // Test the effective integer crop, not just the aspect of the full frame.
        // A nearby aligned height can remove a seam without lowering quality.
        fun error(size: Pair<Int, Int>): Float {
            val (w, h) = size
            val cut = (min(w, h) * measured.fraction).roundToInt()
            val fit = if (bottom) map.place(w, h - cut, false) else map.place(w - cut, h, false)
            return map.fitError(fit, outputScaleX)
        }
        var best = original
        var smallest = error(original)
        if (smallest <= 1f) return@map original
        for (delta in intArrayOf(0, 8, -8)) {
            val h = original.second + delta
            if (h !in 320..maxH) continue
            val candidate = aligned(x / y * h, maxW) to h
            val miss = error(candidate)
            if (miss < smallest) {
                best = candidate
                smallest = miss
                if (miss <= 1f) break
            }
        }
        best
    }.plus(848 to 480).distinct()
}

private fun UltraBox.fitError(fit: UltraBox, scaleX: Float) = max(abs(fit.w - w) * scaleX, abs(fit.h - h))

// Use the stable inner edge in either direction, falling back to decoded geometry.
internal fun ultraMapSource(map: UltraBox, width: Int, height: Int, options: UltraOptions,
                           detected: UltraMapMode?, innerBoundary: Int = 0): UltraBox {
    val full = UltraBox(0f, 0f, width.toFloat(), height.toFloat())
    if (options.independentMap || !options.mapMode.adaptive || map.w <= 0 || map.h <= 0) return full
    val aspect = map.w.toDouble() / map.h
    val short = min(width, height)
    val horizontal = width - (height * aspect).roundToInt()
    val vertical = height - (width / aspect).roundToInt()
    val side = when {
        options.mapMode.manual -> options.mapMode
        detected?.manual == true -> detected
        // Layout is a request only. A host may return the opposite shape.
        vertical > 0 -> UltraMapMode.BOTTOM
        options.lastDock == UltraMapMode.RIGHT -> UltraMapMode.RIGHT
        else -> UltraMapMode.LEFT
    }
    val excess = if (side == UltraMapMode.BOTTOM) vertical else horizontal
    val cut = when {
        options.menuPercent in 4..28 -> (short * options.menuPercent / 100.0).roundToInt()
        options.mapMode == UltraMapMode.AUTO && detected?.manual == true && innerBoundary > 0 ->
            min(innerBoundary, (short * .28).roundToInt())
        horizontal == 0 && vertical == 0 -> 0
        excess in 1..(short * .28).roundToInt() -> excess
        // A fixed wide host or an opposite-axis dock cannot fit the requested shape.
        // Reserve only the nominal dock instead of cutting through the navigation.
        else -> (short * 2.0 / 15).roundToInt()
    }.coerceIn(0, short - 1).toFloat()
    return when (side) {
        UltraMapMode.BOTTOM -> full.copy(h = height - cut)
        UltraMapMode.LEFT -> full.copy(x = cut, w = width - cut)
        else -> full.copy(w = width - cut)
    }
}

// Geometry saved with each presented frame. Phone and vehicle can have different sizes.
internal data class UltraHit(
    val cluster: UltraBox?, val main: UltraBox?, val width: Float, val height: Float,
    val map: UltraViewport?, val music: UltraBox?,
) {
    private fun UltraBox.local(x: Float, y: Float): Pair<Float, Float>? {
        val u = (x - this.x) / w
        val v = (y - this.y) / h
        return if (u >= 0f && v >= 0f && u < 1f && v < 1f) u to v else null
    }
    fun touch(u: Float, v: Float): Pair<Float, Float>? {
        main?.local(u, v)?.let { return it }
        if (music != null) return null
        val (x,y) = cluster?.local(u,v) ?: return null
        return map?.touch(x*width, y*height)
    }
    fun mediaButton(u: Float, v: Float): Int? {
        val (x,y) = cluster?.local(u,v) ?: return null
        val (mx,my) = music?.local(x*width,y*height) ?: return null
        if (my !in .32f.. .68f || mx !in .05f.. .95f) return null
        return ((mx-.05f)/.30f).toInt().coerceIn(0,2)
    }
}

internal data class UltraCropReport(val width: Int, val height: Int, val edge: UltraMapMode, val pixels: Int) {
    companion object {
        fun from(width: Int, height: Int, source: UltraBox): UltraCropReport {
            val edge = when {
                source.x > 0 -> UltraMapMode.LEFT
                source.w < width -> UltraMapMode.RIGHT
                source.h < height -> UltraMapMode.BOTTOM
                else -> UltraMapMode.FULL
            }
            return UltraCropReport(width, height, edge, max(width - source.w, height - source.h).roundToInt())
        }
    }
}

internal data class UltraViewport(
    val window: UltraBox, val source: UltraBox, val destination: UltraBox, val width: Int, val height: Int,
    val cornerRadius: Float, val snapMedia: Boolean = false,
    val touchBottom: Float = Float.POSITIVE_INFINITY,
) {
    fun touch(x: Float, y: Float): Pair<Float, Float>? {
        if (y >= touchBottom) return null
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
                           detected: UltraMapMode?, innerBoundary: Int = 0, outputScaleX: Float = 1f,
                           touchBottom: Float = Float.POSITIVE_INFINITY): UltraViewport {
    val source = ultraMapSource(map, width, height, options, detected, innerBoundary)
    val fit = map.place(source.w.toInt(), source.h.toInt(), options.independentMap || options.fill)
    // Video alignment can leave a fractional seam after the menu is removed.
    val snapMedia = options.style == UltraStyle.MEDIA && !options.independentMap && !options.fill &&
        map.fitError(fit, outputScaleX) <= 1f
    val snapTwin = options.mapMode.adaptive && !options.style.single &&
        options.style != UltraStyle.MEDIA && abs(fit.w - map.w) <= 1f && abs(fit.h - map.h) <= 1f
    val destination = if (snapMedia || snapTwin) map else fit
    // Round the visible image even if the host returns a letterboxed aspect.
    val window = if (options.independentMap || options.fill) map else destination
    // Match UltraSync.swift: 56 points in a 600×480 twin or 600×600 single zone.
    val radius = if (options.style == UltraStyle.MEDIA) 0f else
        56f * min(window.w / 600f, window.h / (if (options.style.single) 600f else 480f))
    return UltraViewport(window, source, destination, width, height, radius, snapMedia, touchBottom)
}

// Search a downsampled frame for a continuous edge and a recurring toolbar background
// interrupted by icons. A single road, blank strip or isolated card is insufficient.
internal class UltraDockDetector {
    private var candidate: UltraMapMode? = null
    private var previousDepth = 0
    private var previousWidth = 0
    private var previousHeight = 0
    private var confirmed: UltraMapMode? = null
    private var boundary = 0
    private var olderDepth = 0
    private var measuredDepth = 0

    // Drawing may continue to use the last stable edge. Learning, however, must
    // be backed by three consecutive actual decoder probes, never stale geometry.
    fun measurement(width: Int, height: Int): UltraDockMeasurement? {
        val edge = confirmed ?: return null
        if (measuredDepth == 0) return null
        return UltraDockMeasurement.measured(edge, decodedDepth(width, height, measuredDepth), min(width, height))
    }

    // The preview is downsampled. Convert along the detected axis, accounting for
    // integer rounding of the sample size and one pixel of filtering at the seam.
    fun innerBoundary(width: Int, height: Int) = decodedDepth(width, height, boundary)

    private fun decodedDepth(width: Int, height: Int, depth: Int): Int {
        val bottom = confirmed == UltraMapMode.BOTTOM
        val sampled = if (bottom) previousHeight else previousWidth
        if (sampled == 0 || confirmed == null) return 0
        return ceil(depth.toDouble() * (if (bottom) height else width) / sampled).toInt()
    }

    fun reset() {
        candidate = null
        confirmed = null
        boundary = 0
        olderDepth = 0
        measuredDepth = 0
        previousDepth = 0
    }

    fun sample(pixels: IntArray, width: Int, height: Int): UltraMapMode? {
        if (width != previousWidth || height != previousHeight) {
            reset()
            previousWidth = width
            previousHeight = height
        }
        val short = min(width, height)
        var best = 0
        var second = 0
        var depth = 0
        var match: UltraMapMode? = null
        for (side in listOf(UltraMapMode.LEFT, UltraMapMode.RIGHT, UltraMapMode.BOTTOM)) {
            val length = if (side == UltraMapMode.BOTTOM) width else height
            fun pixel(depth: Int, along: Int): Int = pixels[when (side) {
                UltraMapMode.LEFT -> along * width + depth
                UltraMapMode.RIGHT -> along * width + width - 1 - depth
                else -> (height - 1 - depth) * width + along
            }]
            var score = 0
            var position = 0
            for (d in max(4, short / 25)..(short * 28 / 100)) {
                var edges = 0
                var strong = 0
                var groups = 0
                var inIcon = false
                var strength = 0
                var background = 0
                var icons = 0
                for (i in 1..48) {
                    val t = length * i / 49
                    val outer = pixel(1, t)
                    val inner = pixel(d - 2, t)
                    val contrast = distance(inner, pixel(d + 1, t))
                    val seam = distance(pixel(d - 1, t), pixel(d, t))
                    val peak = max(contrast, seam)
                    if (peak >= 22 && distance(pixel(d - 3, t), inner) < peak / 2) {
                        edges++
                        if (peak >= 64) strong++
                        // Prefer the actual seam over either edge of the three-pixel probe.
                        strength += min(contrast, 360) + min(seam, 360)
                    }
                    if (distance(outer, inner) < 90) background++
                    val icon = distance(outer, pixel(d / 2, t)) > 100
                    if (icon) {
                        icons++
                        if (!inIcon) groups++
                    }
                    inIcon = icon
                }
                if ((strong >= 33 || edges >= 38) && groups >= 2 &&
                    background >= 27 && icons in 4..40 && strength > score) {
                    score = strength
                    position = d
                }
            }
            if (score > best) {
                second = best
                best = score
                match = side
                depth = position + 1
            } else second = max(second, score)
        }
        val found = match?.takeIf { best > second * 1.25f }
        val stable = found != null && found == candidate && abs(depth - previousDepth) <= 1
        // Use the median of three fresh samples, independent of the sticky live crop.
        // A boundary drifting one pixel on every probe is not yet stable.
        measuredDepth = if (stable && olderDepth > 0 && abs(olderDepth - depth) <= 1) {
            olderDepth.coerceIn(min(depth, previousDepth), max(depth, previousDepth))
        } else 0
        olderDepth = if (stable) previousDepth else 0
        if (stable) {
            val next = max(depth, previousDepth)
            boundary = if (confirmed == found && abs(next - boundary) <= 1) max(boundary, next) else next
            confirmed = found
        }
        candidate = found
        previousDepth = depth
        return if (stable) found else null
    }

    private fun distance(a: Int, b: Int) =
        abs((a and 255) - (b and 255)) + abs((a shr 8 and 255) - (b shr 8 and 255)) +
            abs((a shr 16 and 255) - (b shr 16 and 255))
}
