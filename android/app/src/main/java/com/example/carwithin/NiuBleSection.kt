package com.example.carwithin

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver

private const val NIU_BLE_WARNING =
    "仅连接蓝牙并查看服务；本页不读取、写入或订阅特征，也不执行车辆授权或图片发送。Wi-Fi 投屏可独立使用。"

private data class NiuBlePermissionRequest(val scan: Boolean, val address: String? = null)

/**
 * Standalone NIU BLE entry point. The caller only adds this composable; it owns its
 * dialog, permission request, foreground scan and GATT service viewer.
 */
@Composable
internal fun NiuBleSection() {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val controller = remember { NiuBleController(context.applicationContext) }
    val state by controller.state.collectAsState()
    var open by remember { mutableStateOf(false) }
    var previewOpen by remember { mutableStateOf(false) }
    var settingsOpen by remember { mutableStateOf(false) }
    var settings by remember { mutableStateOf(NiuBleSettingsStore.load(context)) }
    var pendingPermission by remember { mutableStateOf<NiuBlePermissionRequest?>(null) }

    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) {
        val request = pendingPermission
        pendingPermission = null
        if (request != null && open &&
            lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
        ) {
            val permissions = if (request.scan) NiuBleController.scanPermissions()
            else NiuBleController.connectPermissions()
            if (NiuBleController.hasPermissions(context, permissions)) {
                if (request.scan) controller.startScan()
                else request.address?.let(controller::connect)
            } else {
                controller.permissionDenied(if (request.scan) "扫描" else "连接")
            }
        }
    }

    val requestScan: () -> Unit = {
        val permissions = NiuBleController.scanPermissions()
        if (NiuBleController.hasPermissions(context, permissions)) {
            controller.startScan()
        } else {
            pendingPermission = NiuBlePermissionRequest(scan = true)
            permissionLauncher.launch(permissions)
        }
    }
    val requestConnect: (String) -> Unit = { address ->
        val permissions = NiuBleController.connectPermissions()
        if (NiuBleController.hasPermissions(context, permissions)) {
            controller.connect(address)
        } else {
            pendingPermission = NiuBlePermissionRequest(scan = false, address = address)
            permissionLauncher.launch(permissions)
        }
    }

    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                pendingPermission = null
                controller.onBackground()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            controller.release()
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FilledTonalButton(
            onClick = { open = true },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text("小牛蓝牙连接")
        }
        OutlinedButton(
            onClick = { previewOpen = true },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text("蓝牙导航图片预览（离线）")
        }
        OutlinedButton(
            onClick = { settingsOpen = true },
            modifier = Modifier.fillMaxWidth(),
        ) {
            Text("蓝牙参数")
        }
    }

    if (previewOpen) {
        NiuBleImagePreviewDialog(settings, state.detectedProtocolVersion) { previewOpen = false }
    }

    if (settingsOpen) {
        NiuBleSettingsDialog(
            initial = settings,
            onDismiss = { settingsOpen = false },
            onSave = { saved ->
                NiuBleSettingsStore.save(context, saved)
                settings = NiuBleSettingsStore.load(context)
                settingsOpen = false
            },
        )
    }

    if (open) {
        AlertDialog(
            onDismissRequest = {
                open = false
                pendingPermission = null
                controller.onScreenExit()
            },
            title = { Text("小牛蓝牙连接") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 460.dp)
                    .verticalScroll(rememberScrollState()),
            ) {
                Text(
                    NIU_BLE_WARNING,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(
                        onClick = {
                            if (state.scanning) controller.stopScan() else requestScan()
                        },
                    ) {
                        Text(if (state.scanning) "停止扫描" else "扫描附近蓝牙")
                    }
                    if (state.connected || state.connectingAddress != null) {
                        TextButton(onClick = controller::disconnect) {
                            Text("断开连接")
                        }
                    }
                    TextButton(onClick = { previewOpen = true }) {
                        Text("图片预览")
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(
                    state.status,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )

                if (state.connectedAddress != null) {
                    Spacer(Modifier.height(8.dp))
                    Text(
                        "已连接蓝牙设备：${state.connectedName ?: "蓝牙设备"}（${niuBleShortId(state.connectedAddress!!)}）",
                        style = MaterialTheme.typography.bodyMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    if (state.services.isNotEmpty()) {
                        Spacer(Modifier.height(6.dp))
                        if (state.protocolMatches.isEmpty()) {
                            Text(
                                "未识别到小牛服务",
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        } else {
                            state.protocolMatches.forEach { match ->
                                Text(
                                    "协议版本 ${match.protocolVersion}（按服务推断）",
                                    style = MaterialTheme.typography.bodyMedium,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                Text(
                                    match.serviceUuid,
                                    style = MaterialTheme.typography.bodySmall,
                                    fontFamily = FontFamily.Monospace,
                                )
                                Text(
                                    niuBleMatchStatus(match),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                    }
                }

                if (state.devices.isNotEmpty()) {
                    Spacer(Modifier.height(10.dp))
                    Text(
                        "附近蓝牙设备（${state.devices.size}）",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                    )
                    state.devices.forEach { device ->
                        val connected = state.connectedAddress.equals(device.address, ignoreCase = true)
                        val connecting = state.connectingAddress.equals(device.address, ignoreCase = true)
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !connected && !connecting) {
                                    requestConnect(device.address)
                                }
                                .padding(vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(
                                    device.displayName,
                                    style = MaterialTheme.typography.bodyMedium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    "${device.shortId} · ${device.rssi} dBm",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    fontFamily = FontFamily.Monospace,
                                )
                            }
                            TextButton(
                                onClick = { requestConnect(device.address) },
                                enabled = !connected && !connecting,
                            ) {
                                Text(
                                    when {
                                        connected -> "已连接"
                                        connecting -> "连接中…"
                                        else -> "连接"
                                    },
                                )
                            }
                        }
                    }
                } else if (!state.scanning) {
                    Spacer(Modifier.height(8.dp))
                    Text(
                        "未发现设备。扫描不按名称过滤，请选择自己的蓝牙设备。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }

                if (state.connectedAddress != null) {
                    Spacer(Modifier.height(10.dp))
                    HorizontalDivider()
                    Spacer(Modifier.height(8.dp))
                    Text(
                        "GATT 服务（${state.services.size}）",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                    )
                    if (state.services.isEmpty()) {
                        Text(
                            "正在发现服务…",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else {
                        val effectiveVersion = settings.effectiveProtocolVersion(
                            state.detectedProtocolVersion,
                        )
                        val versionLabel = when {
                            settings.protocolVersion != 0 ->
                                "手动覆盖协议 v${settings.protocolVersion}（仅估算）"
                            state.detectedProtocolVersion != null ->
                                "检测协议 v$effectiveVersion（按服务推断）"
                            else -> "未检测到小牛服务，示例假设协议 v$effectiveVersion"
                        }
                        val calculatedBudget = niuBlePayloadBudget(settings.mtu, effectiveVersion)
                        val effectivePayload = settings.effectivePayloadBudget(
                            state.detectedProtocolVersion,
                        )
                        val manualLimit = if (settings.payloadLimit > 0) {
                            "，手动上限 ${settings.payloadLimit}"
                        } else {
                            ""
                        }
                        Text(
                            "仅枚举 UUID 与属性；未读取、写入或订阅任何特征。真实 MTU 未知（本页未协商、未请求）。估算使用保存的假设 MTU ${settings.mtu}，$versionLabel；有效 payload $effectivePayload（协议预算 $calculatedBudget$manualLimit），均为估算，不代表真实连接。",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        state.services.forEach { service ->
                            Spacer(Modifier.height(6.dp))
                            Text(
                                service.uuid,
                                style = MaterialTheme.typography.bodySmall,
                                fontFamily = FontFamily.Monospace,
                                fontWeight = FontWeight.SemiBold,
                            )
                            if (service.characteristics.isEmpty()) {
                                Text(
                                    "  无特征",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            } else {
                                service.characteristics.forEach { characteristic ->
                                    Text(
                                        "  ${characteristic.uuid}",
                                        style = MaterialTheme.typography.bodySmall,
                                        fontFamily = FontFamily.Monospace,
                                    )
                                    Text(
                                        "    属性：${niuBlePropertyLabels(characteristic.properties).joinToString(" / ")}",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                            }
                        }
                    }
                }

                Spacer(Modifier.height(12.dp))
                Text(
                    "仅在前台此连接页面内扫描并保持连接；关闭弹窗、离开页面或应用进入后台时会停止扫描并断开。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    open = false
                    pendingPermission = null
                    controller.onScreenExit()
                },
            ) {
                Text("关闭")
            }
        },
        )
    }
}
