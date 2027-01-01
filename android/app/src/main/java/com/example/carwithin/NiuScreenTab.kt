package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.example.carwithin.LocalizedText as Text
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

// Sample once on entry or explicit refresh. Live playback would continually recapture itself.
internal object NiuScreenPreview {
    private class Request(val ble: Boolean) {
        val frame = CompletableDeferred<() -> Bitmap?>()
    }
    private val pending = AtomicReference<Request?>()

    suspend fun next(ble: Boolean): Bitmap? {
        val request = Request(ble)
        pending.set(request)
        return try {
            val decode = withTimeoutOrNull(5_000) { request.frame.await() } ?: return null
            withContext(Dispatchers.Default) { decode() }
        } finally {
            pending.compareAndSet(request, null)
        }
    }

    fun offerWifi(frame: Bitmap) {
        val request = pending.get() ?: return
        if (request.ble || !pending.compareAndSet(request, null)) return
        // The encoder reuses this bitmap immediately on the next iteration.
        val snapshot = runCatching { frame.copy(Bitmap.Config.ARGB_8888, false) }.getOrNull()
        request.frame.complete { snapshot }
    }

    fun offerBluetooth(jpeg: ByteArray) {
        val request = pending.get() ?: return
        if (!request.ble || !pending.compareAndSet(request, null)) return
        request.frame.complete { BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size) }
    }
}

internal enum class NiuScreenAction(val title: String) {
    START("开始投屏"), STOP("停止投屏"), CANCEL("取消连接"), HOME("返回首页"),
    MODEL("请选择车型"), BLUETOOTH("蓝牙预设")
}

internal fun niuScreenAction(
    session: NiuIndependentState, busyOther: Boolean, needsModel: Boolean, needsBlePreset: Boolean,
): NiuScreenAction = when {
    session.pending || session.running -> when {
        session.mode != NiuWifiSourceMode.SCREEN -> NiuScreenAction.HOME
        session.pending -> NiuScreenAction.CANCEL
        else -> NiuScreenAction.STOP
    }
    busyOther -> NiuScreenAction.HOME
    needsModel -> NiuScreenAction.MODEL
    needsBlePreset -> NiuScreenAction.BLUETOOTH
    else -> NiuScreenAction.START
}

@Composable
private fun ScreenOutputPreview(ble: Boolean, running: Boolean, aspect: Float) {
    val owner = LocalLifecycleOwner.current
    var refresh by remember { mutableStateOf(0) }
    var image by remember(ble, running) { mutableStateOf<Bitmap?>(null) }
    var hint by remember(running) { mutableStateOf("授权后显示投屏画面") }
    if (running) LaunchedEffect(owner, ble, refresh) {
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            try {
                hint = "等待系统录屏画面…"
                image = NiuScreenPreview.next(ble)
                hint = if (image == null) "等待新画面，点按重试" else "点按画面刷新预览"
                awaitCancellation()
            } finally {
                image = null
            }
        }
    }
    val colors = MaterialTheme.colorScheme
    Box(Modifier.fillMaxWidth().heightIn(min = 120.dp, max = 300.dp).aspectRatio(aspect)
        .clip(RoundedCornerShape(18.dp))
        .background(if (image == null) colors.surfaceContainerHigh else Color.Black)
        .clickable(enabled = running, onClickLabel = NiuLoc.tr("刷新画面")) { refresh++ },
        contentAlignment = Alignment.Center) {
        val frame = image
        if (frame != null) {
            Image(frame.asImageBitmap(), NiuLoc.tr(hint), Modifier.fillMaxSize())
        } else {
            Column(Modifier.padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(androidx.compose.ui.res.painterResource(R.drawable.ic_tab_cast), null, tint = colors.onSurfaceVariant, modifier = Modifier.size(32.dp))
                Text(hint, color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            }
        }
    }
}

@Composable
internal fun NiuScreenTab(
    service: ProjectionService, state: ProjectionState, control: NiuIndependentControl,
    needsBlePreset: Boolean, chooseModel: () -> Unit, chooseBluetooth: () -> Unit,
    returnHome: () -> Unit, openTransfer: () -> Unit, openLayout: () -> Unit,
) {
    val independent by service.niuIndependentState.collectAsState()
    val needsModel = state.needsNiuModelSelection || !state.model.isNiuProjection
    val action = niuScreenAction(independent, control.busyOther, needsModel, needsBlePreset)
    val active = action == NiuScreenAction.STOP || action == NiuScreenAction.CANCEL
    val revision by service.displayAreaRevision.collectAsState()
    val settings = remember(service, state.model, needsModel, revision) {
        if (needsModel) null else service.niuIndependentPageSettings(state.model)
    }
    val colors = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        ScreenOutputPreview(control.ble, action == NiuScreenAction.STOP,
            settings?.let { it.width.toFloat() / it.height.coerceAtLeast(1) } ?: (16f / 9))
        NiuCastButton(action.title, active = active, enabled = true) {
            when (action) {
                NiuScreenAction.MODEL -> chooseModel()
                NiuScreenAction.BLUETOOTH -> chooseBluetooth()
                NiuScreenAction.HOME -> returnHome()
                NiuScreenAction.STOP, NiuScreenAction.CANCEL -> {
                    val current = service.niuIndependentState.value
                    if (current.mode == NiuWifiSourceMode.SCREEN && (current.running || current.pending)) {
                        control.stopOrCancel()
                    }
                }
                NiuScreenAction.START -> if (!control.selectingLocked) {
                    control.selectMode(NiuWifiSourceMode.SCREEN)
                    if (!control.selectingLocked && control.selected == NiuWifiSourceMode.SCREEN) {
                        control.requestStartSelected()
                        // The BLE connection and its consent launcher live on Home.
                        if (control.ble && service.niuIndependentState.value.running) returnHome()
                    }
                }
            }
        }
        val message = when {
            action == NiuScreenAction.HOME -> "CarLife 或其他投屏运行中，请先停止后再开始。"
            active -> independent.status
            control.selected == NiuWifiSourceMode.SCREEN && control.localMessage != null -> control.localMessage
            independent.mode == NiuWifiSourceMode.SCREEN && independent.status != "未开始" -> independent.status
            else -> null
        }
        if (!message.isNullOrBlank()) Text(message, color = colors.onSurfaceVariant,
            style = MaterialTheme.typography.bodySmall)
        if (independent.mode == NiuWifiSourceMode.SCREEN && action != NiuScreenAction.HOME) {
            if (independent.detail.isNotBlank()) Text(independent.detail,
                color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
            if (!active && independent.reconnectGuidance.isNotBlank()) Text(independent.reconnectGuidance,
                color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
    }
    if (state.model.isNiuProjection) Group {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            NiuVideoCropControls()
        }
    }
    Group {
        if (settings != null) {
            Setting(if (control.ble) SettingsSymbols.Sliders else SettingsSymbols.Wifi, IconBlue,
                if (control.ble) "蓝牙图片设置" else "Wi-Fi 视频设置",
                settings.width.toString() + " × " + settings.height, onClick = openTransfer)
            Rule()
        }
        Setting(SettingsSymbols.Monitor, IconBlue, "画面与布局", onClick = openLayout)
    }
    Text("不录音、不保存画面。请在停车时设置和观看。", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
    Text(NiuWifiSourceMode.SCREEN.summary, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
}
