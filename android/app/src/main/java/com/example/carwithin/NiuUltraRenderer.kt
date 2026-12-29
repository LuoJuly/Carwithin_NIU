package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/** Owned by VideoPreview under its frame lock. Only the video layer changes at CarLife FPS. */
internal class UltraRenderer {
    var options = UltraOptions()
    var readings = UltraReadings()
    var factory: Bitmap? = null
    private var cachedFactory: Bitmap? = null
    private var cachedOptions: UltraOptions? = null
    private var cachedReadings: UltraReadings? = null
    private var logicalWidth = 0f
    private var background: Bitmap? = null
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val video = Paint(Paint.FILTER_BITMAP_FLAG)
    private val clip = Path()
    private val target = RectF()
    private val videoRect = RectF()
    private var sourceW = 0
    private var sourceH = 0
    private lateinit var layout: UltraLayout

    fun draw(canvas: Canvas, picture: Bitmap, width: Int, height: Int, logicalW: Float = width.toFloat()) {
        val cached = background
        val layer = if (cached != null && cached.width == width && cached.height == height) cached
        else Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
            background = it
            cachedOptions = null
        }
        if (logicalWidth != logicalW || cachedOptions != options || cachedReadings != readings || cachedFactory !== factory) {
            logicalWidth = logicalW
            layout = ultraLayout(logicalW, height.toFloat(), options.pressure, options.style)
            val base = Canvas(layer)
            base.drawColor(Color.BLACK)
            base.scale(width / logicalW, 1f)
            if (options.style == UltraStyle.MEDIA) {
                media(base, layout.left)
            } else {
                gauge(base, layout.left, true)
                if (!options.style.single) gauge(base, layout.right, false)
            }
            layout.footer?.let { box ->
                val h = min(box.h * .90f, box.w / 5.8f)
                val w = min(box.w, h * 8.8f)
                solid(0xff171719.toInt())
                base.drawRoundRect(box.cx - w/2, box.cy - h/2, box.cx + w/2, box.cy + h/2, h/2, h/2, paint)
                text(base, readings.pressure ?: "—", box.cx, box.cy, h * .62f, w * .91f, Color.WHITE, true)
            }
            cachedOptions = options
            cachedFactory = factory
            cachedReadings = readings
            sourceW = 0
        }
        target.set(0f, 0f, width.toFloat(), height.toFloat())
        canvas.drawBitmap(layer, null, target, video)
        if (sourceW != picture.width || sourceH != picture.height) {
            sourceW = picture.width
            sourceH = picture.height
            val map = layout.map
            val box = map.place(sourceW, sourceH, options.fill)
            videoRect.set(box.x, box.y, box.x + box.w, box.y + box.h)
            val radius = if (options.style == UltraStyle.MEDIA) 0f else min(map.w, map.h) * .09f
            clip.rewind()
            clip.addRoundRect(map.x, map.y, map.x + map.w, map.y + map.h, radius, radius, Path.Direction.CW)
        }
        canvas.save()
        canvas.scale(width / logicalW, 1f)
        if (options.fill) canvas.clipPath(clip)
        canvas.drawBitmap(picture, null, videoRect, video)
        canvas.restore()
    }

    private fun solid(color: Int) {
        paint.shader = null
        paint.color = color
        paint.style = Paint.Style.FILL
    }

    private fun arc(c: Canvas, r: Float, thickness: Float, start: Float, sweep: Float,
                    color: Int, round: Boolean = false) {
        if (sweep <= 0f) return
        solid(color)
        paint.style = Paint.Style.STROKE
        paint.strokeCap = if (round) Paint.Cap.ROUND else Paint.Cap.BUTT
        paint.strokeWidth = thickness
        c.drawArc(-r, -r, r, r, start, sweep, false, paint)
    }

    private fun text(c: Canvas, value: String, x: Float, y: Float, size: Float, limit: Float,
                     ink: Int = Color.WHITE, bold: Boolean = false) {
        solid(ink)
        paint.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        paint.textAlign = Paint.Align.CENTER
        paint.textSize = size
        val measured = paint.measureText(value)
        if (measured > limit) paint.textSize = size * limit / measured
        c.drawText(value, x, y - (paint.ascent() + paint.descent()) / 2, paint)
    }

    // iOS local MapsMedia reserves the last 204 units of the 720-unit scene.
    private fun media(c: Canvas, strip: UltraBox) {
        solid(0xff2a2e32.toInt())
        c.drawRect(0f, 0f, strip.w, strip.y, paint)
        solid(0xff242528.toInt())
        c.drawRect(0f, strip.y, strip.w, strip.y + strip.h, paint)
        val original = factory
        if (original != null) {
            val h = min(strip.h, strip.w * 102f / 960)
            c.drawBitmap(original, android.graphics.Rect(0, 258, 960, 360),
                RectF(0f, strip.cy - h/2, strip.w, strip.cy + h/2), video)
        } else {
            val speed = readings.speed?.toString() ?: "—"
            val soc = readings.charge?.let { (if (readings.lastKnown) "~" else "") + "$it%" } ?: "—"
            val range = readings.range?.let { "$it km" } ?: "— km"
            text(c, "$speed km/h", strip.w * .2f, strip.cy, strip.h * .45f, strip.w * .34f, bold = true)
            text(c, range, strip.cx, strip.cy, strip.h * .34f, strip.w * .22f)
            text(c, soc, strip.w * .82f, strip.cy, strip.h * .45f, strip.w * .25f, bold = true)
        }
    }

    // Each dial uses a 600-unit square, matching the proportions of the iOS Ultra reference.
    private fun gauge(c: Canvas, box: UltraBox, speed: Boolean) {
        c.save()
        c.translate(box.cx, box.cy)
        c.scale(box.w / 600f, box.h / 600f)
        val value = if (speed) readings.speed else readings.charge
        val amount = ((value ?: 0) / (if (speed) options.scale.toFloat() else 100f)).coerceIn(0f, 1f)
        val number = when {
            value == null -> "—"
            speed -> value.toString()
            else -> (if (readings.lastKnown) "~" else "") + "$value%"
        }
        val unit = if (speed) "km/h" else NiuLoc.tr("电量")
        factory?.let { scene ->
            // Cluster_Display is 1920×720. The native backend rasterizes at half scale.
            val left = if (options.style.single) 330 else if (speed) 15 else 645
            c.drawBitmap(scene, android.graphics.Rect(left, 15, left + 300, 315),
                RectF(-300f, -300f, 300f, 300f), video)
            if (!speed) {
                // Like the iOS local compositor, only replace the tachometer readout.
                if (options.style == UltraStyle.MODULAR) {
                    text(c, number, 170f, -27f, 63f, 182f, bold = true)
                } else text(c, number, 0f, 2f, 63f, 182f, bold = true)
            }
            c.restore()
            return
        }
        val small = if (speed) readings.range?.let { "$it km" } ?: "— km"
            else if (readings.lastKnown && value != null) NiuLoc.tr("上次电量")
            else "SOC"
        val muted = 0xffb9c5c3.toInt()
        val low = !speed && value != null && value <= 15
        val accent = if (low) 0xffff723f.toInt() else when (options.style) {
            UltraStyle.CLASSIC -> 0xff17cbb2.toInt()
            UltraStyle.RING, UltraStyle.SINGLE_RING -> 0xffc3ec60.toInt()
            UltraStyle.BAND_TICKS, UltraStyle.SINGLE_TICKS -> 0xffee8d49.toInt()
            UltraStyle.BAND, UltraStyle.SINGLE_BAND -> 0xffd3c9c0.toInt()
            else -> 0xff438da7.toInt()
        }
        when (options.style) {
            UltraStyle.CLASSIC -> {
                classic(c, amount, speed, accent)
                if (speed) {
                    text(c, number, 0f, -14f, 147f, 246f, bold = true)
                    text(c, unit, 0f, 92f, 39f, 165f, muted)
                } else {
                    chip(c, number, 0f)
                    text(c, unit, 0f, 92f, 34f, 163f, muted)
                }
                text(c, small, 0f, 220f, 39f, 244f)
            }
            UltraStyle.RING, UltraStyle.SINGLE_RING -> {
                arc(c, 265f, 30f, 138f, 264f, 0xff24271d.toInt(), true)
                arc(c, 265f, 30f, 138f, amount * 264f, if (low) accent else 0xff838d69.toInt(), true)
                arc(c, 265f, 10f, 51f, 78f, 0xff384321.toInt(), true)
                arc(c, 265f, 10f, 129f - amount * 78f, amount * 78f, accent, true)
                if (speed) text(c, number, 0f, -27f, 170f, 391f, bold = true)
                else chip(c, number, -22f)
                text(c, unit, 0f, 92f, 43f, 262f, muted)
                text(c, small, 0f, 189f, 39f, 260f)
            }
            UltraStyle.BAND, UltraStyle.BAND_TICKS, UltraStyle.SINGLE_BAND, UltraStyle.SINGLE_TICKS -> {
                arc(c, 235f, 96f, 135f, 270f, 0xff2b2724.toInt())
                arc(c, 235f, 96f, 135f, amount * 270f, accent)
                if (options.style == UltraStyle.BAND_TICKS || options.style == UltraStyle.SINGLE_TICKS) {
                    for (n in 0..20) arc(c, 264f, 31f, 135f + n * 13.5f, 1.1f, Color.BLACK)
                }
                text(c, number, 0f, -29f, if (speed) 145f else 91f, 295f, bold = true)
                text(c, unit, 0f, 83f, 40f, 211f, muted)
                text(c, small, 0f, 225f, 38f, 235f)
            }
            UltraStyle.MEDIA -> Unit
            UltraStyle.MODULAR -> {
                text(c, number, -77f, -87f, if (speed) 158f else 107f, 327f, bold = true)
                text(c, unit, 192f, -51f, 39f, 141f, muted)
                solid(0xff142a34.toInt())
                c.drawRoundRect(-265f, 15f, 265f, 39f, 12f, 12f, paint)
                if (amount > 0) {
                    solid(accent)
                    c.drawRoundRect(-265f, 15f, -265f + 530f * amount, 39f, 12f, 12f, paint)
                }
                text(c, small, 0f, 144f, 49f, 410f)
            }
        }
        c.restore()
    }

    private fun chip(c: Canvas, number: String, y: Float) {
        solid(0xff4d4d4e.toInt())
        c.drawRoundRect(-108f, y - 53f, 108f, y + 53f, 21f, 21f, paint)
        text(c, number, 0f, y, 68f, 194f, bold = true)
    }

    private fun classic(c: Canvas, fraction: Float, speed: Boolean, accent: Int) {
        arc(c, 294f, 6f, 0f, 360f, 0xff373f3e.toInt())
        arc(c, 294f, 6f, 130f - 80f * fraction, 80f * fraction, Color.WHITE)
        arc(c, 224f, 108f, 135f, 270f, 0xff0b1c19.toInt())
        if (fraction > 0f) {
            paint.shader = LinearGradient(-230f, 235f, 30f, -240f, 0xff152521.toInt(),
                0xffeffffa.toInt(), Shader.TileMode.CLAMP)
            c.drawArc(-224f, -224f, 224f, 224f, 135f, 270f * fraction, false, paint)
        }
        arc(c, 155f, 7f, 0f, 360f, 0xff063a33.toInt())
        arc(c, 155f, 7f, 135f, fraction * 270f, accent)
        val steps = if (speed && options.scale == 80) 80 else 50
        for (i in 0..steps) {
            val progress = i.toFloat() / steps
            val angle = Math.toRadians(135.0 + 270.0 * progress)
            val x = cos(angle).toFloat()
            val y = sin(angle).toFloat()
            val major = i % 10 == 0
            val ink = when {
                !speed -> 0xffff3932.toInt()
                progress <= fraction && progress > .22f -> Color.BLACK
                else -> Color.WHITE
            }
            solid(if (major) ink else (ink and 0xffffff) or 0x84000000.toInt())
            paint.strokeWidth = if (major) 4.5f else 2.8f
            val start = if (major) 249f else 259f
            c.drawLine(x * start, y * start, x * 269f, y * 269f, paint)
            if (major) text(c, (if (speed) options.scale * i / steps else i * 2).toString(),
                x * 215f, y * 215f, 33f, 64f, ink)
        }
    }
}
