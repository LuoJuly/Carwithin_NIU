package com.example.carwithin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.collect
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

internal enum class UltraProportion(val label: String) {
    LARGE("大字均衡"), GOLDEN("黄金比例")
}

internal enum class UltraOutput(val title: String) {
    MAIN("主屏"), CLUSTER("仪表屏")
}

internal data class UltraOptions(
    val enabled: Boolean = false,
    val style: UltraStyle = UltraStyle.CLASSIC,
    val mapMode: UltraMapMode = UltraMapMode.AUTO,
    val pressure: Boolean = false,
    val archive: UltraArchive? = null,
    val color: String? = null,
    val scale: Int = 80,
    val quality: UltraQuality = UltraQuality.SMOOTH,
    val menuPercent: Int = 0,
    val barLayout: UltraBarLayout = UltraBarLayout.SIDE,
    val lastDock: UltraMapMode? = null,
    val proportion: UltraProportion = UltraProportion.GOLDEN,
    val phoneCluster: Boolean = false,
    val vehicle: UltraOutput = UltraOutput.CLUSTER,
    val music: Boolean = false,
    val singlePower: Boolean = false,
    val powerLimit: Int = 2000,
    val independentMap: Boolean = false,
    val mapOnly: Boolean = false,
) {
    val fullMap get() = mapOnly || style == UltraStyle.MEDIA
    val showMusic get() = music && !mapOnly

    fun layout(w: Float, h: Float): UltraLayout {
        if (!mapOnly) return ultraLayout(w, h, pressure, style, proportion)
        val empty = UltraBox(0f, 0f, 0f, 0f)
        return UltraLayout(empty, UltraBox(0f, 0f, w, h), empty, null)
    }

    fun withMapSource(independent: Boolean) = copy(independentMap = independent, music = false)

    val standaloneMap get() = enabled && independentMap
    fun projectionSource() = if (standaloneMap) NiuWifiSourceMode.NAVIGATION else NiuWifiSourceMode.CARLIFE
    fun onProjectionSelected(mode: NiuWifiSourceMode) =
        if (mode == NiuWifiSourceMode.CARLIFE && independentMap) withMapSource(false) else this

    val showsPower get() = style.single && singlePower
    val dialScale get() = if (showsPower) 100 else scale
    fun sameScene(other: UltraOptions) = style == other.style && archive == other.archive &&
        palette == other.palette && dialScale == other.dialScale && showsPower == other.showsPower &&
        (!showsPower || powerLimit == other.powerLimit)
    // Keep the negotiated CarLife stream for local composition changes.
    fun changesVideoRequest(next: UltraOptions) = enabled != next.enabled ||
        independentMap != next.independentMap || mapMode != next.mapMode ||
        barLayout != next.barLayout || quality != next.quality || menuPercent != next.menuPercent

    fun withSceneOf(visible: UltraOptions) = copy(style = visible.style, archive = visible.archive,
        color = visible.color, scale = visible.scale, singlePower = visible.singlePower, powerLimit = visible.powerLimit)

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
            .putBoolean("phoneCluster", phoneCluster).putString("vehicle", vehicle.name).putBoolean("music", music)
            .putString("barLayout", barLayout.name).putString("proportion", proportion.name)
            .putBoolean("independentMap", independentMap).putBoolean("mapOnly", mapOnly)
            .putBoolean("singlePower", singlePower).putInt("powerLimit", powerLimit)
            .putInt("menuPercent", menuPercent).putBoolean("pressure", pressure).apply()
    }

    companion object {
        private const val FILE = "niu_carlife_ultra"
        val powerLimits = listOf(1200, 2000, 3000)
        fun load(context: Context): UltraOptions {
            val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            val theme = prefs.getString("theme", null)
            val archive = UltraThemes.supported.find { it.sha == prefs.getString("archive", null) }
            val mode = UltraMapMode.entries.find { it.name == prefs.getString("mapMode", null) }
                ?: if (prefs.getBoolean("fill", false)) UltraMapMode.FILL else UltraMapMode.AUTO
            // Previous versions saved an unused 14% even in automatic mode.
            val percent = if (mode.manual || prefs.contains("barLayout"))
                prefs.getInt("menuPercent", 0).takeIf { it in 4..28 } ?: 0 else 0
            return UltraOptions(
                prefs.getBoolean("enabled", false),
                UltraStyle.entries.firstOrNull { it.name == theme && (!it.single || archive?.includesSingle == true) }
                    ?: UltraStyle.CLASSIC,
                mode,
                prefs.getBoolean("pressure", false), archive,
                prefs.getString("palette", null), prefs.getInt("scale", 80).takeIf { it in UltraStyle.scales } ?: 80,
                UltraQuality.entries.find { it.name == prefs.getString("quality", null) } ?: UltraQuality.SMOOTH,
                percent,
                UltraBarLayout.entries.find { it.name == prefs.getString("barLayout", null) } ?: UltraBarLayout.SIDE,
                null, // Legacy global lastDock is not tied to a physical dashboard.
                UltraProportion.entries.find { it.name == prefs.getString("proportion", null) } ?: UltraProportion.GOLDEN,
                prefs.getBoolean("phoneCluster", false),
                UltraOutput.entries.find { it.name == prefs.getString("vehicle", null) } ?: UltraOutput.CLUSTER,
                prefs.getBoolean("music", false) && !prefs.getBoolean("independentMap", false),
                prefs.getBoolean("singlePower", false),
                prefs.getInt("powerLimit", 2000).takeIf { it in powerLimits } ?: 2000,
                prefs.getBoolean("independentMap", false),
                prefs.getBoolean("mapOnly", false),
            )
        }
    }
}

private const val ULTRA_MAP_INTERVAL_MS = 100L

internal fun ultraMapDelayMs(renderMs: Long): Long =
    (ULTRA_MAP_INTERVAL_MS - renderMs.coerceAtLeast(0L)).coerceAtLeast(1L)

private fun NiuRideStats.ultraSpeed() =
    speedKmh?.takeIf { hasRecentFix && it.isFinite() && it >= 0.0 }?.roundToInt()

internal data class UltraReadings(
    val speed: Int? = null,
    val charge: Int? = null,
    val lastKnown: Boolean = false,
    val range: Int? = null,
    val pressure: String? = null,
    val frontBar: String? = null,
    val rearBar: String? = null,
    val frontC: Int? = null,
    val rearC: Int? = null,
    val weather: NiuWeather? = null,
    val powerWatts: Double? = null,
) {
    // Only the Maps & Media label substitutes zero. Keep speed nullable for ride data.
    val mediaSpeedText get() = (speed ?: 0).toString()
    val hasMediaPressure get() = frontBar != null || rearBar != null

    fun withSpeedFrom(stats: NiuRideStats): UltraReadings {
        val next = stats.ultraSpeed()
        return if (next == speed) this else copy(speed = next)
    }

    fun powerText(): String = powerWatts?.takeIf { it.isFinite() }?.let {
        String.format(Locale.ROOT, "%.2f", if (kotlin.math.abs(it) < 5) 0.0 else it / 1000)
    } ?: "—"

    // The local Luau track accepts a 0–100 value in power mode. Never change the actual speed.
    fun dialValue(options: UltraOptions): Int? = if (options.showsPower)
        powerWatts?.takeIf { it.isFinite() }?.let {
            (kotlin.math.abs(it) / options.powerLimit).coerceIn(0.0, 1.0).times(100).roundToInt()
        } else speed

    companion object {
        fun from(stats: NiuRideStats, values: NiuDashValues, showPressure: Boolean): UltraReadings {
            fun tire(bar: Double?): String? =
                if (!showPressure || bar == null || !bar.isFinite() || bar < 0) null
                else String.format(Locale.ROOT, "%.2f", bar)
            val front = tire(values.frontPressureBar)
            val rear = tire(values.backPressureBar)
            return UltraReadings(
                stats.ultraSpeed(),
                values.soc?.takeIf { it in 0..100 }, values.socIsLastKnown,
                values.rangeKm?.takeIf { it >= 0 },
                if (!showPressure) null else NiuLoc.template("前轮 {1}   后轮 {2} bar",
                    front ?: "—", rear ?: "—"),
                front, rear,
                values.frontTemperatureC?.takeIf { it.isFinite() }?.roundToInt(),
                values.backTemperatureC?.takeIf { it.isFinite() }?.roundToInt(),
                powerWatts = values.powerWatts?.takeIf { values.bmsFresh && it.isFinite() },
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

// Match UltraPressureRow in UltraSync.swift, including the trailing unit in the width.
internal object UltraPressureRow {
    const val frontCenter = -42f
    const val rearCenter = 22f
    const val iconOffset = -18f
    const val valueOffset = 8f
    const val unitX = 60f
}

// Match UltraMediaSpeed on iOS. Keep the same uniform scale for both rows
// and center the entire speed slot, including its original km/h unit.
internal object UltraMediaSpeed {
    val source = UltraBox(736f, 514f, 448f, 106f)

    fun frame(strip: UltraBox, pressure: Boolean): UltraBox {
        // The visible 64 px fit in half the strip, leaving the other half for pressure.
        val scale = min(strip.w / 1920f, strip.h / 128f)
        val w = source.w * scale
        val h = source.h * scale
        val cy = strip.y + strip.h * (if (pressure) .285f else .5f)
        return UltraBox(strip.cx - w / 2, cy - h / 2, w, h)
    }
}

internal data class UltraLayout(
    val left: UltraBox, val map: UltraBox, val right: UltraBox, val footer: UltraBox?,
    // The video extends under the media strip. Controls and touch stay in map.
    val videoMap: UltraBox = map,
) {
    val mapFraction get() = map.h / videoMap.h
}

internal data class UltraMapFrame(val size: Pair<Int, Int>, val mapFraction: Float)

internal fun ultraIndependentFrame(w: Float, h: Float, options: UltraOptions, full: Boolean): UltraMapFrame {
    val layout = options.layout(w, h)
    val zone = if (full) UltraBox(0f, 0f, w, h) else layout.videoMap
    return UltraMapFrame(ultraCanvasSizes(zone, options).first(), if (full) 1f else layout.mapFraction)
}

// The demo route artwork has three fixed-size badges. Keep them in the corners
// of the actual map window and let the streets extend to the edges.
internal class UltraPreviewRoute(width: Float, height: Float, mapFraction: Float = 1f) {
    val scale = min(width / 310f, height * mapFraction / 255f)
    val w = width / scale
    val h = height / scale
    val visibleH = h * mapFraction
    val turn = UltraBox(14f, 14f, 193f, 68f)
    val demo = UltraBox(w - 83f, 17f, 69f, 26f)
    val logo = UltraBox(w - 59f, visibleH - 59f, 43f, 43f)
    val arrow = UltraBox(w * .47f - 20f, visibleH * .71f - 24f, 40f, 48f)
    val bendY = visibleH * .45f
}

// Hysteresis keeps occasional bright labels and dark tiles from toggling the strip.
internal fun ultraMediaNight(mean: Int, previous: Boolean) = mean < (if (previous) 144 else 112)

// Logical coordinates, matching UltraPanel in UltraSync.swift. Only scale complete gauges.
internal fun ultraLayout(w: Float, h: Float, pressure: Boolean, style: UltraStyle = UltraStyle.CLASSIC,
                         proportion: UltraProportion = UltraProportion.LARGE): UltraLayout {
    val golden = proportion == UltraProportion.GOLDEN
    // Narrow BLE outputs also need both rows inside the same glass strip.
    if (style == UltraStyle.MEDIA) {
        val strip = min(h * (if (golden) .19f else .22f), w * (if (golden) .09f else .105f)).roundToInt().toFloat()
        val panel = UltraBox(0f, h-strip, w, strip)
        return UltraLayout(panel, UltraBox(0f, 0f, w, h-strip), panel,
            if (pressure) UltraBox(0f, h-strip*.43f, w, strip*.38f) else null,
            videoMap = UltraBox(0f, 0f, w, h))
    }
    if (w >= h * 1.5f && w >= 120 && h >= 60) {
        val phi = 0.61803398875
        val single = style.single
        val bar = if (pressure) min(h*.125f,w*.056f).roundToInt().coerceAtLeast(22).toFloat() else 0f
        val pad = (w*.009f).roundToInt().coerceAtLeast(3).toFloat()
        val gap = pad+2
        val split = (w * (if (single) 1-phi else phi/2)).roundToInt().toFloat()
        val body = if (single) h-bar else h
        val d = min(body-2*pad, if (golden) split-pad-gap else (w*(if(single) .46f else .315f)).roundToInt().toFloat())
        val x = if (golden) split else d+pad+gap
        val mw = if (single) w-pad-x else w-2*x
        val mh = min(h-bar-2*pad,(mw*(if (single) 1.05f else 1.13f)).roundToInt().toFloat())
        val map = UltraBox(x,((h-bar-mh)/2).roundToInt().toFloat(),mw,mh)
        val side = if (golden) ((split-d)/2).roundToInt().toFloat() else pad
        val left = UltraBox(side,((body-d)/2).roundToInt().toFloat(),d,d)
        val bw = min(if (single) w*.85f else mw,bar*8.6f)
        val bh = min(bar*.86f,bw/7.6f)
        val cy = if (single) h-bar/2 else map.y+mh+bar/2+pad*.55f
        return UltraLayout(left,map,if (single) left else left.copy(x=w-side-d),
            if (pressure) UltraBox((w-bw)/2,cy-bh/2,bw,bh) else null)
    }
    val footerH = if (pressure) min(h * .105f, w * .069f) else 0f
    val body = h - footerH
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

// The owner serializes requests and publications. Keeping the generation as well as
// the selection rejects late results even when switching A -> B -> A -> B.
internal class UltraSceneSwitch<T> {
    @Volatile var visible: Pair<UltraOptions, T?>? = null
        private set
    private var requested: UltraOptions? = null
    private var serial = 0L
    var active: Long? = null
        private set
    var pending: Long? = null
        private set

    fun select(next: UltraOptions, reload: Boolean): Long? {
        val old = visible
        val sameRequest = requested?.sameScene(next) == true
        requested = next
        if (next.archive == null) {
            active = null
            pending = null
            visible = next to null
            return null
        }
        visible = if (old == null) next to null else next.withSceneOf(old.first) to old.second
        if (sameRequest && !reload) return null
        if (!reload && active != null && old?.first?.sameScene(next) == true) {
            pending = null
            return null
        }
        return (++serial).also { pending = it }
    }

    fun publish(id: Long, frame: T): Boolean {
        val selection = requested ?: return false
        when (id) {
            pending -> {
                active = id
                pending = null
                visible = selection to frame
            }
            active -> visible = checkNotNull(visible).first to frame
            else -> return false
        }
        return true
    }

    fun failed(id: Long): Boolean {
        when (id) {
            pending -> pending = null
            active -> {
                active = null
                // The speed is baked into this bitmap. Only a live scene can be retained.
                visible = requested?.let { it to null }
            }
            else -> return false
        }
        return true
    }
}

private class UltraLiveScenes(
    private val context: Context,
    private val readings: () -> UltraReadings,
    private val publish: (UltraOptions, Bitmap?) -> Unit = { _, _ -> },
) : AutoCloseable {
    private val state = UltraSceneSwitch<Bitmap>()
    val visible get() = state.visible
    val status = MutableStateFlow("实时预览")
    private var running: Job? = null
    private var warming: Job? = null
    private var closed = false

    @Synchronized
    fun select(next: UltraOptions, reload: Boolean = false) {
        if (closed) return
        val id = state.select(if (next.mapOnly) next.copy(archive = null) else next, reload)
        if (id != null || state.pending == null) {
            warming?.cancel()
            warming = null
        }
        if (state.active == null) {
            running?.cancel()
            running = null
        }
        visible?.let { publish(it.first, it.second) }
        if (id == null) {
            if (state.pending == null && state.active != null) status.value = "实时预览"
            if (next.mapOnly || next.archive == null) status.value = "实时预览"
            return
        }
        status.value = "正在加载原厂主题"
        warming = CoroutineScope(Dispatchers.Default).launch {
            try {
                val file = checkNotNull(next.archive).file(context)
                UltraFactory.load(file, next).use { vm ->
                    var last: UltraReadings? = null
                    var animate = 0
                    var nextTick = 0L
                    while (isActive) {
                        val values = readings()
                        val now = android.os.SystemClock.elapsedRealtime()
                        if (last != values) animate = 8
                        // Check for a new speed even while the idle scene is throttled.
                        if (animate > 0 || now >= nextTick) {
                            last = values
                            val frame = vm.tick(values)
                            if (isActive && frame != null && !accept(id, frame)) break
                            nextTick = if (frame == null) now else now + 500L
                            if (animate > 0) animate--
                        }
                        delay(85L)
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                synchronized(this@UltraLiveScenes) {
                    val wasActive = state.active == id
                    if (closed || !state.failed(id)) return@synchronized
                    if (wasActive) visible?.let { publish(it.first, null) }
                    if (state.pending == null) {
                        status.value = if (visible?.second != null) "主题切换失败，已保留当前表盘"
                            else "原厂主题加载失败，已使用自绘表盘"
                    }
                }
            }
        }
    }

    @Synchronized
    private fun accept(id: Long, frame: Bitmap): Boolean {
        val promote = state.pending == id
        if (closed || !state.publish(id, frame)) return false
        if (promote) {
            running?.cancel()
            running = warming
            warming = null
            status.value = "实时预览"
        }
        publish(checkNotNull(visible).first, frame)
        return true
    }

    @Synchronized
    override fun close() {
        closed = true
        running?.cancel()
        warming?.cancel()
    }
}

/** Standalone GPS navigation owns positioning and transport. This layer only
 * produces the dial overlay and requests the map window at the selected scale. */
internal class NiuStandaloneUltra private constructor(
    private val context: Context, private val model: InstrumentModel, initial: UltraOptions,
) : AutoCloseable {
    companion object {
        fun create(context: Context, mode: NiuWifiSourceMode, model: InstrumentModel): NiuStandaloneUltra? {
            if (mode != NiuWifiSourceMode.NAVIGATION) return null
            val options = UltraOptions.load(context)
            return if (options.standaloneMap) NiuStandaloneUltra(context, model, options) else null
        }
    }

    private val renderer = UltraRenderer().apply { options = initial }
    private var lastMapFrame: UltraMapFrame? = null
    private var nextUpdate = 0L
    private var nextMap = 0L
    @Volatile private var values = UltraReadings()
    private var closed = false
    private val scenes = UltraLiveScenes(context, { values })

    @Synchronized
    fun draw(canvas: Canvas, width: Int, height: Int, compensation: NiuAspectCompensation,
             previewMap: ((Canvas, Int, Int, Float) -> Unit)? = null) {
        if (closed) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now >= nextUpdate) {
            val options = UltraOptions.load(context).withMapSource(true)
            val stats = NiuRideTracker.stats.value
            val prefs = NiuDashPrefs.load(context).copy(mask = NIU_DASH_MASK_SOC or NIU_DASH_MASK_RANGE,
                wheelPressure = options.pressure, wheelTemperature = !options.style.single)
            val nav = NiuNavigationStore.state.value
            values = UltraReadings.from(stats, NiuDashData.read(context, stats, prefs), options.pressure)
                .copy(weather = nav.weather)
            scenes.select(options)
            nextUpdate = now + 500
        }
        values = values.withSpeedFrom(NiuRideTracker.stats.value)
        renderer.readings = values
        val (options, frame) = scenes.visible ?: return
        renderer.options = options
        renderer.factory = frame
        val logical = niuDashLogicalSize(width, height, compensation).first
        val full = previewMap == null && options.vehicle == UltraOutput.MAIN
        val request = ultraIndependentFrame(logical, height.toFloat(), options, full)
        if (previewMap == null && request != lastMapFrame) {
            NiuNavigationStore.setUltraMapCanvas(request)
            lastMapFrame = request
            nextMap = 0L
        }
        val (size, mapFraction) = request
        var map = renderer.localMap
        if (map == null || map.width != size.first || map.height != size.second) {
            map = Bitmap.createBitmap(size.first, size.second, Bitmap.Config.ARGB_8888)
            renderer.localMap = map
            nextMap = 0L
        }
        if (previewMap != null) {
            previewMap(Canvas(map), map.width, map.height, mapFraction)
        } else if (now >= nextMap) {
            renderIndependentMap(context, Canvas(map), map.width, map.height, model, mapFraction)
            nextMap = now + ULTRA_MAP_INTERVAL_MS
        }
        if (previewMap != null) renderer.draw(canvas, map, width, height, logical)
        else renderer.drawOutput(canvas, map, width, height, logical)
    }

    @Synchronized
    override fun close() {
        closed = true
        scenes.close()
        renderer.factory = null
        renderer.localMap = null
    }
}

/** Same lifetime as the user's CarLife run, including video renegotiations. */
internal class NiuUltraSession(
    private val context: ProjectionService,
    private val preview: VideoPreview,
    val dockMemory: UltraDockMemory?,
    private val stop: () -> Unit,
) {
    private var poll: Job? = null
    private var mapJob: Job? = null
    @Volatile private var latest = UltraReadings()
    private val scenes = UltraLiveScenes(context, { latest }) { selection, frame ->
        preview.setUltra(renderer, selection, frame)
    }
    val status get() = scenes.status
    private var location = false
    @Volatile var options = UltraOptions()
        private set
    val cropReport = MutableStateFlow<UltraCropReport?>(null)
    private val renderer = UltraRenderer { measurement, shortSide ->
        if (dockMemory != null) context.rememberUltraDock(this, measurement, shortSide)
    }.apply {
        onCrop = { cropReport.value = it }
    }

    private fun scopedOptions(value: UltraOptions) = value.copy(lastDock = dockMemory?.measurement(value)?.edge)

    fun start(initial: UltraOptions) {
        options = scopedOptions(initial)
        scenes.select(options)
        location = NiuRideTracker.hasPermission(context) && NiuRideLocationService.start(context)
        if (location) {
            NiuRideLocationService.stopRequest = stop
            NiuRideTracker.setProjection(context, true)
        }
        NiuNavigationStore.restoreOpenMeteoWeatherConsent(context)
        NiuNavigationStore.setDashboardProjectionWeatherActive(!initial.style.single)
        if (initial.independentMap) startLocalMap()
        poll = CoroutineScope(Dispatchers.Default).launch {
            // GPS fixes (including zero and expiry) must not wait for cloud or tyre data.
            val instruments = MutableStateFlow(UltraReadings())
            launch {
                instruments.combine(NiuRideTracker.stats) { data, stats ->
                    data.withSpeedFrom(if (location && NiuRideTracker.hasPermission(context)) stats else NiuRideStats())
                }.collect { next ->
                    if (isActive) {
                        latest = next
                        preview.updateUltra(renderer, scenes.visible?.first ?: options, next)
                    }
                }
            }
            while (isActive) {
                val current = scenes.visible?.first ?: options
                val stats = if (location && NiuRideTracker.hasPermission(context))
                    NiuRideTracker.stats.value else NiuRideStats()
                val readings = runCatching {
                    val saved = NiuDashPrefs.load(context)
                    val data = NiuDashData.read(context, stats, saved.copy(
                        mask = NIU_DASH_MASK_SOC or NIU_DASH_MASK_RANGE,
                        wheelPressure = current.pressure, wheelTemperature = !current.style.single,
                    ))
                    if (!current.style.single && location && NiuRideTracker.hasPermission(context)) {
                        NiuNavigationStore.onDashboardSample(context, stats, android.os.SystemClock.elapsedRealtime())
                    }
                    val nav = NiuNavigationStore.state.value
                    UltraReadings.from(stats, data, current.pressure).copy(
                        weather = nav.dashboardWeather.takeIf { !current.style.single && nav.dashboardWeatherConsent })
                }.getOrElse { UltraReadings.from(stats, NiuDashValues(), current.pressure) }
                instruments.value = readings
                delay(500)
            }
        }
    }

    // Render away from the video lock. Only reuse the bitmap returned after a
    // synchronized swap, never the one currently displayed by either output.
    @Volatile private var mapFrame: UltraMapFrame? = null

    fun updateMapSize(selection: UltraOptions) {
        val frame = context.ultraIndependentFrame(selection)
        if (mapFrame == frame) return
        NiuNavigationStore.setUltraMapCanvas(frame)
        mapFrame = frame
    }

    private fun startLocalMap() {
        updateMapSize(options)
        val model = context.state.value.model
        NiuNavigationStore.restoreMapAppearance(context, model)
        NiuNavigationStore.setMapProjectionWeatherActive(true)
        mapJob = CoroutineScope(Dispatchers.Default).launch {
            var spare: Bitmap? = null
            var lastFix: NiuRideStats? = null
            var lastNav: NiuNavigationState? = null
            var lastOptions: UltraOptions? = null
            var lastDraw = 0L
            while (isActive) {
                val current = scenes.visible?.first ?: options
                if (!current.independentMap) break
                val started = android.os.SystemClock.elapsedRealtime()
                val fix = NiuRideTracker.stats.value
                val nav = NiuNavigationStore.state.value
                // React quickly to a fix or a new basemap without repeatedly encoding
                // identical maps. Keep the previous idle cadence for time-based UI.
                if (fix === lastFix && nav === lastNav && current == lastOptions && started - lastDraw < 500L) {
                    delay(ULTRA_MAP_INTERVAL_MS)
                    continue
                }
                lastFix = fix
                lastNav = nav
                lastOptions = current
                lastDraw = started
                updateMapSize(current)
                val frame = if (location && NiuRideTracker.hasPermission(context)) runCatching {
                    val (size, mapFraction) = mapFrame ?: return@launch
                    val (w, h) = size
                    val pixels = spare?.takeIf { it.width == w && it.height == h }
                        ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                    renderIndependentMap(context, Canvas(pixels), w, h, model, mapFraction)
                    pixels
                }.getOrNull() else null
                if (isActive) spare = preview.publishUltraMap(renderer, current, frame)
                delay(if (frame == null) 500L else ultraMapDelayMs(android.os.SystemClock.elapsedRealtime() - started))
            }
        }
    }

    private fun stopLocalMap() {
        mapJob?.cancel()
        mapJob = null
        NiuNavigationStore.setMapProjectionWeatherActive(false)
        mapFrame = null
        NiuNavigationStore.setUltraMapCanvas(null)
    }

    fun change(next: UltraOptions) {
        val switchMap = options.independentMap != next.independentMap
        if (options.style.single != next.style.single)
            NiuNavigationStore.setDashboardProjectionWeatherActive(!next.style.single)
        options = scopedOptions(next)
        scenes.select(options)
        if (switchMap) {
            if (next.independentMap) startLocalMap() else stopLocalMap()
        }
    }

    fun loadTheme() = scenes.select(options, reload = true)

    fun close() {
        scenes.close()
        poll?.cancel()
        if (mapJob != null) stopLocalMap()
        NiuNavigationStore.setDashboardProjectionWeatherActive(false)
        preview.setUltra(null, UltraOptions())
        if (location) {
            NiuRideLocationService.stopRequest = null
            NiuRideLocationService.stop(context)
            NiuRideTracker.setProjection(context, false)
        }
    }
}
