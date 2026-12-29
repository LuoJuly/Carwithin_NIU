package com.example.carwithin

import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.findViewTreeLifecycleOwner
import com.example.carwithin.LocalizedText as Text
import kotlinx.coroutines.launch

@Composable
internal fun U3CitiDirectSetup(service: ProjectionService, enabled: Boolean, scan: () -> Unit) {
    val model = InstrumentModel.NIU_U3_CITI_2026
    val context = LocalContext.current.applicationContext
    val lifecycle = LocalView.current.findViewTreeLifecycleOwner()?.lifecycle
    val scope = rememberCoroutineScope()
    val currentScan by rememberUpdatedState(scan)
    val available by rememberUpdatedState(enabled)
    var link by remember { mutableStateOf<NiuSetupBleLink?>(null) }
    var message by remember { mutableStateOf("仪表已开启直连时可直接扫描。否则先选择本车蓝牙预设并授权。") }

    fun stop(reason: String) {
        val active = link ?: return
        link = null
        message = reason
        active.cancel(reason)
    }

    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE) stop("已取消直连准备")
        }
        lifecycle?.addObserver(observer)
        onDispose {
            lifecycle?.removeObserver(observer)
            stop("已取消直连准备")
        }
    }

    OutlinedButton(enabled = enabled && link == null, onClick = {
        if (link != null) return@OutlinedButton
        val ready = niuSetupBleReadiness(context)
        if (ready !is NiuSetupBleReadiness.Ready) {
            message = ready.message
            return@OutlinedButton
        }
        val credentials = NiuKqiCredentialVault.current()
        fun current() = available && lifecycle?.currentState == Lifecycle.State.RESUMED &&
            credentials != null && credentials === NiuKqiCredentialVault.current() &&
            service.dashboardRepairIdle(model) && service.niuSettings(model).wifiDirect
        if (!current()) {
            message = "请先停止投屏并保存 Wi-Fi 直连设置"
            return@OutlinedButton
        }
        lateinit var active: NiuSetupBleLink
        active = NiuSetupBleLink(context, service.niuBleLog, { link === active && current() },
            phoneHotspotSetup = true, onWheel = { _, _ -> },
            onPhase = { phase, detail ->
                if (link === active) {
                    if (phase == NiuSetupBlePhase.FAILED || phase == NiuSetupBlePhase.CANCELLED) stop(detail)
                    else if (phase != NiuSetupBlePhase.READY) message = detail
                }
            })
        link = active
        active.onReady = {
            scope.launch {
                if (link !== active) return@launch
                message = "正在请求仪表开启直连…"
                val accepted = active.openU3CitiDirectOnce()
                if (link !== active) return@launch
                if (accepted && current()) {
                    service.retainNiuSetupBleLink(active)
                    link = null
                    message = "仪表已应答，请在扫描结果中选择本车仪表。"
                    currentScan()
                } else {
                    stop("未确认直连已开启。请检查本车蓝牙 v21 授权和直连能力，或直接扫描。")
                }
            }
        }
        if (!active.begin(ready.address, ready.digest)) stop("无法建立当前车辆的独立蓝牙授权，请稍后重试。")
    }) { Text("蓝牙开启直连并扫描") }
    Text(message, style = MaterialTheme.typography.bodySmall)
}
