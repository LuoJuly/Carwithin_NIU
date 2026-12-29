package com.example.carwithin

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.Locale
import kotlin.math.min
import kotlin.math.roundToInt

internal enum class UltraStyle(val title: String, val layoutId: String, val palette: String, val single: Boolean = false) {
    CLASSIC("经典仪表", "6C45CC47-EC01-527A-B40D-1316AA9C936F", "custom"),
    RING("双表盘 · 圆环", "8BC9ABB1-CB20-595E-92BF-D8F099BF3515", "green"),
    MODULAR("模块仪表", "0D38B526-1271-575D-8A92-393A86B718F9", "blue"),
    BAND_TICKS("双表盘 · 刻度", "1B0484EC-1933-524D-80F8-2FC1FC7B4B2D", "orange"),
    BAND("双表盘 · 光带", "1B54747B-5609-52E0-A1DD-9CC8EF0B11BE", "starlight"),
    MEDIA("地图与媒体", "DB7C6944-5DFF-58DF-94E9-91006781FA93", "vibrant"),
    SINGLE_RING("单表盘 · 圆环", "12F8041E-F089-54D5-ABD2-68C6975A5AA5", "green", true),
    SINGLE_TICKS("单表盘 · 刻度", "572441BE-CD84-5A8A-926F-C0B1BF4BC472", "orange", true),
    SINGLE_BAND("单表盘 · 光带", "D1040B8C-C916-5F45-9C76-B0460DD5CB19", "starlight", true);

    val colors: List<String> get() = when (this) {
        CLASSIC, MEDIA -> listOf(palette)
        MODULAR -> bandColors + "multicolor"
        else -> bandColors
    }

    companion object {
        private val bandColors = listOf("blue", "green", "midnight", "orange", "red", "rose", "starlight", "yellow")
        val scales = listOf(40, 60, 80, 100, 120, 300)
    }
}

internal data class UltraOptions(
    val enabled: Boolean = false,
    val style: UltraStyle = UltraStyle.CLASSIC,
    val mapMode: UltraMapMode = UltraMapMode.AUTO,
    val pressure: Boolean = false,
    val archive: UltraArchive? = null,
    val color: String? = null,
    val scale: Int = 80,
    val quality: UltraQuality = UltraQuality.HD,
    val menuPercent: Int = 14,
) {
    val fill get() = mapMode == UltraMapMode.FILL
    val palette get() = color?.takeIf { it in style.colors } ?: style.palette
    val title get() = if (enabled) "CarLife Ultra" else "普通 CarLife"
    val available get() = archive?.styles ?: UltraStyle.entries.filterNot { it.single }

    fun select(pack: UltraArchive) = copy(archive = pack, style = when {
        style in pack.styles -> style
        style == UltraStyle.SINGLE_BAND -> UltraStyle.BAND
        style == UltraStyle.SINGLE_TICKS -> UltraStyle.BAND_TICKS
        else -> UltraStyle.RING
    })

    fun save(context: Context) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
            .putBoolean("enabled", enabled).putString("theme", style.name)
            .putString("archive", archive?.sha)
            .putString("palette", palette).putInt("scale", scale)
            .putString("mapMode", mapMode.name).putString("quality", quality.name)
            .putInt("menuPercent", menuPercent).putBoolean("pressure", pressure).apply()
    }

    companion object {
        private const val FILE = "niu_carlife_ultra"
        fun load(context: Context): UltraOptions {
            val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            val theme = prefs.getString("theme", null)
            val archive = UltraThemes.supported.find { it.sha == prefs.getString("archive", null) }
            return UltraOptions(
                prefs.getBoolean("enabled", false),
                UltraStyle.entries.firstOrNull { it.name == theme && (!it.single || archive?.includesSingle == true) }
                    ?: UltraStyle.CLASSIC,
                UltraMapMode.entries.find { it.name == prefs.getString("mapMode", null) }
                    ?: if (prefs.getBoolean("fill", false)) UltraMapMode.FILL else UltraMapMode.AUTO,
                prefs.getBoolean("pressure", false), archive,
                prefs.getString("palette", null), prefs.getInt("scale", 80).takeIf { it in UltraStyle.scales } ?: 80,
                UltraQuality.entries.find { it.name == prefs.getString("quality", null) } ?: UltraQuality.HD,
                prefs.getInt("menuPercent", 14).coerceIn(4, 28),
            )
        }
    }
}

internal data class UltraReadings(
    val speed: Int? = null,
    val charge: Int? = null,
    val lastKnown: Boolean = false,
    val range: Int? = null,
    val pressure: String? = null,
) {
    companion object {
        fun from(stats: NiuRideStats, values: NiuDashValues, showPressure: Boolean): UltraReadings {
            fun tire(bar: Double?, historical: Boolean): String =
                if (bar == null || !bar.isFinite() || bar < 0) "—"
                else (if (historical) "~" else "") + String.format(Locale.ROOT, "%.2f", bar)
            return UltraReadings(
                stats.speedKmh?.takeIf { stats.hasRecentFix && it.isFinite() && it >= 0 }?.roundToInt(),
                values.soc?.takeIf { it in 0..100 }, values.socIsLastKnown,
                values.rangeKm?.takeIf { it >= 0 },
                if (!showPressure) null else NiuLoc.template("前轮 {1}   后轮 {2} bar",
                    tire(values.frontPressureBar, values.frontWheelHistorical),
                    tire(values.backPressureBar, values.backWheelHistorical)),
            )
        }
    }
}

internal data class UltraBox(val x: Float, val y: Float, val w: Float, val h: Float) {
    val cx get() = x + w / 2
    val cy get() = y + h / 2

    fun place(sourceW: Int, sourceH: Int, fill: Boolean): UltraBox {
        val sx = w / sourceW
        val sy = h / sourceH
        val scale = if (fill) maxOf(sx, sy) else min(sx, sy)
        val dw = sourceW * scale
        val dh = sourceH * scale
        return UltraBox(cx - dw / 2, cy - dh / 2, dw, dh)
    }
}

internal data class UltraLayout(
    val left: UltraBox, val map: UltraBox, val right: UltraBox, val footer: UltraBox?,
    val twinScale: Float? = null,
)

// Keep the gauges circular in logical pixels. Narrow BLE panels need two rows.
internal fun ultraLayout(w: Float, h: Float, pressure: Boolean, style: UltraStyle = UltraStyle.CLASSIC): UltraLayout {
    if (!style.single && style != UltraStyle.MEDIA && w >= h * 1.5f) {
        // Fit the entire iOS Cluster_Display scene once. The 600-square crops include
        // artwork padding (also for Modular). Pressure uses the reserved space below.
        val scale = min(w / 1920f, h / 720f)
        val dx = (w - 1920f * scale) / 2
        val dy = (h - 720f * scale) / 2
        fun zone(x: Float, y: Float, height: Float) =
            UltraBox(dx + x * scale, dy + y * scale, 600f * scale, height * scale)
        return UltraLayout(
            left = zone(30f, 30f, 600f),
            map = zone(660f, 120f, 480f),
            right = zone(1290f, 30f, 600f),
            footer = if (pressure) zone(660f, 638f, 74f) else null,
            twinScale = scale,
        )
    }
    val footerH = if (pressure) min(h * .105f, w * .069f) else 0f
    val body = h - footerH
    if (style == UltraStyle.MEDIA) {
        val mapH = body * 516 / 720
        val strip = UltraBox(0f, mapH, w, body - mapH)
        return UltraLayout(strip, UltraBox(0f, 0f, w, mapH), strip,
            if (pressure) UltraBox(0f, body, w, footerH) else null)
    }
    if (style.single) {
        val gap = min(w * .016f, h * .04f)
        val narrow = w < body * 1.25f
        val d = if (narrow) min(w * .78f, body * .43f) else min(w * .39f, body * .92f)
        val dial = if (narrow) UltraBox((w - d) / 2, body - d - gap, d, d)
            else UltraBox(gap, (body - d) / 2, d, d)
        val map = if (narrow) UltraBox(gap, gap, w - gap * 2, dial.y - gap * 2)
            else UltraBox(d + gap * 2, gap, w - d - gap * 3, body - gap * 2)
        return UltraLayout(dial, map, dial, if (pressure) UltraBox(0f, body, w, footerH) else null)
    }
    val d = min(w * .46f, body * .44f)
    val gap = min(w * .016f, h * .04f)
    val dialY = body - d - gap
    val left = UltraBox(w * .25f - d / 2, dialY, d, d)
    val right = left.copy(x = w - left.x - d)
    val map = UltraBox(gap, gap, w - 2 * gap, dialY - 2 * gap)
    val footer = if (pressure) UltraBox(gap, body, map.w, footerH) else null
    return UltraLayout(left, map, right, footer)
}

/** Same lifetime as the user's CarLife run, including video renegotiations. */
internal class NiuUltraSession(
    private val context: Context,
    private val preview: VideoPreview,
    private val stop: () -> Unit,
) {
    private var poll: Job? = null
    private var factoryJob: Job? = null
    @Volatile private var latest = UltraReadings()
    val status = MutableStateFlow("自绘回退")
    private var location = false
    @Volatile var options = UltraOptions()
        private set
    private val renderer = UltraRenderer()

    fun start(initial: UltraOptions) {
        options = initial
        preview.setUltra(renderer, initial)
        location = NiuRideTracker.hasPermission(context) && NiuRideLocationService.start(context)
        if (location) {
            NiuRideLocationService.stopRequest = stop
            NiuRideTracker.setProjection(context, true)
        }
        poll = CoroutineScope(Dispatchers.Default).launch {
            while (isActive) {
                val current = options
                val stats = if (location && NiuRideTracker.hasPermission(context))
                    NiuRideTracker.stats.value else NiuRideStats()
                val readings = runCatching {
                    val saved = NiuDashPrefs.load(context)
                    val data = NiuDashData.read(context, stats, saved.copy(
                        mask = NIU_DASH_MASK_SOC or NIU_DASH_MASK_RANGE,
                        wheelPressure = current.pressure, wheelTemperature = false,
                    ))
                    UltraReadings.from(stats, data, current.pressure)
                }.getOrElse { UltraReadings.from(stats, NiuDashValues(), current.pressure) }
                if (isActive) {
                    latest = readings
                    preview.updateUltra(renderer, current, readings)
                }
                delay(500)
            }
        }
        loadTheme()
    }

    fun change(next: UltraOptions) {
        val changed = options.style != next.style || options.archive != next.archive ||
            options.palette != next.palette || options.scale != next.scale
        options = next
        preview.setUltra(renderer, next)
        if (changed) loadTheme()
    }

    fun loadTheme() {
        factoryJob?.cancel()
        val selection = options
        val style = selection.style
        val file = selection.archive?.file(context)
        if (file == null || !file.isFile) {
            status.value = "自绘回退"
            return
        }
        status.value = "正在加载原厂主题"
        factoryJob = CoroutineScope(Dispatchers.Default).launch {
            try {
                UltraFactory.load(file, selection).use { vm ->
                    var last: UltraReadings? = null
                    var animate = 0
                    while (isActive) {
                        val values = latest
                        if (values != last) animate = 8
                        last = values
                        val frame = vm.tick(values)
                        if (frame != null && isActive) {
                            preview.publishFactory(renderer, style, frame)
                            status.value = "原厂主题 · Luau"
                        }
                        delay(if (animate-- > 0 || frame == null) 85L else 500L)
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                if (isActive) {
                    preview.publishFactory(renderer, style, null)
                    status.value = "原厂主题加载失败，已使用自绘表盘"
                }
            }
        }
    }

    fun close() {
        factoryJob?.cancel()
        poll?.cancel()
        preview.setUltra(null, UltraOptions())
        if (location) {
            NiuRideLocationService.stopRequest = null
            NiuRideLocationService.stop(context)
            NiuRideTracker.setProjection(context, false)
        }
    }
}
