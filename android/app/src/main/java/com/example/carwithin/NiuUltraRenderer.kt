package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.Rect
import android.graphics.RectF
import android.os.SystemClock
import android.graphics.Shader
import android.graphics.Typeface
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

internal object NiuTirePressureIcon {
    private fun icon(front: Boolean) = Path().apply {
        moveTo(-5f, -6f)
        quadTo(-8f, -1f, -6f, 5f)
        lineTo(6f, 5f)
        quadTo(8f, -1f, 5f, -6f)
        for (x in listOf(-4f, 0f, 4f)) {
            moveTo(x, 5f)
            lineTo(x, 6f)
        }
        // Mirror the head about y = -1 so both arrows clear the tread.
        val tipY = if (front) -4f else 2f
        moveTo(0f, 2f)
        lineTo(0f, -4f)
        moveTo(-2.5f, -1f)
        lineTo(0f, tipY)
        lineTo(2.5f, -1f)
    }

    private val frontIcon = icon(true)
    private val rearIcon = icon(false)
    private val day = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xff425366.toInt()
        style = Paint.Style.STROKE
        strokeWidth = 1.45f
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val night = Paint(day).apply { color = 0xffd9d9d9.toInt() }
    // MapsMedia uses 86% opacity on both light and dark strips.
    private val mediaDay = Paint(day).apply { alpha = 219 }
    private val mediaNight = Paint(day).apply { color = Color.argb(219, 255, 255, 255) }

    fun labelColor(light: Boolean) = if (light) day.color else 0xffd5d8dd.toInt()

    fun draw(c: Canvas, cx: Float, cy: Float, size: Float, front: Boolean, light: Boolean, media: Boolean = false) {
        val paint = if (media) {
            if (light) mediaDay else mediaNight
        } else {
            if (light) day else night
        }
        c.save()
        c.translate(cx, cy)
        c.scale(size / 16f, size / 16f)
        c.drawPath(if (front) frontIcon else rearIcon, paint)
        c.restore()
    }
}

/** Owned by VideoPreview under its frame lock. Only the video layer changes at CarLife FPS. */
internal class UltraRenderer(private val onDock: (UltraDockMeasurement, Int) -> Unit = { _, _ -> }) {
    var options = UltraOptions()
    var readings = UltraReadings()
    var factory: Bitmap? = null
    var localMap: Bitmap? = null
    private var cachedFactory: Bitmap? = null
    private var cachedOptions: UltraOptions? = null
    private var cachedReadings: UltraReadings? = null
    private var nightStrip = false
    private var nextLightProbe = 0L
    private val lightSample by lazy { Bitmap.createBitmap(16, 9, Bitmap.Config.ARGB_8888) }
    private val lightCanvas by lazy { Canvas(lightSample) }
    private val lightPixels = IntArray(16 * 9)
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
    private val edgeSource = Rect()
    private val edgeTarget = RectF()
    private var stripSample: Bitmap? = null
    private val stripCanvas = Canvas()
    private val stripTarget = RectF()
    private var viewport: UltraViewport? = null
    private val detector = UltraDockDetector()
    var onCrop: ((UltraCropReport) -> Unit)? = null
    private var detected: UltraMapMode? = null
    private var innerBoundary = 0
    private var lastMeasurement: UltraDockMeasurement? = null
    private var nextProbe = 0L
    private var frameW = 0
    private var frameH = 0
    private val sample by lazy { Bitmap.createBitmap(320, 320, Bitmap.Config.ARGB_8888) }
    private val pixels by lazy { IntArray(320 * 320) }
    private val stages = arrayOfNulls<Bitmap>(3)
    private lateinit var layout: UltraLayout

    fun resetSource() {
        nextLightProbe = 0L
        shaderInput = null
        mapPaint.shader = null
        detector.reset()
        detected = null
        innerBoundary = 0
        lastMeasurement = null
        viewport = null
        vehicleHit = null
        nextProbe = 0L
    }

    // Probe only incoming video, never a gauge redraw or the offline example.
    fun observe(frame: Bitmap) {
        if (options.independentMap) return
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
        val dock = detector.sample(pixels, w, h) ?: return
        val boundary = detector.innerBoundary(frameW, frameH)
        if (innerBoundary != boundary) {
            innerBoundary = boundary
            viewport = null
        }
        if (detected != dock) {
            detected = dock
            viewport = null
        }
        if (options.canMeasureDock) {
            val measured = detector.measurement(frameW, frameH) ?: return
            if (lastMeasurement != measured) {
                lastMeasurement = measured
                onDock(measured, min(frameW, frameH))
            }
        }
    }

    var vehicleHit: UltraHit? = null
        private set
    fun touch(u: Float, v: Float) = vehicleHit?.touch(u,v)

    fun drawOutput(canvas: Canvas, picture: Bitmap, width: Int, height: Int, logicalW: Float = width.toFloat(),
                   phone: Boolean = false): UltraHit {
        val output = if (phone) UltraOutput.CLUSTER else options.vehicle
        val cluster = if (output == UltraOutput.CLUSTER) UltraBox(0f,0f,1f,1f) else null
        val main = if (output == UltraOutput.CLUSTER) null else {
            canvas.drawColor(Color.BLACK)
            val box = UltraBox(0f, 0f, logicalW, height.toFloat()).place(picture.width,picture.height,false)
            canvas.save()
            canvas.scale(width/logicalW,1f)
            canvas.drawBitmap(picture,null,RectF(box.x,box.y,box.x+box.w,box.y+box.h),video)
            canvas.restore()
            UltraBox(box.x/logicalW,box.y/height,box.w/logicalW,box.h/height)
        }
        if (cluster != null) {
            canvas.save()
            canvas.translate(width*cluster.x,height*cluster.y)
            canvas.scale(cluster.w,cluster.h)
            canvas.clipRect(0,0,width,height)
            draw(canvas,picture,width,height,logicalW)
            canvas.restore()
        }
        return UltraHit(cluster,main,logicalW,height.toFloat(),if (options.independentMap) null else viewport,
            if (options.music && cluster != null) layout.map else null).also { if (!phone) vehicleHit = it }
    }

    // Sample the actual map, including mirrored CarPlay and the offline route.
    private fun updateStrip(picture: Bitmap) {
        val now = SystemClock.elapsedRealtime()
        if (now < nextLightProbe) return
        nextLightProbe = now + 500
        lightCanvas.drawBitmap(picture, null, Rect(0, 0, 16, 9), video)
        lightSample.getPixels(lightPixels, 0, 16, 0, 0, 16, 9)
        val mean = lightPixels.sumOf {
            (77 * Color.red(it) + 150 * Color.green(it) + 29 * Color.blue(it)) shr 8
        } / lightPixels.size
        val night = ultraMediaNight(mean, nightStrip)
        if (night != nightStrip) {
            nightStrip = night
            cachedOptions = null
        }
    }

    fun draw(canvas: Canvas, mainPicture: Bitmap, width: Int, height: Int, logicalW: Float = width.toFloat()) {
        val picture = if (options.independentMap) localMap else mainPicture
        if (options.style == UltraStyle.MEDIA && picture != null) updateStrip(picture)
        val cached = background
        val layer = if (cached != null && cached.width == width && cached.height == height) cached
        else Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also {
            background = it
            cachedOptions = null
        }
        if (logicalWidth != logicalW || cachedOptions != options || cachedReadings != readings || cachedFactory !== factory) {
            logicalWidth = logicalW
            layout = ultraLayout(logicalW, height.toFloat(), options.pressure, options.style, options.proportion)
            val base = Canvas(layer)
            base.drawColor(if (options.style == UltraStyle.MEDIA) Color.TRANSPARENT else Color.BLACK,
                PorterDuff.Mode.SRC)
            base.scale(width / logicalW, 1f)
            if (options.style == UltraStyle.MEDIA) {
                media(base, layout.left)
            } else {
                gauge(base, layout.left, true)
                if (!options.style.single) gauge(base, layout.right, false)
            }
            if (options.style != UltraStyle.MEDIA) layout.footer?.let { pressure(base, it, false) }
            cachedOptions = options
            cachedFactory = factory
            cachedReadings = readings
            viewport = null
        }
        target.set(0f, 0f, width.toFloat(), height.toFloat())
        if (picture == null) {
            canvas.drawColor(Color.BLACK)
            canvas.drawBitmap(layer, null, target, video)
            canvas.save()
            canvas.scale(width / logicalW, 1f)
            val b = layout.map
            text(canvas, NiuLoc.tr("等待定位和地图，请确认定位权限已开启"), b.cx, b.cy,
                min(b.w, b.h) * .07f, b.w * .94f, Color.LTGRAY)
            canvas.restore()
            return
        }
        val media = options.style == UltraStyle.MEDIA
        if (!media) canvas.drawBitmap(layer, null, target, video)
        if (viewport?.width != picture.width || viewport?.height != picture.height) {
            val view = ultraViewport(layout.videoMap, picture.width, picture.height, options, detected, innerBoundary,
                outputScaleX = width / logicalW, touchBottom = layout.map.y + layout.map.h)
            viewport = view
            val src = view.source
            if (!options.independentMap) onCrop?.invoke(UltraCropReport.from(picture.width, picture.height, src))
            crop.set(src.x.toInt(), 0, (src.x + src.w).toInt(), src.h.toInt())
            val box = view.destination
            videoRect.set(box.x, box.y, box.x + box.w, box.y + box.h)
            val window = view.window
            mapWindow.set(window.x, window.y, window.x + window.w, window.y + window.h)
        }
        canvas.save()
        canvas.scale(width / logicalW, 1f)
        if (!options.music || media) drawMap(canvas, picture, width)
        if (options.music) {
            val b = layout.map
            val r = min(b.h,b.w)*.09f
            solid(0xff132637.toInt())
            canvas.drawRoundRect(b.x,b.y,b.x+b.w,b.y+b.h,r,r,paint)
            val s = min(b.w*.12f,b.h*.21f)
            for (i in 0..2) {
                val x = b.cx+(i-1)*.30f*b.w
                val y = b.cy
                solid(if (i == 1) 0xff87ecd5.toInt() else 0xff30495b.toInt())
                canvas.drawCircle(x,y,s,paint)
                solid(if (i == 1) 0xff132637.toInt() else Color.WHITE)
                canvas.save()
                canvas.translate(x,y)
                canvas.scale(if (i == 0) -s else s,s)
                val triangle = Path().apply { moveTo(-.4f,-.44f); lineTo(.24f,0f); lineTo(-.4f,.44f); close() }
                canvas.drawPath(triangle,paint)
                canvas.drawRect(.26f,-.44f,.40f,.44f,paint)
                if (i == 1) canvas.drawRect(.49f,-.44f,.63f,.44f,paint)
                canvas.restore()
            }
        }
        canvas.restore()
        if (media) canvas.drawBitmap(layer, null, target, video)
    }

    private fun drawMap(canvas: Canvas, picture: Bitmap, width: Int) {
        // Downsample in filtered steps so a 3× or 4× source contributes more than four texels.
        var input: Bitmap = picture
        var region: Rect? = crop
        var w = crop.width()
        var h = crop.height()
        for (i in stages.indices) {
            if ((!options.independentMap && !options.mapMode.adaptive) || min(w / videoRect.width(), h / videoRect.height()) <= 2f) break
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
        val view = checkNotNull(viewport)
        if (view.snapMedia) {
            // Use exactly the same rectangle as inverse touch, preserving both outer columns.
            mapMatrix.setRectToRect(mapSource, videoRect, Matrix.ScaleToFit.FILL)
        } else {
            val fitScale = maxOf(videoRect.width()/mapSource.width(),videoRect.height()/mapSource.height())
            mapMatrix.setScale(fitScale,fitScale)
            mapMatrix.postTranslate(videoRect.centerX()-mapSource.centerX()*fitScale,
                videoRect.centerY()-mapSource.centerY()*fitScale)
        }
        checkNotNull(mapPaint.shader).setLocalMatrix(mapMatrix)
        if (options.style == UltraStyle.MEDIA) {
            drawMediaMap(canvas, picture, width)
            return
        }
        val radius = view.cornerRadius
        canvas.drawRoundRect(mapWindow, radius, radius, mapPaint)
    }

    // Both clips use the same full-height map transform. Only pixels under the
    // strip pass through a reusable half-size buffer for a light bilinear blur.
    private fun drawMediaMap(canvas: Canvas, picture: Bitmap, width: Int) {
        val strip = layout.left
        canvas.save()
        canvas.clipRect(0f, 0f, strip.w, strip.y)
        extendMapEdges(canvas, picture)
        canvas.drawRect(mapWindow, mapPaint)
        canvas.restore()
        if (strip.h <= 0f) return

        val w = (width + 1) / 2
        val h = (strip.h.toInt() + 1) / 2
        val sample = stripSample?.takeIf { it.width == w && it.height == h }
            ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also {
                stripSample = it
                stripCanvas.setBitmap(it)
            }
        stripCanvas.save()
        stripCanvas.scale(w / strip.w, h / strip.h)
        stripCanvas.translate(0f, -strip.y)
        extendMapEdges(stripCanvas, picture)
        stripCanvas.drawRect(mapWindow, mapPaint)
        stripCanvas.restore()
        stripTarget.set(0f, strip.y, strip.w, strip.y + strip.h)
        canvas.drawBitmap(sample, null, stripTarget, video)
    }

    // Clamp to the cropped map, not the whole bitmap (which can still contain
    // the dock). Paint under the fractional edge without widening the hit area.
    private fun extendMapEdges(canvas: Canvas, picture: Bitmap) {
        val w = layout.videoMap.w
        val h = layout.videoMap.h
        if (mapWindow.left > 0f) {
            edgeSource.set(crop.left, crop.top, crop.left + 1, crop.bottom)
            edgeTarget.set(0f, 0f, mapWindow.left + 1f, h)
            canvas.drawBitmap(picture, edgeSource, edgeTarget, video)
            edgeSource.offsetTo(crop.right - 1, crop.top)
            edgeTarget.set(mapWindow.right - 1f, 0f, w, h)
            canvas.drawBitmap(picture, edgeSource, edgeTarget, video)
        }
        if (mapWindow.top > 0f) {
            edgeSource.set(crop.left, crop.top, crop.right, crop.top + 1)
            edgeTarget.set(0f, 0f, w, mapWindow.top + 1f)
            canvas.drawBitmap(picture, edgeSource, edgeTarget, video)
            edgeSource.offsetTo(crop.left, crop.bottom - 1)
            edgeTarget.set(0f, mapWindow.bottom - 1f, w, h)
            canvas.drawBitmap(picture, edgeSource, edgeTarget, video)
        }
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

    private fun pressure(c: Canvas, box: UltraBox, light: Boolean) {
        val front = readings.frontBar ?: "—"
        val rear = readings.rearBar ?: "—"
        val s = min(box.w/156f, box.h/20f)
        val unitColor = NiuTirePressureIcon.labelColor(light)
        val ink = if (light) 0xff0e263b.toInt() else Color.WHITE
        c.save()
        c.translate(box.cx,box.cy)
        c.scale(s,s)
        val media = options.style == UltraStyle.MEDIA
        if (!media) {
            solid(0xff191a1e.toInt())
            c.drawRoundRect(-78f,-10f,78f,10f,10f,10f,paint)
        }
        for (i in 0..1) {
            val center = if (i == 0) UltraPressureRow.frontCenter else UltraPressureRow.rearCenter
            NiuTirePressureIcon.draw(c, center + UltraPressureRow.iconOffset, 0f, 16f,
                front = i == 0, light = light, media = media)
            text(c, if (i == 0) front else rear, center + UltraPressureRow.valueOffset, 0f, 15f, 36f, ink, true)
        }
        val unitInk = Color.argb(199, Color.red(unitColor), Color.green(unitColor), Color.blue(unitColor))
        text(c, "bar", UltraPressureRow.unitX, 1f, 10f, 16f, unitInk, true)
        c.restore()
    }

    private fun weather(c: Canvas, cx: Float, cy: Float, size: Float, light: Boolean = false) {
        val report = readings.weather
        val condition = report?.weather?.takeIf { it.isNotBlank() }
        val value = readings.frontC?.let { "$it°C" }
            ?: niuDashWeatherTemperature(report).takeUnless { it == "—" }
        if (condition == null && value == null) return
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = size
        val tw = value?.let { min(size*2.9f,paint.measureText(it)) } ?: 0f
        val symbol = if (condition == null) 0f else size*1.14f
        val gap = if (condition != null && value != null) size*.19f else 0f
        val half = (tw+symbol+gap)/2
        if (condition != null) {
            c.save()
            c.translate(cx-half,cy)
            c.scale(symbol/32f,symbol/32f)
            val hour = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
            drawNiuWeatherIcon(c,true,condition,hour !in 6..17,light)
            c.restore()
        }
        if (value != null) text(c,value,cx+half-tw/2,cy,size,tw,
            if (light) 0xff0e263b.toInt() else Color.WHITE,true)
    }

    private fun media(c: Canvas, strip: UltraBox) {
        val w = strip.w
        val h = strip.h
        val ink = if (nightStrip) Color.WHITE else 0xff0e263b.toInt()
        val secondary = NiuTirePressureIcon.labelColor(!nightStrip)
        solid(if (nightStrip) 0xb8060f1b.toInt() else 0xb3f7fbff.toInt())
        c.drawRect(strip.x, strip.y, strip.x + w, strip.y + h, paint)
        val slot = UltraMediaSpeed.frame(strip, layout.footer != null)
        val original = factory
        if (original != null) {
            val zoom = if (options.proportion == UltraProportion.GOLDEN) 1f else 1.16f
            val sy = min(w/960f,h/102f)*zoom
            val tint = Paint(video).apply { colorFilter = PorterDuffColorFilter(ink, PorterDuff.Mode.SRC_IN) }
            fun segment(x: Int, end: Int, center: Int) {
                fun dest(v: Int) = (center+(v-center)*zoom)*w/960f
                c.drawBitmap(original,android.graphics.Rect(x,258,end,311),
                    RectF(dest(x),strip.cy-25.5f*sy,dest(end),strip.cy+27.5f*sy),tint)
            }
            segment(54,211,136); segment(226,309,268)
            segment(810,936,874)
            if (readings.speed != null) {
                // UltraCanvas rasterizes the 1920×720 theme at half resolution.
                val src = UltraMediaSpeed.source
                val speedSource = Rect((src.x / 2).toInt(), (src.y / 2).toInt(),
                    ((src.x + src.w) / 2).toInt(), ((src.y + src.h) / 2).toInt())
                c.drawBitmap(original, speedSource, RectF(slot.x, slot.y, slot.x + slot.w, slot.y + slot.h), tint)
            }
        } else {
            text(c,readings.range?.let { "$it km" } ?: "— km",w*.18f,strip.cy,h*.26f,w*.27f,ink,true)
            text(c,readings.charge?.let { "$it%" } ?: "—",w*.9f,strip.cy,h*.27f,w*.14f,ink,true)
        }
        if (original == null || readings.speed == null) {
            val speed = readings.speed?.toString() ?: "—"
            val scale = slot.w / UltraMediaSpeed.source.w
            text(c, speed, slot.cx, slot.cy, 90f * scale, 210f * scale, ink)
            val half = paint.measureText(speed) / 2
            text(c, "km/h", slot.cx + half + 50f * scale, slot.cy, 38f * scale, 100f * scale, secondary)
        }
        weather(c,w*.745f,strip.cy,min(w*.029f,h*.28f),!nightStrip)
        layout.footer?.let { pressure(c,it,!nightStrip) }
    }

    private fun gauge(c: Canvas, box: UltraBox, speed: Boolean) {
        c.save()
        c.translate(box.cx, box.cy)
        c.scale(box.w / 600f, box.h / 600f)
        val power = speed && options.showsPower
        val value = if (speed) readings.dialValue(options) else readings.charge
        val amount = ((value ?: 0) / (if (speed) options.dialScale.toFloat() else 100f)).coerceIn(0f, 1f)
        val number = when {
            power -> readings.powerText()
            value == null -> "—"
            speed -> value.toString()
            else -> (if (readings.lastKnown) "~" else "") + "$value%"
        }
        val unit = if (power) "kW" else if (speed) "km/h" else NiuLoc.tr("电量")
        factory?.let { scene ->
            // Cluster_Display is 1920×720. The native backend rasterizes at half scale.
            val left = if (options.style.single) 330 else if (speed) 15 else 645
            c.save()
            if (!speed) {
                // Ignore the obsolete standalone outside-temperature label in the corner.
                val visible = Path().apply {
                    addRect(-300f,-300f,300f,300f,Path.Direction.CW)
                    addRect(-300f,-300f,-236f,-285f,Path.Direction.CCW)
                    if (options.style == UltraStyle.MODULAR)
                        addRect(-272f,-68f,-192f,12f,Path.Direction.CCW)
                }
                c.clipPath(visible)
            }
            c.drawBitmap(scene, android.graphics.Rect(left, 15, left + 300, 315),
                RectF(-300f, -300f, 300f, 300f), video)
            c.restore()
            if (power) {
                text(c, number, 0f, -4f, 145f, 312f, bold = true)
                text(c, unit, 0f, 105f, 48f, 190f, 0xffc8cece.toInt())
            } else if (!speed) {
                // Like the iOS local compositor, only replace the tachometer readout.
                if (options.style == UltraStyle.MODULAR) {
                    text(c, number, 170f, -27f, 63f, 182f, bold = true)
                    weather(c,-170f,-27f,48f)
                } else {
                    chip(c,number,0f)
                    weather(c,0f,if (options.style == UltraStyle.CLASSIC) 94f else 102f,40f)
                }
            }
            c.restore()
            return
        }
        val small = if (speed) readings.range?.let { "$it km" } ?: "— km"
            else if (readings.rearC != null) "${readings.rearC}°C"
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
        val hasWeather = !speed && (readings.weather != null || readings.frontC != null)
        if (hasWeather && options.style != UltraStyle.MODULAR) weather(c,0f,94f,40f)
        when (options.style) {
            UltraStyle.CLASSIC -> {
                classic(c, amount, speed, accent)
                if (speed) {
                    text(c, number, 0f, -14f, 147f, 246f, bold = true)
                    text(c, unit, 0f, 92f, 39f, 165f, muted)
                } else {
                    chip(c, number, 0f)
                    if (!hasWeather) text(c, unit, 0f, 92f, 34f, 163f, muted)
                }
                text(c, small, 0f, 220f, 39f, 244f)
            }
            UltraStyle.RING, UltraStyle.SINGLE_RING -> {
                arc(c, 265f, 30f, 138f, 264f, 0xff24271d.toInt(), true)
                arc(c, 265f, 30f, 138f, amount * 264f, if (low) accent else 0xff838d69.toInt(), true)
                arc(c, 265f, 10f, 51f, 78f, 0xff384321.toInt(), true)
                val lower = if (power) ((readings.charge ?: 0) / 100f).coerceIn(0f,1f) else amount
                arc(c, 265f, 10f, 129f - lower * 78f, lower * 78f, accent, true)
                if (speed) text(c, number, 0f, -27f, 170f, 391f, bold = true)
                else chip(c, number, -22f)
                if (!hasWeather) text(c, unit, 0f, 92f, 43f, 262f, muted)
                text(c, small, 0f, 189f, 39f, 260f)
            }
            UltraStyle.BAND, UltraStyle.BAND_TICKS, UltraStyle.SINGLE_BAND, UltraStyle.SINGLE_TICKS -> {
                arc(c, 235f, 96f, 135f, 270f, 0xff2b2724.toInt())
                arc(c, 235f, 96f, 135f, amount * 270f, accent)
                if (options.style == UltraStyle.BAND_TICKS || options.style == UltraStyle.SINGLE_TICKS) {
                    for (n in 0..20) arc(c, 264f, 31f, 135f + n * 13.5f, 1.1f, Color.BLACK)
                }
                text(c, number, 0f, -29f, if (speed) 145f else 91f, 295f, bold = true)
                if (!hasWeather) text(c, unit, 0f, 83f, 40f, 211f, muted)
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
                if (hasWeather) weather(c,0f,144f,48f) else text(c, small, 0f, 144f, 49f, 410f)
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
