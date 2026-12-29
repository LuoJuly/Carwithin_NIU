package com.example.carwithin

import android.graphics.*
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.atan2
import kotlin.math.hypot

/** Android software Canvas backend for the native scene tree in UltraBridge.cpp. */
internal class UltraCanvas {
    private val images = HashMap<Int, Bitmap>()
    private var decodedBytes = 0L
    private lateinit var data: ByteBuffer
    private val matrix = Matrix()
    private val affine = floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
    private val paint = Paint()
    private fun i() = data.int
    private fun f() = data.float

    fun draw(bytes: ByteArray): Bitmap {
        data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        val image = Bitmap.createBitmap(960, 360, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(image)
        canvas.scale(.5f, .5f)
        layer(canvas, 0)
        check(!data.hasRemaining())
        return image
    }

    private fun brush(color: Int, antialias: Boolean = true): Paint {
        paint.reset()
        paint.isAntiAlias = antialias
        paint.color = color
        return paint
    }

    private fun layer(canvas: Canvas, depth: Int) {
        if (i() == 0) return
        val save = canvas.save()
        repeat(6) { affine[it] = f() }
        matrix.setValues(affine)
        canvas.concat(matrix)
        val x = f()
        val y = f()
        val box = RectF(x, y, x + f(), y + f())
        val radius = f()
        val alpha = f()
        val blend = modes.getOrElse(i()) { PorterDuff.Mode.SRC_OVER }
        val flags = i()
        val aa = flags and 4 != 0
        if (flags and 1 != 0) {
            if (radius > 0) canvas.clipPath(Path().apply { addRoundRect(box, radius, radius, Path.Direction.CW) })
            else canvas.clipRect(box)
        }
        if (flags and 2 != 0 || alpha < 1f || blend != PorterDuff.Mode.SRC_OVER) {
            brush(Color.WHITE).alpha = (255 * alpha).toInt().coerceIn(0, 255)
            if (blend != PorterDuff.Mode.SRC_OVER) paint.xfermode = PorterDuffXfermode(blend)
            canvas.saveLayer(null, paint)
        }
        val background = i()
        if (background ushr 24 != 0 && !(depth <= 2 && box.width() >= 1920 && box.height() >= 720))
            canvas.drawRoundRect(box, radius, radius, brush(background, aa))
        val segments = i()
        if (segments > 0) shape(canvas, segments, aa)
        val stops = i()
        if (stops > 0) gradient(canvas, stops, box, radius)
        val id = i()
        if (id != 0) image(canvas, id, box)
        repeat(i()) { layer(canvas, depth + 1) }
        val border = i()
        val width = f()
        if (width > 0 && border ushr 24 != 0) {
            brush(border, aa).style = Paint.Style.STROKE
            paint.strokeWidth = width
            box.inset(width / 2, width / 2)
            canvas.drawRoundRect(box, radius, radius, paint)
        }
        if (i() != 0) {
            brush(Color.WHITE).xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN)
            canvas.saveLayer(null, paint)
            layer(canvas, depth + 1)
            canvas.restore()
        }
        canvas.restoreToCount(save)
    }

    private fun shape(canvas: Canvas, count: Int, aa: Boolean) {
        val fill = i()
        val stroke = i()
        val width = f()
        val start = f()
        val end = f()
        val path = Path()
        if (i() == 1) path.fillType = Path.FillType.EVEN_ODD
        val cap = Paint.Cap.values()[i()]
        val join = Paint.Join.values()[i()]
        repeat(count) {
            val type = i()
            val x = f()
            val y = f()
            val u = f()
            val v = f()
            val a = f()
            val b = f()
            val r = f()
            val from = Math.toDegrees(f().toDouble()).toFloat()
            val to = Math.toDegrees(f().toDouble()).toFloat()
            val clockwise = i() != 0
            when (type) {
                0 -> path.moveTo(x, y)
                1 -> path.lineTo(x, y)
                2 -> path.quadTo(u, v, x, y)
                3 -> path.cubicTo(u, v, a, b, x, y)
                4 -> {
                    var sweep = to - from
                    if (clockwise && sweep < 0) sweep += 360f
                    if (!clockwise && sweep > 0) sweep -= 360f
                    val circle = RectF(x-r, y-r, x+r, y+r)
                    if (kotlin.math.abs(sweep) >= 359.999f) {
                        path.arcTo(circle, from, sweep/2, false)
                        path.arcTo(circle, from + sweep/2, sweep/2, false)
                    } else path.arcTo(circle, from, sweep, false)
                }
                5 -> path.addOval(x, y, x + u, y + v, Path.Direction.CW)
                6 -> path.close()
            }
        }
        if (fill ushr 24 != 0) canvas.drawPath(path, brush(fill, aa))
        if (stroke ushr 24 == 0 || width <= 0 || end <= start) return
        brush(stroke, aa).style = Paint.Style.STROKE
        paint.strokeWidth = width
        paint.strokeCap = cap
        paint.strokeJoin = join
        if (start <= 0 && end >= 1) canvas.drawPath(path, paint)
        else {
            val measure = PathMeasure(path, false)
            val trimmed = Path()
            do {
                measure.getSegment(start * measure.length, end * measure.length, trimmed, true)
            } while (measure.nextContour())
            canvas.drawPath(trimmed, paint)
        }
    }

    private fun gradient(canvas: Canvas, count: Int, box: RectF, radius: Float) {
        val kind = i()
        val x = box.left + box.width() * f()
        val y = box.top + box.height() * f()
        val u = box.left + box.width() * f()
        val v = box.top + box.height() * f()
        val colors = IntArray(count)
        val stops = FloatArray(count)
        repeat(count) { colors[it] = i(); stops[it] = f().coerceIn(0f, 1f) }
        if (box.isEmpty) return
        brush(colors[0])
        if (count > 1 && (u != x || v != y)) paint.shader = when (kind) {
            0 -> LinearGradient(x, y, u, v, colors, stops, Shader.TileMode.CLAMP)
            1 -> RadialGradient(x, y, hypot(u-x, v-y), colors, stops, Shader.TileMode.CLAMP)
            else -> SweepGradient(x, y, colors, stops).apply {
                matrix.setScale(1f, -1f, x, y)
                matrix.postRotate(Math.toDegrees(atan2(v-y, u-x).toDouble()).toFloat(), x, y)
                setLocalMatrix(matrix)
            }
        }
        canvas.drawRoundRect(box, radius, radius, paint)
    }

    private fun image(canvas: Canvas, id: Int, box: RectF) {
        val length = i()
        if (length > 0) {
            val bitmap = checkNotNull(BitmapFactory.decodeByteArray(data.array(), data.position(), length))
            data.position(data.position() + length)
            decodedBytes += bitmap.allocationByteCount
            check(decodedBytes <= 64L * 1024 * 1024)
            images[id] = bitmap
        }
        val bitmap = images.getValue(id)
        val tint = i()
        val rpm = i() != 0
        canvas.save()
        if (rpm) {
            canvas.clipOutRect(box.left, box.top + box.height() * 414/600,
                box.left + box.width() * 104/600, box.bottom)
        }
        brush(Color.WHITE).isFilterBitmap = true
        if (tint != Color.WHITE) paint.colorFilter = PorterDuffColorFilter(tint, PorterDuff.Mode.SRC_IN)
        canvas.drawBitmap(bitmap, null, box, paint)
        canvas.restore()
    }

    private companion object {
        val modes = arrayOf(PorterDuff.Mode.SRC_OVER, PorterDuff.Mode.SRC, PorterDuff.Mode.CLEAR,
                PorterDuff.Mode.SRC_IN, PorterDuff.Mode.SRC_OUT, PorterDuff.Mode.SRC_ATOP,
                PorterDuff.Mode.DST_OVER, PorterDuff.Mode.DST_IN, PorterDuff.Mode.DST_OUT,
                PorterDuff.Mode.DST_ATOP, PorterDuff.Mode.ADD, PorterDuff.Mode.XOR, PorterDuff.Mode.SCREEN,
                PorterDuff.Mode.XOR, PorterDuff.Mode.LIGHTEN, PorterDuff.Mode.DARKEN,
                PorterDuff.Mode.XOR, PorterDuff.Mode.XOR, PorterDuff.Mode.DST_IN)
    }
}
