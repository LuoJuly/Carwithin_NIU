package com.example.carwithin

import android.Manifest
import android.app.Activity
import android.content.Context
import android.media.projection.MediaProjectionManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal fun niuSourceFullLabel(mode: NiuWifiSourceMode): String = when (mode) {
    NiuWifiSourceMode.CARLIFE -> "CarLife 默认"
    NiuWifiSourceMode.NAVIGATION -> "独立地图"
    NiuWifiSourceMode.DASHBOARD -> "骑行仪表"
    NiuWifiSourceMode.SCREEN -> "手机整屏"
}

internal fun niuSourceShortLabel(mode: NiuWifiSourceMode): String = when (mode) {
    NiuWifiSourceMode.CARLIFE -> "CarLife"
    NiuWifiSourceMode.NAVIGATION -> "地图"
    NiuWifiSourceMode.DASHBOARD -> "仪表"
    NiuWifiSourceMode.SCREEN -> "整屏"
}

@Composable
internal fun NiuSegmentedPillBar(
    labels: List<Pair<String, String>>,
    selectedIndex: Int,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onSelected: (Int) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val useShort = maxWidth < 280.dp
        Surface(
            shape = RoundedCornerShape(15.dp),
            color = colors.surfaceVariant,
            tonalElevation = 0.dp,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                labels.forEachIndexed { index, (full, short) ->
                    val chosen = index == selectedIndex
                    val selectedShape = RoundedCornerShape(12.dp)
                    val background = if (chosen) colors.surface else Color.Transparent
                    val content = if (enabled) {
                        if (chosen) colors.onSurface else colors.onSurfaceVariant
                    } else colors.onSurfaceVariant.copy(alpha = 0.55f)
                    Box(
                        modifier = Modifier.weight(1f).heightIn(min = 40.dp)
                            .clip(selectedShape).background(background)
                            .clickable(enabled = enabled, role = Role.Tab) { onSelected(index) }
                            .padding(horizontal = 2.dp, vertical = 8.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = if (useShort) short else full,
                            style = if (useShort) MaterialTheme.typography.labelMedium
                            else MaterialTheme.typography.labelSmall,
                            fontWeight = if (chosen) FontWeight.Bold else FontWeight.Medium,
                            color = content,
                            textAlign = TextAlign.Center,
                            maxLines = 1,
                            softWrap = false,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

/** Shared selection, status, permission launchers and guarded start/stop for Home and detail. */
internal class NiuIndependentControl(
    private val service: ProjectionService?,
    private val appContext: Context,
) {
    var selected by mutableStateOf(NiuWifiSourcePrefs.selected(appContext))
    var localMessage by mutableStateOf<String?>(null)
    var permissionTick by mutableStateOf(0)
    var key by mutableStateOf(NiuNavigationStore.sessionKey())
    internal var keyEdited: Boolean = false
    private var pendingStartMode: NiuWifiSourceMode? = null
    private var awaitingScreenConsent = false
    private var requestLocationAction: (() -> Unit)? = null
    private var requestScreenAction: (() -> Unit)? = null
    private var onStartCarLife: () -> Boolean = { false }
    private var onStopCarLife: () -> Unit = {}

    fun bindLifecycleCallbacks(startCarLife: () -> Boolean, stopCarLife: () -> Unit) {
        onStartCarLife = startCarLife
        onStopCarLife = stopCarLife
    }

    fun bindLaunchers(requestLocation: () -> Unit, requestScreen: () -> Unit) {
        requestLocationAction = requestLocation
        requestScreenAction = requestScreen
    }

    fun detachLaunchers() {
        requestLocationAction = null
        requestScreenAction = null
    }

    private fun independent(): NiuIndependentState =
        service?.niuIndependentState?.value ?: NiuIndependentState()

    private fun projectionState(): ProjectionState = service?.state?.value ?: ProjectionState()

    val busyOther: Boolean
        get() {
            val state = projectionState()
            val independent = independent()
            return state.carLifeRunning || state.outputRunning ||
                (state.connecting && !independent.pending && !independent.running)
        }

    val selectingLocked: Boolean
        get() {
            val independent = independent()
            return independent.running || independent.pending || busyOther
        }

    fun selectMode(mode: NiuWifiSourceMode) {
        if (selectingLocked || selected == mode) return
        if (selected == NiuWifiSourceMode.NAVIGATION && mode != NiuWifiSourceMode.NAVIGATION) {
            NiuNavigationStore.stopNavigation()
            NiuNavigationStore.cancelPending()
            NiuNavigationStore.clearPois()
            NiuNavigationStore.clearMotorcyclePlate()
        }
        selected = mode
        localMessage = null
        service?.selectNiuWifiSource(mode)
    }

    fun requestLocationForPreview() {
        pendingStartMode = null
        val action = requestLocationAction
        if (action == null) {
            localMessage = "无法打开定位权限请求，请在系统设置中允许定位"
        } else action()
    }

    fun requestStartSelected() {
        val svc = service ?: return
        val independent = independent()
        val state = projectionState()
        if (independent.running || independent.pending) {
            stopOrCancel()
            return
        }
        if (selected == NiuWifiSourceMode.CARLIFE && state.carLifeRunning) {
            onStopCarLife()
            return
        }
        if (busyOther) {
            localMessage = "CarLife 或其他投屏运行中，请先停止后再开始。"
            return
        }
        localMessage = null
        when (selected) {
            NiuWifiSourceMode.CARLIFE -> {
                if (state.carLifeRunning) onStopCarLife()
                else if (!onStartCarLife()) localMessage = "无法启动 CarLife，请查看连接设置。"
            }
            NiuWifiSourceMode.NAVIGATION, NiuWifiSourceMode.DASHBOARD -> {
                if (!niuHasLocationPermission(appContext)) {
                    pendingStartMode = selected
                    val action = requestLocationAction
                    if (action == null) {
                        pendingStartMode = null
                        localMessage = "无法打开定位权限请求，请在系统设置中允许定位"
                    } else action()
                } else if (!svc.startIndependentNiuSource(selected, null)) {
                    localMessage = "无法开始独立投屏，请查看状态说明。"
                }
            }
            NiuWifiSourceMode.SCREEN -> {
                if (awaitingScreenConsent) return
                val action = requestScreenAction
                if (action == null) {
                    localMessage = "无法打开系统录屏授权，请稍后重试。"
                } else {
                    awaitingScreenConsent = true
                    action()
                }
            }
        }
    }

    fun stopOrCancel() {
        service?.stopIndependentNiuSource()
        localMessage = null
    }

    fun handleLocationPermissionResult(grants: Map<String, Boolean>) {
        permissionTick++
        val granted = grants[Manifest.permission.ACCESS_FINE_LOCATION] == true ||
            grants[Manifest.permission.ACCESS_COARSE_LOCATION] == true ||
            niuHasLocationPermission(appContext)
        val pending = pendingStartMode
        pendingStartMode = null
        if (!granted) {
            localMessage = "未授予位置权限，无法读取真实 GPS 定位。"
            if (!independent().running && !independent().pending) {
                NiuRideTracker.setLocalPreview(appContext, false)
            }
            service?.reportNiuIndependentNotice(localMessage.orEmpty())
            return
        }
        if (pending != null && pending == selected && pending in setOf(
                NiuWifiSourceMode.NAVIGATION, NiuWifiSourceMode.DASHBOARD,
            )) {
            val ok = service?.startIndependentNiuSource(pending, null) == true
            localMessage = if (ok) null else "无法开始独立投屏，请查看状态说明。"
            service?.reportNiuIndependentNotice(
                if (ok) "定位权限已授予，正在按所选模式开始独立投屏" else "定位权限已授予，但独立投屏未启动",
            )
        } else {
            localMessage = "定位权限已授予，本地预览将自动开始；点击开始才会连接仪表。"
        }
    }

    fun handleScreenConsentResult(resultCode: Int, data: android.content.Intent?) {
        awaitingScreenConsent = false
        val message = if (resultCode == Activity.RESULT_OK && data != null) {
            val ok = service?.startIndependentNiuSource(NiuWifiSourceMode.SCREEN, data) == true
            if (ok) null else "无法开始手机整屏发送，请查看状态说明。"
        } else {
            "已取消系统录屏授权，未开始手机整屏发送。"
        }
        localMessage = message
        if (message != null) service?.reportNiuIndependentNotice(message)
    }

    fun screenConsentLaunchFailed(message: String) {
        awaitingScreenConsent = false
        localMessage = message
    }

    fun onHostResume() {
        permissionTick++
    }

    fun updateKey(raw: String) {
        val next = niuNormalizeAmapKey(raw)
        if (next == key) return
        keyEdited = true
        key = next
        // Revoke current online work before writing the new key so no request starts with mixed state.
        NiuNavigationStore.cancelOnlineRequestsForInputChange()
        NiuNavigationStore.updateSessionKeyInput(appContext, next)
    }

    fun restoreKeyIfNeeded(restored: String) {
        if (!keyEdited && key.isEmpty() && restored.isNotEmpty()) key = restored
    }

    fun clearKey() {
        keyEdited = true
        key = ""
        NiuNavigationStore.forgetSessionKey(appContext)
    }
}

@Composable
internal fun rememberNiuIndependentControl(
    service: ProjectionService?,
    onStartCarLife: () -> Boolean,
    onStopCarLife: () -> Unit,
    loadSavedKey: Boolean = true,
): NiuIndependentControl {
    val context = LocalContext.current
    val control = remember(service) {
        NiuIndependentControl(service, context.applicationContext)
    }
    SideEffect { control.bindLifecycleCallbacks(onStartCarLife, onStopCarLife) }
    val locationLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { grants -> control.handleLocationPermissionResult(grants) }
    val screenLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) { result -> control.handleScreenConsentResult(result.resultCode, result.data) }
    SideEffect {
        control.bindLaunchers(
            requestLocation = {
                locationLauncher.launch(arrayOf(
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                ))
            },
            requestScreen = {
                try {
                    val manager = context.getSystemService(MediaProjectionManager::class.java)
                    if (manager == null) {
                        control.screenConsentLaunchFailed("系统不支持 MediaProjection 录屏")
                    } else {
                        screenLauncher.launch(manager.createScreenCaptureIntent())
                    }
                } catch (_: Exception) {
                    control.screenConsentLaunchFailed("无法打开系统录屏授权，请稍后重试")
                }
            },
        )
    }
    LaunchedEffect(control, service, loadSavedKey) {
        if (service != null && loadSavedKey) {
            val state = service.niuIndependentState.value
            if (!state.running && !state.pending && state.mode != control.selected) {
                service.selectNiuWifiSource(control.selected)
            }
        }
    }
    LaunchedEffect(control, loadSavedKey) {
        if (!loadSavedKey) return@LaunchedEffect
        val restored = withContext(Dispatchers.IO) {
            NiuNavigationStore.restoreSavedSessionKey(context.applicationContext)
        }
        control.restoreKeyIfNeeded(restored)
    }
    DisposableEffect(control) {
        onDispose { control.detachLaunchers() }
    }
    return control
}

@Composable
internal fun NiuIndependentHomeCard(
    service: ProjectionService,
    control: NiuIndependentControl,
    onOpen: () -> Unit,
) {
    val independent by service.niuIndependentState.collectAsState()
    val projection by service.state.collectAsState()
    val colors = MaterialTheme.colorScheme
    val labels = NiuWifiSourceMode.entries.map { niuSourceShortLabel(it) to niuSourceShortLabel(it) }
    val active = independent.running || independent.pending
    val selected = control.selected
    Group("小牛独立投屏来源") {
        Column(
            Modifier.padding(horizontal = 14.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            NiuSegmentedPillBar(
                labels = labels,
                selectedIndex = selected.ordinal,
                enabled = !control.selectingLocked,
            ) { index -> control.selectMode(NiuWifiSourceMode.entries[index]) }
            Text(
                "地图与骑行仪表在独立投屏页面本地预览；开始后才连接仪表，不影响 CarLife 默认流程。",
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
            )
            Text(
                when {
                    independent.pending -> "等待中：${independent.status}"
                    independent.running -> "运行中：${independent.status}"
                    else -> independent.status.ifBlank { "${niuSourceFullLabel(selected)} · 未开始" }
                },
                style = MaterialTheme.typography.bodySmall,
                color = if (active) colors.primary else colors.onSurfaceVariant,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            FilledTonalButton(
                onClick = onOpen,
                modifier = Modifier.fillMaxWidth().heightIn(min = 44.dp),
                shape = RoundedCornerShape(14.dp),
            ) { Text("打开独立投屏画面/控制") }
            val carLifeActive = selected == NiuWifiSourceMode.CARLIFE && projection.carLifeRunning
            Button(
                onClick = { control.requestStartSelected() },
                enabled = active || carLifeActive || !control.busyOther,
                modifier = Modifier.fillMaxWidth().heightIn(min = 46.dp),
                shape = RoundedCornerShape(14.dp),
            ) {
                Text(
                    when {
                        independent.pending -> "取消等待"
                        independent.running -> "停止独立投屏"
                        carLifeActive -> "停止 CarLife"
                        selected == NiuWifiSourceMode.CARLIFE -> "启动 CarLife"
                        else -> "开始独立投屏"
                    },
                )
            }
            control.localMessage?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = colors.error)
            }
        }
    }
}

@Composable
internal fun NiuIndependentPage(
    service: ProjectionService,
    state: ProjectionState,
    control: NiuIndependentControl,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val independent by service.niuIndependentState.collectAsState()
    val nav by NiuNavigationStore.state.collectAsState()
    val stats by NiuRideTracker.stats.collectAsState()
    val gpsStatus by NiuRideTracker.status.collectAsState()
    val voiceHost = remember { NiuRideVoiceHost(context) }
    val selected = control.selected
    val gpsMode = selected == NiuWifiSourceMode.NAVIGATION || selected == NiuWifiSourceMode.DASHBOARD
    var lifecycleVisible by remember {
        mutableStateOf(lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED))
    }
    val permissionTick = control.permissionTick
    val hasPermission = niuHasLocationPermission(context)
    val settings = remember(state.model) { service.niuSettings(state.model) }
    val projectionSampleOwner = independent.running && !independent.pending

    LaunchedEffect(Unit) {
        NiuNavigationStore.restoreVehicleMode(NiuRideModePrefs.selected(context))
        NiuNavigationStore.restoreRecentDestinations(context)
        NiuNavigationStore.restoreVoicePreference(context)
        NiuNavigationStore.restoreAutoReplanOption(context)
    }
    LaunchedEffect(selected, lifecycleVisible) {
        val navigationVisible = selected == NiuWifiSourceMode.NAVIGATION && lifecycleVisible
        NiuNavigationStore.setNavigationUiVisible(navigationVisible)
        val current = service.niuIndependentState.value
        val isProjecting = niuIndependentProjectionOwnsNavigation(current.running, current.pending)
        if (!navigationVisible && !isProjecting) {
            NiuNavigationStore.cancelBasemapRequests()
        }
    }
    // Local foreground preview starts automatically for map/dashboard while this page is visible.
    // It never starts instrument connection or transport; granting permission retries automatically.
    LaunchedEffect(selected, permissionTick, lifecycleVisible) {
        val active = (selected == NiuWifiSourceMode.NAVIGATION || selected == NiuWifiSourceMode.DASHBOARD) &&
            lifecycleVisible && niuHasLocationPermission(context)
        NiuRideTracker.setLocalPreview(context, active)
    }
    LaunchedEffect(stats, nav, permissionTick, selected, lifecycleVisible, projectionSampleOwner) {
        val permission = niuHasLocationPermission(context)
        val route = nav.route
        val position = stats.takeIf { it.hasRecentFix }?.position
        if (selected == NiuWifiSourceMode.NAVIGATION && lifecycleVisible && permission && !projectionSampleOwner) {
            NiuNavigationStore.onTrackerSample(context, stats, android.os.SystemClock.elapsedRealtime())
        }
        voiceHost.update(NiuVoiceInput(
            enabled = nav.voiceEnabled,
            navigationActive = nav.navigationActive,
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
    DisposableEffect(lifecycleOwner, service) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> {
                    lifecycleVisible = true
                    control.onHostResume()
                }
                Lifecycle.Event.ON_STOP -> {
                    lifecycleVisible = false
                    NiuNavigationStore.setNavigationUiVisible(false)
                    val current = service.niuIndependentState.value
                    val isProjecting = niuIndependentProjectionOwnsNavigation(current.running, current.pending)
                    NiuRideTracker.setLocalPreview(context, false)
                    if (!isProjecting) {
                        NiuNavigationStore.cancelBasemapRequests()
                        NiuNavigationStore.cancelPending()
                        voiceHost.reset()
                    }
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            lifecycleVisible = false
            NiuNavigationStore.setNavigationUiVisible(false)
            val current = service.niuIndependentState.value
            val isProjecting = niuIndependentProjectionOwnsNavigation(current.running, current.pending)
            NiuRideTracker.setLocalPreview(context, false)
            if (!isProjecting) {
                NiuNavigationStore.cancelBasemapRequests()
                NiuNavigationStore.cancelPending()
            }
            voiceHost.stop()
        }
    }

    val active = independent.running || independent.pending
    Group("投屏来源") {
        Column(
            Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            NiuSegmentedPillBar(
                labels = NiuWifiSourceMode.entries.map { niuSourceFullLabel(it) to niuSourceShortLabel(it) },
                selectedIndex = selected.ordinal,
                enabled = !control.selectingLocked,
            ) { index -> control.selectMode(NiuWifiSourceMode.entries[index]) }
            Text(
                selected.summary,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                "状态：${independent.status}",
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.Bold,
                color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
            )
            if (independent.detail.isNotBlank()) {
                Text(independent.detail, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(
                "输出 ${settings.width}×${settings.height} · ${settings.effectiveFps()} FPS",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(
                onClick = { control.requestStartSelected() },
                enabled = active || (selected == NiuWifiSourceMode.CARLIFE && state.carLifeRunning) || !control.busyOther,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                shape = RoundedCornerShape(14.dp),
            ) {
                Text(
                    when {
                        independent.pending -> "取消等待"
                        independent.running -> "停止独立投屏"
                        selected == NiuWifiSourceMode.CARLIFE && state.carLifeRunning -> "停止 CarLife"
                        selected == NiuWifiSourceMode.CARLIFE -> "启动 CarLife"
                        else -> "开始独立投屏"
                    },
                )
            }
            if (control.busyOther && !active) {
                Text("CarLife 或其他投屏运行中，请先停止后再开始。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            control.localMessage?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            if (independent.pending) {
                Text("等待 Wi-Fi 入网/路由时可点击上方取消；超时或失败会自动释放本次授权。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (independent.mode != NiuWifiSourceMode.CARLIFE && independent.mode == selected) {
                Text(independent.reconnectGuidance, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (selected == NiuWifiSourceMode.CARLIFE && !independent.running) {
                Text("CarLife（默认）沿用原有本机 CarLife 与会话流程。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (selected == NiuWifiSourceMode.SCREEN) {
                Text("系统录屏授权后发送手机整屏；不录音、不录制、不保存画面，本页不回放以避免镜像递归。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }

    if (gpsMode) {
        Group("本机预览") {
            Column(
                Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    if (selected == NiuWifiSourceMode.NAVIGATION) {
                        NiuNavRenderer.previewLabel(nav.vehicleMode, nav.route)
                    } else {
                        "真实 GPS 速度、行程里程与时间"
                    },
                    style = MaterialTheme.typography.bodySmall,
                    fontWeight = FontWeight.Bold,
                    color = MaterialTheme.colorScheme.primary,
                )
                if (!hasPermission) {
                    Surface(
                        shape = RoundedCornerShape(14.dp),
                        color = MaterialTheme.colorScheme.secondaryContainer,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(
                            Modifier.padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text("需要位置权限", fontWeight = FontWeight.Bold,
                                color = MaterialTheme.colorScheme.onSecondaryContainer)
                            Text("允许定位后自动开始本页预览；不会连接仪表或开始投屏。若系统未弹出授权，请在应用权限中允许位置。",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSecondaryContainer)
                            Button(onClick = { control.requestLocationForPreview() }) {
                                Text("允许定位并预览")
                            }
                        }
                    }
                } else {
                    Text(
                        when {
                            independent.running -> "本页预览与独立投屏共用真实定位，不会重复启动 GPS。"
                            independent.pending -> "等待 Wi-Fi 路由期间保持本页定位预览。"
                            else -> "本页自动预览中，不连接仪表；离开页面或切到后台会停止定位预览。"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (!hasPermission) {
                    Text("当前定位：$gpsStatus", style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                NiuSourcePreview(service, state, selected, Modifier.fillMaxWidth())
            }
        }
    }

    if (selected == NiuWifiSourceMode.NAVIGATION) {
        NiuNavigationSections(control, nav, stats, gpsStatus, hasPermission)
    }
}

@Composable
private fun NiuNavigationSections(
    control: NiuIndependentControl,
    nav: NiuNavigationState,
    stats: NiuRideStats,
    gpsStatus: String,
    hasPermission: Boolean,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val uriHandler = LocalUriHandler.current
    val signingSha1 = remember(context) { niuSigningCertificateSha1(context) }
    var keywords by remember { mutableStateOf("") }
    var city by remember { mutableStateOf("") }
    var showAllRecents by remember { mutableStateOf(false) }
    var confirmClearRecents by remember { mutableStateOf(false) }
    var showKeyHelp by remember { mutableStateOf(false) }
    var showSdkInfo by remember { mutableStateOf(false) }
    val gpxLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch { NiuNavigationStore.loadGpx(context, uri) }
    }
    val mode = nav.vehicleMode
    val readyForOnline = nav.onlineConsent && control.key.isNotBlank() && !nav.planning

    Group("目的地与路线") {
        Column(
            Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                "起点使用当前真实定位；离线 GPX 无需网络。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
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
            Button(
                onClick = {
                    NiuNavigationStore.rememberSessionKey(control.key)
                    scope.launch { NiuNavigationStore.search(context, control.key, keywords, city, nav.onlineConsent) }
                },
                enabled = readyForOnline && keywords.isNotBlank(),
                modifier = Modifier.fillMaxWidth(),
            ) { Text("搜索目的地") }
            if (nav.planning) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("正在处理…", style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                    TextButton(onClick = { NiuNavigationStore.cancelPending() }) { Text("取消") }
                }
            }
            nav.message?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
            }
            nav.autoReplanNotice?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
            }
            nav.basemapStatus?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            nav.error?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            nav.pois.forEach { poi ->
                TextButton(
                    onClick = { scope.launch { NiuNavigationStore.planTo(context, control.key, poi, nav.onlineConsent) } },
                    enabled = readyForOnline,
                    modifier = Modifier.fillMaxWidth(),
                ) { Text("规划到：${poi.name}${if (poi.address.isNotBlank()) " · ${poi.address}" else ""}") }
            }
            val recents = nav.recentDestinations
            if (recents.isNotEmpty()) {
                Text("最近目的地（仅保存在本机，不含 Key 或号牌）",
                    style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
                val visibleRecents = if (showAllRecents) recents.take(NIU_RECENT_DESTINATIONS_LIMIT)
                else recents.take(NIU_RECENT_DESTINATIONS_COLLAPSED)
                visibleRecents.forEach { recent ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(
                            onClick = { scope.launch { NiuNavigationStore.planTo(context, control.key, recent.toPoi(), nav.onlineConsent) } },
                            enabled = readyForOnline,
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
                        Text("确认清空全部最近目的地？", style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.weight(1f))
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
            nav.route?.let { route ->
                val total = niuFormatDistance(route.totalMeters)
                val duration = niuEffectiveDurationSeconds(route)?.let { seconds ->
                    val safe = seconds.coerceAtLeast(0)
                    if (safe >= 3600) String.format(java.util.Locale.ROOT, " · 全程约 %d 小时 %d 分钟", safe / 3600, (safe % 3600) / 60)
                    else " · 全程约 ${((safe + 59) / 60).coerceAtLeast(1)} 分钟"
                }.orEmpty()
                Text("${route.label} · 全程 $total$duration · ${if (route.hasTurnInstructions) "含转向提示" else "仅路线模式，无转向提示"}",
                    style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
                val basemap = nav.basemap
                val basemapPosition = stats.takeIf { it.hasRecentFix }?.position
                val basemapReady = basemap != null && route.vehicleMode != null &&
                    basemap.isFollowing == nav.navigationActive &&
                    (!nav.navigationActive || (basemapPosition != null &&
                        niuBasemapCovers(basemap, basemapPosition, 0.02)))
                Text(NiuNavRenderer.routeMapSourceText(route, basemapReady),
                    style = MaterialTheme.typography.bodySmall,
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
                    if (nav.navigationActive) "导航中：按真实 GPS 定位航向朝上跟随；结束导航返回总览并保留路线。"
                    else "路线总览：显示完整路线；开始导航后按真实定位航向朝上跟随。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text("开始/结束导航只影响地图跟随与语音，不会启动或停止定位预览/仪表投屏。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (!hasPermission) {
                Text("尚未授予位置权限；允许定位后自动预览，不会连接仪表。",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            } else if (gpsStatus.isNotBlank()) {
                Text("定位：$gpsStatus", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }

    Group("路线服务") {
        Column(
            Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                "在线路线使用高德 Web 服务；离线 GPX 无需网络或 Key。切换路线类型会取消未完成的在线请求并清除在线路线。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text("路线类型", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
            NiuSegmentedPillBar(
                labels = listOf(
                    "自行车" to "自行车",
                    "电动自行车" to "电自",
                    "摩托车" to "摩托",
                ),
                selectedIndex = mode.ordinal,
                enabled = true,
            ) { index ->
                val candidate = NiuRideVehicleMode.entries[index]
                if (candidate != mode) {
                    NiuNavigationStore.selectVehicleMode(candidate)
                    NiuRideModePrefs.select(context, candidate)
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
                        Text("我同意规划摩托车路线时将号牌发送给高德地图，仅用于限行校验。",
                            style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
                        Checkbox(
                            checked = nav.motorcyclePlateConsent,
                            onCheckedChange = { NiuNavigationStore.setMotorcyclePlateConsent(it) },
                        )
                    }
                    if (!nav.motorcyclePlateConsent) {
                        Text("未同意时不会发送号牌，也不按号牌校验限行。",
                            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    TextButton(onClick = { NiuNavigationStore.clearMotorcyclePlate() }) { Text("清除号牌") }
                }
            }
            OutlinedTextField(
                value = control.key,
                onValueChange = { control.updateKey(it) },
                label = { Text("高德 Web 服务 Key（自备，仅本机加密保存）") },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                modifier = Modifier.fillMaxWidth(),
            )
            Text("Key 仅加密保存在本机，不写入日志或备份；勾选在线同意后才会用于高德服务。",
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            nav.keyStorageNotice?.let { notice ->
                Text(
                    notice,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (nav.keyStorageFailed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
                )
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = { showKeyHelp = !showKeyHelp }, modifier = Modifier.weight(1f)) {
                    Text(if (showKeyHelp) "收起如何获取" else "如何获取高德 Web 服务 Key")
                }
                TextButton(onClick = { control.clearKey() }) { Text("清除 Key") }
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
                        Text("签名证书 SHA-1：${signingSha1 ?: "读取失败"}", style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.weight(1f))
                        if (signingSha1 != null) {
                            TextButton(onClick = { niuCopyToClipboard(context, "SHA-1", signingSha1) }) { Text("复制") }
                        }
                    }
                }
            }
            Row(verticalAlignment = Alignment.Top) {
                Text(
                    "我同意在搜索、路线规划及偏航自动重算时向高德发送搜索词、当前位置与目的地；加载底图时发送地图中心坐标；天气另需单独同意。",
                    style = MaterialTheme.typography.bodySmall,
                    modifier = Modifier.weight(1f).padding(top = 8.dp),
                )
                Checkbox(
                    checked = nav.onlineConsent,
                    onCheckedChange = { checked ->
                        if (checked != nav.onlineConsent) {
                            NiuNavigationStore.cancelOnlineRequestsForInputChange()
                            NiuNavigationStore.setOnlineConsent(checked, context)
                        }
                    },
                )
            }
            TextButton(
                onClick = { gpxLauncher.launch(arrayOf("*/*")) },
                enabled = !nav.planning,
                modifier = Modifier.fillMaxWidth(),
            ) { Text("选择 GPX 路线（离线）") }
        }
    }

    Group("偏航自动重算") {
        Column(
            Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                "仅在线路线，需已勾选在线同意；重算会向高德发送当前位置与目的地，默认 50 m。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            val options = listOf(0 to "关闭", 30 to "30m", 50 to "50m", 100 to "100m")
            val selectedIndex = options.indexOfFirst { it.first == nav.autoReplanMeters }.coerceAtLeast(0)
            NiuSegmentedPillBar(
                labels = options.map { it.second to it.second },
                selectedIndex = selectedIndex,
                enabled = true,
            ) { index -> NiuNavigationStore.setAutoReplanOption(context, options[index].first) }
        }
    }

    Group("语音播报") {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                "导航中播报真实转向与到达（系统中文 TTS，默认关闭）",
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f),
            )
            Switch(
                checked = nav.voiceEnabled,
                onCheckedChange = { NiuNavigationStore.setVoiceEnabled(context, it) },
            )
        }
    }

    Group("天气") {
        Row(
            Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                "同意在在线规划/导航时向高德发送当前位置获取本地天气（仅高德在线路线，30 分钟内存缓存）",
                style = MaterialTheme.typography.bodySmall,
                modifier = Modifier.weight(1f),
            )
            Switch(
                checked = nav.weatherConsent,
                onCheckedChange = { NiuNavigationStore.setWeatherConsent(it) },
            )
        }
    }
}
