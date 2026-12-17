package com.example.carwithin

import android.Manifest
import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.media.projection.MediaProjectionManager
import android.view.View
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import kotlinx.coroutines.launch

internal fun niuHasLocationPermission(context: Context): Boolean =
    context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED ||
        context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED

/**
 * Source selection, start/stop/status, phone preview and independent navigation controls
 * shown on the NIU Wi-Fi output settings page. CarLife stays the default and is never altered.
 */
@Composable
internal fun NiuWifiSourceSection(
    service: ProjectionService,
    state: ProjectionState,
    onStartCarLife: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val lifecycleOwner = LocalLifecycleOwner.current
    val independent by service.niuIndependentState.collectAsState()
    val navState by NiuNavigationStore.state.collectAsState()
    var selected by remember { mutableStateOf(NiuWifiSourcePrefs.selected(context)) }
    var permissionTick by remember { mutableStateOf(0) }
    var previewWanted by remember { mutableStateOf(false) }
    var wasIndependentActive by remember { mutableStateOf(false) }
    var localMessage by remember { mutableStateOf<String?>(null) }
    val busyOther = state.carLifeRunning || state.outputRunning ||
        (state.connecting && !independent.pending && !independent.running)
    val selectingLocked = independent.running || independent.pending || busyOther
    val gpsMode = selected == NiuWifiSourceMode.NAVIGATION || selected == NiuWifiSourceMode.DASHBOARD

    val projectionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK && result.data != null) {
            val ok = service.startIndependentNiuSource(NiuWifiSourceMode.SCREEN, result.data)
            if (!ok) localMessage = "无法开始手机整屏发送，请查看下方状态"
        } else {
            val message = "已取消系统录屏授权，未开始手机整屏发送"
            localMessage = message
            service.reportNiuIndependentNotice(message)
        }
    }
    val locationLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { grants ->
        permissionTick++
        val granted = grants[Manifest.permission.ACCESS_FINE_LOCATION] == true ||
            grants[Manifest.permission.ACCESS_COARSE_LOCATION] == true || niuHasLocationPermission(context)
        if (granted) {
            // Permission only enables preview/planning; it never auto-starts dashboard projection.
            previewWanted = true
            val message = "定位权限已授予：可预览与规划路线，点击「开始发送到小牛仪表」才会连接仪表"
            localMessage = message
            service.reportNiuIndependentNotice(message)
        } else {
            previewWanted = false
            NiuRideTracker.stop()
            val message = "未授予位置权限，无法读取真实 GPS 定位"
            localMessage = message
            service.reportNiuIndependentNotice(message)
        }
    }

    fun startSelected() {
        localMessage = null
        NiuWifiSourcePrefs.select(context, selected)
        when (selected) {
            NiuWifiSourceMode.CARLIFE -> onStartCarLife()
            NiuWifiSourceMode.SCREEN -> {
                try {
                    val manager = context.getSystemService(MediaProjectionManager::class.java)
                    if (manager == null) {
                        localMessage = "系统不支持 MediaProjection 录屏"
                    } else projectionLauncher.launch(manager.createScreenCaptureIntent())
                } catch (_: Exception) {
                    localMessage = "无法打开系统录屏授权，请稍后重试"
                }
            }
            NiuWifiSourceMode.NAVIGATION, NiuWifiSourceMode.DASHBOARD -> {
                if (!niuHasLocationPermission(context)) {
                    locationLauncher.launch(arrayOf(
                        Manifest.permission.ACCESS_FINE_LOCATION,
                        Manifest.permission.ACCESS_COARSE_LOCATION,
                    ))
                    localMessage = "授权定位后可预览/规划；授权不会自动开始投屏，请再次点击「开始发送到小牛仪表」"
                } else if (!service.startIndependentNiuSource(selected, null)) {
                    localMessage = "无法开始独立发送，请查看下方状态"
                }
            }
        }
    }

    fun togglePreview() {
        if (service.niuIndependentState.value.running) return
        localMessage = null
        if (previewWanted) {
            previewWanted = false
            NiuRideTracker.stop()
        } else if (!niuHasLocationPermission(context)) {
            locationLauncher.launch(arrayOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ))
        } else {
            previewWanted = true
        }
    }

    LaunchedEffect(Unit) {
        NiuNavigationStore.restoreVehicleMode(NiuRideModePrefs.selected(context))
    }
    LaunchedEffect(selected, permissionTick, previewWanted, independent.running) {
        if (!gpsMode) {
            if (!independent.running) NiuRideTracker.stop()
        } else if (previewWanted && niuHasLocationPermission(context)) {
            NiuRideTracker.start(context)
        } else if (!independent.running) {
            NiuRideTracker.stop()
        }
    }
    LaunchedEffect(independent.running, independent.pending) {
        val active = independent.running || independent.pending
        if (wasIndependentActive && !active) {
            previewWanted = false
            NiuRideTracker.stop()
        }
        wasIndependentActive = active
    }
    DisposableEffect(lifecycleOwner, service) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                NiuNavigationStore.cancelPending()
                previewWanted = false
                if (!service.niuIndependentState.value.running) NiuRideTracker.stop()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            NiuNavigationStore.cancelPending()
            previewWanted = false
            if (!service.niuIndependentState.value.running) NiuRideTracker.stop()
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        Text("小牛 Wi-Fi 输出源", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        Text(
            "CarLife 保持默认并沿用原流程；独立源通过同一个小牛 Wi-Fi 路由与 TCP 11119 发送真实 H.264，不调用、不等待 CarLife。",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        NiuWifiSourceMode.entries.forEach { mode ->
            val active = selected == mode && !selectingLocked
            OutlinedButton(
                onClick = {
                    if (!selectingLocked) {
                        if (selected == NiuWifiSourceMode.NAVIGATION && mode != NiuWifiSourceMode.NAVIGATION) {
                            NiuNavigationStore.cancelPending()
                            NiuNavigationStore.clearPois()
                            NiuNavigationStore.clearMotorcyclePlate()
                        }
                        selected = mode
                        localMessage = null
                        if (mode != NiuWifiSourceMode.NAVIGATION && mode != NiuWifiSourceMode.DASHBOARD) {
                            previewWanted = false
                            if (!service.niuIndependentState.value.running) NiuRideTracker.stop()
                        }
                        service.selectNiuWifiSource(mode)
                    }
                },
                enabled = !selectingLocked,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(
                    (if (active) "● " else "○ ") + mode.title + " · " + mode.summary,
                    color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                )
            }
        }
        if (gpsMode) {
            OutlinedButton(
                onClick = { togglePreview() },
                enabled = !independent.running && !independent.pending,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(
                    when {
                        independent.running -> "独立发送运行中（定位由当前会话持有）"
                        previewWanted -> "停止定位预览"
                        !niuHasLocationPermission(context) -> "允许定位并开启预览（不连接仪表）"
                        else -> "开启定位预览"
                    },
                )
            }
            Text("预览与规划不会自动连接仪表；离开页面或退到后台会停止预览。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text("手机预览 · ${if (selected == NiuWifiSourceMode.NAVIGATION) "独立导航" else "骑行仪表"}",
                style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
            if (selected == NiuWifiSourceMode.NAVIGATION) {
                Text(NiuNavRenderer.previewLabel(navState.vehicleMode, navState.route),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
            }
            NiuSourcePreview(service, state, selected, Modifier.fillMaxWidth())
            if (selected == NiuWifiSourceMode.NAVIGATION) NiuNavigationControls(scope)
        }
        if (selected == NiuWifiSourceMode.SCREEN) {
            Text("手机整屏使用系统录屏授权前台通知发送，不在本页显示回放预览，避免镜像递归；不录音、不录制、不保存画面。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (independent.running || independent.pending) {
                Button(onClick = {
                    previewWanted = false
                    service.stopIndependentNiuSource()
                }) {
                    Text(if (independent.pending) "取消等待 Wi-Fi 入网/路由" else "停止独立发送")
                }
            } else {
                Button(
                    onClick = { startSelected() },
                    enabled = !busyOther,
                ) { Text(if (selected == NiuWifiSourceMode.CARLIFE) "启动 CarLife 投屏" else "开始发送到小牛仪表") }
            }
        }
        if (busyOther) {
            Text("CarLife 或其它投屏运行中，请先停止后再启动独立源；独立源不会与 CarLife 争用通道。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
        localMessage?.let {
            Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
        Text("状态：${independent.status}", style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Bold)
        if (independent.pending) {
            Text("等待 Wi-Fi 入网/路由期间会占用独立源入口，可随时点击上方按钮取消；超时或入网失败会自动释放本次录屏授权。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (independent.detail.isNotBlank()) {
            Text(independent.detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (independent.mode != NiuWifiSourceMode.CARLIFE && independent.mode == selected) {
            Text(independent.reconnectGuidance, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (selected == NiuWifiSourceMode.CARLIFE && !independent.running) {
            Text("CarLife（默认）：直接使用原有本机 CarLife 与会话流程；不修改 CarLife 协议、认证或默认参数。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun NiuNavigationControls(scope: kotlinx.coroutines.CoroutineScope) {
    val context = LocalContext.current
    val nav by NiuNavigationStore.state.collectAsState()
    var key by remember { mutableStateOf(NiuNavigationStore.sessionKey()) }
    var keywords by remember { mutableStateOf("") }
    var city by remember { mutableStateOf("") }
    var consent by remember { mutableStateOf(false) }
    val mode = nav.vehicleMode
    val gpxLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch { NiuNavigationStore.loadGpx(context, uri) }
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) {
        Text("独立导航设置", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
        Text("离线 GPX 无需网络或 Key。在线搜索与规划需勾选同意后使用自带 Key 请求高德服务。切换路线类型会取消未完成的在线请求并清除在线路线。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text("路线类型", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
        Column(modifier = Modifier.fillMaxWidth().selectableGroup()) {
            NiuRideVehicleMode.entries.forEach { candidate ->
                val active = mode == candidate
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .selectable(
                            selected = active,
                            onClick = {
                                if (!active) {
                                    NiuNavigationStore.selectVehicleMode(candidate)
                                    NiuRideModePrefs.select(context, candidate)
                                }
                            },
                            role = Role.RadioButton,
                        )
                        .padding(vertical = 2.dp),
                ) {
                    RadioButton(selected = active, onClick = null)
                    Text(
                        candidate.title,
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                        color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                    )
                }
            }
        }
        Text("电轻摩、电摩请选择摩托车。需单独开通高德摩托车服务（付费），也可用手机整屏投送地图。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (mode == NiuRideVehicleMode.MOTORCYCLE) {
            OutlinedTextField(
                value = nav.motorcyclePlate,
                onValueChange = { NiuNavigationStore.updateMotorcyclePlate(it) },
                label = { Text("摩托车号牌（可选，仅本次使用）") },
                singleLine = true,
                modifier = Modifier.fillMaxWidth(),
            )
            if (nav.motorcyclePlate.isNotBlank()) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(
                        checked = nav.motorcyclePlateConsent,
                        onCheckedChange = { NiuNavigationStore.setMotorcyclePlateConsent(it) },
                    )
                    Text("我同意规划摩托车路线时将号牌发送给高德地图，仅用于限行校验。",
                        style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                }
                if (!nav.motorcyclePlateConsent) {
                    Text("未同意时不会发送号牌，也不按号牌校验限行。",
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                TextButton(onClick = { NiuNavigationStore.clearMotorcyclePlate() }) { Text("清除号牌") }
            }
        }
        OutlinedButton(
            onClick = { gpxLauncher.launch(arrayOf("*/*")) },
            enabled = !nav.planning,
            modifier = Modifier.fillMaxWidth(),
        ) { Text("选择 GPX 路线（离线）") }
        OutlinedTextField(
            value = key,
            onValueChange = {
                val next = it.trim().take(128)
                if (next != key) {
                    key = next
                    NiuNavigationStore.cancelOnlineRequestsForInputChange()
                }
            },
            label = { Text("高德 Web 服务 Key（自备，仅内存）") },
            singleLine = true,
            visualTransformation = PasswordVisualTransformation(),
            modifier = Modifier.fillMaxWidth(),
        )
        Text("Key 仅保存在本次运行内存，不写入磁盘或日志。",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        OutlinedTextField(
            value = keywords,
            onValueChange = { keywords = it.take(80) },
            label = { Text("目的地关键词") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = city,
            onValueChange = { city = it.take(40) },
            label = { Text("城市（可选）") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(
                checked = consent,
                onCheckedChange = { checked ->
                    if (checked != consent) {
                        consent = checked
                        NiuNavigationStore.cancelOnlineRequestsForInputChange()
                    }
                },
            )
            Text("我同意在搜索/规划时把搜索词、当前位置与目的地发送给高德地图服务。",
                style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Button(
                onClick = {
                    NiuNavigationStore.rememberSessionKey(key)
                    scope.launch { NiuNavigationStore.search(context, key, keywords, city, consent) }
                },
                enabled = consent && key.isNotBlank() && keywords.isNotBlank() && !nav.planning,
                modifier = Modifier.weight(1f),
            ) { Text("搜索目的地") }
            TextButton(onClick = {
                NiuNavigationStore.forgetSessionKey()
                key = ""
            }) { Text("清除 Key") }
        }
        if (nav.planning) {
            Text("正在处理…", style = MaterialTheme.typography.bodySmall)
            TextButton(onClick = { NiuNavigationStore.cancelPending() }) { Text("取消") }
        }
        nav.pois.forEach { poi ->
            TextButton(
                onClick = { scope.launch { NiuNavigationStore.planTo(context, key, poi, consent) } },
                enabled = consent && key.isNotBlank() && !nav.planning,
                modifier = Modifier.fillMaxWidth(),
            ) { Text("规划到：${poi.name}${if (poi.address.isNotBlank()) " · ${poi.address}" else ""}") }
        }
        nav.message?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary) }
        nav.error?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
        nav.route?.let { route ->
            val total = if (route.totalMeters >= 1000.0) String.format(java.util.Locale.ROOT, "%.1f km", route.totalMeters / 1000.0)
            else String.format(java.util.Locale.ROOT, "%.0f m", route.totalMeters)
            val duration = route.durationSeconds?.let { seconds ->
                val safe = seconds.coerceAtLeast(0)
                if (safe >= 3600) String.format(java.util.Locale.ROOT, " · 全程约 %d 小时 %d 分钟", safe / 3600, (safe % 3600) / 60)
                else " · 全程约 ${((safe + 59) / 60).coerceAtLeast(1)} 分钟"
            }.orEmpty()
            Text(NiuNavRenderer.previewLabel(mode, route), style = MaterialTheme.typography.bodySmall,
                fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
            Text("${route.label} · 全程 $total$duration · ${if (route.hasTurnInstructions) "含转向提示" else "仅路线模式，无转向提示"}",
                style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
            Text("${route.mapLabel} · ${if (route.vehicleMode == null) "GPX 离线路线" else "高德路线"}", style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            route.restrictionNote?.takeIf { it.isNotBlank() }?.let { note ->
                Text(
                    "限行提示：$note",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (note.contains("未知")) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (route.steps.isNotEmpty()) {
                route.steps.take(3).forEachIndexed { index, step ->
                    Text("${index + 1}. ${step.instruction}", style = MaterialTheme.typography.bodySmall)
                }
            }
            TextButton(onClick = { NiuNavigationStore.clearRoute() }) { Text("清除路线") }
        }
        if (!niuHasLocationPermission(context)) {
            Text("尚未授予位置权限：可先在页面上方允许定位并开启预览；预览与规划不会自动开始仪表投屏。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
    }
}

@Composable
private fun NiuSourcePreview(
    service: ProjectionService,
    state: ProjectionState,
    mode: NiuWifiSourceMode,
    modifier: Modifier = Modifier,
) {
    val stats by NiuRideTracker.stats.collectAsState()
    val gpsStatus by NiuRideTracker.status.collectAsState()
    val heading by NiuRideTracker.heading.collectAsState()
    val nav by NiuNavigationStore.state.collectAsState()
    val settings = remember(state.model) { service.niuSettings(state.model) }
    val ratio = (settings.width.toFloat() / settings.height.coerceAtLeast(1)).coerceIn(1f, 3f)
    AndroidView(
        modifier = modifier.fillMaxWidth().aspectRatio(ratio),
        factory = { ctx -> NiuPreviewView(ctx) },
        update = { view ->
            view.mode = mode
            view.stats = stats
            view.heading = heading
            view.gpsStatus = gpsStatus
            view.route = nav.route
            view.vehicleMode = nav.vehicleMode
            view.invalidate()
        },
    )
    Text("仅使用真实定位（最近 5 秒内、精度 ≤ ${NIU_FIX_MAX_ACCURACY_M.toInt()} m）；无有效定位时显示 --。",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private class NiuPreviewView(context: Context) : View(context) {
    var mode: NiuWifiSourceMode = NiuWifiSourceMode.DASHBOARD
    var stats: NiuRideStats = NiuRideStats()
    var heading: Double? = null
    var gpsStatus: String = "尚未开启定位"
    var route: NiuRoute? = null
    var vehicleMode: NiuRideVehicleMode = NiuRideVehicleMode.BICYCLE
    private val bitmap = Bitmap.createBitmap(640, 360, Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(bitmap)
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG)

    override fun onDraw(target: Canvas) {
        target.drawColor(Color.BLACK)
        if (mode == NiuWifiSourceMode.NAVIGATION) {
            NiuNavRenderer.render(canvas, bitmap.width, bitmap.height, route, stats, heading, gpsStatus, vehicleMode)
        } else {
            NiuDashboardRenderer.render(canvas, bitmap.width, bitmap.height, stats, gpsStatus)
        }
        val rect = niuFitRect(bitmap.width, bitmap.height, width.coerceAtLeast(1), height.coerceAtLeast(1))
        target.drawBitmap(bitmap, null, RectF(rect[0], rect[1], rect[2], rect[3]), paint)
    }
}
