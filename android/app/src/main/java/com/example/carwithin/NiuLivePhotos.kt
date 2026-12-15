package com.example.carwithin

import android.app.Activity
import android.media.projection.MediaProjectionManager
import android.os.SystemClock
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.*

/** Serial sampling deliberately leaves no pending images behind a slow receiver. */
@Composable
internal fun NiuLivePhotos(
    settings: NiuBleSettings,
    diagnostics: NiuBleDiagnosticLog,
    currentFrame: (() -> Pair<Long, ByteArray>?)?,
    ready: Boolean,
    capture: MutableState<NiuScreenCaptureService.Capture?>,
    onLog: (String) -> Unit,
    pictureReady: Boolean = false,
    onConfirmed: (ByteArray) -> Unit = {},
    carLifeStream: MutableState<Boolean>? = null,
    preview: (@Composable () -> Unit)? = null,
) {
    val options = settings.photoOptions ?: return
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    var status by remember { mutableStateOf("请先确认单图出图。共享屏幕会发送可见内容，建议只共享地图应用。") }
    var sending by remember { mutableStateOf<Job?>(null) }
    var pending by remember { mutableStateOf<NiuBleFileSession?>(null) }

    var refreshPending by remember { mutableStateOf(false) }
    var single by remember { mutableStateOf(false) }
    var transmitting by remember { mutableStateOf(false) }
    var stopping by remember { mutableStateOf(false) }
    fun stop(reason: String, finishCurrent: Boolean = false) {
        pending = null
        if (sending == null) return
        if (finishCurrent && transmitting && capture.value == null) {
            diagnostics.record("用户停止 · 等待当前图片回执")
            stopping = true
            status = "正在等待本张图片确认…"
            return
        }
        diagnostics.record("停止图片发送 · $reason")
        capture.value?.stop(context)
        capture.value = null
        sending?.cancel()
        status = "连续发送已停止 · $reason"
    }

    fun start(session: NiuBleFileSession, screen: NiuScreenCaptureService.Capture?, once: Boolean = false) {
        if (sending != null || session !== NiuAuthorizedIntegration.imageAvailability().session) {
            screen?.stop(context)
            status = "授权会话已变化，未发送"
            return
        }
        single = once
        stopping = false
        carLifeStream?.value = !once && screen == null
        refreshPending = false
        capture.value = screen
        val job = scope.launch(start = CoroutineStart.LAZY) {
            var previous: ByteArray? = null
            var count = 0
            var serial: Long? = null
            var missingSince = SystemClock.elapsedRealtime()
            status = "等待首张画面…"
            try {
                while (isActive) {
                    val start = SystemClock.elapsedRealtime()
                    val live = NiuAuthorizedIntegration.imageAvailability()
                    if (!live.available || live.session !== session || screen?.active == false) {
                        status = "共享已结束或车辆会话失效，已停止"
                        break
                    }
                    val frame = withContext(Dispatchers.Default) {
                        if (screen != null) screen.latest.get() else currentFrame?.invoke()
                    }
                    if (frame == null) {
                        if (start - missingSince > 5000) {
                            status = "没有可用画面，已停止。请先启动本机 CarLife 或重新授权共享。"
                            break
                        }
                        delay(150)
                        continue
                    }
                    missingSince = start
                    val force = refreshPending
                    refreshPending = false
                    if (!force && serial == frame.first) {
                        delay(200)
                        continue
                    }
                    serial = frame.first
                    val image = withContext(Dispatchers.Default) {
                        niuBlePrepareNavigationImage(frame.second, settings, subsequent = count > 0)
                    }
                    if (image !is NiuBleImagePreparation.Ready) {
                        status = "图片准备失败，已停止"
                        break
                    }
                    val jpeg = image.image.jpeg
                    if (!force && options.skipSame && jpeg.contentEquals(previous)) {
                        delay(250)
                        continue
                    }
                    if (screen?.active == false) {
                        status = "屏幕共享已结束"
                        break
                    }
                    status = if (count == 0) "等待首图启动、图片信息和分组确认…" else "已确认 $count 张，发送下一张…"
                    transmitting = true
                    val result = try {
                        withContext(Dispatchers.IO) {
                            val transfer = coroutineContext.job
                            NiuBleFileTransfer.transfer(jpeg, settings, session, diagnostics = diagnostics,
                                isCancelled = { !transfer.isActive || screen?.active == false })
                        }
                    } finally { transmitting = false }
                    if (session !== NiuAuthorizedIntegration.imageAvailability().session) {
                        status = "车辆会话已变化，已停止"
                        break
                    }
                    if (!result.success || result.skipped || result.ackGroups < 1) {
                        status = "第 ${count + 1} 张未获完整确认，已停止 · ${result.reason ?: "未确认"}"
                        break
                    }
                    onConfirmed(jpeg)
                    previous = jpeg
                    count++
                    status = "已确认 $count 张 · ${result.chunks} 片 · 补发 ${result.retransmits} 片 · 请核对仪表显示"
                    if (count == 1 || count % 10 == 0) {
                        val elapsed = SystemClock.elapsedRealtime() - start
                        val interval = options.intervalMs(result.chunks)
                        onLog("$status · 本张耗时 $elapsed ms · 间隔 $interval ms · JPEG ${jpeg.size} 字节")
                    }
                    if (stopping) {
                        status = "已完成当前图片，按要求停止"
                        break
                    }
                    if (once) break
                    delay(maxOf(50L, start + options.intervalMs(result.chunks) - SystemClock.elapsedRealtime()))
                }
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (_: Exception) {
                status = "画面获取或传输异常，已停止"
            } finally {
                screen?.stop(context)
                capture.value = null
                sending = null
                carLifeStream?.value = false
                stopping = false
                single = false
                refreshPending = false
                onLog("连续图片结束 · 已确认 $count 张 · $status")
            }
        }
        sending = job
        job.start()
    }

    val consent = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val session = pending
        pending = null
        val data = result.data
        if (session != null && result.resultCode == Activity.RESULT_OK && data != null &&
            session === NiuAuthorizedIntegration.imageAvailability().session) {
            val source = NiuScreenCaptureService.start(context, data)
            if (source != null) start(session, source) else status = "无法启动屏幕共享"
        } else status = "未授权共享或车辆会话已变化"
    }
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP && capture.value == null && carLifeStream?.value != true) {
                stop("页面进入后台")
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose {
            owner.lifecycle.removeObserver(observer)
            stop("离开发送页面")
        }
    }
    LaunchedEffect(ready) { if (!ready && sending != null) stop("授权或图片通道失效") }
    if (preview != null) {
        OutlinedButton(
            enabled = ready && pending == null && !single && !refreshPending &&
                (sending != null || (pictureReady && currentFrame != null)),
            modifier = Modifier.fillMaxWidth(), onClick = {
                if (sending != null) {
                    refreshPending = true
                } else {
                    val live = NiuAuthorizedIntegration.imageAvailability()
                    if (live.available && live.session != null) start(live.session, null, once = true)
                    else status = live.reason
                }
            }) { Text(if (refreshPending) "等待刷新…" else "刷新画面") }
        preview()
        if (!ready && sending == null) return
    }
    Text(status)
    if (sending != null) {
        OutlinedButton(enabled = !stopping, onClick = { stop("用户停止", finishCurrent = true) },
            modifier = Modifier.fillMaxWidth()) { Text(if (single) "停止发送" else "停止连续发送") }
    } else {
        OutlinedButton(enabled = ready && pending == null && currentFrame != null && (preview == null || pictureReady),
            modifier = Modifier.fillMaxWidth(), onClick = {
                val live = NiuAuthorizedIntegration.imageAvailability()
                if (live.available && live.session != null) start(live.session, null) else status = live.reason
            }) { Text("已停车，连续发送 CarLife 画面") }
        OutlinedButton(enabled = ready && pending == null, modifier = Modifier.fillMaxWidth(), onClick = {
            val live = NiuAuthorizedIntegration.imageAvailability()
            if (live.available && live.session != null) {
                pending = live.session
                try {
                    consent.launch(context.getSystemService(MediaProjectionManager::class.java).createScreenCaptureIntent())
                } catch (_: Exception) {
                    pending = null
                    status = "系统无法启动屏幕共享"
                }
            } else status = live.reason
        }) { Text("共享手机屏幕并连续发送…") }
    }
}
