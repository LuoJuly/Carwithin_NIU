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

internal data class NiuNavPalette(
    val mapBackground: Int,
    val card: Int,
    val cardBorder: Int,
    val cardShadow: Int,
    val textPrimary: Int,
    val textSecondary: Int,
    val accentTeal: Int,
    val routeCasing: Int,
    val routeBlue: Int,
    val riderFill: Int,
    val riderEdge: Int,
    val destination: Int,
    val start: Int,
    val warningBackground: Int,
    val warningText: Int,
    val dangerBackground: Int,
    val dangerText: Int,
    val routeAlternative: Int,
)

internal fun niuNavPalette(dark: Boolean): NiuNavPalette = if (dark) {
    NiuNavPalette(
        mapBackground = 0xFF070B12.toInt(),
        card = 0xFF101012.toInt(),
        cardBorder = 0xFF2A2D34.toInt(),
        cardShadow = 0x66000000,
        textPrimary = 0xFFF8FAFC.toInt(),
        textSecondary = 0xFFA8B3C2.toInt(),
        accentTeal = 0xFF2DD4BF.toInt(),
        routeCasing = 0xFFF8FAFC.toInt(),
        routeBlue = 0xFF2F80FF.toInt(),
        riderFill = 0xFF1F6FFF.toInt(),
        riderEdge = 0xFFFFFFFF.toInt(),
        destination = 0xFFEF4444.toInt(),
        start = 0xFF94A3B8.toInt(),
        warningBackground = 0xFF422F0A.toInt(),
        warningText = 0xFFFFD166.toInt(),
        dangerBackground = 0xFF451A1A.toInt(),
        dangerText = 0xFFFF8A8A.toInt(),
        routeAlternative = 0xFF8FA3B8.toInt(),
    )
} else {
    NiuNavPalette(
        mapBackground = 0xFFEEF3F8.toInt(),
        card = 0xFFFFFFFF.toInt(),
        cardBorder = 0xFFD8E0EA.toInt(),
        cardShadow = 0x26000000,
        textPrimary = 0xFF101012.toInt(),
        textSecondary = 0xFF5B6470.toInt(),
        accentTeal = 0xFF0D9488.toInt(),
        routeCasing = 0xFF0B1F3A.toInt(),
        routeBlue = 0xFF1769E0.toInt(),
        riderFill = 0xFF1F6FFF.toInt(),
        riderEdge = 0xFFFFFFFF.toInt(),
        destination = 0xFFDC2626.toInt(),
        start = 0xFF64748B.toInt(),
        warningBackground = 0xFFFFF3CD.toInt(),
        warningText = 0xFF7A4B00.toInt(),
        dangerBackground = 0xFFFEE2E2.toInt(),
        dangerText = 0xFFB91C1C.toInt(),
        routeAlternative = 0xFF7F93A8.toInt(),
    )
}

internal object NiuNavRenderer {
    internal fun modeBadgeText(mode: NiuRideVehicleMode): String = "模式：${mode.title}"

    internal fun routeTitleText(route: NiuRoute?): String = route?.label ?: "无路线"

    internal fun previewLabel(mode: NiuRideVehicleMode, route: NiuRoute?): String =
        "当前模式：${mode.title} · 路线：${route?.label ?: "无路线"}"

    internal fun attributionText(route: NiuRoute?, basemapDrawn: Boolean): String {
        if (basemapDrawn) {
            return if (route == null) "底图数据来自高德地图 Web 服务"
            else "底图与路线数据来自高德地图 Web 服务"
        }
        if (route == null) return "本地预览 · 需有效定位、自己的高德 Key 与在线同意后显示底图"
        val detail = route.attribution.replace("路线示意（无底图） · ", "").trim()
        return if (detail.isBlank()) "路线示意（无底图）" else "路线示意（无底图） · $detail"
    }

    internal fun routeMapSourceText(route: NiuRoute?, basemapReady: Boolean): String = when {
        route == null -> "路线示意（无底图）"
        route.vehicleMode == null -> "${route.mapLabel} · GPX 离线路线"
        basemapReady -> "高德地图底图 · 高德路线"
        else -> "${route.mapLabel} · 高德路线"
    }

    fun render(
        canvas: Canvas,
        width: Int,
        height: Int,
        route: NiuRoute?,
        stats: NiuRideStats,
        headingDeg: Double?,
        status: String,
        vehicleMode: NiuRideVehicleMode? = null,
        navigationActive: Boolean = false,
        darkTheme: Boolean = true,
        nowMs: Long = System.currentTimeMillis(),
        routeAlternatives: List<NiuRoute> = emptyList(),
        weather: NiuWeather? = null,
        basemap: NiuBasemapTile? = null,
        etaAverageSpeedKmh: Double? = null,
    ) {
        val w = width.coerceAtLeast(1).toFloat()
        val h = height.coerceAtLeast(1).toFloat()
        val s = max(w / 800f, h / 260f).coerceIn(0.5f, 3f)
        val palette = niuNavPalette(darkTheme)
        val position = stats.takeIf { it.hasRecentFix }?.position?.takeIf { it.isValid }
        val follow = niuFollowRoute(route, position)
        val alternatives = if (routeAlternatives.size > 1) routeAlternatives else emptyList()
        val basemapUsable = basemap != null && (
            if (route == null) {
                position != null && basemap.isFollowing && niuBasemapCovers(basemap, position, 0.02)
            } else {
                route.vehicleMode != null && basemap.isFollowing == navigationActive &&
                    (!navigationActive || (position != null && niuBasemapCovers(basemap, position, 0.02)))
            }
        )

        canvas.drawColor(palette.mapBackground)
        val basemapDrawn = drawMap(
            canvas, w, h, s, route, stats, headingDeg, status, position, follow, navigationActive, palette,
            alternatives, if (basemapUsable) basemap else null,
        )

        drawSpeedCard(canvas, w, h, s, stats, palette)
        drawNextCard(canvas, w, h, s, route, stats, follow, navigationActive, palette)
        val weatherBottom = drawWeather(canvas, w, h, s, weather, palette)
        drawWarning(canvas, w, h, s, route, stats, follow, navigationActive, palette, weatherBottom)
        drawProgressTrack(canvas, w, h, s, route, follow, palette)
        val etaReserve = min(w * 0.56f, 200f * s)
        drawAttribution(canvas, w, h, s, route, etaReserve, palette, basemapDrawn)
        drawEtaPill(canvas, w, h, s, route, follow, navigationActive, palette, nowMs, etaAverageSpeedKmh)
    }

    private fun drawMap(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute?,
        stats: NiuRideStats,
        headingDeg: Double?,
        status: String,
        position: NiuGeoPoint?,
        follow: NiuRouteFollow?,
        navigationActive: Boolean,
        palette: NiuNavPalette,
        alternatives: List<NiuRoute>,
        basemap: NiuBasemapTile?,
    ): Boolean {
        if (route == null || route.points.size < 2) {
            if (route == null && basemap != null && position != null) {
                drawPreRouteBasemap(canvas, w, h, s, stats, headingDeg, position, palette, basemap)
                return true
            }
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = palette.textSecondary
                textAlign = Paint.Align.CENTER
                textSize = 15f * s
                typeface = Typeface.DEFAULT_BOLD
            }
            val message = when {
                route != null -> route.label
                position != null -> "已定位 · 等待高德底图\n需自己的 Key 与在线同意"
                status.isNotBlank() && !status.startsWith("定位已停止") -> status
                else -> "尚未规划路线\n规划后显示路线，或允许定位后查看当前位置"
            }
            val lines = message.split('\n')
            val startY = h * 0.5f - (lines.size - 1) * 11f * s
            lines.forEachIndexed { index, line ->
                canvas.drawText(
                    NiuDashboardRenderer.fitText(line, paint, w * 0.82f),
                    w / 2f,
                    startY + index * 22f * s,
                    paint,
                )
            }
            if (position != null) drawRider(canvas, w / 2f, h * 0.68f, s, palette)
            return false
        }
        if (basemap != null && route.vehicleMode != null) {
            if (navigationActive && position != null) {
                drawActiveMapWithBasemap(canvas, w, h, s, route, stats, headingDeg, position, follow, palette, basemap)
                return true
            }
            if (!navigationActive) {
                drawOverviewBasemap(canvas, w, h, s, route, position, palette, alternatives, basemap)
                return true
            }
        }
        if (navigationActive && position != null) {
            drawActiveMap(canvas, w, h, s, route, stats, headingDeg, position, follow, palette)
        } else {
            drawOverviewMap(canvas, w, h, s, route, position, palette, alternatives)
        }
        return false
    }

    private fun drawPreRouteBasemap(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        stats: NiuRideStats,
        headingDeg: Double?,
        position: NiuGeoPoint,
        palette: NiuNavPalette,
        tile: NiuBasemapTile,
    ) {
        val heading = niuNavigationHeadingDeg(stats, headingDeg, null) ?: 0.0
        val posGcj = niuWgs84ToGcj02(position)
        val posW = niuProjectMercator(posGcj, tile.zoom)
        val centerW = niuProjectMercator(tile.centerGcj, tile.zoom)
        val centerX = w / 2f
        val centerY = h * 0.68f
        val dxWorld = centerW.x - posW.x
        val dyWorld = centerW.y - posW.y
        val mpp = niuMercatorMetersPerPixel(posGcj.latitude, tile.zoom)
        val k = niuBasemapFollowScale(
            width = w,
            height = h,
            tileWidthPx = tile.widthPx,
            tileHeightPx = tile.heightPx,
            metersPerPixel = mpp,
            desiredSpanMeters = niuBasemapDesiredSpanMeters(stats.speedKmh),
            dxWorldPx = dxWorld,
            dyWorldPx = dyWorld,
        )
        canvas.save()
        canvas.translate(centerX, centerY)
        canvas.rotate((-heading).toFloat())
        val imageRect = RectF(
            ((dxWorld - tile.widthPx / 2.0) * k).toFloat(),
            ((dyWorld - tile.heightPx / 2.0) * k).toFloat(),
            ((dxWorld + tile.widthPx / 2.0) * k).toFloat(),
            ((dyWorld + tile.heightPx / 2.0) * k).toFloat(),
        )
        canvas.drawBitmap(tile.bitmap, null, imageRect, Paint(Paint.FILTER_BITMAP_FLAG))
        if (palette.mapBackground == 0xFF070B12.toInt()) {
            canvas.drawRect(imageRect, Paint().apply { color = 0x66000000 })
        }
        canvas.restore()
        drawRider(canvas, centerX, centerY, s, palette)
    }

    private fun drawOverviewBasemap(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute,
        position: NiuGeoPoint?,
        palette: NiuNavPalette,
        alternatives: List<NiuRoute>,
        tile: NiuBasemapTile,
    ) {
        val worldCenter = niuProjectMercator(tile.centerGcj, tile.zoom)
        val scale = niuBasemapOverviewScale(w, h, tile.widthPx, tile.heightPx)
        val baseLeft = (w - tile.widthPx * scale) / 2f
        val baseTop = (h - tile.heightPx * scale) / 2f
        val dest = RectF(baseLeft, baseTop, baseLeft + tile.widthPx * scale, baseTop + tile.heightPx * scale)
        canvas.drawBitmap(tile.bitmap, null, dest, Paint(Paint.FILTER_BITMAP_FLAG))
        val worldLeft = worldCenter.x - tile.widthPx / 2.0
        val worldTop = worldCenter.y - tile.heightPx / 2.0
        if (palette.mapBackground == 0xFF070B12.toInt()) {
            canvas.drawRect(dest, Paint().apply { color = 0x66000000 })
        }
        fun project(p: NiuGeoPoint): Pair<Float, Float> {
            val wp = niuProjectMercator(niuWgs84ToGcj02(p), tile.zoom)
            return Pair(
                (baseLeft + (wp.x - worldLeft) * scale).toFloat(),
                (baseTop + (wp.y - worldTop) * scale).toFloat(),
            )
        }
        alternatives.forEach { alt ->
            if (alt !== route) drawRouteGeometryDashed(canvas, s, alt.points.map { project(it) }, palette)
        }
        val selectedPoints = route.points.map { project(it) }
        drawRouteGeometry(canvas, s, selectedPoints, palette)
        val start = selectedPoints.first()
        drawDot(canvas, start.first, start.second, 5f * s, palette.start, palette.riderEdge, 1.5f * s)
        val end = selectedPoints.last()
        drawDestination(canvas, end.first, end.second, s, palette)
        if (position != null) {
            val marker = project(position)
            drawRider(canvas, marker.first, marker.second, s, palette)
        }
    }

    private fun drawActiveMapWithBasemap(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute,
        stats: NiuRideStats,
        headingDeg: Double?,
        position: NiuGeoPoint,
        follow: NiuRouteFollow?,
        palette: NiuNavPalette,
        tile: NiuBasemapTile,
    ) {
        val heading = niuNavigationHeadingDeg(stats, headingDeg, follow) ?: 0.0
        val posGcj = niuWgs84ToGcj02(position)
        val posW = niuProjectMercator(posGcj, tile.zoom)
        val centerW = niuProjectMercator(tile.centerGcj, tile.zoom)
        val centerX = w / 2f
        val centerY = h * 0.68f
        val dxWorld = centerW.x - posW.x
        val dyWorld = centerW.y - posW.y
        val mpp = niuMercatorMetersPerPixel(posGcj.latitude, tile.zoom)
        val k = niuBasemapFollowScale(
            width = w,
            height = h,
            tileWidthPx = tile.widthPx,
            tileHeightPx = tile.heightPx,
            metersPerPixel = mpp,
            desiredSpanMeters = niuBasemapDesiredSpanMeters(stats.speedKmh),
            dxWorldPx = dxWorld,
            dyWorldPx = dyWorld,
        )
        canvas.save()
        canvas.translate(centerX, centerY)
        canvas.rotate((-heading).toFloat())
        val imageRect = RectF(
            ((dxWorld - tile.widthPx / 2.0) * k).toFloat(),
            ((dyWorld - tile.heightPx / 2.0) * k).toFloat(),
            ((dxWorld + tile.widthPx / 2.0) * k).toFloat(),
            ((dyWorld + tile.heightPx / 2.0) * k).toFloat(),
        )
        canvas.drawBitmap(tile.bitmap, null, imageRect, Paint(Paint.FILTER_BITMAP_FLAG))
        if (palette.mapBackground == 0xFF070B12.toInt()) {
            canvas.drawRect(imageRect, Paint().apply { color = 0x66000000 })
        }
        fun project(p: NiuGeoPoint): Pair<Float, Float> {
            val wp = niuProjectMercator(niuWgs84ToGcj02(p), tile.zoom)
            return Pair(
                ((wp.x - posW.x) * k).toFloat(),
                ((wp.y - posW.y) * k).toFloat(),
            )
        }
        val projected = route.points.map { project(it) }
        drawRouteGeometry(canvas, s, projected, palette)
        val dest = projected.last()
        drawDestination(canvas, dest.first, dest.second, s, palette)
        canvas.restore()
        drawRider(canvas, centerX, centerY, s, palette)
    }

    private fun drawOverviewMap(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute,
        position: NiuGeoPoint?,
        palette: NiuNavPalette,
        alternatives: List<NiuRoute>,
    ) {
        val origin = route.points.first()
        val allPoints = ArrayList<NiuGeoPoint>()
        allPoints.addAll(route.points)
        alternatives.forEach { alt -> if (alt !== route) allPoints.addAll(alt.points) }
        val offsets = allPoints.map { niuLocalOffsetMeters(origin, it) }
        var minE = Double.MAX_VALUE
        var maxE = -Double.MAX_VALUE
        var minN = Double.MAX_VALUE
        var maxN = -Double.MAX_VALUE
        for (p in offsets) {
            minE = min(minE, p.east); maxE = max(maxE, p.east)
            minN = min(minN, p.north); maxN = max(maxN, p.north)
        }
        val rect = RectF(w * 0.08f, h * 0.29f, w * 0.92f, h * 0.72f)
        val spanE = max(maxE - minE, 20.0)
        val spanN = max(maxN - minN, 20.0)
        val scale = min(rect.width() / spanE, rect.height() / spanN)
        val offsetX = rect.left + ((rect.width() - (maxE - minE) * scale) / 2.0).toFloat()
        val offsetY = rect.top + ((rect.height() - (maxN - minN) * scale) / 2.0).toFloat()
        fun project(p: NiuGeoPoint): Pair<Float, Float> {
            val local = niuLocalOffsetMeters(origin, p)
            return Pair(
                (offsetX + ((local.east - minE) * scale)).toFloat(),
                (offsetY + ((maxN - local.north) * scale)).toFloat(),
            )
        }
        // Fit the union of ALL alternatives; dashed muted paths first, selected blue on top.
        alternatives.forEach { alt ->
            if (alt !== route) drawRouteGeometryDashed(canvas, s, alt.points.map { project(it) }, palette)
        }
        drawRouteGeometry(canvas, s, route.points.map { project(it) }, palette)
        val start = project(route.points.first())
        drawDot(canvas, start.first, start.second, 5f * s, palette.start, palette.riderEdge, 1.5f * s)
        val dest = project(route.points.last())
        drawDestination(canvas, dest.first, dest.second, s, palette)
        if (position != null) {
            val marker = project(position)
            drawRider(canvas, marker.first, marker.second, s, palette)
        }
    }

    private fun drawRouteGeometryDashed(
        canvas: Canvas,
        s: Float,
        points: List<Pair<Float, Float>>,
        palette: NiuNavPalette,
    ) {
        if (points.size < 2) return
        val path = Path()
        points.forEachIndexed { index, pair ->
            if (index == 0) path.moveTo(pair.first, pair.second) else path.lineTo(pair.first, pair.second)
        }
        val dash = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.BUTT
            strokeJoin = Paint.Join.ROUND
            color = palette.routeAlternative
            strokeWidth = max(3f, 5.5f * s)
            pathEffect = android.graphics.DashPathEffect(floatArrayOf(11f * s, 8f * s), 0f)
        }
        canvas.drawPath(path, dash)
    }

    private fun drawActiveMap(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute,
        stats: NiuRideStats,
        headingDeg: Double?,
        position: NiuGeoPoint,
        follow: NiuRouteFollow?,
        palette: NiuNavPalette,
    ) {
        val heading = niuNavigationHeadingDeg(stats, headingDeg, follow) ?: 0.0
        val rad = Math.toRadians(heading)
        val sin = kotlin.math.sin(rad)
        val cos = kotlin.math.cos(rad)
        val centerX = w / 2f
        val centerY = h * 0.68f
        val pxPerMeter = h / NIU_NAV_VIEW_METERS
        fun project(p: NiuGeoPoint): Pair<Float, Float> {
            val local = niuLocalOffsetMeters(position, p)
            val forward = local.east * sin + local.north * cos
            val right = local.east * cos - local.north * sin
            return Pair(
                (centerX + right * pxPerMeter).toFloat(),
                (centerY - forward * pxPerMeter).toFloat(),
            )
        }
        val projected = route.points.map { project(it) }
        drawRouteGeometry(canvas, s, projected, palette)
        val dest = projected.last()
        drawDestination(canvas, dest.first, dest.second, s, palette)
        drawRider(canvas, centerX, centerY, s, palette)
    }

    private fun drawRouteGeometry(
        canvas: Canvas,
        s: Float,
        points: List<Pair<Float, Float>>,
        palette: NiuNavPalette,
    ) {
        if (points.size < 2) return
        val path = Path()
        points.forEachIndexed { index, pair ->
            if (index == 0) path.moveTo(pair.first, pair.second) else path.lineTo(pair.first, pair.second)
        }
        val casing = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
            color = palette.routeCasing
            strokeWidth = max(5f, 10f * s)
        }
        val core = Paint(casing).apply {
            color = palette.routeBlue
            strokeWidth = max(3f, 6f * s)
        }
        canvas.drawPath(path, casing)
        canvas.drawPath(path, core)
    }

    private fun drawRider(canvas: Canvas, x: Float, y: Float, s: Float, palette: NiuNavPalette) {
        val r = 11f * s
        val path = Path().apply {
            moveTo(x, y - r * 1.35f)
            lineTo(x + r * 0.92f, y + r * 0.9f)
            lineTo(x, y + r * 0.45f)
            lineTo(x - r * 0.92f, y + r * 0.9f)
            close()
        }
        canvas.drawPath(path, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.riderEdge })
        val inner = Path().apply {
            moveTo(x, y - r * 1.05f)
            lineTo(x + r * 0.68f, y + r * 0.72f)
            lineTo(x, y + r * 0.34f)
            lineTo(x - r * 0.68f, y + r * 0.72f)
            close()
        }
        canvas.drawPath(inner, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.riderFill })
    }

    private fun drawDestination(canvas: Canvas, x: Float, y: Float, s: Float, palette: NiuNavPalette) {
        val radius = 7f * s
        canvas.drawCircle(x, y, radius + 2.5f * s, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.riderEdge })
        canvas.drawCircle(x, y, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.destination })
    }

    private fun drawDot(canvas: Canvas, x: Float, y: Float, radius: Float, fill: Int, edge: Int, edgeWidth: Float) {
        canvas.drawCircle(x, y, radius + edgeWidth, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = edge })
        canvas.drawCircle(x, y, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = fill })
    }

    private fun drawCard(canvas: Canvas, rect: RectF, radius: Float, s: Float, palette: NiuNavPalette) {
        val shadow = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.cardShadow }
        canvas.drawRoundRect(RectF(rect.left, rect.top + 4f * s, rect.right, rect.bottom + 4f * s), radius, radius, shadow)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.card }
        canvas.drawRoundRect(rect, radius, radius, fill)
        val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            color = palette.cardBorder
            strokeWidth = max(1f, 1f * s)
        }
        canvas.drawRoundRect(rect, radius, radius, stroke)
    }

    private fun drawSpeedCard(canvas: Canvas, w: Float, h: Float, s: Float, stats: NiuRideStats, palette: NiuNavPalette) {
        val cx = 44f * s
        val cy = 44f * s
        val r = 32f * s
        canvas.drawCircle(cx, cy + 4f * s, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.cardShadow })
        canvas.drawCircle(cx, cy, r, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.card })
        canvas.drawCircle(cx, cy, r, Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            color = palette.cardBorder
            strokeWidth = max(1f, 1f * s)
        })
        val hasSpeed = stats.hasRecentFix && stats.speedKmh != null
        val speed = if (hasSpeed) String.format(Locale.ROOT, "%.0f", stats.speedKmh) else "--"
        val speedPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textPrimary
            typeface = Typeface.DEFAULT_BOLD
            textAlign = Paint.Align.CENTER
            textSize = 23f * s
        }
        while (speedPaint.measureText(speed) > 50f * s && speedPaint.textSize > 11f * s) speedPaint.textSize -= 1f * s
        canvas.drawText(speed, cx, cy + 7f * s, speedPaint)
        val unitPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textSecondary
            textAlign = Paint.Align.CENTER
            textSize = 9f * s
        }
        canvas.drawText("km/h", cx, cy + 20f * s, unitPaint)
    }

    private fun drawNextCard(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute?,
        stats: NiuRideStats,
        follow: NiuRouteFollow?,
        navigationActive: Boolean,
        palette: NiuNavPalette,
    ) {
        val left = 86f * s
        val top = 12f * s
        val rect = RectF(left, top, left + 198f * s, top + 58f * s)
        drawCard(canvas, rect, 14f * s, s, palette)
        val hasTurns = route?.hasTurnInstructions == true
        val staleActive = navigationActive && route != null && !stats.hasRecentFix
        val offRoute = follow?.offRoute == true
        val maneuver = if (route != null && hasTurns && !staleActive && !offRoute) follow?.nextManeuver else null
        val instruction = when {
            staleActive -> "定位过期，等待有效 GPS"
            offRoute -> "已偏离路线，请返回路线"
            follow?.nextInstruction != null -> follow.nextInstruction
            route == null -> "尚未规划路线"
            route.vehicleMode == null -> "沿 GPX 路线骑行（无转向提示）"
            !route.hasTurnInstructions -> "沿规划路线骑行（无转向提示）"
            else -> "沿路线骑行"
        }
        val distance = when {
            staleActive || offRoute -> "--"
            follow != null && follow.nextStepRemainingMeters != null && maneuver != null ->
                niuFormatDistance(follow.nextStepRemainingMeters)
            follow != null -> niuFormatDistance(follow.remainingMeters)
            route != null && !navigationActive -> niuFormatDistance(route.totalMeters)
            else -> "--"
        }
        val iconCx = left + 25f * s
        val iconCy = top + 29f * s
        if (route != null && hasTurns && maneuver != null && !staleActive) {
            drawManeuverArrow(canvas, iconCx, iconCy, s, maneuver, palette.accentTeal)
        } else if (route != null && !staleActive && !offRoute) {
            drawNeutralRouteIcon(canvas, iconCx, iconCy, s, palette.accentTeal)
        }
        val textLeft = left + 46f * s
        val textMax = 198f * s - 46f * s - 10f * s
        val distancePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textPrimary
            typeface = Typeface.DEFAULT_BOLD
            textSize = 19f * s
        }
        canvas.drawText(NiuDashboardRenderer.fitText(distance, distancePaint, textMax), textLeft, top + 27f * s, distancePaint)
        val instructionPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textSecondary
            textSize = 10.5f * s
        }
        canvas.drawText(
            NiuDashboardRenderer.fitText(instruction, instructionPaint, textMax),
            textLeft,
            top + 46f * s,
            instructionPaint,
        )
    }

    private fun drawManeuverArrow(canvas: Canvas, cx: Float, cy: Float, s: Float, maneuver: NiuManeuver, color: Int) {
        val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.STROKE
            strokeWidth = 3.2f * s
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
        val path = Path()
        fun arrowHead(x: Float, y: Float, dx: Float, dy: Float) {
            val len = kotlin.math.sqrt(dx * dx + dy * dy).coerceAtLeast(0.001f)
            val ux = dx / len
            val uy = dy / len
            val back = 6f * s
            val wing = 5f * s
            path.moveTo(x, y)
            path.lineTo(x - ux * back - uy * wing, y - uy * back + ux * wing)
            path.moveTo(x, y)
            path.lineTo(x - ux * back + uy * wing, y - uy * back - ux * wing)
        }
        when (maneuver) {
            NiuManeuver.STRAIGHT -> {
                path.moveTo(cx, cy + 12f * s); path.lineTo(cx, cy - 12f * s)
                canvas.drawPath(path, stroke)
                arrowHead(cx, cy - 12f * s, 0f, -1f)
                canvas.drawPath(path, stroke)
            }
            NiuManeuver.LEFT -> {
                path.moveTo(cx + 3f * s, cy + 12f * s); path.lineTo(cx + 3f * s, cy - 1f * s)
                path.quadTo(cx + 3f * s, cy - 9f * s, cx - 5f * s, cy - 9f * s)
                path.lineTo(cx - 10f * s, cy - 9f * s)
                canvas.drawPath(path, stroke)
                arrowHead(cx - 10f * s, cy - 9f * s, -1f, 0f)
                canvas.drawPath(path, stroke)
            }
            NiuManeuver.RIGHT -> {
                path.moveTo(cx - 3f * s, cy + 12f * s); path.lineTo(cx - 3f * s, cy - 1f * s)
                path.quadTo(cx - 3f * s, cy - 9f * s, cx + 5f * s, cy - 9f * s)
                path.lineTo(cx + 10f * s, cy - 9f * s)
                canvas.drawPath(path, stroke)
                arrowHead(cx + 10f * s, cy - 9f * s, 1f, 0f)
                canvas.drawPath(path, stroke)
            }
            NiuManeuver.UTURN -> {
                path.moveTo(cx + 5f * s, cy + 12f * s); path.lineTo(cx + 5f * s, cy - 3f * s)
                path.quadTo(cx + 5f * s, cy - 11f * s, cx - 1f * s, cy - 11f * s)
                path.quadTo(cx - 7f * s, cy - 11f * s, cx - 7f * s, cy - 3f * s)
                path.lineTo(cx - 7f * s, cy + 5f * s)
                canvas.drawPath(path, stroke)
                arrowHead(cx - 7f * s, cy + 5f * s, 0f, 1f)
                canvas.drawPath(path, stroke)
            }
            NiuManeuver.ARRIVE -> {
                canvas.drawCircle(cx, cy + 4f * s, 5f * s, fill)
                canvas.drawCircle(cx, cy + 4f * s, 1.6f * s, fill)
            }
        }
    }

    private fun drawNeutralRouteIcon(canvas: Canvas, cx: Float, cy: Float, s: Float, color: Int) {
        val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            style = Paint.Style.STROKE
            strokeWidth = 3f * s
            strokeCap = Paint.Cap.ROUND
        }
        canvas.drawCircle(cx, cy, 5.5f * s, stroke)
        canvas.drawCircle(cx, cy, 2f * s, Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color })
    }

    private fun drawWarning(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute?,
        stats: NiuRideStats,
        follow: NiuRouteFollow?,
        navigationActive: Boolean,
        palette: NiuNavPalette,
        weatherBottomY: Float,
    ) {
        val stale = navigationActive && route != null && !stats.hasRecentFix
        val offRoute = follow?.offRoute == true
        if (!stale && !offRoute) return
        val text = if (stale) "定位过期 · 等待有效 GPS" else "已偏离路线，请返回路线"
        val bg = if (stale) palette.warningBackground else palette.dangerBackground
        val fg = if (stale) palette.warningText else palette.dangerText
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = fg
            typeface = Typeface.DEFAULT_BOLD
            textSize = 10.5f * s
        }
        val maxTextWidth = min(w * 0.38f, 220f * s)
        val shown = NiuDashboardRenderer.fitText(text, paint, maxTextWidth)
        val width = paint.measureText(shown) + 20f * s
        val top = if (weatherBottomY > 0f) weatherBottomY + 4f * s else 12f * s
        val rect = RectF(w - 12f * s - width, top, w - 12f * s, top + 26f * s)
        drawCard(canvas, rect, 13f * s, s, palette)
        canvas.drawRoundRect(rect, 13f * s, 13f * s, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = bg })
        canvas.drawText(shown, rect.left + 10f * s, rect.top + 17f * s, paint)
    }

    private fun drawProgressTrack(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute?,
        follow: NiuRouteFollow?,
        palette: NiuNavPalette,
    ) {
        if (route == null) return
        val x = 24f * s
        val topY = 92f * s
        val bottomY = (h - 30f * s).coerceAtLeast(topY + 24f * s)
        val progress = follow?.progressFraction?.coerceIn(0f, 1f) ?: 0f
        val currentY = bottomY - (bottomY - topY) * progress
        val trackPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textSecondary
            strokeWidth = max(2f, 4f * s)
            strokeCap = Paint.Cap.ROUND
            alpha = 120
        }
        canvas.drawLine(x, topY, x, bottomY, trackPaint)
        canvas.drawCircle(x, topY, 3.5f * s, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.textSecondary })
        val donePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.accentTeal
            strokeWidth = max(2f, 4f * s)
            strokeCap = Paint.Cap.ROUND
        }
        if (currentY < bottomY) canvas.drawLine(x, bottomY, x, currentY, donePaint)
        val triangle = Path().apply {
            moveTo(x + 9f * s, currentY)
            lineTo(x + 2f * s, currentY - 4.5f * s)
            lineTo(x + 2f * s, currentY + 4.5f * s)
            close()
        }
        canvas.drawPath(triangle, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.accentTeal })
    }

    private fun drawEtaPill(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute?,
        follow: NiuRouteFollow?,
        navigationActive: Boolean,
        palette: NiuNavPalette,
        nowMs: Long,
        etaAverageSpeedKmh: Double?,
    ) {
        if (route == null) return
        val stale = navigationActive && follow == null
        val offRoute = navigationActive && follow?.offRoute == true
        if (stale || offRoute) return
        val duration = niuEffectiveDurationSeconds(
            route = route,
            navigationActive = navigationActive,
            follow = follow,
            movingAverageSpeedKmh = etaAverageSpeedKmh,
        )
        val useColumns = duration != null
        val valuePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textPrimary
            typeface = Typeface.DEFAULT_BOLD
            textSize = 13.5f * s
            textAlign = Paint.Align.CENTER
        }
        val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textSecondary
            textSize = 8.5f * s
            textAlign = Paint.Align.CENTER
        }
        if (useColumns) {
            val seconds = duration!!.coerceAtLeast(0)
            val arrival = niuEtaClock(nowMs, seconds)
            val minutes = ((seconds + 59) / 60).coerceAtLeast(if (seconds > 0) 1 else 0)
            val meters = if (navigationActive && follow != null) follow.remainingMeters else route.totalMeters
            val km = String.format(Locale.ROOT, "%.1f", meters.coerceAtLeast(0.0) / 1000.0)
            val colW = 46f * s
            val width = colW * 3f + 24f * s
            val height = 42f * s
            val rect = RectF(w - 12f * s - width, h - 12f * s - height, w - 12f * s, h - 12f * s)
            drawOpaquePill(canvas, rect, 16f * s, s, palette)
            val cols = listOf(Triple(arrival, "预计到达", 0), Triple(minutes.toString(), "分钟", 1), Triple(km, "公里", 2))
            cols.forEach { (value, label, index) ->
                val cx = rect.left + 12f * s + colW * index + colW / 2f
                canvas.drawText(value, cx, rect.top + 19f * s, valuePaint)
                canvas.drawText(label, cx, rect.top + 33f * s, labelPaint)
            }
        } else {
            val text = if (navigationActive && follow != null) {
                "剩余 ${niuFormatDistance(follow.remainingMeters)}"
            } else {
                "全程 ${niuFormatDistance(route.totalMeters)}"
            }
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = palette.textPrimary
                typeface = Typeface.DEFAULT_BOLD
                textSize = 11f * s
            }
            val shown = NiuDashboardRenderer.fitText(text, paint, w * 0.5f)
            val width = paint.measureText(shown) + 24f * s
            val rect = RectF(w - 12f * s - width, h - 12f * s - 34f * s, w - 12f * s, h - 12f * s)
            drawOpaquePill(canvas, rect, 17f * s, s, palette)
            canvas.drawText(shown, rect.left + 12f * s, rect.top + 21f * s, paint)
        }
    }

    private fun drawOpaquePill(canvas: Canvas, rect: RectF, radius: Float, s: Float, palette: NiuNavPalette) {
        val shadow = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.cardShadow }
        canvas.drawRoundRect(RectF(rect.left, rect.top + 4f * s, rect.right, rect.bottom + 4f * s), radius, radius, shadow)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.card; style = Paint.Style.FILL }
        canvas.drawRoundRect(rect, radius, radius, fill)
        val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.cardBorder
            style = Paint.Style.STROKE
            strokeWidth = max(1f, 1f * s)
        }
        canvas.drawRoundRect(rect, radius, radius, stroke)
    }

    private fun drawWeather(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        weather: NiuWeather?,
        palette: NiuNavPalette,
    ): Float {
        if (weather == null) return 0f
        val temp = weather.temperature.trim()
        val desc = weather.weather.trim()
        val label = when {
            temp.isNotEmpty() -> if (temp.endsWith("°") || temp.endsWith("°C") || temp.endsWith("℃")) temp else "${temp}°C"
            desc.isNotEmpty() -> desc
            else -> return 0f
        }
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textPrimary
            typeface = Typeface.DEFAULT_BOLD
            textSize = 11.5f * s
        }
        val shown = NiuDashboardRenderer.fitText(label, paint, 80f * s)
        val width = 26f * s + paint.measureText(shown) + 10f * s
        val right = w - 12f * s
        val left = right - width
        val nextCardRight = (86f + 198f) * s
        val top = if (left < nextCardRight + 8f * s) (12f + 58f + 8f) * s else 12f * s
        val height = 28f * s
        val rect = RectF(left, top, right, top + height)
        drawOpaquePill(canvas, rect, 14f * s, s, palette)
        val cx = rect.left + 14f * s
        val cy = rect.centerY()
        val iconPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.accentTeal
            style = Paint.Style.STROKE
            strokeWidth = max(1.2f, 1.8f * s)
            strokeCap = Paint.Cap.ROUND
        }
        val rainy = desc.contains("雨") || desc.contains("雪") || desc.contains("雷")
        val cloudy = desc.contains("云") || desc.contains("阴") || desc.contains("雾") || desc.contains("霾")
        if (rainy) {
            canvas.drawLine(cx - 4f * s, cy + 1f * s, cx - 3f * s, cy + 4f * s, iconPaint)
            canvas.drawLine(cx, cy + 1f * s, cx + 1f * s, cy + 4f * s, iconPaint)
            canvas.drawLine(cx + 4f * s, cy + 1f * s, cx + 5f * s, cy + 4f * s, iconPaint)
            canvas.drawCircle(cx, cy - 2f * s, 4f * s, iconPaint)
        } else if (cloudy) {
            canvas.drawCircle(cx - 2f * s, cy, 3f * s, iconPaint)
            canvas.drawCircle(cx + 2f * s, cy + 0.5f * s, 3.5f * s, iconPaint)
            canvas.drawLine(cx - 5f * s, cy + 3.5f * s, cx + 5f * s, cy + 3.5f * s, iconPaint)
        } else {
            canvas.drawCircle(cx, cy, 3f * s, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.accentTeal })
            for (i in 0 until 8) {
                val angle = Math.toRadians(i * 45.0)
                val dx = kotlin.math.cos(angle).toFloat()
                val dy = kotlin.math.sin(angle).toFloat()
                canvas.drawLine(cx + dx * 4.5f * s, cy + dy * 4.5f * s, cx + dx * 6f * s, cy + dy * 6f * s, iconPaint)
            }
        }
        canvas.drawText(shown, rect.left + 24f * s, rect.top + 18.5f * s, paint)
        return rect.bottom
    }

    private fun drawAttribution(
        canvas: Canvas,
        w: Float,
        h: Float,
        s: Float,
        route: NiuRoute?,
        etaReserve: Float,
        palette: NiuNavPalette,
        basemapDrawn: Boolean,
    ) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textSecondary
            textSize = 8.5f * s
        }
        val text = attributionText(route, basemapDrawn)
        val left = 42f * s
        val maxWidth = (w - etaReserve - 8f * s - left).coerceAtLeast(32f * s)
        canvas.drawText(NiuDashboardRenderer.fitText(text, paint, maxWidth), left, h - 36f * s, paint)
        val provider = niuMapProviderName(route) ?: if (basemapDrawn) "高德地图" else null
        if (provider == null) return
        val badgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = palette.textPrimary
            typeface = Typeface.DEFAULT_BOLD
            textSize = 10f * s
        }
        val badgeWidth = badgePaint.measureText(provider) + 16f * s
        val badgeHeight = 22f * s
        val badge = RectF(12f * s, h - 10f * s - badgeHeight, 12f * s + badgeWidth, h - 10f * s)
        drawOpaquePill(canvas, badge, 7f * s, s, palette)
        canvas.drawText(provider, badge.left + 8f * s, badge.bottom - 7f * s, badgePaint)
    }
}
