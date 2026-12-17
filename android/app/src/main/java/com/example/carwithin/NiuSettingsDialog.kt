package com.example.carwithin

import android.Manifest
import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.findViewTreeLifecycleOwner

internal class NiuSettingsPageActions {
    var canSave by mutableStateOf(false)
    var save: (() -> Unit)? = null
}

/**
 * Full-page NIU network and wheel settings. Draft edits are discarded on back and only the
 * network fields are merged when saved.
 */
@Composable
internal fun NiuNetworkSettingsPage(
    service: ProjectionService,
    state: ProjectionState,
    actions: NiuSettingsPageActions,
    onScanP2p: (() -> Unit)? = null,
    wifiPermissionDenied: Boolean = false,
    onOpenAppSettings: (() -> Unit)? = null,
    onSaved: () -> Unit,
) {
    val model = state.model
    val fxPhone = niuPhoneHotspotCompatibilityModel(model)
    val initial = remember(model) { service.niuSettings(model) }
    var draft by remember(model) { mutableStateOf(initial) }
    var ipText by remember(model) { mutableStateOf(initial.ipOverride) }
    var hotspotText by remember(model) { mutableStateOf(initial.hotspotIpOverride) }
    var configuredText by remember(model) { mutableStateOf(initial.configuredIpOverride) }
    val addressStatus by service.niuVehicleAddressStatus.collectAsState()
    val tempHotspot by service.niuTempHotspotState.collectAsState()
    val independent by service.niuIndependentState.collectAsState()
    var tempHotspotIssue by remember(model) { mutableStateOf("") }
    var error by remember(model) { mutableStateOf<String?>(null) }
    val initialPhoneProfile = remember(model) { service.niuPhoneHotspotProfile(model) }
    var phoneName by remember(model) { mutableStateOf(initialPhoneProfile?.name.orEmpty()) }
    var phonePassword by remember(model) { mutableStateOf(initialPhoneProfile?.password.orEmpty()) }
    var showPhonePassword by remember(model) { mutableStateOf(false) }
    var phoneStatus by remember(model) {
        mutableStateOf(if (service.niuPhoneHotspotTemporary(model)) NIU_PHONE_HOTSPOT_TEMPORARY_NOTICE else "")
    }
    var tempAutoRequested by remember(model, draft.connectionMode) { mutableStateOf(false) }
    val context = LocalContext.current
    val lifecycleView = LocalView.current
    var currentWifiAuto by remember(model) { mutableStateOf(service.niuCurrentWifiAutoEnabled()) }
    var currentWifiStatus by remember(model) { mutableStateOf("") }
    val currentWifiPermissions = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        if (service.niuWifiReadPermissionGranted()) {
            currentWifiStatus = service.useCurrentNiuWifi(model).message
        } else {
            currentWifiStatus = "未授予读取当前 Wi-Fi 权限，未读取网络名称。"
        }
    }
    val tempHotspotPermissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val check = niuLocalHotspotPreflight(context)
        if (check == NiuLocalHotspotPreflight.READY) {
            tempHotspotIssue = ""
            service.startNiuTempHotspot(NiuConnectionMode.PHONE_HOTSPOT)
        } else {
            tempHotspotIssue = check.message
        }
    }
    fun startTempHotspot() {
        when (val check = niuLocalHotspotPreflight(context)) {
            NiuLocalHotspotPreflight.READY -> {
                tempHotspotIssue = ""
                service.startNiuTempHotspot(NiuConnectionMode.PHONE_HOTSPOT)
            }
            NiuLocalHotspotPreflight.NEED_PERMISSION -> {
                tempHotspotIssue = check.message
                tempHotspotPermissions.launch(
                    niuLocalHotspotRequiredPermissions(android.os.Build.VERSION.SDK_INT).toTypedArray()
                )
            }
            else -> tempHotspotIssue = check.message
        }
    }
    fun savePhoneDraft(nextName: String, nextPassword: String) {
        if (nextName.trim().isEmpty() && nextPassword.isEmpty()) {
            phoneStatus = when (service.saveNiuPhoneHotspot(model, null)) {
                NiuPhoneHotspotSaveResult.FAILED -> "无法清除已保存的热点信息，请重试。"
                else -> ""
            }
            return
        }
        val profile = niuPhoneHotspotProfile(nextName, nextPassword)
        if (profile == null) {
            val cleared = service.saveNiuPhoneHotspot(model, null) != NiuPhoneHotspotSaveResult.FAILED
            phoneStatus = if (cleared) "名称需 1–32 字节，WPA2 密码需 8–63 个可打印 ASCII 字符；未保存。"
            else "无法清除已保存的热点信息，请重试。"
            return
        }
        phoneStatus = when (service.saveNiuPhoneHotspot(model, profile)) {
            NiuPhoneHotspotSaveResult.SAVED -> ""
            NiuPhoneHotspotSaveResult.MEMORY_ONLY -> NIU_PHONE_HOTSPOT_TEMPORARY_NOTICE
            NiuPhoneHotspotSaveResult.INVALID -> "名称或密码不符合要求；未保存。"
            else -> "无法保存热点信息，密码未写入本机存储。"
        }
    }
    val tempProfile = (tempHotspot as? NiuTempHotspotStatus.Ready)?.let { service.niuTempHotspotProfile() }
    val locked = state.carLifeRunning || state.outputRunning || state.connecting ||
        independent.running || independent.pending
    LaunchedEffect(model, currentWifiAuto, locked) {
        if (!locked && currentWifiAuto) service.autoSelectNiuCurrentWifi(model)
    }
    LaunchedEffect(model, draft.connectionMode, locked, tempProfile != null, tempProfile?.name) {
        showPhonePassword = false
    }
    DisposableEffect(lifecycleView, model) {
        val lifecycleOwner = lifecycleView.findViewTreeLifecycleOwner()
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE || event == Lifecycle.Event.ON_STOP) {
                showPhonePassword = false
            }
        }
        lifecycleOwner?.lifecycle?.addObserver(observer)
        onDispose { lifecycleOwner?.lifecycle?.removeObserver(observer) }
    }
    LaunchedEffect(model, draft.connectionMode, tempHotspot, tempAutoRequested, locked) {
        if (locked || draft.connectionMode != NiuConnectionMode.PHONE_HOTSPOT || tempAutoRequested) return@LaunchedEffect
        tempAutoRequested = true
        when (tempHotspot) {
            is NiuTempHotspotStatus.Starting, is NiuTempHotspotStatus.Ready -> Unit
            else -> startTempHotspot()
        }
    }
    DisposableEffect(model) {
        onDispose {
            if (service.niuSettings(model).connectionMode != NiuConnectionMode.PHONE_HOTSPOT) {
                service.releaseNiuTempHotspotIfUnused()
            }
        }
    }
    val preview = draft.copy(
        ipOverride = ipText.trim(),
        hotspotIpOverride = hotspotText.trim(),
        configuredIpOverride = configuredText.trim(),
    )
    val validation = preview.validationMessage(model)

    fun touched() {
        error = null
    }

    fun commit(): Boolean {
        if (locked || validation != null) return false
        val base = service.niuSettings(model)
        val next = base.copy(
            connectionMode = draft.connectionMode,
            ipOverride = preview.ipOverride,
            hotspotIpOverride = preview.hotspotIpOverride,
            configuredIpOverride = preview.configuredIpOverride,
            wheelZoomEnabled = draft.wheelZoomEnabled,
            wheelInvert = draft.wheelInvert,
            nxStartupStrategy = draft.nxStartupStrategy,
        )
        if (service.applyNiuSettings(model, next, resetDisplayArea = false)) return true
        error = "当前无法保存小牛设置，请先停止投屏和 CarLife。"
        return false
    }

    SideEffect {
        actions.canSave = !locked && validation == null
        actions.save = { if (commit()) onSaved() }
    }

    if (locked || validation != null || error != null) {
        Column(Modifier.padding(horizontal = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (locked) Text(
                "投屏或 CarLife 运行中不能修改。请先停止投屏并结束 CarLife。",
                color = MaterialTheme.colorScheme.error,
                style = MaterialTheme.typography.bodySmall,
            )
            validation?.let {
                Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }
            error?.let {
                Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }
        }
    }

    val dashboardJoinName = remember(model, state.model, state.connection, state.output) {
        niuJoinKey(model, NiuConnectionMode.DASHBOARD_WIFI)?.let { id ->
            runCatching { service.niuJoinStore.read(id)?.name }.getOrNull()
        }
    }
    val dashboardSubtitle = dashboardJoinName?.takeIf { it.isNotBlank() }?.let { "当前预设：$it" }
        ?: "请在系统设置加入仪表 Wi-Fi 热点，或绑定本车热点预设。"
    val p2pSavedMode = initial.connectionMode == NiuConnectionMode.WIFI_DIRECT_P2P

    Group("仪表 Wi-Fi（手机连仪表）") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val mode = NiuConnectionMode.DASHBOARD_WIFI
            NiuNetworkModeRow(
                icon = SettingsSymbols.Wifi,
                title = mode.title,
                subtitle = dashboardSubtitle,
                selected = draft.connectionMode == mode,
                enabled = !locked,
                onClick = {
                    draft = draft.copy(connectionMode = mode)
                    touched()
                },
            )
            if (draft.connectionMode == mode) {
                if (niuDashboardHotspotCompatModel(model)) {
                    Text("默认仪表 Wi-Fi：手机先连接 NIU Link+ 仪表热点；可复用已绑定预设，手填 IPv4 优先，留空使用网关。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary)
                }
                OutlinedTextField(
                    value = ipText,
                    onValueChange = { value ->
                        ipText = value.filter { it.isDigit() || it == '.' }.take(15)
                        touched()
                    },
                    label = { Text("仪表 Wi-Fi 目标 IPv4（留空使用当前网关）") },
                    placeholder = { Text("例如 192.168.1.1") },
                    singleLine = true,
                    enabled = !locked,
                    modifier = Modifier.fillMaxWidth(),
                )
                Text("发送热点名称/密码和蓝牙授权请到「连接设置 → 车辆 Wi-Fi 配网」；本页只配置连接模式与仪表 IPv4。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }

    Group("手机热点（仪表连手机）") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val mode = NiuConnectionMode.PHONE_HOTSPOT
            NiuNetworkModeRow(
                icon = SettingsSymbols.Router,
                title = mode.title,
                subtitle = mode.summary,
                selected = draft.connectionMode == mode,
                enabled = !locked,
                onClick = {
                    draft = draft.copy(connectionMode = mode)
                    touched()
                },
            )
            if (draft.connectionMode == mode) {
                if (fxPhone) Text(
                    "NX Pro 2025 / FX Pro 2025 手机热点兼容配网：开始投屏时自动创建临时热点并通过已授权蓝牙配网。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary,
                )
                OutlinedTextField(
                    value = tempProfile?.name ?: phoneName,
                    onValueChange = { value ->
                        if (tempProfile == null && !locked) {
                            phoneName = value
                            savePhoneDraft(phoneName, phonePassword)
                        }
                    },
                    label = { Text("热点名称") },
                    placeholder = { Text("例如 Android 临时热点或个人热点") },
                    singleLine = true,
                    readOnly = tempProfile != null,
                    enabled = !locked,
                    modifier = Modifier.fillMaxWidth(),
                )
                val revealPhonePassword = showPhonePassword && !locked
                OutlinedTextField(
                    value = tempProfile?.password ?: phonePassword,
                    onValueChange = { value ->
                        if (tempProfile == null && !locked) {
                            phonePassword = value
                            savePhoneDraft(phoneName, phonePassword)
                        }
                    },
                    label = { Text("热点密码") },
                    placeholder = { Text("8–63 位 WPA2 密码") },
                    singleLine = true,
                    readOnly = tempProfile != null,
                    enabled = !locked,
                    visualTransformation = if (revealPhonePassword) VisualTransformation.None else PasswordVisualTransformation(),
                    trailingIcon = {
                        TextButton(
                            onClick = { showPhonePassword = !revealPhonePassword },
                            enabled = !locked,
                            contentPadding = PaddingValues(horizontal = 8.dp),
                        ) { Text(if (revealPhonePassword) "隐藏" else "显示") }
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                Text("开始投屏时通过已授权蓝牙自动配网。Android 会自动创建临时热点；系统不支持或热点不可用时也可手动填写。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (tempProfile != null) Text("当前为系统自动创建的临时热点（只读）；名称与密码只保留在内存，不写入预设或日志。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary)
                if (phoneStatus.isNotEmpty() && tempProfile == null) Text(phoneStatus,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (phoneStatus == NIU_PHONE_HOTSPOT_TEMPORARY_NOTICE) Color(0xFFB26A00)
                    else MaterialTheme.colorScheme.error)
                when (val temp = tempHotspot) {
                    NiuTempHotspotStatus.Starting -> Text("正在自动请求系统创建临时热点…",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary)
                    is NiuTempHotspotStatus.Ready -> Text(
                        if (temp.adopted) "临时热点使用中（${temp.ssid}）。关闭车辆投屏、切换连接方式或服务结束时自动释放，也可立即关闭。"
                        else "临时热点已创建（${temp.ssid}）。开始投屏时会自动配网，无需再次确认或进入系统设置。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    is NiuTempHotspotStatus.Failed -> Text(temp.message,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error)
                    NiuTempHotspotStatus.Idle -> Unit
                }
                if (tempHotspotIssue.isNotEmpty()) Text(tempHotspotIssue,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val temp = tempHotspot
                    if (temp is NiuTempHotspotStatus.Failed || temp is NiuTempHotspotStatus.Idle) {
                        TextButton(enabled = !locked, onClick = { startTempHotspot() }) {
                            Text(if (temp is NiuTempHotspotStatus.Failed) "重试创建临时热点" else "创建临时热点")
                        }
                    }
                    if (temp is NiuTempHotspotStatus.Starting || temp is NiuTempHotspotStatus.Ready) {
                        TextButton(enabled = !locked, onClick = {
                            service.closeNiuTempHotspot()
                            tempHotspotIssue = "已关闭本应用创建的临时热点；不会关闭系统手动热点。"
                        }) { Text(if (temp is NiuTempHotspotStatus.Ready) "关闭临时热点并手动填写" else "取消创建临时热点") }
                    }
                    if (temp is NiuTempHotspotStatus.Failed || tempHotspotIssue.isNotEmpty()) {
                        TextButton(onClick = {
                            runCatching {
                                context.startActivity(
                                    android.content.Intent("android.settings.TETHER_SETTINGS"),
                                )
                            }.onFailure {
                                runCatching {
                                    context.startActivity(
                                        android.content.Intent(android.provider.Settings.ACTION_WIRELESS_SETTINGS),
                                    )
                                }
                            }
                        }) { Text("系统个人热点设置（手动备用）") }
                    }
                }
                OutlinedTextField(
                    value = hotspotText,
                    onValueChange = { value ->
                        hotspotText = value.filter { it.isDigit() || it == '.' }.take(15)
                        touched()
                    },
                    label = { Text("手机热点中的仪表 IPv4（可选）") },
                    placeholder = { Text("例如 192.168.43.2") },
                    singleLine = true,
                    enabled = !locked,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedButton(
                    onClick = { service.requestNiuVehicleAddressForUi() },
                    enabled = !locked && !addressStatus.busy &&
                        draft.connectionMode == initial.connectionMode &&
                        hotspotText.trim().isEmpty(),
                ) { Text(if (addressStatus.busy) "正在查找…" else "查找仪表 IP") }
                if (draft.connectionMode != initial.connectionMode) {
                    Text("请先保存连接方式，再查找仪表 IP。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error)
                } else if (hotspotText.trim().isNotEmpty()) {
                    Text("手动 IPv4 优先；清除手动值并保存后可自动发现。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else if (addressStatus.message.isNotEmpty()) {
                    Text(addressStatus.message,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (addressStatus.busy) MaterialTheme.colorScheme.primary
                        else MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }

    Group("Wi-Fi Direct (P2P)") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val mode = NiuConnectionMode.WIFI_DIRECT_P2P
            NiuNetworkModeRow(
                icon = SettingsSymbols.Wifi,
                title = "Wi-Fi 直连",
                subtitle = mode.summary,
                selected = draft.connectionMode == mode,
                enabled = !locked,
                onClick = {
                    draft = draft.copy(connectionMode = mode)
                    touched()
                },
            )
            if (draft.connectionMode == mode) {
                Text("P2P 模式不使用手动 IPv4：扫描并选择自己的仪表，系统 P2P 组主地址会作为目标。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (preview.p2pTransmitActive) {
                    val strategyHint = when (preview.nxStartupStrategy) {
                        NiuNxStartupStrategy.COMPATIBLE ->
                            "兼容启动（不等待 06/07；写空闲>2 秒补心跳，10 秒无接收保护）"
                        NiuNxStartupStrategy.STRICT ->
                            "严格确认（等待 06/07 状态 0；关闭主动心跳）"
                    }
                    Text("NX 风速 Pro 2026 直连启动策略：$strategyHint。可在「Wi-Fi 输出设置」修改，运行中不可变更。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary)
                }
                if (!p2pSavedMode) {
                    Text("请先保存连接方式，再扫描并选择仪表。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error)
                } else if (state.connected || state.connecting) {
                    Text("当前状态：${state.connection}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else {
                    OutlinedButton(
                        enabled = !locked && onScanP2p != null,
                        onClick = { onScanP2p?.invoke() },
                    ) { Text("扫描仪表") }
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text("显示全部 P2P 设备", Modifier.weight(1f),
                            style = MaterialTheme.typography.bodyMedium)
                        Switch(
                            checked = state.showAllP2pDevices,
                            onCheckedChange = service::setShowAllP2pDevices,
                            enabled = !locked,
                        )
                    }
                    if (state.showAllP2pDevices) {
                        Text("请核对设备名称和 MAC 地址，再选择与当前输出型号对应的仪表；不会自动连接或猜测设备。",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    if (wifiPermissionDenied) {
                        Text("请在应用权限中允许附近 Wi-Fi 设备或精确位置，然后重新扫描。",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error)
                        if (onOpenAppSettings != null) {
                            TextButton(onClick = { onOpenAppSettings() }) { Text("打开应用权限设置") }
                        }
                    }
                    state.peers
                        .filter { state.model.matchesP2p(it.deviceName, state.showAllP2pDevices) }
                        .sortedBy { it.deviceName.orEmpty() }
                        .forEach { device ->
                            TextButton(
                                enabled = !locked,
                                onClick = { service.connect(device) },
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Column(Modifier.fillMaxWidth()) {
                                    Text(device.deviceName.orEmpty())
                                    Text(device.deviceAddress.orEmpty(),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                        }
                }
            }
        }
    }

    Group("其他配置方式") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val mode = NiuConnectionMode.CONFIGURED_NETWORK
            NiuNetworkModeRow(
                icon = SettingsSymbols.Router,
                title = mode.title,
                subtitle = mode.summary,
                selected = draft.connectionMode == mode,
                enabled = !locked,
                onClick = {
                    draft = draft.copy(connectionMode = mode)
                    touched()
                },
            )
            if (draft.connectionMode == mode) {
                OutlinedTextField(
                    value = configuredText,
                    onValueChange = { value ->
                        configuredText = value.filter { it.isDigit() || it == '.' }.take(15)
                        touched()
                    },
                    label = { Text("已连接网络中的仪表 IPv4（留空自动发现）") },
                    placeholder = { Text("例如 192.168.1.23") },
                    singleLine = true,
                    enabled = !locked,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedButton(
                    onClick = { service.requestNiuVehicleAddressForUi() },
                    enabled = !locked && !addressStatus.busy &&
                        draft.connectionMode == initial.connectionMode &&
                        configuredText.trim().isEmpty(),
                ) { Text(if (addressStatus.busy) "正在查找…" else "查找仪表 IP") }
                if (draft.connectionMode != initial.connectionMode) {
                    Text("请先保存连接方式，再查找仪表 IP。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error)
                } else if (configuredText.trim().isNotEmpty()) {
                    Text("手动 IPv4 优先；清除手动值并保存后可自动发现。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                } else if (addressStatus.message.isNotEmpty()) {
                    Text(addressStatus.message,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (addressStatus.busy) MaterialTheme.colorScheme.primary
                        else MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Text("三种手动目标分别保存，切换模式不会覆盖其他模式；目标需与本机对应接口同网段。拒绝 0.0.0.0、回环、组播、广播和本机地址。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }

    Group("使用当前 Wi-Fi（仅已保存预设）") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                "只读取当前 Wi-Fi 名称；仅匹配此车型、当前连接方式下已保存的同名预设，不读取系统密码、不跨车型绑定，不影响手机热点和 P2P。自动模式默认关闭，且不会自动弹窗请求权限。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            val savedMode = initial.connectionMode
            val currentWifiModeSupported = savedMode == NiuConnectionMode.DASHBOARD_WIFI ||
                savedMode == NiuConnectionMode.CONFIGURED_NETWORK
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(
                    enabled = !locked && currentWifiModeSupported,
                    onClick = {
                        if (service.niuWifiReadPermissionGranted()) {
                            currentWifiStatus = service.useCurrentNiuWifi(model).message
                        } else {
                            val permissions = mutableListOf(
                                Manifest.permission.ACCESS_FINE_LOCATION,
                                Manifest.permission.ACCESS_COARSE_LOCATION,
                            )
                            if (Build.VERSION.SDK_INT >= 33) permissions += Manifest.permission.NEARBY_WIFI_DEVICES
                            currentWifiPermissions.launch(permissions.toTypedArray())
                        }
                    },
                ) { Text("使用当前 Wi-Fi") }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("自动使用当前 Wi-Fi", style = MaterialTheme.typography.bodySmall)
                    Switch(
                        checked = currentWifiAuto,
                        enabled = !locked,
                        onCheckedChange = { enabled ->
                            currentWifiAuto = enabled
                            service.setNiuCurrentWifiAutoEnabled(enabled)
                            currentWifiStatus = if (!enabled) {
                                "已关闭自动使用当前 Wi-Fi。"
                            } else if (!service.niuWifiReadPermissionGranted()) {
                                "已开启自动模式，但尚未授权读取当前 Wi-Fi；不会自动弹窗请求权限。"
                            } else {
                                val applied = service.autoSelectNiuCurrentWifi(model)
                                if (applied) "已自动选用当前 Wi-Fi 的已保存同名预设。"
                                else "当前 Wi-Fi 没有此车型已保存的同名预设，未更改。"
                            }
                        },
                    )
                }
            }
            if (!currentWifiModeSupported) {
                Text("当前连接方式为${savedMode.title}，不使用此功能。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else if (currentWifiStatus.isNotEmpty()) {
                Text(currentWifiStatus, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary)
            }
        }
    }

    Group("魔术轮（实验）") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            NiuSwitchRow(
                "启用旋转缩放",
                "默认关闭；仅处理 DB_PNG_V3/V4 解码后的旋转命令 1 缩小 / 2 放大，忽略按压与长按。",
                icon = SettingsSymbols.Gamepad,
                accent = IconPurple,
                checked = draft.wheelZoomEnabled,
                enabled = !locked,
            ) {
                draft = draft.copy(wheelZoomEnabled = it)
                touched()
            }
            NiuSwitchRow(
                "反转放大与缩小",
                "只交换旋转方向；仍不注入系统手势，也不控制第三方地图。",
                icon = SettingsSymbols.Gamepad,
                accent = IconPurple,
                checked = draft.wheelInvert,
                enabled = !locked && draft.wheelZoomEnabled,
            ) {
                draft = draft.copy(wheelInvert = it)
                touched()
            }
            Text("Android 为镜像输出，缩放只作用于本机发往小牛仪表的画面；停止投屏即恢复 1×。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/**
 * Full-page NIU video/output settings. Draft edits are discarded on back and only the video
 * fields are merged when saved.
 */
@Composable
internal fun NiuVideoSettingsPage(
    service: ProjectionService,
    state: ProjectionState,
    actions: NiuSettingsPageActions,
    onSaved: () -> Unit,
    onSavedEditArea: () -> Unit,
    onOpenIndependent: () -> Unit = {},
    onOpenNetwork: () -> Unit = {},
) {
    val model = state.model
    val initial = remember(model) { service.niuSettings(model) }
    var draft by remember(model) { mutableStateOf(initial) }
    var widthText by remember(model) { mutableStateOf(initial.width.toString()) }
    var heightText by remember(model) { mutableStateOf(initial.height.toString()) }
    var resetArea by remember(model) { mutableStateOf(false) }
    var error by remember(model) { mutableStateOf<String?>(null) }
    var fpsExpanded by remember { mutableStateOf(false) }
    var bitrateExpanded by remember { mutableStateOf(false) }
    var qualityExpanded by remember { mutableStateOf(false) }
    var gopExpanded by remember { mutableStateOf(false) }
    var levelExpanded by remember { mutableStateOf(false) }
    var formatExpanded by remember { mutableStateOf(false) }
    var checksumExpanded by remember { mutableStateOf(false) }
    var delayExpanded by remember { mutableStateOf(false) }
    var refreshExpanded by remember { mutableStateOf(false) }
    var sourceExpanded by remember { mutableStateOf(false) }
    var aspectHorizontalExpanded by remember { mutableStateOf(false) }
    var aspectVerticalExpanded by remember { mutableStateOf(false) }
    var heartbeatExpanded by remember { mutableStateOf(false) }
    var timeoutExpanded by remember { mutableStateOf(false) }
    var advancedExpanded by remember(model) { mutableStateOf(false) }
    var staticFlashExpanded by remember { mutableStateOf(false) }
    var staticStyleExpanded by remember { mutableStateOf(false) }
    var activeDelayExpanded by remember { mutableStateOf(false) }
    val snapshotContext = LocalContext.current
    var backgroundKeepAliveNotice by remember(model) { mutableStateOf<String?>(null) }
    val backgroundKeepAlivePermissions = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        if (NiuRideTracker.hasPermission(snapshotContext)) {
            service.setBackgroundLocationKeepAlive(true)
            backgroundKeepAliveNotice = "后台定位保活已开启：仅在投屏期间保活，坐标立即丢弃，不保存或上传。"
        } else {
            service.setBackgroundLocationKeepAlive(false)
            backgroundKeepAliveNotice = "未授予定位权限，后台定位保活未开启。"
        }
    }
    val snapshotPrefs = remember(snapshotContext) { NiuProfileSnapshotCodec.prefs(snapshotContext) }
    var snapshotGeneration by remember(model) { mutableStateOf(0) }
    var snapshotNotice by remember(model) { mutableStateOf<String?>(null) }
    var snapshotConfirm by remember(model) { mutableStateOf<String?>(null) }

    val independent by service.niuIndependentState.collectAsState()
    val locked = state.carLifeRunning || state.outputRunning || state.connecting ||
        independent.running || independent.pending
    val addressStatus by service.niuVehicleAddressStatus.collectAsState()
    var repairStage by remember(model) { mutableStateOf(0) }
    var repairParked by remember(model) { mutableStateOf(false) }
    val repairLocked = locked
    val repairBlocked = NiuWifiRepairGuidance.blockedReason(
        running = state.outputRunning || independent.running || independent.pending,
        connecting = state.connecting,
        carLifeRunning = state.carLifeRunning,
    )
    val parsedWidth = widthText.toIntOrNull()
    val parsedHeight = heightText.toIntOrNull()
    val sizeProblem = when {
        parsedWidth == null || parsedHeight == null -> "请输入宽度和高度。"
        else -> NiuResolutionRules.validationMessage(parsedWidth, parsedHeight)
    }
    val preview = draft.copy(
        width = parsedWidth ?: draft.width,
        height = parsedHeight ?: draft.height,
    )
    val validation = sizeProblem ?: preview.validationMessage(model)
    val effectiveFormat = draft.effectivePacketFormat
    val timestampOffsetFormat = effectiveFormat == NiuPacketFormat.TIMESTAMP
    val timestampCountdownFormat = effectiveFormat == NiuPacketFormat.TIMESTAMP_COUNTDOWN

    fun usePreset(next: NiuSettings) {
        draft = next
        widthText = next.width.toString()
        heightText = next.height.toString()
        resetArea = true
        error = null
    }

    fun useSize(width: Int, height: Int) {
        draft = NiuSettings.customFor(model, width, height, draft)
        widthText = width.toString()
        heightText = height.toString()
        resetArea = false
        error = null
    }

    fun touched() {
        resetArea = false
        error = null
    }

    fun commit(): Boolean {
        if (locked || validation != null) return false
        val base = service.niuSettings(model)
        val next = base.copy(
            width = parsedWidth ?: base.width,
            height = parsedHeight ?: base.height,
            preset = draft.preset,
            fps = draft.fps,
            autoBitrate = draft.autoBitrate,
            fixedMbps = draft.fixedMbps,
            quality = draft.quality,
            gopSeconds = draft.gopSeconds,
            fragmentedWrite = draft.fragmentedWrite,
            fragmentDelayMs = draft.fragmentDelayMs,
            autoRefreshMs = draft.autoRefreshMs,
            refreshAfterMotion = draft.refreshAfterMotion,
            checksum = draft.checksum,
            spsLevel = draft.spsLevel,
            packetFormat = draft.packetFormat,
            strictNavigation = draft.strictNavigation,
            heartbeatEnabled = draft.heartbeatEnabled,
            heartbeatIntervalSeconds = draft.heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds = draft.heartbeatTimeoutSeconds,
            idleHeartbeatEnabled = draft.idleHeartbeatEnabled,
            keyframeMergeEnabled = draft.effectiveKeyframeMerge,
            replyLogging = draft.replyLogging,
            sourceFrameRate = draft.sourceFrameRate,
            aspectCompensation = draft.aspectCompensation,
            nxStartupStrategy = draft.nxStartupStrategy,
            dashboardHotspotCompatEnabled = draft.dashboardHotspotCompatEnabled,
            adaptiveFragmentPacing = draft.adaptiveFragmentPacing,
            autoReconnectOnStall = draft.autoReconnectOnStall,
            staticFlashSeconds = draft.staticFlashSeconds,
            staticFlashStyle = draft.staticFlashStyle,
            staticGlowEnabled = draft.staticGlowEnabled,
            encodingStrategyEnabled = draft.encodingStrategyEnabled,
            activeDelayEnabled = draft.activeDelayEnabled,
            activeDelayTenths = draft.activeDelayTenths,
        )
        if (service.applyNiuSettings(model, next, resetDisplayArea = resetArea)) return true
        error = "当前无法保存小牛设置，请先停止投屏和 CarLife。"
        return false
    }

    SideEffect {
        actions.canSave = !locked && validation == null
        actions.save = { if (commit()) onSaved() }
    }

    if (niuIndependentModelEligible(state.model)) {
        Group("小牛独立投屏") {
            Setting(
                SettingsSymbols.Monitor, IconTeal, "打开设置",
                subtitle = "切换来源、本机预览、导航/GPX 与语音"
            ) { onOpenIndependent() }
        }
    }
    Group {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                preview.detailSummary(model, draft.resolvedSourceFps()),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                "标准档使用 Android 官方分片；分片格式、校验方式与 H.264 等级均可独立选择。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                "CarLife 源帧率：${draft.sourceFrameRateLabel}；小牛发送帧率 ${draft.fpsLabel}，两者独立。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (locked) {
                Text("投屏或 CarLife 运行中不能修改。请先停止投屏并结束 CarLife。",
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall)
            }
            validation?.let {
                Text(it, color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall)
            }
            error?.let {
                Text(it, color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall)
            }
        }
    }

    val wifiSnapshotSaved = remember(model, snapshotGeneration, draft.connectionMode) {
        NiuProfileSnapshotCodec.loadWifi(snapshotPrefs, model, draft.connectionMode) != null
    }
    Group("实测参数快照") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("仅确认当前车型已在实车正常出图后保存本机快照；不含 IP、SSID、密码或设备标识，不跨车型/连接方式覆盖。恢复时保留当前网络与车辆身份，运行中不可修改。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            snapshotNotice?.let {
                Text(it, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                TextButton(
                    enabled = !locked && validation == null,
                    onClick = { snapshotConfirm = "save" },
                ) { Text("保存实测参数") }
                TextButton(
                    enabled = !locked && validation == null && wifiSnapshotSaved,
                    onClick = { snapshotConfirm = "restore" },
                ) { Text("恢复实测参数") }
                TextButton(
                    enabled = !locked && wifiSnapshotSaved,
                    onClick = { snapshotConfirm = "clear" },
                ) { Text("清除实测参数") }
            }
        }
    }
    snapshotConfirm?.let { action ->
        val title = when (action) {
            "save" -> "保存实测参数"
            "restore" -> "恢复实测参数"
            else -> "清除实测参数"
        }
        val message = when (action) {
            "save" -> "确认当前车型已在实车正常出图后再保存本机快照？仅保存发送参数，不包含网络、身份或凭据。"
            "restore" -> "将用本机快照替换当前车型的发送参数，保留当前网络与车辆身份。"
            else -> "仅删除当前车型与连接方式的本机快照，不影响当前设置与恢复默认。"
        }
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { snapshotConfirm = null },
            title = { Text(title) },
            text = { Text(message) },
            confirmButton = {
                TextButton(onClick = {
                    snapshotConfirm = null
                    val current = service.niuSettings(model)
                    val mode = current.connectionMode
                    when (action) {
                        "save" -> {
                            val ok = NiuProfileSnapshotCodec.saveWifi(
                                snapshotPrefs, model, mode, NiuProfileSnapshotCodec.snapshot(current),
                            )
                            snapshotNotice = if (ok) "已保存当前车型与连接方式的实测参数快照" else "保存失败：参数超出边界"
                            snapshotGeneration++
                        }
                        "restore" -> {
                            val restored = NiuProfileSnapshotCodec.loadWifi(snapshotPrefs, model, mode)
                                ?.let { NiuProfileSnapshotCodec.applyWifi(it, current) }
                            when {
                                restored == null -> snapshotNotice = "恢复失败：快照不存在、已损坏或不属于当前车型/连接方式"
                                service.applyNiuSettings(model, restored, resetDisplayArea = false) -> {
                                    draft = restored
                                    widthText = restored.width.toString()
                                    heightText = restored.height.toString()
                                    resetArea = false
                                    error = null
                                    snapshotNotice = "已恢复实测参数，保留当前网络与车辆身份"
                                }
                                else -> snapshotNotice = "当前无法恢复，请先停止投屏和 CarLife"
                            }
                        }
                        else -> {
                            NiuProfileSnapshotCodec.clearWifi(snapshotPrefs, model, mode)
                            snapshotNotice = "已清除当前车型与连接方式的实测参数快照"
                            snapshotGeneration++
                        }
                    }
                }) { Text("确认") }
            },
            dismissButton = {
                TextButton(onClick = { snapshotConfirm = null }) { Text("取消") }
            },
        )
    }
    Group("发送帧率") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            NiuDropdownRow(
                label = "发送帧率",
                value = draft.fpsLabel,
                icon = SettingsSymbols.Speedometer,
                accent = IconGreen,
                options = niuFrameRateOptions.map { niuFrameRateLabel(it) },
                enabled = !locked,
                expanded = fpsExpanded,
                setExpanded = { fpsExpanded = it },
            ) { index ->
                draft = draft.copy(fps = niuFrameRateOptions[index])
                fpsExpanded = false
                touched()
            }
            if (draft.fps == NIU_MAP_FPS) {
                Text("前台按定位速度调整发送间隔（170–500 ms）。无已有定位权限、后台或速度无效时为 500 ms，不保存位置。")
            }
        }
    }

    Group("仪表与分辨率") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val standard = NiuSettings.defaultFor(model)
            NiuChoiceRow(
                title = "标准/恢复默认 · ${standard.width}×${standard.height}",
                subtitle = if (niuDashboardHotspotCompatModel(model)) {
                    "重设为 ${standard.fpsLabel} / ${standard.fixedMbps} Mbps / ${standard.gopSeconds} 秒关键帧；仅此处清除已保存边距"
                } else {
                    "重设为 ${standard.fpsLabel} / ${standard.fixedMbps} Mbps / 1 秒关键帧 / 全屏；仅此处清除已保存边距"
                },
                selected = draft.preset == NiuPresetKind.STANDARD,
                enabled = !locked,
                onClick = { usePreset(NiuSettings.standardFor(model, draft)) },
            )
            if (model in niuNewSessionModels) {
                Text("建议尺寸，未实车验证；可继续在下方编辑宽度和高度。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (niuPhoneHotspotCompatibilityModel(model)) {
                Text("NX Pro 2025 / FX Pro 2025 新默认预设：800×336 · 60 FPS · 6 Mbps（源 30 FPS）· 自动 SPS · 心跳 3 秒 / 超时 15 秒；已保存的旧尺寸与自定义会保留在下方。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary)
            }
            if (model == InstrumentModel.NIU_NX_HYPER || model == InstrumentModel.NIU_U3_2026) {
                Text("新默认：仪表 Wi-Fi · 极清 · 60 FPS · 6 Mbps · 源 60 FPS · GOP 2 秒 · 逐片 1 ms 下限自适应 · 3 秒自动刷新 · 大变化刷新；已保存旧设置保留。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary)
            }
            if (model == InstrumentModel.NIU_U3_2026) {
                Text("U3 Pro 默认 480×192；通用自定义尺寸仍可手动填写（偶数、240–1920，小尺寸按 320 最短边规则放大源画布）。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text("官方尺寸", style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            niuOfficialSizes.forEach { (width, height) ->
                NiuChoiceRow(
                    title = "${width}×${height}",
                    subtitle = "Android 官方尺寸，未验证具体仪表；保留当前发送参数与已保存边距",
                    selected = draft.preset == NiuPresetKind.CUSTOM &&
                        draft.width == width && draft.height == height,
                    enabled = !locked,
                    onClick = { useSize(width, height) },
                )
            }
            Text("自定义尺寸（偶数，240–1920，面积 ≤ 1920×1080；480×192 例外）",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = widthText,
                    onValueChange = { value ->
                        widthText = value.filter { it.isDigit() }.take(4)
                        draft = draft.copy(preset = NiuPresetKind.CUSTOM)
                        resetArea = false
                        error = null
                    },
                    label = { Text("宽度") },
                    singleLine = true,
                    enabled = !locked,
                    modifier = Modifier.weight(1f),
                )
                OutlinedTextField(
                    value = heightText,
                    onValueChange = { value ->
                        heightText = value.filter { it.isDigit() }.take(4)
                        draft = draft.copy(preset = NiuPresetKind.CUSTOM)
                        resetArea = false
                        error = null
                    },
                    label = { Text("高度") },
                    singleLine = true,
                    enabled = !locked,
                    modifier = Modifier.weight(1f),
                )
            }
            TextButton(
                onClick = { if (commit()) onSavedEditArea() },
                enabled = !locked && validation == null,
            ) {
                Text("保存并调整顶部留白")
            }
            Text("顶部留白按当前尺寸独立保存；修改分片格式或普通尺寸不会改变已保存的边距。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }

    Group("画面比例补偿") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            NiuSwitchRow(
                "画面比例补偿",
                "修正仪表像素比例，例如 NXT Hyper 图标纵向拉伸。固定输出 ${preview.width}×${preview.height} 与分片协议不变，不裁剪画面。",
                icon = SettingsSymbols.Sliders,
                accent = IconTeal,
                checked = draft.aspectCompensation.enabled,
                enabled = !locked,
            ) {
                draft = draft.copy(
                    aspectCompensation = draft.aspectCompensation.copy(enabled = it),
                )
                touched()
            }
            NiuDropdownRow(
                label = "水平比例",
                value = "${draft.aspectCompensation.horizontalPercent}%",
                icon = SettingsSymbols.Width,
                accent = IconBlue,
                options = niuAspectPercentOptions.map { "$it%" },
                enabled = !locked && draft.aspectCompensation.enabled,
                expanded = aspectHorizontalExpanded,
                setExpanded = { aspectHorizontalExpanded = it },
            ) { index ->
                draft = draft.copy(
                    aspectCompensation = draft.aspectCompensation.copy(
                        horizontalPercent = niuAspectPercentOptions[index],
                    ),
                )
                aspectHorizontalExpanded = false
                touched()
            }
            NiuDropdownRow(
                label = "垂直比例",
                value = "${draft.aspectCompensation.verticalPercent}%",
                icon = SettingsSymbols.Height,
                accent = IconBlue,
                options = niuAspectPercentOptions.map { "$it%" },
                enabled = !locked && draft.aspectCompensation.enabled,
                expanded = aspectVerticalExpanded,
                setExpanded = { aspectVerticalExpanded = it },
            ) { index ->
                draft = draft.copy(
                    aspectCompensation = draft.aspectCompensation.copy(
                        verticalPercent = niuAspectPercentOptions[index],
                    ),
                )
                aspectVerticalExpanded = false
                touched()
            }
            Text(
                "当前生效：${draft.aspectCompensation.effectiveSummary(preview.width, preview.height)}",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.primary,
            )
            Text(
                "水平与垂直比例均可单独调整 50%–150%，步进 5%。修改后需重新启动 CarLife 或测试图生效，已保存边距继续生效。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }

    Group("编码") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            NiuDropdownRow(
                label = "自动画质",
                value = draft.quality.title,
                icon = SettingsSymbols.Photo,
                accent = IconPurple,
                options = NiuQuality.entries.map { it.title },
                enabled = !locked && draft.autoBitrate,
                expanded = qualityExpanded,
                setExpanded = { qualityExpanded = it },
            ) { index ->
                draft = draft.copy(quality = NiuQuality.entries[index])
                qualityExpanded = false
                touched()
            }
            if (!draft.autoBitrate) {
                Text("画质仅在自动码率时生效。当前固定 ${draft.fixedMbps} Mbps。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            NiuSwitchRow("固定码率", "关闭后按 宽×高×帧率×画质 自动计算，400 kbps–6 Mbps",
                icon = SettingsSymbols.SignalBars, accent = IconOrange,
                checked = !draft.autoBitrate, enabled = !locked) { fixed ->
                draft = draft.copy(autoBitrate = !fixed)
                if (fixed && draft.fixedMbps !in niuFixedBitrateMbps) draft = draft.copy(fixedMbps = 6)
                touched()
            }
            NiuDropdownRow(
                label = "固定码率",
                value = "${draft.fixedMbps} Mbps",
                icon = SettingsSymbols.SignalBars,
                accent = IconOrange,
                options = niuFixedBitrateMbps.map { "$it Mbps" },
                enabled = !locked && !draft.autoBitrate,
                expanded = bitrateExpanded,
                setExpanded = { bitrateExpanded = it },
            ) { index ->
                draft = draft.copy(fixedMbps = niuFixedBitrateMbps[index])
                bitrateExpanded = false
                touched()
            }
            NiuDropdownRow(
                label = "关键帧间隔",
                value = "${draft.gopSeconds} 秒",
                icon = SettingsSymbols.Stopwatch,
                accent = IconBlue,
                options = niuGopSeconds.map { "$it 秒" },
                enabled = !locked,
                expanded = gopExpanded,
                setExpanded = { gopExpanded = it },
            ) { index ->
                draft = draft.copy(gopSeconds = niuGopSeconds[index])
                gopExpanded = false
                touched()
            }
            NiuDropdownRow(
                label = "H.264 等级",
                value = niuSpsLevelLabel(draft.spsLevel),
                icon = SettingsSymbols.ShieldCheck,
                accent = IconIndigo,
                options = niuSpsLevels.map { niuSpsLevelLabel(it) },
                enabled = !locked,
                expanded = levelExpanded,
                setExpanded = { levelExpanded = it },
            ) { index ->
                draft = draft.copy(spsLevel = niuSpsLevels[index])
                levelExpanded = false
                touched()
            }
            Text("手动等级只改写输出 SPS 的 level_idc，用来兼容仪表的声明检查；不会改变编码器真实能力或码流内容。自动保留原 SPS。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (model == InstrumentModel.NIU_FX_PRO_2025) {
                NiuSwitchRow(
                    "关键帧合并发送（实验）",
                    "仅 FX Pro 2025 显示；默认关闭。开启后每个 H.264 IDR 以 SPS/PPS+IDR 同一访问单元发送（仍按 4096 字节分片），跳过拆分与会话内去重；不影响编码器、分辨率、帧率、SPS 等级、GOP、心跳或其它协议默认。恢复默认会关闭；修改在下次启动投屏生效，不热改在途会话；写入设置不等于画面已显示。",
                    icon = SettingsSymbols.Film,
                    accent = IconPurple,
                    checked = draft.keyframeMergeEnabled,
                    enabled = !locked,
                ) {
                    draft = draft.copy(keyframeMergeEnabled = it)
                    touched()
                }
                Text(
                    "本次策略：${if (draft.effectiveKeyframeMerge) "关键帧合并开启（SPS/PPS+IDR 同一访问单元，不拆分/不去重）" else "关键帧合并关闭（保持原参数集处理）"}；仅在下次投屏生效，写入不等于画面。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }

    Group("分片与刷新") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            NiuDropdownRow(
                label = "分片格式",
                value = draft.effectivePacketFormat.title,
                icon = SettingsSymbols.Film,
                accent = IconPurple,
                options = niuPacketFormats.map { it.title },
                enabled = !locked && !draft.p2pTransmitActive && !draft.dashboardHotspotCompatActive,
                expanded = formatExpanded,
                setExpanded = { formatExpanded = it },
            ) { index ->
                draft = draft.copy(packetFormat = niuPacketFormats[index])
                formatExpanded = false
                touched()
            }
            Text("倒计数（标准）使用官方 CRC16 分片；时间戳＋字节偏移使用独立时间戳格式，无校验字段；时间戳＋倒计数使用 Unix 秒、整帧长度、分片索引和倒计数，并始终带 CRC16。切换格式不会改变尺寸、边距、校验或编码参数。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            NiuDropdownRow(
                label = "分片校验",
                value = when {
                    timestampOffsetFormat -> "无校验字段"
                    timestampCountdownFormat -> "CRC16（固定）"
                    draft.effectiveChecksum -> "CRC16"
                    else -> "00 00"
                },
                icon = SettingsSymbols.ShieldCheck,
                accent = IconGreen,
                options = when {
                    timestampOffsetFormat -> listOf("无校验字段")
                    timestampCountdownFormat -> listOf("CRC16（固定）")
                    else -> listOf("CRC16", "00 00（零校验）")
                },
                enabled = !locked && !draft.p2pTransmitActive && !draft.dashboardHotspotCompatActive &&
                    draft.effectivePacketFormat == NiuPacketFormat.COUNTDOWN,
                expanded = checksumExpanded,
                setExpanded = { checksumExpanded = it },
            ) { index ->
                draft = draft.copy(checksum = index == 0)
                checksumExpanded = false
                touched()
            }
            Text(
                when {
                    draft.dashboardHotspotCompatActive -> "仪表热点兼容模式固定使用标准倒计数零校验。"
                    timestampOffsetFormat -> "时间戳＋字节偏移分片没有校验字段，因此该校验选项不可用；切回倒计数后仍保留之前保存的校验选择。"
                    timestampCountdownFormat -> "时间戳＋倒计数始终使用 CRC16，不能关闭；切回倒计数后仍保留之前保存的校验选择。"
                    else -> "CRC16 为 Android 官方默认；兼容需要 00 00 零校验的仪表。"
                },
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            NiuDropdownRow(
                label = "CarLife 源帧率",
                value = draft.sourceFrameRateLabel,
                icon = SettingsSymbols.Car,
                accent = IconBlue,
                options = NiuSourceFrameRate.entries.map { it.title },
                enabled = !locked,
                expanded = sourceExpanded,
                setExpanded = { sourceExpanded = it },
            ) { index ->
                draft = draft.copy(sourceFrameRate = NiuSourceFrameRate.entries[index])
                sourceExpanded = false
                touched()
            }
            Text("自动在启动 CarLife 时解析：固定输出 ≤30 FPS 用 30，否则用 60；动态输出按 60 解析。发送帧率与源帧率相互独立。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            NiuSwitchRow("逐片发送", "每个 4096 字节分片单独发送，部分仪表固件更稳定",
                icon = SettingsSymbols.Layers, accent = IconBlue,
                checked = draft.fragmentedWrite, enabled = !locked) {
                draft = draft.copy(fragmentedWrite = it)
                touched()
            }
            NiuDropdownRow(
                label = "逐片发送间隔",
                value = niuFragmentDelayLabel(draft.fragmentDelayMs),
                icon = SettingsSymbols.Clock,
                accent = IconTeal,
                options = niuFragmentDelays.map { niuFragmentDelayLabel(it) },
                enabled = !locked && draft.fragmentedWrite,
                expanded = delayExpanded,
                setExpanded = { delayExpanded = it },
            ) { index ->
                draft = draft.copy(fragmentDelayMs = niuFragmentDelays[index])
                delayExpanded = false
                touched()
            }
            NiuDropdownRow(
                label = "自动刷新画面",
                value = niuAutoRefreshLabel(draft.autoRefreshMs),
                icon = SettingsSymbols.DoubleArrow,
                accent = IconIndigo,
                options = niuAutoRefreshOptions.map { niuAutoRefreshLabel(it) },
                enabled = !locked,
                expanded = refreshExpanded,
                setExpanded = { refreshExpanded = it },
            ) { index ->
                draft = draft.copy(autoRefreshMs = niuAutoRefreshOptions[index])
                refreshExpanded = false
                touched()
            }
            NiuSwitchRow("大变化后刷新画面", "拖动地图等大幅变化结束后请求一次新关键帧",
                icon = SettingsSymbols.Wave, accent = IconTeal,
                checked = draft.refreshAfterMotion, enabled = !locked) {
                draft = draft.copy(refreshAfterMotion = it)
                touched()
            }
        }
    }

    if (niuDashboardHotspotCompatModel(model)) {
        Group("仪表热点兼容（NX Hyper / U3 Pro）") {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "手机先连接 NIU Link+ 仪表热点即可投屏，详细参数与限制见 README。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                NiuSwitchRow(
                    "仪表热点兼容模式",
                    "仅仪表 Wi-Fi 生效，默认开启；手填 IP 优先，留空使用网关。",
                    icon = SettingsSymbols.Wifi,
                    accent = IconBlue,
                    checked = draft.dashboardHotspotCompatEnabled,
                    enabled = !locked,
                ) {
                    draft = draft.copy(dashboardHotspotCompatEnabled = it)
                    touched()
                }
                Text(
                    "当前生效：" + if (draft.dashboardHotspotCompatActive)
                        "仪表热点兼容已开启（自适应分片 ${if (draft.effectiveAdaptiveFragmentPacing) "开" else "关"} · 卡顿重连 ${if (draft.effectiveAutoReconnectOnStall) "开" else "关"}）"
                    else if (draft.connectionMode == NiuConnectionMode.DASHBOARD_WIFI)
                        "仪表热点兼容已关闭，沿用原保存参数"
                    else
                        "仅仪表 Wi-Fi 生效，当前连接方式未启用",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (draft.dashboardHotspotCompatActive) MaterialTheme.colorScheme.primary
                    else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }

    if (niuDashboardHotspotCompatModel(model)) {
        Group("高级投屏选项") {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val advancedActive = preview.dashboardHotspotCompatActive
                Text(
                    (if (advancedActive) "当前生效：" else "当前未生效（仅仪表 Wi-Fi 且兼容模式开启时生效）；已保存：") +
                        "主动延迟 ${if (preview.effectiveActiveDelayMillis > 0) niuActiveDelayLabel(preview.effectiveActiveDelayMillis / 100) else "关"} · " +
                        "自适应 ${if (preview.effectiveAdaptiveFragmentPacing) "开" else "关"} · " +
                        "静止刷新 ${niuStaticFlashIntervalLabel(preview.effectiveStaticFlashSeconds)}（${preview.staticFlashStyle.title}）· " +
                        "白圈 ${if (preview.effectiveStaticGlow) "开" else "关"} · " +
                        "编码策略 ${if (preview.effectiveEncodingStrategy) "开（SPS Level ${if (preview.effectiveSpsLevel == 22) "2.2" else "3.0"}）" else "关"} · " +
                        "卡顿重连 ${if (preview.effectiveAutoReconnectOnStall) "开" else "关"}",
                    style = MaterialTheme.typography.bodySmall,
                    color = if (advancedActive) MaterialTheme.colorScheme.primary
                    else MaterialTheme.colorScheme.onSurfaceVariant,
                )
                TextButton(
                    onClick = { advancedExpanded = !advancedExpanded },
                ) { Text(if (advancedExpanded) "收起高级投屏选项" else "展开高级投屏选项") }
                if (advancedExpanded) {
                    NiuSwitchRow(
                        "主动延迟",
                        "默认关；延迟真实投屏画面 0.1–2.0 秒（初值 0.5 秒），导航提示会同步滞后；有界队列按时间保序，断连/停止清空。",
                        icon = SettingsSymbols.Clock,
                        accent = IconBlue,
                        checked = draft.activeDelayEnabled,
                        enabled = !locked,
                    ) {
                        draft = draft.copy(activeDelayEnabled = it)
                        touched()
                    }
                    NiuDropdownRow(
                        label = "延迟时间",
                        value = niuActiveDelayLabel(draft.activeDelayTenths),
                        icon = SettingsSymbols.Clock,
                        accent = IconBlue,
                        options = niuActiveDelayTenthsRange.map { niuActiveDelayLabel(it) },
                        enabled = !locked && draft.activeDelayEnabled,
                        expanded = activeDelayExpanded,
                        setExpanded = { activeDelayExpanded = it },
                    ) { index ->
                        draft = draft.copy(activeDelayTenths = niuActiveDelayTenthsRange.first + index)
                        activeDelayExpanded = false
                        touched()
                    }
                    NiuSwitchRow(
                        "逐片自适应间隔",
                        "兼容会话默认开；按整帧体积分档调整间隔，用户逐片间隔为下限。",
                        icon = SettingsSymbols.Layers,
                        accent = IconTeal,
                        checked = draft.adaptiveFragmentPacing,
                        enabled = !locked,
                    ) {
                        draft = draft.copy(adaptiveFragmentPacing = it)
                        touched()
                    }
                    NiuDropdownRow(
                        label = "静止刷新间隔",
                        value = niuStaticFlashIntervalLabel(draft.staticFlashSeconds),
                        icon = SettingsSymbols.Wave,
                        accent = IconPurple,
                        options = niuStaticFlashIntervals.map { niuStaticFlashIntervalLabel(it) },
                        enabled = !locked,
                        expanded = staticFlashExpanded,
                        setExpanded = { staticFlashExpanded = it },
                    ) { index ->
                        draft = draft.copy(staticFlashSeconds = niuStaticFlashIntervals[index])
                        staticFlashExpanded = false
                        touched()
                    }
                    NiuDropdownRow(
                        label = "静止刷新方式",
                        value = draft.staticFlashStyle.title,
                        icon = SettingsSymbols.Photo,
                        accent = IconTeal,
                        options = NiuStaticFlashStyle.entries.map { it.title },
                        enabled = !locked,
                        expanded = staticStyleExpanded,
                        setExpanded = { staticStyleExpanded = it },
                    ) { index ->
                        draft = draft.copy(staticFlashStyle = NiuStaticFlashStyle.entries[index])
                        staticStyleExpanded = false
                        touched()
                    }
                    NiuSwitchRow(
                        "显示呼吸光圈（白圈）",
                        "默认关；仅呼吸/水波光影开启时绘制缓慢移动的白色光圈，关闭仍有光影但无白圈。",
                        icon = SettingsSymbols.Photo,
                        accent = IconTeal,
                        checked = draft.staticGlowEnabled,
                        enabled = !locked,
                    ) {
                        draft = draft.copy(staticGlowEnabled = it)
                        touched()
                    }
                    NiuSwitchRow(
                        "1.5.44 编码策略",
                        "默认关；开启后按分辨率与帧率匹配 SPS Level 2.2/3.0，静止动画期间使用 60 秒长 GOP 抑制大 IDR，恢复运动立即请求关键帧。",
                        icon = SettingsSymbols.Film,
                        accent = IconIndigo,
                        checked = draft.encodingStrategyEnabled,
                        enabled = !locked,
                    ) {
                        draft = draft.copy(encodingStrategyEnabled = it)
                        touched()
                    }
                    NiuSwitchRow(
                        "链路卡顿自动重连",
                        "兼容会话默认开；链路卡顿或发送积压时自动重连。",
                        icon = SettingsSymbols.Refresh,
                        accent = IconOrange,
                        checked = draft.autoReconnectOnStall,
                        enabled = !locked,
                    ) {
                        draft = draft.copy(autoReconnectOnStall = it)
                        touched()
                    }
                    Text(
                        "方式提示：呼吸/水波为静止后的轻微持续重绘；暗场/黑场只发一帧并立即还原且强制关键帧；保留 BMS 与画面比例。主动延迟开启时暂停自动刷新、大变化刷新与静止动效，需手动刷新；修改下次启动生效，运行中不可改，按车型独立保存。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    NiuSwitchRow(
                        "后台定位保活",
                        "全局设置（切换即刻生效，不随本页保存/放弃）；默认关，仅主动开启后才请求定位权限。仅在合适的小牛投屏会话期间使用现有前台服务和可见通知做低精度保活；不保存或上传坐标，停止投屏、关闭或失权立即释放；不影响独立地图已有定位。可运行中切换。",
                        icon = SettingsSymbols.Wave,
                        accent = IconBlue,
                        checked = state.backgroundLocationKeepAlive,
                        enabled = true,
                    ) { enabled ->
                        if (enabled) {
                            if (NiuRideTracker.hasPermission(snapshotContext)) {
                                service.setBackgroundLocationKeepAlive(true)
                                backgroundKeepAliveNotice = "后台定位保活已开启：仅在投屏期间保活，坐标立即丢弃，不保存或上传。"
                            } else {
                                backgroundKeepAlivePermissions.launch(arrayOf(
                                    Manifest.permission.ACCESS_FINE_LOCATION,
                                    Manifest.permission.ACCESS_COARSE_LOCATION,
                                ))
                            }
                        } else {
                            service.setBackgroundLocationKeepAlive(false)
                            backgroundKeepAliveNotice = null
                        }
                    }
                    backgroundKeepAliveNotice?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary)
                    }
                }
            }
        }
    }

    Group("会话与心跳") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (draft.dashboardHotspotCompatActive) {
                Text(
                    "仪表热点兼容模式已生效：关闭主动心跳；明确拒绝/占用仍立即停发不重连。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            } else if (draft.p2pTransmitActive) {
                Text("NX 风速 Pro 2026 · Wi-Fi 直连启动策略",
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                NiuNxStartupStrategy.entries.forEach { strategy ->
                    NiuChoiceRow(
                        title = strategy.title,
                        subtitle = strategy.summary,
                        selected = draft.nxStartupStrategy == strategy,
                        enabled = !locked,
                        onClick = {
                            draft = draft.copy(nxStartupStrategy = strategy)
                            touched()
                        },
                    )
                }
                Text(
                    if (draft.nxCompatibleStartupActive) {
                        "当前生效：兼容启动（05/09→05/07，不等待 06/07；写空闲>2 秒补心跳，持续写入不补发；10 秒无有效接收保护；明确拒绝/占用仍停止）。"
                    } else {
                        "当前生效：严格确认（仅 05/07，等待 06/07 seq0 状态 0；10 秒超时；关闭主动心跳）。"
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary,
                )
                Text("仅作用于 NX 直连；修改在下次启动生效，运行中不可变更。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                NiuSwitchRow(
                    "导航启动确认（严格）",
                    "只发送 05/07，收到仪表 06/07 seq0 状态 0 后才允许发送视频；10 秒超时。旧档默认关闭。",
                    icon = SettingsSymbols.ShieldCheck,
                    accent = IconBlue,
                    checked = draft.effectiveStrictNavigation,
                    enabled = !locked,
                ) {
                    draft = draft.copy(strictNavigation = it)
                    touched()
                }
                Text("关闭时保留原有 05/09 握手和 05/07 启动顺序；开启时不再先发 05/09。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                NiuSwitchRow(
                    "周期心跳",
                    "按间隔发送 05/09 心跳；旧档默认 2 秒，U3 参考默认 3 秒",
                    icon = SettingsSymbols.Heart,
                    accent = IconRed,
                    checked = draft.effectiveHeartbeatEnabled,
                    enabled = !locked,
                ) {
                    draft = draft.copy(heartbeatEnabled = it)
                    touched()
                }
                NiuDropdownRow(
                    label = "心跳发送间隔",
                    value = niuHeartbeatIntervalLabel(draft.heartbeatIntervalSeconds),
                    icon = SettingsSymbols.Clock,
                    accent = IconTeal,
                    options = niuHeartbeatIntervals.map { niuHeartbeatIntervalLabel(it) },
                    enabled = !locked && draft.effectiveHeartbeatEnabled,
                    expanded = heartbeatExpanded,
                    setExpanded = { heartbeatExpanded = it },
                ) { index ->
                    draft = draft.copy(heartbeatIntervalSeconds = niuHeartbeatIntervals[index])
                    heartbeatExpanded = false
                    touched()
                }
                NiuDropdownRow(
                    label = "心跳超时检测",
                    value = niuHeartbeatTimeoutLabel(draft.heartbeatTimeoutSeconds),
                    icon = SettingsSymbols.Stopwatch,
                    accent = IconOrange,
                    options = niuHeartbeatTimeouts.map { niuHeartbeatTimeoutLabel(it) },
                    enabled = !locked,
                    expanded = timeoutExpanded,
                    setExpanded = { timeoutExpanded = it },
                ) { index ->
                    draft = draft.copy(heartbeatTimeoutSeconds = niuHeartbeatTimeouts[index])
                    timeoutExpanded = false
                    touched()
                }
                NiuSwitchRow(
                    "空闲心跳（兼容）",
                    "仅在主心跳开启时可选。主心跳关闭时不发送任何心跳，空闲策略不生效。开启后采用 Android NIO 空闲策略：写空闲超过 3 秒补发 05/09 心跳；读空闲超过 10 秒判超时（仅有效回包刷新，无效帧和本机写入不刷新；严格启动确认与退出超时不变），且不叠加周期发送。关闭策略回到上方原周期心跳间隔与超时配置。",
                    icon = SettingsSymbols.Heart,
                    accent = IconOrange,
                    checked = draft.idleHeartbeatEnabled && draft.effectiveHeartbeatEnabled,
                    enabled = !locked && draft.effectiveHeartbeatEnabled,
                ) {
                    draft = draft.copy(idleHeartbeatEnabled = it)
                    touched()
                }
                Text("空闲心跳（兼容）：${niuIdleHeartbeatEffectiveLabel(draft.effectiveHeartbeatEnabled, draft.idleHeartbeatEnabled)}；不改变周期心跳开关及间隔。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text("周期心跳只指出站 05/09。入站超时检测与仪表回包日志始终按下方设置生效。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            NiuSwitchRow(
                "仪表回包日志",
                "在现有可导出日志中记录回包类型、状态、长度、CRC、耗时与脱敏分类统计；不记录载荷、SSID、SN、密钥或原包",
                icon = SettingsSymbols.Document,
                accent = IconBlue,
                checked = draft.replyLogging,
                enabled = !locked,
            ) {
                draft = draft.copy(replyLogging = it)
                touched()
            }
        }
    }

    Group("仪表 Wi-Fi 修复（手动）") {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(
                "官方重启彩屏目前只有 selector，没有可靠已验证协议；本应用不会自动重启彩屏、不会发送猜测指令、不会伪报成功，也不会清除已保存 Wi-Fi 密码、预设或车辆身份。仅提供手动修复步骤。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (repairBlocked != null) {
                Text(repairBlocked, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error)
            }
            OutlinedButton(
                enabled = !repairLocked,
                onClick = {
                    repairParked = false
                    repairStage = 1
                },
            ) { Text(NiuWifiRepairGuidance.ENTRY_TITLE) }
            Text("仅停车并停止投屏/CarLife 后可查看；需要二次确认车辆已安全停车，不会自动重试或重启。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    if (repairStage == 1) {
        AlertDialog(
            onDismissRequest = { repairStage = 0 },
            title = { Text("${NiuWifiRepairGuidance.ENTRY_TITLE} · 二次确认") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(NiuWifiRepairGuidance.CONFIRM_MESSAGE)
                    repairBlocked?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error)
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(
                            checked = repairParked,
                            enabled = !repairLocked,
                            onCheckedChange = { repairParked = it },
                        )
                        Spacer(Modifier.width(4.dp))
                        Text("我已确认车辆安全停车，且投屏/CarLife 已停止",
                            style = MaterialTheme.typography.bodySmall)
                    }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = repairParked && !repairLocked && repairBlocked == null,
                    onClick = { repairStage = 2 },
                ) { Text("查看手动修复步骤") }
            },
            dismissButton = {
                TextButton(onClick = { repairStage = 0 }) { Text("取消") }
            },
        )
    }
    if (repairStage == 2) {
        AlertDialog(
            onDismissRequest = { repairStage = 0 },
            title = { Text("${NiuWifiRepairGuidance.ENTRY_TITLE} · 手动步骤") },
            text = {
                Column(Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    NiuWifiRepairGuidance.MANUAL_STEPS.forEach { Text(it) }
                    Text(NiuWifiRepairGuidance.SAFETY_NOTE,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    OutlinedButton(onClick = {
                        runCatching {
                            snapshotContext.startActivity(
                                android.content.Intent(android.provider.Settings.ACTION_WIFI_SETTINGS),
                            )
                        }.onFailure {
                            runCatching {
                                snapshotContext.startActivity(
                                    android.content.Intent(android.provider.Settings.ACTION_WIRELESS_SETTINGS),
                                )
                            }
                        }
                    }) { Text("打开系统 Wi-Fi 设置") }
                    if (draft.connectionMode == NiuConnectionMode.PHONE_HOTSPOT ||
                        draft.connectionMode == NiuConnectionMode.CONFIGURED_NETWORK
                    ) {
                        OutlinedButton(
                            enabled = !repairLocked && !addressStatus.busy,
                            onClick = { service.requestNiuVehicleAddressForUi() },
                        ) { Text(if (addressStatus.busy) "正在重新查找…" else "重新查找仪表 IP") }
                        if (addressStatus.message.isNotBlank()) {
                            Text(addressStatus.message,
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    OutlinedButton(
                        enabled = !repairLocked,
                        onClick = {
                            repairStage = 0
                            onOpenNetwork()
                        },
                    ) { Text("打开 Wi-Fi 预设 / 重连") }
                }
            },
            confirmButton = {
                TextButton(onClick = { repairStage = 0 }) { Text("关闭") }
            },
        )
    }

    Group {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("传输：TCP 11119 · 4096 字节分片 · ${
                when {
                    draft.p2pTransmitActive -> "时间戳＋倒计数（CRC16 固定）"
                    timestampOffsetFormat -> "时间戳＋字节偏移（无校验字段）"
                    timestampCountdownFormat -> "时间戳＋倒计数（CRC16 固定）"
                    draft.effectiveChecksum -> "倒计数（CRC16）"
                    else -> "倒计数（00 00）"
                }
            }",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text("修改尺寸/帧率/码率后需重新启动 CarLife 或测试图生效；实际 FPS 取决于手机和仪表。若画面长时间变糊，先刷新画面，再调整码率或自动刷新。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun NiuNetworkModeRow(
    icon: ImageVector,
    title: String,
    subtitle: String,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Row(
        Modifier.fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        NiuSettingIcon(icon, IconBlue, enabled)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.bodyLarge,
                color = if (enabled) colors.onSurface else colors.onSurfaceVariant,
            )
            Text(
                subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
            )
        }
        if (selected) {
            Icon(
                Icons.Outlined.Check,
                contentDescription = "已选择",
                modifier = Modifier.size(20.dp),
                tint = colors.primary,
            )
        }
    }
}

@Composable
private fun NiuChoiceRow(
    title: String,
    subtitle: String,
    selected: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    TextButton(onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(
                Icons.Outlined.Check,
                contentDescription = if (selected) "已选择" else null,
                modifier = Modifier.size(18.dp),
                tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceVariant,
            )
            Column(Modifier.weight(1f)) {
                Text(title, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal)
                Text(subtitle, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun NiuSettingIcon(icon: ImageVector, accent: Color, enabled: Boolean) {
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.size(29.dp).background(
            if (enabled) accent else colors.surfaceVariant,
            RoundedCornerShape(7.dp),
        ),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = null,
            modifier = Modifier.size(18.dp),
            tint = if (enabled) Color.White else colors.onSurfaceVariant,
        )
    }
}

@Composable
private fun NiuSwitchRow(
    title: String,
    subtitle: String,
    icon: ImageVector,
    accent: Color,
    checked: Boolean,
    enabled: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 2.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        NiuSettingIcon(icon, accent, enabled)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(title)
            Text(subtitle, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Spacer(Modifier.width(8.dp))
        Switch(checked = checked, onCheckedChange = onChange, enabled = enabled)
    }
}

@Composable
private fun NiuDropdownRow(
    label: String,
    value: String,
    icon: ImageVector,
    accent: Color,
    options: List<String>,
    enabled: Boolean,
    expanded: Boolean,
    setExpanded: (Boolean) -> Unit,
    onSelect: (Int) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().padding(horizontal = 2.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        NiuSettingIcon(icon, accent, enabled)
        Spacer(Modifier.width(10.dp))
        Text(label, Modifier.weight(1f))
        Spacer(Modifier.width(6.dp))
        Box {
            OutlinedButton(
                onClick = { setExpanded(true) },
                enabled = enabled,
                contentPadding = PaddingValues(horizontal = 10.dp, vertical = 6.dp),
            ) { Text(value) }
            DropdownMenu(expanded, { setExpanded(false) }) {
                options.forEachIndexed { index, option ->
                    DropdownMenuItem(
                        text = { Text(option) },
                        onClick = { onSelect(index) },
                        leadingIcon = {
                            if (option == value) Icon(Icons.Outlined.Check, "当前值")
                            else Spacer(Modifier.width(18.dp))
                        },
                    )
                }
            }
        }
    }
}
