package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.os.SystemClock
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
    private val mapPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val mapMatrix = Matrix()
    private val mapSource = RectF()
    private val mapWindow = RectF()
    private var shaderInput: Bitmap? = null
    private val target = RectF()
    private val videoRect = RectF()
    private val crop = Rect()
    private var viewport: UltraViewport? = null
    private val detector = UltraDockDetector()
    private var detected: UltraDock? = null
    private var nextProbe = 0L
    private var frameW = 0
    private var frameH = 0
    private val sample by lazy { Bitmap.createBitmap(320, 320, Bitmap.Config.ARGB_8888) }
    private val pixels by lazy { IntArray(320 * 320) }
    private val stages = arrayOfNulls<Bitmap>(3)
    private lateinit var layout: UltraLayout

    fun resetSource() {
        shaderInput = null
        mapPaint.shader = null
        detector.reset()
        detected = null
        viewport = null
        nextProbe = 0L
    }

    // Probe only incoming video, never a gauge redraw or the offline example.
    fun observe(frame: Bitmap) {
        if (frame.width != frameW || frame.height != frameH) {
            resetSource()
            frameW = frame.width
            frameH = frame.height
        }
        val now = SystemClock.elapsedRealtime()
        if (options.mapMode != UltraMapMode.AUTO || now < nextProbe) return
        nextProbe = now + 500
        val factor = min(1f, 320f / maxOf(frameW, frameH))
        val w = (frameW * factor).toInt()
        val h = (frameH * factor).toInt()
        if (min(w, h) < 32) return
        Canvas(sample).drawBitmap(frame, null, Rect(0, 0, w, h), video)
        sample.getPixels(pixels, 0, w, 0, 0, w, h)
        val dock = detector.sample(pixels, w, h)
        if (detected != dock) {
            detected = dock
            viewport = null
        }
    }

    fun touch(u: Float, v: Float) = viewport?.touch(u * logicalWidth, v * (background?.height ?: 0))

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
                val scale = layout.twinScale
                val label = readings.pressure ?: "—"
                val h = if (scale != null) box.h else min(box.h * .90f, box.w / 5.8f)
                val size = if (scale != null) 42f * scale else h * .62f
                val w = if (scale != null) {
                    paint.typeface = Typeface.DEFAULT_BOLD
                    paint.textSize = size
                    min(box.w, paint.measureText(label) + 60f * scale)
                } else min(box.w, h * 8.8f)
                solid(if (scale != null) 0xe0141414.toInt() else 0xff171719.toInt())
                base.drawRoundRect(box.cx - w/2, box.cy - h/2, box.cx + w/2, box.cy + h/2, h/2, h/2, paint)
                val limit = if (scale != null) w - 60f * scale else w * .91f
                text(base, label, box.cx, box.cy, size, limit, Color.WHITE, true)
            }
            cachedOptions = options
            cachedFactory = factory
            cachedReadings = readings
            viewport = null
        }
        target.set(0f, 0f, width.toFloat(), height.toFloat())
        canvas.drawBitmap(layer, null, target, video)
        if (viewport?.width != picture.width || viewport?.height != picture.height) {
            val map = layout.map
            val view = ultraViewport(map, picture.width, picture.height, options, detected)
            viewport = view
            val src = view.source
            crop.set(src.x.toInt(), 0, (src.x + src.w).toInt(), src.h.toInt())
            val box = view.destination
            videoRect.set(box.x, box.y, box.x + box.w, box.y + box.h)
            val window = view.window
            mapWindow.set(window.x, window.y, window.x + window.w, window.y + window.h)
        }
        canvas.save()
        canvas.scale(width / logicalW, 1f)
        // Downsample in filtered steps so a 3× or 4× source contributes more than four texels.
        var input = picture
        var region: Rect? = crop
        var w = crop.width()
        var h = crop.height()
        for (i in stages.indices) {
            if (!options.mapMode.adaptive || min(w / videoRect.width(), h / videoRect.height()) <= 2f) break
            w = (w + 1) / 2
            h = (h + 1) / 2
            val stage = stages[i]?.takeIf { it.width == w && it.height == h }
                ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { stages[i] = it }
            Canvas(stage).drawBitmap(input, region, Rect(0, 0, w, h), video)
            input = stage
            region = null
        }
        // A single AA mask in output coordinates keeps the radius independent of video quality.
        if (shaderInput !== input) {
            shaderInput = input
            mapPaint.shader = BitmapShader(input, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        }
        if (region == null) mapSource.set(0f, 0f, input.width.toFloat(), input.height.toFloat())
        else mapSource.set(region)
        mapMatrix.setRectToRect(mapSource, videoRect, Matrix.ScaleToFit.FILL)
        checkNotNull(mapPaint.shader).setLocalMatrix(mapMatrix)
        val radius = checkNotNull(viewport).cornerRadius
        canvas.drawRoundRect(mapWindow, radius, radius, mapPaint)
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
