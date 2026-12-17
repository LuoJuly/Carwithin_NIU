package com.example.carwithin

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

internal object NiuDashboardRenderer {
    fun render(canvas: Canvas, width: Int, height: Int, stats: NiuRideStats, status: String) {
        val w = width.toFloat()
        val h = height.toFloat()
        val unit = min(w, h)
        canvas.drawColor(Color.rgb(6, 15, 24))
        val cyan = Color.rgb(64, 224, 255)
        val white = Color.rgb(245, 251, 255)
        val muted = Color.rgb(150, 177, 194)
        val warn = Color.rgb(255, 183, 77)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textAlign = Paint.Align.LEFT
        paint.color = cyan
        paint.textSize = unit * 0.075f
        canvas.drawText("骑行仪表", unit * 0.05f, unit * 0.12f, paint)
        paint.color = muted
        paint.typeface = Typeface.DEFAULT
        paint.textSize = unit * 0.05f
        canvas.drawText("真实 GPS 数据 · 不显示模拟值", unit * 0.05f, unit * 0.19f, paint)

        val hasFix = stats.hasRecentFix
        paint.color = white
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = unit * 0.42f
        val speedText = if (hasFix && stats.speedKmh != null) String.format(Locale.ROOT, "%.0f", stats.speedKmh) else "--"
        canvas.drawText(speedText, unit * 0.05f, unit * 0.62f, paint)
        paint.color = cyan
        paint.textSize = unit * 0.085f
        canvas.drawText("km/h", unit * 0.06f, unit * 0.71f, paint)

        val rightX = w * 0.56f
        paint.color = muted
        paint.typeface = Typeface.DEFAULT
        paint.textSize = unit * 0.062f
        canvas.drawText("行程里程", rightX, unit * 0.32f, paint)
        paint.color = white
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = unit * 0.16f
        val trip = if (hasFix) String.format(Locale.ROOT, "%.2f km", stats.tripMeters / 1000.0) else "-- km"
        canvas.drawText(trip, rightX, unit * 0.44f, paint)
        paint.color = muted
        paint.typeface = Typeface.DEFAULT
        paint.textSize = unit * 0.062f
        canvas.drawText("骑行时间", rightX, unit * 0.57f, paint)
        paint.color = cyan
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = unit * 0.14f
        val elapsed = if (hasFix) formatElapsed(stats.elapsedMs) else "--:--"
        canvas.drawText(elapsed, rightX, unit * 0.69f, paint)

        paint.typeface = Typeface.DEFAULT
        paint.textSize = unit * 0.065f
        paint.color = if (hasFix) muted else warn
        val line = if (hasFix) {
            val accuracy = stats.accuracyMeters?.let { " · 精度 ${it.toInt()} m" }.orEmpty()
            "定位有效$accuracy · 轨迹点 ${stats.pointsTracked}"
        } else {
            "等待有效 GPS 定位（最近 5 秒内、精度 ≤ ${NIU_FIX_MAX_ACCURACY_M.toInt()} m）"
        }
        canvas.drawText(fitText(line, paint, w - unit * 0.1f), unit * 0.05f, h - unit * 0.11f, paint)
        paint.color = muted
        paint.textSize = unit * 0.052f
        canvas.drawText(fitText(status, paint, w - unit * 0.1f), unit * 0.05f, h - unit * 0.04f, paint)
    }

    private fun formatElapsed(ms: Long): String {
        val totalSeconds = (ms / 1000L).coerceAtLeast(0L)
        val hours = totalSeconds / 3600L
        val minutes = (totalSeconds % 3600L) / 60L
        val seconds = totalSeconds % 60L
        return if (hours > 0) String.format(Locale.ROOT, "%d:%02d:%02d", hours, minutes, seconds)
        else String.format(Locale.ROOT, "%02d:%02d", minutes, seconds)
    }

    internal fun fitText(text: String, paint: Paint, maxWidth: Float): String {
        if (paint.measureText(text) <= maxWidth) return text
        var end = text.length
        while (end > 1 && paint.measureText(text.substring(0, end) + "…") > maxWidth) end--
        return text.substring(0, end) + "…"
    }
}

internal object NiuNavRenderer {
    internal fun modeBadgeText(mode: NiuRideVehicleMode): String = "模式：${mode.title}"

    internal fun routeTitleText(route: NiuRoute?): String = route?.label ?: "无路线"

    internal fun previewLabel(mode: NiuRideVehicleMode, route: NiuRoute?): String =
        "当前模式：${mode.title} · 路线：${route?.label ?: "无路线"}"

    fun render(
        canvas: Canvas,
        width: Int,
        height: Int,
        route: NiuRoute?,
        stats: NiuRideStats,
        headingDeg: Double?,
        status: String,
        vehicleMode: NiuRideVehicleMode? = null,
    ) {
        val mode = vehicleMode ?: route?.vehicleMode ?: NiuNavigationStore.state.value.vehicleMode
        val w = width.toFloat()
        val h = height.toFloat()
        val unit = min(w, h)
        canvas.drawColor(Color.rgb(8, 18, 29))
        val panelTop = h * 0.68f
        val mapBottom = panelTop - unit * 0.02f
        val follow = niuFollowRoute(route, stats.takeIf { it.hasRecentFix }?.position)
        val routePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            strokeWidth = max(4f, unit * 0.025f)
        }
        val traveledPaint = Paint(routePaint).apply { color = Color.rgb(64, 130, 165) }
        val remainingPaint = Paint(routePaint).apply { color = Color.rgb(66, 232, 176) }

        if (route != null && route.points.size >= 2) {
            val mapRect = RectF(w * 0.05f, unit * 0.16f, w * 0.95f, mapBottom)
            val transform = RouteTransform(route.points, mapRect)
            val fullPath = Path()
            route.points.forEachIndexed { index, point ->
                val x = transform.x(point)
                val y = transform.y(point)
                if (index == 0) fullPath.moveTo(x, y) else fullPath.lineTo(x, y)
            }
            canvas.drawPath(fullPath, traveledPaint)
            // Draw remaining geometry brighter from matched progress onward.
            if (follow != null) {
                val remainingPath = Path()
                var started = false
                if (follow.progressMeters >= 0.0 && follow.distanceFromRouteMeters <= route.totalMeters + 1000.0) {
                    remainingPath.moveTo(transform.x(follow.matchedPoint), transform.y(follow.matchedPoint))
                    started = true
                }
                for (i in route.points.indices) {
                    if (route.cumulativeMeters[i] >= follow.progressMeters - 0.5) {
                        val point = route.points[i]
                        if (!started) {
                            remainingPath.moveTo(transform.x(point), transform.y(point))
                            started = true
                        } else remainingPath.lineTo(transform.x(point), transform.y(point))
                    }
                }
                if (started) canvas.drawPath(remainingPath, remainingPaint)
            } else {
                canvas.drawPath(fullPath, remainingPaint)
            }
            // Start and destination markers.
            drawMarker(canvas, transform.x(route.points.first()), transform.y(route.points.first()), unit * 0.022f, Color.rgb(255, 255, 255))
            drawMarker(canvas, transform.x(route.points.last()), transform.y(route.points.last()), unit * 0.028f, Color.rgb(255, 92, 92))
            val markerPoint = follow?.matchedPoint ?: stats.takeIf { it.hasRecentFix }?.position
            if (markerPoint != null) {
                drawBikeMarker(canvas, transform.x(markerPoint), transform.y(markerPoint), unit * 0.042f, headingDeg ?: 0.0)
            }
        } else {
            drawMarker(canvas, w / 2f, mapBottom / 2f + unit * 0.04f, unit * 0.035f, Color.rgb(96, 130, 150))
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.rgb(170, 195, 210)
                textSize = unit * 0.07f
                textAlign = Paint.Align.CENTER
            }
            canvas.drawText(
                NiuDashboardRenderer.fitText(route?.label ?: "尚未规划路线", paint, w * 0.86f),
                w / 2f,
                mapBottom / 2f + unit * 0.16f,
                paint,
            )
        }

        // Top status strip.
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(64, 224, 255)
            typeface = Typeface.DEFAULT_BOLD
            textSize = unit * 0.065f
        }
        val speed = if (stats.hasRecentFix && stats.speedKmh != null) String.format(Locale.ROOT, "%.0f km/h", stats.speedKmh) else "-- km/h"
        canvas.drawText(speed, unit * 0.04f, unit * 0.075f, paint)
        paint.color = Color.rgb(64, 224, 255)
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = unit * 0.044f
        paint.textAlign = Paint.Align.RIGHT
        canvas.drawText(
            NiuDashboardRenderer.fitText(modeBadgeText(mode), paint, w * 0.46f),
            w - unit * 0.04f,
            unit * 0.075f,
            paint,
        )
        paint.textAlign = Paint.Align.LEFT
        paint.color = Color.rgb(235, 244, 250)
        paint.typeface = Typeface.DEFAULT
        paint.textSize = unit * 0.05f
        val routeTag = routeTitleText(route)
        canvas.drawText(
            NiuDashboardRenderer.fitText(routeTag, paint, w - unit * 0.08f),
            unit * 0.04f,
            unit * 0.125f,
            paint,
        )

        // Bottom panel; all positions are relative to the panel height so text stays inside output.
        val panelHeight = (h - panelTop).coerceAtLeast(1f)
        canvas.drawRect(0f, panelTop, w, h, Paint().apply { color = Color.rgb(13, 27, 41) })
        val left = unit * 0.04f
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = min(unit * 0.085f, panelHeight * 0.17f)
        val offRoute = follow?.offRoute == true
        when {
            offRoute -> paint.color = Color.rgb(255, 82, 82)
            route != null -> paint.color = Color.rgb(66, 232, 176)
            else -> paint.color = Color.rgb(255, 183, 77)
        }
        val cue = when {
            offRoute -> "已偏离路线，请回到规划路线"
            route == null -> "等待规划路线（可先进入导航设置）"
            follow == null -> "等待最近 5 秒内有效 GPS 定位"
            follow.nextInstruction != null -> follow.nextInstruction
            route.hasTurnInstructions -> "继续沿路线骑行"
            route.vehicleMode == null -> "沿 GPX 路线骑行（无转向提示）"
            else -> "沿规划路线骑行（无转向提示）"
        }
        canvas.drawText(NiuDashboardRenderer.fitText(cue, paint, w - left * 2), left, panelTop + panelHeight * 0.15f, paint)

        paint.typeface = Typeface.DEFAULT
        paint.color = Color.rgb(220, 235, 245)
        paint.textSize = min(unit * 0.06f, panelHeight * 0.12f)
        val remaining = follow?.let { formatDistance(it.remainingMeters) } ?: "--"
        val total = route?.let { formatDistance(it.totalMeters) } ?: "--"
        val progress = follow?.let { (it.progressFraction * 100).toInt() } ?: 0
        val stepRemaining = follow?.nextStepRemainingMeters?.let { " · 本段剩余 ${formatDistance(it)}" }.orEmpty()
        val duration = route?.durationSeconds?.let { " · 全程约 ${formatDuration(it)}" }.orEmpty()
        val statsLine = "剩余 $remaining / 全程 $total · 进度 $progress%$stepRemaining$duration"
        canvas.drawText(NiuDashboardRenderer.fitText(statsLine, paint, w - left * 2), left, panelTop + panelHeight * 0.31f, paint)

        // Progress bar.
        val barTop = panelTop + panelHeight * 0.38f
        val barHeight = max(4f, panelHeight * 0.06f)
        val barRect = RectF(left, barTop, w - left, barTop + barHeight)
        canvas.drawRoundRect(barRect, barHeight, barHeight, Paint().apply { color = Color.rgb(39, 63, 82) })
        if (follow != null && follow.progressFraction > 0f) {
            val progressRect = RectF(barRect.left, barRect.top, barRect.left + barRect.width() * follow.progressFraction, barRect.bottom)
            canvas.drawRoundRect(progressRect, barHeight, barHeight, Paint().apply { color = Color.rgb(66, 232, 176) })
        }

        paint.color = Color.rgb(150, 177, 194)
        paint.textSize = min(unit * 0.044f, panelHeight * 0.095f)
        val attribution = route?.attribution ?: "离线路线仅使用所选 GPX；在线路线规划需用户明确同意"
        canvas.drawText(NiuDashboardRenderer.fitText("${route?.mapLabel ?: "无底图"} · $attribution", paint, w - left * 2),
            left, panelTop + panelHeight * 0.58f, paint)
        val restriction = route?.restrictionNote?.takeIf { it.isNotBlank() }
        if (restriction != null) {
            paint.color = Color.rgb(255, 183, 77)
            canvas.drawText(
                NiuDashboardRenderer.fitText("限行提示：$restriction", paint, w - left * 2),
                left,
                panelTop + panelHeight * 0.69f,
                paint,
            )
        }
        paint.color = if (stats.hasRecentFix) Color.rgb(150, 177, 194) else Color.rgb(255, 183, 77)
        paint.textSize = min(unit * 0.044f, panelHeight * 0.095f)
        val gpsLine = if (stats.hasRecentFix) {
            val acc = stats.accuracyMeters?.let { "精度 ${it.toInt()} m · " }.orEmpty()
            "${acc}${status}"
        } else "等待有效 GPS：$status"
        canvas.drawText(NiuDashboardRenderer.fitText(gpsLine, paint, w - left * 2), left, panelTop + panelHeight * 0.84f, paint)
    }

    private fun formatDistance(meters: Double): String =
        if (meters >= 1000.0) String.format(Locale.ROOT, "%.1f km", meters / 1000.0)
        else String.format(Locale.ROOT, "%.0f m", meters)

    private fun formatDuration(seconds: Int): String {
        val safe = seconds.coerceAtLeast(0)
        return if (safe >= 3600) {
            String.format(Locale.ROOT, "%d 小时 %d 分钟", safe / 3600, (safe % 3600) / 60)
        } else {
            "${((safe + 59) / 60).coerceAtLeast(1)} 分钟"
        }
    }

    private fun drawMarker(canvas: Canvas, x: Float, y: Float, radius: Float, color: Int) {
        canvas.drawCircle(x, y, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color })
    }

    private fun drawBikeMarker(canvas: Canvas, x: Float, y: Float, radius: Float, headingDeg: Double) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(255, 224, 64) }
        canvas.drawCircle(x, y, radius, paint)
        val path = Path()
        val angle = Math.toRadians(headingDeg)
        val tipX = x + kotlin.math.sin(angle).toFloat() * radius * 1.7f
        val tipY = y - kotlin.math.cos(angle).toFloat() * radius * 1.7f
        val leftX = x + kotlin.math.sin(angle + 2.4).toFloat() * radius
        val leftY = y - kotlin.math.cos(angle + 2.4).toFloat() * radius
        val rightX = x + kotlin.math.sin(angle - 2.4).toFloat() * radius
        val rightY = y - kotlin.math.cos(angle - 2.4).toFloat() * radius
        path.moveTo(tipX, tipY)
        path.lineTo(leftX, leftY)
        path.lineTo(rightX, rightY)
        path.close()
        canvas.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(6, 15, 24) })
    }

    private fun niuRouteBounds(points: List<NiuGeoPoint>): FloatArray {
        var minLat = Double.MAX_VALUE
        var maxLat = -Double.MAX_VALUE
        var minLon = Double.MAX_VALUE
        var maxLon = -Double.MAX_VALUE
        for (p in points) {
            minLat = min(minLat, p.latitude)
            maxLat = max(maxLat, p.latitude)
            minLon = min(minLon, p.longitude)
            maxLon = max(maxLon, p.longitude)
        }
        return floatArrayOf(minLat.toFloat(), maxLat.toFloat(), minLon.toFloat(), maxLon.toFloat())
    }

    private class RouteTransform(points: List<NiuGeoPoint>, private val rect: RectF) {
        private val minLat: Double
        private val maxLat: Double
        private val minLon: Double
        private val maxLon: Double
        private val lonScale: Double
        private val scale: Double
        private val offsetX: Float
        private val offsetY: Float

        init {
            var loLat = Double.MAX_VALUE
            var hiLat = -Double.MAX_VALUE
            var loLon = Double.MAX_VALUE
            var hiLon = -Double.MAX_VALUE
            for (p in points) {
                loLat = min(loLat, p.latitude)
                hiLat = max(hiLat, p.latitude)
                loLon = min(loLon, p.longitude)
                hiLon = max(hiLon, p.longitude)
            }
            minLat = loLat
            maxLat = hiLat
            minLon = loLon
            maxLon = hiLon
            val midLat = (minLat + maxLat) / 2.0
            lonScale = kotlin.math.cos(Math.toRadians(midLat)).coerceAtLeast(0.05)
            val spanX = ((maxLon - minLon) * lonScale).coerceAtLeast(1e-7)
            val spanY = (maxLat - minLat).coerceAtLeast(1e-7)
            scale = min(rect.width() / spanX, rect.height() / spanY)
            val drawnW = spanX * scale
            val drawnH = spanY * scale
            offsetX = rect.left + ((rect.width() - drawnW) / 2.0).toFloat()
            offsetY = rect.top + ((rect.height() - drawnH) / 2.0).toFloat()
        }

        fun x(p: NiuGeoPoint): Float = (offsetX + ((p.longitude - minLon) * lonScale * scale)).toFloat()
        fun y(p: NiuGeoPoint): Float = (offsetY + ((maxLat - p.latitude) * scale)).toFloat()
    }
}
