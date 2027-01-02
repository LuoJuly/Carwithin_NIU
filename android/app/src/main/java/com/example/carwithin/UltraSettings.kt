package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.RectF
import kotlin.math.roundToInt
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.pointerInput
import android.view.MotionEvent
import androidx.compose.foundation.layout.*
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Slider
import androidx.compose.material3.TextButton
import androidx.compose.ui.Alignment
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import com.example.carwithin.LocalizedText as Text
import kotlinx.coroutines.*

private val ultraBlue = Color(0xFF317BE6)
private val ultraGreen = Color(0xFF357E46)

@Composable
private fun UltraNote(label: String) {
    Text(label, Modifier.padding(horizontal = 18.dp, vertical = 12.dp),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun UltraChoice(label: String, checked: Boolean, enabled: Boolean = true, select: () -> Unit) {
    Setting(SettingsSymbols.Speedometer, ultraBlue, label, enabled = enabled, chevron = false,
        trailing = { RadioButton(selected = checked, enabled = enabled, onClick = null) }, onClick = select)
}

@Composable
private fun <T> UltraPicker(title: String, values: List<T>, selected: T,
                            label: (T) -> String, change: (T) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        val symbol = when (title) {
            "手机画面" -> SettingsSymbols.Phone
            "车机输出" -> SettingsSymbols.Monitor
            "仪表地图来源", "地图清晰度" -> SettingsSymbols.Map
            "主屏布局", "仪表布局", "仪表中间内容" -> SettingsSymbols.Layers
            "车速量程", "单表盘读数" -> SettingsSymbols.Speedometer
            "功率量程" -> SettingsSymbols.Bolt
            "显示比例", "裁切比例" -> SettingsSymbols.DoubleArrow
            "仪表配色" -> SettingsSymbols.Photo
            else -> SettingsSymbols.Sliders
        }
        Setting(symbol, ultraBlue, title, label(selected),
            selector = values.size > 1, chevron = values.size > 1) { expanded = values.size > 1 }
        DropdownMenu(expanded, { expanded = false }) {
            values.forEach { value ->
                DropdownMenuItem(text = { Text(label(value)) }, onClick = {
                    expanded = false
                    change(value)
                })
            }
        }
    }
}

private val ultraColors = mapOf(
    "custom" to "原厂配色", "green" to "绿色", "blue" to "蓝色", "red" to "红色",
    "orange" to "橙色", "rose" to "玫瑰色", "starlight" to "星光色", "yellow" to "黄色",
    "multicolor" to "多彩", "vibrant" to "鲜明", "midnight" to "午夜色",
)

@Composable
internal fun UltraSettings(service: ProjectionService, state: ProjectionState, options: UltraOptions,
                           change: (UltraOptions) -> Unit, theme: () -> Unit, sourceLocked: Boolean,
                           host: LocalCarLifeHost?) {
    Group("CarLife 模式") {
        UltraChoice("普通 CarLife", !options.enabled, !state.carLifeRunning && !sourceLocked) { change(options.copy(enabled = false)) }
        Rule()
        UltraChoice("CarLife Ultra（实验）", options.enabled, !state.carLifeRunning && !sourceLocked) { change(options.copy(enabled = true)) }
        if (state.carLifeRunning) UltraNote("停止 CarLife 后可切换模式。")
        else if (sourceLocked) UltraNote("停止投屏后可切换")
    }
    if (!options.enabled) return
    val localMap = options.independentMap && (state.model.usesNiu || state.model == InstrumentModel.NIU_BLE)
    Group("显示画面") {
        UltraPreview(service, state, options)
        UltraPicker("手机画面", listOf(false,true), options.phoneCluster, { if (it) "仪表屏" else if (localMap) "纯地图" else "主屏" }) {
            change(options.copy(phoneCluster = it))
        }
        Rule()
        UltraPicker("车机输出", UltraOutput.entries, options.vehicle, { if (localMap && it == UltraOutput.MAIN) "纯地图" else it.title }) {
            change(options.copy(vehicle = it))
        }
        UltraNote("手机和车机可以独立切换。")
    }
    if (!options.mapOnly) Group {
        Setting(SettingsSymbols.Speedometer, ultraBlue, "Ultra 表盘", options.style.title,
            subtitle = "主题库、布局、读数与配色", onClick = theme)
    }
    Group("仪表地图") {
        Setting(SettingsSymbols.Map, ultraBlue, "纯地图", trailing = {
            NiuSwitch(options.mapOnly, { change(options.copy(mapOnly = it)) })
        })
        if (options.mapOnly) UltraNote("仪表屏隐藏表盘、底栏和音乐卡片。关闭后恢复原布局。")
        Rule()
        UltraNote(if (sourceLocked) "停止投屏后可切换" else "切换仪表地图来源也会改变首页的画面来源。")
        UltraPicker("仪表地图来源", if (sourceLocked) listOf(options.independentMap) else listOf(false, true), options.independentMap,
            { if (it) "独立地图" else "CarLife 主屏导航" }) {
            change(options.withMapSource(it))
        }
        Rule()
        if (options.independentMap) {
            UltraPicker("地图清晰度", UltraQuality.entries, options.quality, { it.title }) {
                change(options.copy(quality = it))
            }
            val revision by service.displayAreaRevision.collectAsState()
            val size = remember(options, state.model, state.niuPresetRevision, revision) {
                service.ultraIndependentFrame(options).size
            }
            UltraNote(NiuLoc.template("目标画布 {1}×{2}", size.first, size.second))
            if (!options.mapOnly) {
                if (localMap) UltraNote("首页自动切换到地图，无需启动 CarLife。选择仪表屏可保留 Ultra 表盘。")
                else UltraNote("独立地图只替换仪表地图区域，使用手机定位和所选清晰度，无需裁切。主屏保持完整。")
            }
        } else {
            if (!options.mapOnly) {
                UltraPicker("仪表中间内容", listOf(false,true), options.music, { if (it) "音乐控制" else "CarLife 主屏导航" }) {
                    change(options.copy(music = it))
                }
                Rule()
            }
            if (options.mapMode.adaptive) {
                UltraPicker("主屏布局", UltraBarLayout.entries, options.barLayout, { it.title }) {
                    change(options.copy(barLayout = it))
                }
                Rule()
            }
            UltraPicker("仪表菜单栏裁切", UltraMapMode.entries.filter { it != UltraMapMode.FILL || options.fill }, options.mapMode, { it.title }) {
                change(options.copy(mapMode = it))
            }
            val report = service.ultraCropReport?.collectAsState()?.value
            if (options.mapMode.adaptive) {
                Rule()
                val previewSize = service.ultraPreviewSize()
                val target = service.ultraTargets(options, host).firstOrNull() ?: previewSize
                UltraCropControl(options, previewSize, target, report, change)
            }
            report?.let { report ->
                UltraNote(NiuLoc.template("最近回传 {1} · {2} · 裁切 {3} px",
                    "${report.width}×${report.height}", NiuLoc.tr(report.edge.title), report.pixels))
            }
            val dockRevision by service.ultraDockRevision.collectAsState()
            val learned = remember(host, state.model, state.niuPresetRevision, state.carLifeRunning, dockRevision) {
                service.hasUltraDock(host)
            }
            if (options.mapMode != UltraMapMode.AUTO || options.menuPercent != 0 || learned) {
                Setting(SettingsSymbols.Sliders, ultraBlue, "恢复自动裁切", onClick = {
                    service.clearUltraDock(host)
                    change(options.copy(mapMode = UltraMapMode.AUTO, menuPercent = 0))
                })
            }
            if (!options.fill) {
                Rule()
                UltraPicker("地图清晰度", UltraQuality.entries, options.quality, { it.title }) {
                    change(options.copy(quality = it))
                }
                val revision by service.displayAreaRevision.collectAsState()
                val target = remember(options, state.model, state.niuPresetRevision, revision, host, state.carLifeRunning, dockRevision) {
                    service.ultraTargets(options, host).firstOrNull()
                }
                if (target != null) {
                    UltraNote(if (state.pictureReady && state.carLifeRunning)
                        NiuLoc.template("目标 {1}×{2}，实际 {3}×{4}", target.first, target.second, state.width, state.height)
                    else NiuLoc.template("目标画布 {1}×{2}", target.first, target.second))
                }
                if (options.mapMode.adaptive) {
                    UltraNote("主屏布局仅影响申请尺寸，菜单位置由 CarLife 决定。")
                    if (learned && options.canMeasureDock) {
                        UltraNote("已记住本台仪表的菜单栏比例，下次连接时按地图窗口申请画面尺寸。恢复自动裁切会清除这台仪表的记录。")
                    } else {
                        UltraNote("自动裁切优先识别菜单内边界，未确认时按实际视频尺寸和地图比例计算。手动比例按视频短边计算。")
                    }
                }
                UltraNote("切换表盘时沿用当前视频尺寸，下次连接按新布局申请。更改主屏布局或清晰度可能短暂重连。")
            } else if (options.fill) UltraNote("居中放大可能裁掉转向提示和边缘按钮。")
            UltraNote("仅裁切仪表画面。手机保留完整菜单栏和触控，切换应用或视角时仪表同步变化。")
        }
    }
}

/** The example on the theme page is independent of the dock. Here we show the actual crop geometry. */
@Composable
private fun UltraCropControl(options: UltraOptions, preview: Pair<Int, Int>, target: Pair<Int, Int>,
                             report: UltraCropReport?, change: (UltraOptions) -> Unit) {
    val manual = options.menuPercent in 4..28
    val w = report?.width?.takeIf { it > 0 } ?: target.first
    val h = report?.height?.takeIf { it > 0 } ?: target.second
    val map = options.layout(preview.first.toFloat(), preview.second.toFloat()).videoMap
    val estimated = ultraMapSource(map, w, h, options.copy(menuPercent = 0), report?.edge, report?.pixels ?: 0)
    val autoPercent = (UltraCropReport.from(w, h, estimated).pixels * 100f / minOf(w, h)).roundToInt().coerceIn(4, 28)
    UltraPicker("裁切比例", listOf(false, true), manual, { if (it) "手动" else "自动计算" }) {
        if (it != manual) change(options.copy(menuPercent = if (it) autoPercent else 0))
    }
    // Keep drag previews local so a single gesture only updates the projection settings once.
    var draft by remember(options.menuPercent) { mutableStateOf(options.menuPercent) }
    if (manual) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(enabled = draft > 4, onClick = { change(options.copy(menuPercent = draft - 1)) }) { Text("−1%") }
                Text("$draft%", style = MaterialTheme.typography.titleMedium)
                TextButton(enabled = draft < 28, onClick = { change(options.copy(menuPercent = draft + 1)) }) { Text("+1%") }
            }
            Slider(value = draft.toFloat(), valueRange = 4f..28f, steps = 23,
                onValueChange = { draft = it.roundToInt().coerceIn(4, 28) },
                onValueChangeFinished = { if (draft != options.menuPercent) change(options.copy(menuPercent = draft)) })
        }
    }
    val source = if (manual) ultraMapSource(map, w, h, options.copy(menuPercent = draft), report?.edge) else estimated
    UltraNote(if (report == null) "预计裁切 · 按目标画布" else "裁切预览 · 按最近回传尺寸")
    VisibleAreaPreview(w, h, OutputDisplayArea(left = source.x.roundToInt(),
        right = (w - source.x - source.w).roundToInt(), bottom = (h - source.h).roundToInt()))
}

@Composable
internal fun UltraDashboardSettings(
    service: ProjectionService, state: ProjectionState, options: UltraOptions,
    change: (UltraOptions) -> Unit, library: () -> Unit,
) {
    Group("Ultra 仪表主题") {
        UltraPreview(service, state, options)
        Setting(SettingsSymbols.Grid, IconBlue, "主题库",
            subtitle = options.archive?.name ?: "下载原厂主题或导入 ZIP", onClick = library)
        Rule()
        UltraPicker("仪表布局", options.available, options.style, { it.title }) {
            change(options.copy(style = it, color = null))
        }
        Rule()
        UltraPicker("显示比例", UltraProportion.entries, options.proportion, { NiuLoc.tr(it.label) }) {
            change(options.copy(proportion = it))
        }
        Rule()
        if (options.style.single) {
            UltraPicker("单表盘读数", listOf(false, true), options.singlePower,
                { if (it) "功率" else "车速" }) { change(options.copy(singlePower = it)) }
            Rule()
        }
        if (options.showsPower) {
            UltraPicker("功率量程", UltraOptions.powerLimits, options.powerLimit,
                { if (it == 1200) "1.2 kW" else "${it / 1000} kW" }) { change(options.copy(powerLimit = it)) }
            UltraNote("显示 BMS 实时电池功率，放电为正，充电或回收为负。无实时数据时显示 —。")
        } else {
            UltraPicker("车速量程", UltraStyle.scales, options.scale, { "$it km/h" }) {
                change(options.copy(scale = it))
            }
        }
        if (options.archive != null) {
            Rule()
            UltraPicker("仪表配色", options.style.colors, options.palette, { ultraColors.getValue(it) }) {
                change(options.copy(color = it))
            }
        }
    }
    val dash by NiuDashPrefs.options.collectAsState()
    LaunchedEffect(service) { NiuDashPrefs.ensureLoaded(service) }
    Group("车辆数据") {
        Setting(SettingsSymbols.Battery, ultraGreen, "电量来源", if (dash.cloudSoc) "云端" else "BMS",
            chevron = false, trailing = {
                NiuSwitch(dash.cloudSoc, onCheckedChange = null)
            }) {
            val next = dash.copy(cloudSoc = !dash.cloudSoc)
            NiuDashPrefs.update(service, next)
            if (next.cloudSoc) NiuDashData.requestCloudRefresh(service)
        }
        Rule()
        Setting(SettingsSymbols.Tire, ultraBlue, "底部显示胎压", trailing = {
            NiuSwitch(options.pressure, { change(options.copy(pressure = it)) })
        })
        UltraNote("车速需要位置权限。电量与续航沿用骑行仪表设置。胎压可能显示上次读数，— 表示暂无数据。")
    }
    Group("Ultra 实验说明") {
        UltraNote("投屏时可切换主题、表盘和配色。新表盘就绪前保留当前画面，切换失败时继续使用原表盘。")
    }
}

@Composable
internal fun LiveUltraSurface(service: ProjectionService, modifier: Modifier, observed: () -> Unit = {}) {
    var shown by remember(service) { mutableStateOf<Pair<Bitmap,UltraHit>?>(null) }
    DisposableEffect(service) {
        service.requestUltraPreview(true)
        onDispose { service.requestUltraPreview(false) }
    }
    LaunchedEffect(service) {
        while (isActive) {
            shown = withContext(Dispatchers.Default) { service.phoneUltraFrame() }
            delay(66)
        }
    }
    val current by rememberUpdatedState(observed)
    val frame = shown
    if (frame == null) {
        Box(modifier) { UltraNote("等待 CarLife 主屏画面") }
        return
    }
    Image(frame.first.asImageBitmap(),NiuLoc.tr("Ultra 仪表预览"), modifier.pointerInput(service) {
        awaitEachGesture {
            val down = awaitFirstDown()
            current()
            val hit = shown?.second ?: return@awaitEachGesture
            val u = down.position.x/size.width
            val v = down.position.y/size.height
            val button = hit.mediaButton(u,v)
            if (button != null) {
                down.consume()
                service.ultraMedia(button)
                return@awaitEachGesture
            }
            var last = hit.touch(u,v) ?: return@awaitEachGesture
            if (!service.touch(MotionEvent.ACTION_DOWN,last.first,last.second)) return@awaitEachGesture
            down.consume()
            try {
                while (true) {
                    val move = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                    move.consume()
                    if (!move.pressed || shown?.second != hit) break
                    last = hit.touch(move.position.x/size.width,move.position.y/size.height) ?: break
                    service.touch(MotionEvent.ACTION_MOVE,last.first,last.second)
                }
            } finally {
                service.touch(MotionEvent.ACTION_UP,last.first,last.second)
            }
        }
    })
}

// Draw at the preview viewport's own aspect ratio. Only the three badges are
// sampled from carwithin_test_route (345 × 255); none of the live crop settings apply.
private fun previewRoute(layout: UltraLayout, artwork: Bitmap): Bitmap {
    val map = layout.videoMap
    val width = map.w.roundToInt().coerceAtLeast(1)
    val height = map.h.roundToInt().coerceAtLeast(1)
    val route = UltraPreviewRoute(width.toFloat(), height.toFloat(), layout.mapFraction)
    val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    canvas.scale(route.scale, route.scale)
    canvas.drawColor(0xff101b28.toInt())
    val w = route.w
    val h = route.h
    val x = route.arrow.cx
    val y = route.bendY
    canvas.save()
    canvas.rotate(-26f, x, y)
    val span = w + h
    paint.color = 0xff243343.toInt()
    paint.strokeWidth = 7f
    var offset = -span
    while (offset < span * 2) {
        canvas.drawLine(offset, -span, offset, span * 2, paint)
        canvas.drawLine(-span, offset, span * 2, offset, paint)
        offset += 58f
    }
    canvas.restore()
    paint.color = 0xff344658.toInt()
    paint.strokeWidth = 15f
    canvas.drawLine(w * .78f, -10f, w * .63f, h + 10f, paint)
    paint.color = 0xff43566a.toInt()
    paint.strokeWidth = 21f
    canvas.drawLine(-10f, y + 48, x, y, paint)
    canvas.drawLine(x - 16f, -10f, x, y, paint)
    val line = Path().apply {
        moveTo(x, h + 10)
        lineTo(x, y + 18)
        quadTo(x, y, x + 18, y)
        lineTo(w + 10, y)
    }
    paint.style = Paint.Style.STROKE
    for ((color, thickness) in listOf(0xff42566b to 23f, 0xff071e33 to 16f, 0xff49d4ef to 10f)) {
        paint.color = color.toInt()
        paint.strokeWidth = thickness
        canvas.drawPath(line, paint)
    }
    val a = route.arrow
    val arrow = Path().apply {
        moveTo(a.cx, a.y)
        lineTo(a.x + a.w, a.y + a.h)
        lineTo(a.cx, a.y + a.h - 8)
        lineTo(a.x, a.y + a.h)
        close()
    }
    paint.strokeJoin = Paint.Join.ROUND
    paint.strokeWidth = 6f
    paint.color = android.graphics.Color.WHITE
    canvas.drawPath(arrow, paint)
    paint.style = Paint.Style.FILL
    paint.color = 0xff1285ff.toInt()
    canvas.drawPath(arrow, paint)
    fun badge(srcX: Int, srcY: Int, box: UltraBox, radius: Float) {
        val dst = RectF(box.x, box.y, box.x + box.w, box.y + box.h)
        canvas.save()
        canvas.clipPath(Path().apply { addRoundRect(dst, radius, radius, Path.Direction.CW) })
        canvas.drawBitmap(artwork, Rect(srcX, srcY, srcX + box.w.toInt(), srcY + box.h.toInt()), dst, paint)
        canvas.restore()
    }
    badge(12, 12, route.turn, 15f)
    badge(263, 17, route.demo, 12f)
    badge(286, 196, route.logo, 11f)
    return bitmap
}

@Composable
private fun UltraPreview(service: ProjectionService, state: ProjectionState, options: UltraOptions) {
    val live = state.carLifeRunning
    val revision by service.displayAreaRevision.collectAsState()
    val size = remember(service, state.model, state.niuPresetRevision, revision) { service.ultraPreviewSize() }
    var frame by remember(live, options, size) { mutableStateOf<Bitmap?>(null) }
    var caption by remember(live, options) { mutableStateOf("布局示例") }
    val status = service.ultraStatus?.collectAsState()?.value
    if (live) {
        LiveUltraSurface(service, Modifier.fillMaxWidth().aspectRatio(size.first.toFloat()/size.second))
        UltraNote(status ?: "实时预览")
        return
    }
    LaunchedEffect(service, options, size) {
        run {
            val sample = UltraReadings.from(NiuRideStats(speedKmh = 42.0, hasRecentFix = true),
                NiuDashValues(soc = 86, rangeKm = 98, frontPressureBar = 2.3, backPressureBar = 2.4,
                    frontTemperatureC = 9.0, backTemperatureC = 10.0, bmsFresh = true, powerWatts = 950.0), options.pressure)
                .copy(weather = NiuWeather("", "多云", "9"))
            val scale = minOf(960f / size.first, 600f / size.second)
            val w = (size.first * scale).toInt().coerceAtLeast(1)
            val h = (size.second * scale).toInt().coerceAtLeast(1)
            val source = withContext(Dispatchers.Default) {
                val layout = options.layout(w.toFloat(), h.toFloat())
                previewRoute(layout, BitmapFactory.decodeResource(service.resources, R.drawable.carwithin_test_route))
            }
            val renderer = UltraRenderer().also {
                it.options = options.copy(mapMode = UltraMapMode.FILL)
                if (options.independentMap) it.localMap = source
                it.readings = sample
            }
            fun sampleImage(): Bitmap {
                return Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also {
                    renderer.draw(Canvas(it), source, w, h)
                }
            }
            frame = withContext(Dispatchers.Default) { sampleImage() }
            caption = "布局示例"
            if (options.mapOnly) return@LaunchedEffect
            val file = options.archive?.file(service) ?: return@LaunchedEffect
            if (!file.isFile) return@LaunchedEffect
            caption = "正在加载原厂主题"
            try {
                frame = withContext(Dispatchers.Default) {
                    UltraFactory.load(file, options).use { vm ->
                        repeat(32) {
                            ensureActive()
                            vm.tick(sample)?.let { renderer.factory = it }
                        }
                        checkNotNull(renderer.factory)
                        sampleImage()
                    }
                }
                caption = "布局示例"
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                caption = "原厂主题加载失败，已使用自绘表盘"
            }
        }
    }
    frame?.let { image ->
        Image(image.asImageBitmap(), NiuLoc.tr("Ultra 仪表预览"),
            Modifier.fillMaxWidth().heightIn(max = 300.dp).aspectRatio(image.width.toFloat() / image.height))
    }
    UltraNote(caption)
}

@Composable
internal fun UltraLibrary(service: ProjectionService, current: UltraArchive?, select: (UltraArchive) -> Unit) {
    val scope = rememberCoroutineScope()
    var installed by remember { mutableStateOf(UltraThemes.supported.filter { it.file(service).length() == it.size.toLong() }.toSet()) }
    var running by remember { mutableStateOf(false) }
    var progress by remember { mutableFloatStateOf(0f) }
    var notice by remember { mutableStateOf(if (current in installed) "已安装" else "未安装原厂主题") }
    fun install(entry: UltraArchive?, uri: Uri? = null) {
        if (running) return
        running = true
        progress = 0f
        val local = entry != null && entry in installed
        notice = if (!local && entry != null) "正在下载原厂主题" else "正在校验 ZIP"
        scope.launch {
            try {
                val chosen = withContext(Dispatchers.IO) {
                    if (entry != null && local) {
                        UltraThemes.verify(entry.file(service)).also { check(it == entry) }
                    } else if (entry != null) UltraThemes.download(service, entry) { progress = it }
                    else checkNotNull(service.contentResolver.openInputStream(checkNotNull(uri))).use {
                        UltraThemes.install(service, it)
                    }
                }
                installed = installed + chosen
                select(chosen)
                notice = "已安装"
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (entry != null && local) installed = installed - entry
                notice = "下载或校验失败，请检查网络或选择受支持的原始 ZIP。"
            } finally {
                running = false
            }
        }
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) install(null, uri)
    }
    Group("当前主题") {
        Setting(SettingsSymbols.Layers, ultraGreen, current?.name ?: "Ultra", subtitle = notice)
        if (running) {
            if (progress > 0) LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
            else LinearProgressIndicator(Modifier.fillMaxWidth())
        }
    }
    Group("从 Apple 下载") {
        UltraThemes.downloadable.let { entry ->
            val detail = when {
                entry !in installed -> "↓ ${entry.size / 1000000} MB"
                current == entry -> "使用中"
                else -> "切换使用"
            }
            Setting(SettingsSymbols.Cube, if (entry == current) ultraGreen else ultraBlue,
                entry.name, detail, subtitle = if (entry.includesSingle) "9 款布局，含单表" else "6 款布局",
                enabled = !running, chevron = false) { install(entry) }
        }
        UltraNote("下载 547 后可离线使用全部九款表盘。下载时请停留在此页。")
    }
    Group {
        Setting(SettingsSymbols.Folder, IconBlue, "导入原始 ZIP", enabled = !running) {
            picker.launch(arrayOf("application/zip", "application/x-zip-compressed", "application/octet-stream"))
        }
        UltraNote("可导入已支持的原始 ZIP，无需解压。")
    }
}
