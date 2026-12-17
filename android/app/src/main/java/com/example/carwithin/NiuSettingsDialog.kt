package com.example.carwithin

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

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
    var tempHotspotIssue by remember(model) { mutableStateOf("") }
    var error by remember(model) { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val tempHotspotPermissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val check = niuLocalHotspotPreflight(context)
        if (check == NiuLocalHotspotPreflight.READY) {
            tempHotspotIssue = ""
            service.startNiuTempHotspot()
        } else {
            tempHotspotIssue = check.message
        }
    }
    fun startTempHotspot() {
        when (val check = niuLocalHotspotPreflight(context)) {
            NiuLocalHotspotPreflight.READY -> {
                tempHotspotIssue = ""
                service.startNiuTempHotspot()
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
    val locked = state.carLifeRunning || state.outputRunning || state.connecting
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
        )
        if (service.applyNiuSettings(model, next, resetDisplayArea = false)) return true
        error = "当前无法保存小牛设置，请先停止投屏和 CarLife。"
        return false
    }

    SideEffect {
        actions.canSave = !locked && validation == null
        actions.save = { if (commit()) onSaved() }
    }

    Group("仪表网络") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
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
            if (preview.p2pTransmitActive) {
                Text(
                    "NX 风速 Pro 2026 的 Wi-Fi 直连固定使用时间戳＋倒计数、CRC16 和严格启动，并关闭周期心跳。入站超时检测与仪表回包日志仍可调整。手动选择会保留，切换连接方式后恢复。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
            NiuConnectionMode.entries.forEach { mode ->
                NiuChoiceRow(
                    title = mode.title,
                    subtitle = mode.summary,
                    selected = draft.connectionMode == mode,
                    enabled = !locked,
                    onClick = {
                        draft = draft.copy(connectionMode = mode)
                        touched()
                    },
                )
            }
            when (draft.connectionMode) {
                NiuConnectionMode.DASHBOARD_WIFI -> OutlinedTextField(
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
                NiuConnectionMode.PHONE_HOTSPOT -> {
                    if (fxPhone) Text(
                        "NX Pro 2025 / FX Pro 2025 手机热点兼容配网：优先点击「推荐：创建临时热点」，由系统为本次配网创建临时热点；系统不支持、定位关闭或已有热点占用时，也可在系统设置手动开启个人热点，并在下方填写名称和密码。仍可手动切回仪表 Wi-Fi 或已配置网络。确认后仅通过已授权蓝牙发送一次，等待仪表入网后按本次上报的 IPv4 与本机热点路由连接现有 TCP 11119。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    OutlinedTextField(
                        value = hotspotText,
                        onValueChange = { value ->
                            hotspotText = value.filter { it.isDigit() || it == '.' }.take(15)
                            touched()
                        },
                        label = { Text("手机热点中的仪表 IPv4（留空自动发现）") },
                        placeholder = { Text("例如 192.168.43.2") },
                        singleLine = true,
                        enabled = !locked,
                        modifier = Modifier.fillMaxWidth(),
                    )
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
                    }) { Text("打开系统个人热点设置") }
                    when (val temp = tempHotspot) {
                        NiuTempHotspotStatus.Starting -> Text("正在请求系统创建临时热点…",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary)
                        is NiuTempHotspotStatus.Ready -> Text(
                            if (temp.adopted) "临时热点使用中（${temp.ssid}）。关闭车辆投屏、切换连接方式或服务结束时自动释放，也可立即关闭。"
                            else "临时热点已创建（${temp.ssid}）。仅供本次车辆配网，通常无互联网；密码只保留在内存。",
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
                        if (temp !is NiuTempHotspotStatus.Starting && temp !is NiuTempHotspotStatus.Ready) {
                            TextButton(enabled = !locked, onClick = { startTempHotspot() }) {
                                Text(if (fxPhone) "推荐：创建临时热点" else "创建临时热点")
                            }
                        }
                        if (temp is NiuTempHotspotStatus.Starting || temp is NiuTempHotspotStatus.Ready) {
                            TextButton(onClick = {
                                service.closeNiuTempHotspot()
                                tempHotspotIssue = "已关闭本应用创建的临时热点；不会关闭系统手动热点。"
                            }) { Text("关闭临时热点") }
                        }
                    }
                    Text("Android 可由系统创建临时热点供本次车辆配网，通常没有互联网，名称和密码只在内存中，不写入预设、日志或剪贴板；系统不支持、定位关闭或已有热点占用时会提示改用手动方式。关闭后仍可使用原系统个人热点。开启手动热点后，可在输出设置中连接并授权车辆，再选择「车辆 Wi-Fi 配网」。仪表已入网时可直接查找 IP。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                NiuConnectionMode.CONFIGURED_NETWORK -> OutlinedTextField(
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
                NiuConnectionMode.WIFI_DIRECT_P2P -> Text(
                    "P2P 模式不使用手动 IPv4：请在“连接设置”扫描并选择自己的仪表，系统 P2P 组主地址会作为目标。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Text("三种手动目标分别保存，切换模式不会覆盖其他模式；目标需与本机对应接口同网段。拒绝 0.0.0.0、回环、组播、广播和本机地址。",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (draft.connectionMode == NiuConnectionMode.PHONE_HOTSPOT ||
                draft.connectionMode == NiuConnectionMode.CONFIGURED_NETWORK
            ) {
                val draftManual = when (draft.connectionMode) {
                    NiuConnectionMode.PHONE_HOTSPOT -> hotspotText.trim()
                    NiuConnectionMode.CONFIGURED_NETWORK -> configuredText.trim()
                    else -> ""
                }
                OutlinedButton(
                    onClick = { service.requestNiuVehicleAddressForUi() },
                    enabled = !locked &&
                        !addressStatus.busy &&
                        draft.connectionMode == initial.connectionMode &&
                        draftManual.isEmpty(),
                ) { Text(if (addressStatus.busy) "正在查找…" else "查找仪表 IP") }
                if (draft.connectionMode != initial.connectionMode) {
                    Text("请先保存连接方式，再查找仪表 IP。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error)
                } else if (draftManual.isNotEmpty()) {
                    Text("手动 IPv4 优先；清除手动值并保存后可自动发现。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Text(
                    "启动时优先从车辆会话读取地址。没有地址服务时尝试发现局域网中的仪表，需确认后使用。仪表须已入网且支持状态上报或服务广播。" +
                        "手动 IPv4 优先，读取到的地址只在本次运行使用、不写入偏好，也不会静默改用网关。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    addressStatus.message,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (addressStatus.busy) MaterialTheme.colorScheme.primary
                    else MaterialTheme.colorScheme.onSurfaceVariant,
                )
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
    val snapshotContext = LocalContext.current
    val snapshotPrefs = remember(snapshotContext) { NiuProfileSnapshotCodec.prefs(snapshotContext) }
    var snapshotGeneration by remember(model) { mutableStateOf(0) }
    var snapshotNotice by remember(model) { mutableStateOf<String?>(null) }
    var snapshotConfirm by remember(model) { mutableStateOf<String?>(null) }

    val locked = state.carLifeRunning || state.outputRunning || state.connecting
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
                SettingsSymbols.Monitor, IconTeal, "打开独立投屏画面/控制",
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
                subtitle = "重设为 ${standard.fpsLabel} / ${standard.fixedMbps} Mbps / 1 秒关键帧 / 全屏；仅此处清除已保存边距",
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
                Text("NX Pro 2025 / FX Pro 2025 新默认预设：800×336 · 15 FPS · 1 Mbps；已保存的旧尺寸与自定义会保留在下方。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.primary)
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
                enabled = !locked && !draft.p2pTransmitActive,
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
                enabled = !locked && !draft.p2pTransmitActive &&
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

    Group("会话与心跳") {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            NiuSwitchRow(
                "导航启动确认（严格）",
                "只发送 05/07，收到仪表 06/07 seq0 状态 0 后才允许发送视频；10 秒超时。旧档默认关闭。",
                icon = SettingsSymbols.ShieldCheck,
                accent = IconBlue,
                checked = draft.effectiveStrictNavigation,
                enabled = !locked && !draft.p2pTransmitActive,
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
                enabled = !locked && !draft.p2pTransmitActive,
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
            NiuSwitchRow(
                "仪表回包日志",
                "在现有可导出日志中记录回包类型、状态、长度、CRC 与耗时；不记录载荷或凭据",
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
