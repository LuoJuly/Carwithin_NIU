package com.example.carwithin

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.media.projection.MediaProjectionManager
import android.view.View
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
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
import androidx.compose.ui.graphics.Color as ComposeColor
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.style.TextOverflow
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
    val stats by NiuRideTracker.stats.collectAsState()
    val voiceHost = remember { NiuRideVoiceHost(context) }
    var selected by remember { mutableStateOf(NiuWifiSourcePrefs.selected(context)) }
    var permissionTick by remember { mutableStateOf(0) }
    var previewWanted by remember { mutableStateOf(false) }
    var wasIndependentActive by remember { mutableStateOf(false) }
    var localMessage by remember { mutableStateOf<String?>(null) }
    var lifecycleVisible by remember {
        mutableStateOf(lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
    }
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
        NiuNavigationStore.restoreRecentDestinations(context)
        NiuNavigationStore.restoreVoicePreference(context)
        NiuNavigationStore.restoreAutoReplanOption(context)
    }
    LaunchedEffect(selected, lifecycleVisible) {
        val navigationVisible = selected == NiuWifiSourceMode.NAVIGATION && lifecycleVisible
        NiuNavigationStore.setNavigationUiVisible(navigationVisible)
        if (!navigationVisible && !service.niuIndependentState.value.running) {
            NiuNavigationStore.cancelBasemapRequests()
        }
    }
    LaunchedEffect(stats, navState, permissionTick, selected, lifecycleVisible) {
        val permission = niuHasLocationPermission(context)
        val route = navState.route
        val position = stats.takeIf { it.hasRecentFix }?.position
        if (selected == NiuWifiSourceMode.NAVIGATION && lifecycleVisible && permission) {
            NiuNavigationStore.onTrackerSample(context, stats, android.os.SystemClock.elapsedRealtime())
        }
        voiceHost.update(NiuVoiceInput(
            enabled = navState.voiceEnabled,
            navigationActive = navState.navigationActive,
            permissionGranted = permission,
            hasRecentFix = stats.hasRecentFix,
            route = route,
            follow = niuFollowRoute(route, position),
            endpointDistanceMeters = if (position != null && route != null && route.points.isNotEmpty()) {
                niuDistanceMeters(position, route.points.last())
            } else null,
        ))
    }
    DisposableEffect(voiceHost) {
        onDispose { voiceHost.shutdown() }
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
            when (event) {
                Lifecycle.Event.ON_START -> lifecycleVisible = true
                Lifecycle.Event.ON_STOP -> {
                    lifecycleVisible = false
                    NiuNavigationStore.setNavigationUiVisible(false)
                    if (!service.niuIndependentState.value.running) NiuNavigationStore.cancelBasemapRequests()
                    NiuNavigationStore.cancelPending()
                    previewWanted = false
                    voiceHost.reset()
                    if (!service.niuIndependentState.value.running) NiuRideTracker.stop()
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            lifecycleVisible = false
            NiuNavigationStore.setNavigationUiVisible(false)
            if (!service.niuIndependentState.value.running) NiuNavigationStore.cancelBasemapRequests()
            NiuNavigationStore.cancelPending()
            previewWanted = false
            voiceHost.stop()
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
                            NiuNavigationStore.stopNavigation()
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
            Text("手机预览 · ${if (selected == NiuWifiSourceMode.NAVIGATION) "独立地图" else "骑行仪表"}",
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
    val stats by NiuRideTracker.stats.collectAsState()
    var key by remember { mutableStateOf(NiuNavigationStore.sessionKey()) }
    var keywords by remember { mutableStateOf("") }
    var city by remember { mutableStateOf("") }
    var consent by remember { mutableStateOf(false) }
    var showAllRecents by remember { mutableStateOf(false) }
    var confirmClearRecents by remember { mutableStateOf(false) }
    var showKeyHelp by remember { mutableStateOf(false) }
    var showSdkInfo by remember { mutableStateOf(false) }
    val uriHandler = LocalUriHandler.current
    val signingSha1 = remember(context) { niuSigningCertificateSha1(context) }
    val mode = nav.vehicleMode
    val gpxLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch { NiuNavigationStore.loadGpx(context, uri) }
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) {
        Text("独立地图设置", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.Bold)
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
        Text("Key 仅保存在本次运行内存，不写入磁盘或日志。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        TextButton(onClick = { showKeyHelp = !showKeyHelp }) {
            Text(if (showKeyHelp) "收起如何获取" else "如何获取高德 Web 服务 Key")
        }
        if (showKeyHelp) {
            Text(
                "请在高德开放平台控制台选择「Web服务」创建 Key，不要选择 Android平台、iOS平台或 Web端(JS API)。当前在线搜索、路线规划、偏航自动重算与天气使用 Web 服务 Key，不需要填写包名或证书 SHA-1。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            TextButton(onClick = { runCatching { uriHandler.openUri("https://console.amap.com/dev/key/app") } }) {
                Text("打开高德开放平台控制台（https://console.amap.com/dev/key/app）")
            }
            TextButton(onClick = { showSdkInfo = !showSdkInfo }) {
                Text(if (showSdkInfo) "收起 Android SDK 信息（仅参考）" else "查看 Android SDK 信息（仅参考）")
            }
            if (showSdkInfo) {
                val buildLabel = if (BuildConfig.DEBUG) "debug（调试）" else "release（发布）"
                Text("当前构建：$buildLabel。以下仅用于 Android SDK 配置，当前 Web 服务 Key 不需要它们；仅展示当前安装包实际值。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("包名：${context.packageName}", style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                    TextButton(onClick = { niuCopyToClipboard(context, "包名", context.packageName) }) { Text("复制") }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("签名证书 SHA-1：${signingSha1 ?: "读取失败"}", style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                    if (signingSha1 != null) {
                        TextButton(onClick = { niuCopyToClipboard(context, "SHA-1", signingSha1) }) { Text("复制") }
                    }
                }
            }
        }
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
                        NiuNavigationStore.setOnlineConsent(checked)
                    }
                },
            )
            Text("我同意在搜索、路线规划及偏航自动重算时向高德地图发送搜索词、当前位置与目的地；路线总览与导航时发送地图中心坐标以加载高德底图；如启用天气同意，另发送当前位置获取本地天气；保留天气单独同意开关。仅使用高德 Web 服务，不包含其它地图提供商。",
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
        val recents = nav.recentDestinations
        if (recents.isNotEmpty()) {
            Text("最近目的地（仅保存在本机，不含 Key 或号牌）", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
            val visibleRecents = if (showAllRecents) recents.take(NIU_RECENT_DESTINATIONS_LIMIT)
            else recents.take(NIU_RECENT_DESTINATIONS_COLLAPSED)
            visibleRecents.forEach { recent ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(
                        onClick = { scope.launch { NiuNavigationStore.planTo(context, key, recent.toPoi(), consent) } },
                        enabled = consent && key.isNotBlank() && !nav.planning,
                        modifier = Modifier.weight(1f),
                    ) {
                        Text("再次规划：${recent.name}${if (recent.address.isNotBlank()) " · ${recent.address}" else ""}")
                    }
                    TextButton(onClick = { NiuNavigationStore.deleteRecentDestination(context, recent) }) { Text("删除") }
                }
            }
            if (recents.size > NIU_RECENT_DESTINATIONS_COLLAPSED) {
                TextButton(onClick = { showAllRecents = !showAllRecents }) {
                    Text(if (showAllRecents) "收起最近目的地" else "查看全部（${recents.size}）")
                }
            }
            if (confirmClearRecents) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("确认清空全部最近目的地？", style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                    TextButton(onClick = {
                        confirmClearRecents = false
                        NiuNavigationStore.clearRecentDestinations(context)
                    }) { Text("确认清空") }
                    TextButton(onClick = { confirmClearRecents = false }) { Text("取消") }
                }
            } else {
                TextButton(onClick = { confirmClearRecents = true }) { Text("清空全部最近目的地") }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(
                checked = nav.voiceEnabled,
                onCheckedChange = { NiuNavigationStore.setVoiceEnabled(context, it) },
            )
            Text("语音播报（默认关闭，系统中文 TTS；仅在导航中播报真实转向与到达）",
                style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(
                checked = nav.weatherConsent,
                onCheckedChange = { NiuNavigationStore.setWeatherConsent(it) },
            )
            Text("同意在在线规划/导航时向高德发送当前位置以获取本地天气（仅高德在线路线，30 分钟内存缓存）",
                style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
        }
        Text("偏航自动重算（仅在线路线，需已开启在线同意/Key 并同意自动重算也向高德发送当前位置与目的地；默认 50 m）",
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            listOf(0 to "关闭", 30 to "30 m", 50 to "50 m", 100 to "100 m").forEach { (meters, label) ->
                val selected = nav.autoReplanMeters == meters
                TextButton(onClick = { NiuNavigationStore.setAutoReplanOption(context, meters) }) {
                    Text((if (selected) "● " else "○ ") + label, fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal)
                }
            }
        }
        nav.message?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary) }
        nav.autoReplanNotice?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary) }
        nav.basemapStatus?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error) }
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
            val basemap = nav.basemap
            val basemapPosition = stats.takeIf { it.hasRecentFix }?.position
            val basemapReady = basemap != null && route.vehicleMode != null &&
                basemap.isFollowing == nav.navigationActive &&
                (!nav.navigationActive || (basemapPosition != null &&
                    niuBasemapCovers(basemap, basemapPosition, 0.02)))
            Text(NiuNavRenderer.routeMapSourceText(route, basemapReady), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            route.restrictionNote?.takeIf { it.isNotBlank() }?.let { note ->
                Text(
                    "限行提示：$note",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (note.contains("未知")) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            nav.weather?.let { weather ->
                val current = listOf(weather.weather, weather.temperature.takeIf { it.isNotBlank() }?.let { "${it}°" })
                    .filterNotNull().filter { it.isNotBlank() }.joinToString(" ")
                val dayNight = listOfNotNull(
                    weather.dayTemp?.takeIf { it.isNotBlank() }?.let { "白天 $it°" },
                    weather.nightTemp?.takeIf { it.isNotBlank() }?.let { "夜间 $it°" },
                ).joinToString(" / ")
                Text(
                    listOf(weather.district, current, dayNight).filter { it.isNotBlank() }.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (route.steps.isNotEmpty()) {
                route.steps.take(3).forEachIndexed { index, step ->
                    Text("${index + 1}. ${step.instruction}", style = MaterialTheme.typography.bodySmall)
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (nav.navigationActive) {
                    Button(
                        onClick = { NiuNavigationStore.stopNavigation() },
                        modifier = Modifier.weight(1f),
                    ) { Text("结束导航") }
                } else {
                    Button(
                        onClick = { NiuNavigationStore.startNavigation() },
                        enabled = route.points.size >= 2 && !nav.planning,
                        modifier = Modifier.weight(1f),
                    ) { Text("开始导航") }
                }
                TextButton(onClick = { NiuNavigationStore.clearRoute() }) { Text("清除路线") }
            }
            Text(
                if (nav.navigationActive) "导航中：航向朝上跟随真实 GPS 定位，结束导航返回总览并保留路线。"
                else "路线总览：显示完整路线；点击「开始导航」按真实定位航向朝上跟随。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text("开始/结束导航只影响地图跟随与语音，不会启动或停止定位预览/仪表投屏。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
    val configuration = LocalConfiguration.current
    val darkTheme = (configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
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
            view.routeAlternatives = nav.alternatives
            view.weather = nav.weather
            view.basemap = nav.basemap
            view.vehicleMode = nav.vehicleMode
            view.navigationActive = nav.navigationActive
            view.darkTheme = darkTheme
            view.invalidate()
        },
    )
    val routes = if (nav.alternatives.isNotEmpty()) nav.alternatives else listOfNotNull(nav.route)
    if (!nav.navigationActive && nav.route != null && routes.isNotEmpty()) {
        val durationValues = routes.map { it.durationSeconds }
        val minDuration = durationValues.filterNotNull().minOrNull()
        val fastestIndex = if (routes.size > 1 && minDuration != null && durationValues.count { it == minDuration } == 1) {
            durationValues.indexOf(minDuration)
        } else -1
        val minDistance = routes.minOfOrNull { it.totalMeters }
        val shortestIndex = if (routes.size > 1 && minDistance != null &&
            routes.count { kotlin.math.abs(it.totalMeters - minDistance) < 0.5 } == 1
        ) routes.indexOfFirst { kotlin.math.abs(it.totalMeters - minDistance) < 0.5 } else -1
        val nowMs = System.currentTimeMillis()
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            routes.forEachIndexed { index, option ->
                val selected = index == nav.selectedRouteIndex
                val duration = option.durationSeconds
                val arrival = duration?.let { niuEtaClock(nowMs, it) }
                val via = option.viaRoad ?: option.steps.firstOrNull()?.let { step ->
                    "${option.steps.size} 段 · ${step.instruction}"
                } ?: option.label
                Surface(
                    modifier = Modifier.width(190.dp).clickable(enabled = !nav.planning) {
                        NiuNavigationStore.selectRouteVariant(index)
                    },
                    shape = RoundedCornerShape(12.dp),
                    color = if (selected) ComposeColor(0xFFE3F1FF) else MaterialTheme.colorScheme.surface,
                    border = BorderStroke(
                        if (selected) 2.dp else 1.dp,
                        if (selected) ComposeColor(0xFF1F6FFF) else MaterialTheme.colorScheme.outlineVariant,
                    ),
                    tonalElevation = 0.dp,
                ) {
                    Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("路线 ${index + 1}", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
                            if (index == fastestIndex) {
                                Text(" · 最快", style = MaterialTheme.typography.bodySmall, color = ComposeColor(0xFF0D9488))
                            }
                            if (index == shortestIndex) {
                                Text(" · 最短", style = MaterialTheme.typography.bodySmall, color = ComposeColor(0xFF1769E0))
                            }
                        }
                        Text(
                            duration?.let { niuFormatMinutes(it) } ?: "--",
                            style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Bold,
                        )
                        Text(
                            niuFormatDistance(option.totalMeters) + (arrival?.let { " · 预计 $it" } ?: ""),
                            style = MaterialTheme.typography.bodySmall,
                        )
                        Text(
                            via,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
    Text("仅使用真实定位（最近 5 秒内、精度 ≤ ${NIU_FIX_MAX_ACCURACY_M.toInt()} m）；无有效定位时显示 --。",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private fun niuCopyToClipboard(context: Context, label: String, text: String) {
    runCatching {
        val clipboard = context.getSystemService(android.content.ClipboardManager::class.java) ?: return
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText(label, text))
    }
}

private fun niuSigningCertificateSha1(context: Context): String? = runCatching {
    val packageManager = context.packageManager
    val signatures: Array<android.content.pm.Signature> = if (android.os.Build.VERSION.SDK_INT >= 28) {
        val info = if (android.os.Build.VERSION.SDK_INT >= 33) {
            packageManager.getPackageInfo(
                context.packageName,
                android.content.pm.PackageManager.PackageInfoFlags.of(
                    android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES.toLong()
                ),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(context.packageName, android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES)
        }
        val signing = info.signingInfo
        if (signing == null) emptyArray()
        else if (signing.hasMultipleSigners()) signing.apkContentsSigners
        else signing.signingCertificateHistory ?: emptyArray()
    } else {
        @Suppress("DEPRECATION")
        packageManager.getPackageInfo(
            context.packageName,
            android.content.pm.PackageManager.GET_SIGNATURES,
        ).signatures ?: emptyArray()
    }
    val cert = signatures.firstOrNull() ?: return@runCatching null
    val digest = java.security.MessageDigest.getInstance("SHA-1").digest(cert.toByteArray())
    digest.joinToString(":") { String.format(java.util.Locale.ROOT, "%02X", it.toInt() and 0xFF) }
}.getOrNull()

private class NiuPreviewView(context: Context) : View(context) {
    var mode: NiuWifiSourceMode = NiuWifiSourceMode.DASHBOARD
    var stats: NiuRideStats = NiuRideStats()
    var heading: Double? = null
    var gpsStatus: String = "尚未开启定位"
    var route: NiuRoute? = null
    var routeAlternatives: List<NiuRoute> = emptyList()
    var weather: NiuWeather? = null
    var basemap: NiuBasemapTile? = null
    var vehicleMode: NiuRideVehicleMode = NiuRideVehicleMode.BICYCLE
    var navigationActive: Boolean = false
    var darkTheme: Boolean = true

    override fun onDraw(target: Canvas) {
        val width = width.coerceAtLeast(1)
        val height = height.coerceAtLeast(1)
        target.drawColor(Color.BLACK)
        if (mode == NiuWifiSourceMode.NAVIGATION) {
            NiuNavRenderer.render(
                target, width, height, route, stats, heading, gpsStatus, vehicleMode,
                navigationActive, darkTheme, routeAlternatives = routeAlternatives, weather = weather, basemap = basemap,
            )
        } else {
            NiuDashboardRenderer.render(target, width, height, stats, gpsStatus)
        }
    }
}
