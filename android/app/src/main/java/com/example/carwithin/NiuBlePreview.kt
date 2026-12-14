package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.graphics.Typeface
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream

/** Offline sample graphic rendered locally; it does not depend on Bluetooth or GPS. */
internal fun niuBleSampleRouteJpeg(
    quality: Int,
    width: Int = NiuBleImageWidth,
    height: Int = NiuBleImageHeight,
): ByteArray {
    val safeWidth = width.coerceIn(64, 1024)
    val safeHeight = height.coerceIn(64, 1024)
    val bitmap = Bitmap.createBitmap(safeWidth, safeHeight, Bitmap.Config.ARGB_8888)
    try {
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        canvas.drawColor(Color.rgb(12, 18, 26))
        canvas.save()
        canvas.scale(
            safeWidth.toFloat() / NiuBleImageWidth,
            safeHeight.toFloat() / NiuBleImageHeight,
        )

        paint.style = Paint.Style.FILL
        paint.color = Color.rgb(20, 29, 39)
        for (row in 0 until 5) {
            for (column in 0 until 6) {
                val left = 18f + column * 56f
                val top = 68f + row * 32f
                canvas.drawRect(left, top, left + 42f, top + 20f, paint)
            }
        }

        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 10f
        paint.strokeCap = Paint.Cap.ROUND
        paint.color = Color.rgb(38, 52, 66)
        canvas.drawLine(0f, 92f, 345f, 92f, paint)
        canvas.drawLine(0f, 186f, 345f, 186f, paint)
        canvas.drawLine(84f, 56f, 84f, 255f, paint)
        canvas.drawLine(238f, 56f, 238f, 255f, paint)

        val route = Path().apply {
            moveTo(28f, 218f)
            lineTo(62f, 184f)
            lineTo(98f, 188f)
            lineTo(130f, 152f)
            lineTo(174f, 158f)
            lineTo(212f, 112f)
            lineTo(258f, 116f)
            lineTo(316f, 68f)
        }
        paint.strokeWidth = 11f
        paint.color = Color.rgb(18, 86, 116)
        canvas.drawPath(route, paint)
        paint.strokeWidth = 6f
        paint.color = Color.rgb(70, 210, 255)
        canvas.drawPath(route, paint)

        paint.style = Paint.Style.FILL
        val points = listOf(
            28f to 218f, 62f to 184f, 98f to 188f, 130f to 152f,
            174f to 158f, 212f to 112f, 258f to 116f, 316f to 68f,
        )
        for ((x, y) in points.drop(1).dropLast(1)) {
            paint.color = Color.rgb(12, 18, 26)
            canvas.drawCircle(x, y, 5f, paint)
            paint.color = Color.rgb(140, 235, 255)
            canvas.drawCircle(x, y, 3f, paint)
        }
        paint.color = Color.rgb(80, 235, 140)
        canvas.drawCircle(28f, 218f, 8f, paint)
        paint.color = Color.rgb(255, 120, 100)
        canvas.drawCircle(316f, 68f, 8f, paint)

        paint.color = Color.WHITE
        paint.textSize = 20f
        paint.typeface = Typeface.DEFAULT_BOLD
        canvas.drawText("示例导航路线", 18f, 34f, paint)
        paint.typeface = Typeface.DEFAULT
        paint.textSize = 12f
        paint.color = Color.rgb(150, 178, 200)
        canvas.drawText("离线生成 · 未连接 · 未发送", 18f, 52f, paint)
        paint.textSize = 13f
        paint.color = Color.rgb(90, 220, 255)
        canvas.drawText("$safeWidth × $safeHeight JPEG", 18f, 244f, paint)
        canvas.restore()

        return ByteArrayOutputStream().use { output ->
            val ok = bitmap.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(1, 100), output)
            if (ok) output.toByteArray() else byteArrayOf()
        }
    } finally {
        bitmap.recycle()
    }
}

/**
 * User-supplied navigation image: bounded decode, center-crop to fill, exact target size
 * and JPEG quality for the saved profile. Android-only; no network, GPS or vehicle access.
 */
internal data class NiuBlePreparedImage(
    val jpeg: ByteArray,
    val width: Int,
    val height: Int,
    val quality: Int,
    val sourceBytes: Int,
    val maxBytes: Int,
    val attempts: Int,
)

internal sealed interface NiuBleImagePreparation {
    data class Ready(val image: NiuBlePreparedImage) : NiuBleImagePreparation
    data class Failed(val reason: String) : NiuBleImagePreparation
}

internal fun niuBlePrepareNavigationImage(
    raw: ByteArray,
    settings: NiuBleSettings,
): NiuBleImagePreparation {
    if (raw.isEmpty()) return NiuBleImagePreparation.Failed("图片为空")
    if (raw.size > 32 * 1024 * 1024) return NiuBleImagePreparation.Failed("源文件超过 32 MiB")
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(raw, 0, raw.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
        return NiuBleImagePreparation.Failed("不是可解码图片")
    }
    val targetWidth = settings.imageWidth.coerceIn(64, 1024)
    val targetHeight = settings.imageHeight.coerceIn(64, 1024)
    var sample = 1
    while (bounds.outWidth / (sample * 2) >= targetWidth &&
        bounds.outHeight / (sample * 2) >= targetHeight
    ) {
        sample *= 2
    }
    val decoded = BitmapFactory.decodeByteArray(
        raw, 0, raw.size,
        BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        },
    ) ?: return NiuBleImagePreparation.Failed("图片解码失败")
    val output = Bitmap.createBitmap(targetWidth, targetHeight, Bitmap.Config.ARGB_8888)
    try {
        val sourceRatio = decoded.width.toFloat() / decoded.height
        val targetRatio = targetWidth.toFloat() / targetHeight
        val src = if (sourceRatio > targetRatio) {
            val width = (decoded.height * targetRatio).toInt().coerceIn(1, decoded.width)
            val left = (decoded.width - width) / 2
            Rect(left, 0, left + width, decoded.height)
        } else {
            val height = (decoded.width / targetRatio).toInt().coerceIn(1, decoded.height)
            val top = (decoded.height - height) / 2
            Rect(0, top, decoded.width, top + height)
        }
        Canvas(output).drawBitmap(
            decoded,
            src,
            Rect(0, 0, targetWidth, targetHeight),
            Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG),
        )
        if (settings.imageProfile == NiuBleImageProfile.ADAPTIVE_NAVIGATION) {
            val sized = niuBleAdaptiveJpeg(
                maxBytes = NiuBleAdaptiveMaxImageBytes,
                startQuality = NiuBleAdaptiveFirstQuality,
            ) { quality ->
                ByteArrayOutputStream().use { stream ->
                    if (output.compress(Bitmap.CompressFormat.JPEG, quality, stream)) {
                        stream.toByteArray()
                    } else {
                        null
                    }
                }
            }
            val jpeg = sized.bytes
                ?: return NiuBleImagePreparation.Failed(sized.reason ?: "JPEG 编码失败")
            return NiuBleImagePreparation.Ready(
                NiuBlePreparedImage(
                    jpeg = jpeg,
                    width = targetWidth,
                    height = targetHeight,
                    quality = sized.quality ?: NiuBleAdaptiveFirstQuality,
                    sourceBytes = raw.size,
                    maxBytes = NiuBleAdaptiveMaxImageBytes,
                    attempts = sized.attempts,
                ),
            )
        }
        val quality = settings.subsequentQuality.coerceIn(1, 100)
        val jpeg = ByteArrayOutputStream().use { stream ->
            if (output.compress(Bitmap.CompressFormat.JPEG, quality, stream)) stream.toByteArray()
            else null
        } ?: return NiuBleImagePreparation.Failed("JPEG 编码失败")
        return NiuBleImagePreparation.Ready(
            NiuBlePreparedImage(
                jpeg = jpeg,
                width = targetWidth,
                height = targetHeight,
                quality = quality,
                sourceBytes = raw.size,
                maxBytes = 0,
                attempts = 1,
            ),
        )
    } finally {
        decoded.recycle()
        output.recycle()
    }
}

/**
 * Adaptive sample route JPEG for the new profile. It reuses the same drawing and runs the
 * injected-size search so offline simulation and real sending share the sizing contract.
 */
internal fun niuBleAdaptiveSampleRouteJpeg(
    startQuality: Int,
    width: Int = NiuBleImageWidth,
    height: Int = NiuBleImageHeight,
): NiuBleAdaptiveJpegResult = niuBleAdaptiveJpeg(startQuality = startQuality) { quality ->
    niuBleSampleRouteJpeg(quality, width, height)
}

@Composable
internal fun NiuBleImagePreviewDialog(
    settings: NiuBleSettings,
    detectedProtocolVersion: Int?,
    localProfileVersion: Int?,
    onLog: (String) -> Unit = {},
    onDismiss: () -> Unit,
) {
    val adaptive = settings.imageProfile == NiuBleImageProfile.ADAPTIVE_NAVIGATION
    val firstQuality = if (adaptive) NiuBleAdaptiveFirstQuality else settings.firstQuality
    val subsequentQuality = if (adaptive) NiuBleAdaptiveSubsequentQuality else settings.subsequentQuality
    val firstResult = remember(
        settings.imageProfile, settings.imageWidth, settings.imageHeight, settings.firstQuality,
    ) {
        if (adaptive) {
            niuBleAdaptiveSampleRouteJpeg(firstQuality, settings.imageWidth, settings.imageHeight)
        } else {
            NiuBleAdaptiveJpegResult(
                niuBleSampleRouteJpeg(firstQuality, settings.imageWidth, settings.imageHeight),
                firstQuality,
                1,
            )
        }
    }
    val subsequentResult = remember(
        settings.imageProfile, settings.imageWidth, settings.imageHeight, settings.subsequentQuality,
    ) {
        if (adaptive) {
            niuBleAdaptiveSampleRouteJpeg(subsequentQuality, settings.imageWidth, settings.imageHeight)
        } else {
            NiuBleAdaptiveJpegResult(
                niuBleSampleRouteJpeg(subsequentQuality, settings.imageWidth, settings.imageHeight),
                subsequentQuality,
                1,
            )
        }
    }
    var firstFrame by remember { mutableStateOf(true) }
    val sampleResult = if (firstFrame) firstResult else subsequentResult
    val sampleJpeg = sampleResult.bytes ?: ByteArray(0)
    val sampleQuality = sampleResult.quality ?: if (firstFrame) firstQuality else subsequentQuality
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var prepared by remember { mutableStateOf<NiuBlePreparedImage?>(null) }
    var prepareFailure by remember { mutableStateOf<String?>(null) }
    var pickStatus by remember { mutableStateOf<String?>(null) }
    var transferBusy by remember { mutableStateOf(false) }
    var transferStatus by remember { mutableStateOf<String?>(null) }
    var cancelRequested by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        pickStatus = "正在读取并缩放所选图片…"
        prepareFailure = null
        scope.launch {
            val raw = withContext(Dispatchers.IO) {
                runCatching {
                    context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                }.getOrNull()
            }
            if (raw == null) {
                pickStatus = "无法读取所选图片。"
                prepareFailure = pickStatus
                return@launch
            }
            when (val preparedResult = withContext(Dispatchers.Default) {
                niuBlePrepareNavigationImage(raw, settings)
            }) {
                is NiuBleImagePreparation.Ready -> {
                    val image = preparedResult.image
                    prepared = image
                    prepareFailure = null
                    pickStatus = "已准备：源 ${image.sourceBytes} 字节 → JPEG ${image.jpeg.size} 字节 · " +
                        "${image.width}×${image.height} · Q${image.quality} · ${image.attempts} 次编码" +
                        (if (image.maxBytes > 0) " · 上限 ${image.maxBytes} 字节" else "")
                    onLog(
                        "蓝牙图片准备：成功 · 源 ${raw.size} 字节 · JPEG ${image.jpeg.size} 字节 · " +
                            "Q${image.quality} · ${image.attempts} 次 · ${settings.imageProfile.title}",
                    )
                }
                is NiuBleImagePreparation.Failed -> {
                    prepared = null
                    prepareFailure = preparedResult.reason
                    pickStatus = "准备失败：${preparedResult.reason}"
                    onLog("蓝牙图片准备：失败 · ${preparedResult.reason}")
                }
            }
        }
    }
    val jpeg = prepared?.jpeg ?: sampleJpeg
    val quality = prepared?.quality ?: sampleQuality
    val summary = remember(jpeg, quality, settings, detectedProtocolVersion, localProfileVersion) {
        settings.imageSummary(jpeg, quality, detectedProtocolVersion, localProfileVersion)
    }
    val effectivePreview = niuBlePreviewVersion(
        settings,
        detectedProtocolVersion,
        localProfileVersion,
    )
    val effectiveVersion = effectivePreview.version
    val versionLabel = when (effectivePreview.source) {
        NiuBleVersionSource.MANUAL -> "手动覆盖 v$effectiveVersion（仅估算）"
        NiuBleVersionSource.LIVE -> "BLE 检测 v$effectiveVersion（按服务推断）"
        NiuBleVersionSource.LOCAL_PROFILE -> "本地档案 v$effectiveVersion（未授权，按保存记录）"
        NiuBleVersionSource.EXAMPLE -> "未检测且无本地档案，示例假设 v$effectiveVersion"
    }
    val calculatedBudget = settings.payloadBudgetFor(settings.mtu, effectiveVersion)
    val payloadLabel = if (settings.payloadLimit > 0) {
        "手动上限 ${settings.payloadLimit}，有效预算 ${summary.payloadBudget} = min(手动, 协议预算 $calculatedBudget)"
    } else {
        "自动预算 ${summary.payloadBudget}（协议预算 $calculatedBudget）"
    }
    val slowInterval = settings.intervalMillis(29.9)
    val fastInterval = settings.intervalMillis(30.0)
    val image = remember(jpeg) {
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)?.asImageBitmap()
    }
    LaunchedEffect(jpeg, settings) {
        transferBusy = false
        transferStatus = null
        cancelRequested = false
    }
    val availability = NiuAuthorizedIntegration.imageAvailability()
    val overAdaptiveLimit = prepared?.let { it.maxBytes > 0 && it.jpeg.size > it.maxBytes } == true
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("蓝牙导航图片测试") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 560.dp)
                    .verticalScroll(rememberScrollState()),
            ) {
                Text(
                    "示例图与自定义图都只在本地准备；离线回环不连接车辆。真实发送仅在项目注入已授权、已就绪的适配器时可用。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = firstFrame,
                        onClick = { firstFrame = true },
                        enabled = !transferBusy,
                        label = { Text("首帧 Q$firstQuality") },
                    )
                    FilterChip(
                        selected = !firstFrame,
                        onClick = { firstFrame = false },
                        enabled = !transferBusy,
                        label = { Text("后续 Q$subsequentQuality") },
                    )
                }
                Text(
                    "首帧 ${firstResult.bytes?.size ?: 0} 字节 · 后续 ${subsequentResult.bytes?.size ?: 0} 字节" +
                        if (prepared != null) " · 当前使用自定义图片" else " · 当前使用示例图",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (adaptive) {
                    Text(
                        "自适应上限 ${NiuBleAdaptiveMaxImageBytes} 字节/图；首帧/单次从 Q$NiuBleAdaptiveFirstQuality、" +
                            "后续从 Q$NiuBleAdaptiveSubsequentQuality 起，超限时按质量二分收缩。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedButton(onClick = { picker.launch("image/*") }, enabled = !transferBusy) {
                        Text("选择导航图片")
                    }
                    if (prepared != null || prepareFailure != null) {
                        TextButton(onClick = {
                            prepared = null
                            prepareFailure = null
                            pickStatus = null
                        }, enabled = !transferBusy) { Text("清除自定义图片") }
                    }
                }
                pickStatus?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall,
                        color = if (prepareFailure != null) MaterialTheme.colorScheme.error
                        else MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Spacer(Modifier.height(8.dp))
                if (image != null) {
                    Image(
                        bitmap = image,
                        contentDescription = "${settings.imageWidth}×${settings.imageHeight} 离线示例导航路线 JPEG",
                        modifier = Modifier
                            .fillMaxWidth()
                            .aspectRatio(settings.imageWidth.toFloat() / settings.imageHeight)
                            .clip(RoundedCornerShape(6.dp)),
                        contentScale = ContentScale.Fit,
                    )
                } else {
                    Text(
                        if (adaptive && sampleResult.reason != null) {
                            "预览不可用：${sampleResult.reason}"
                        } else {
                            "预览解码失败。"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
                Spacer(Modifier.height(8.dp))
                Text(
                    "JPEG ${settings.imageWidth}×${settings.imageHeight} · ${summary.byteCount} 字节 · 质量 ${summary.quality}" +
                        if (prepared != null) " · ${prepared!!.attempts} 次编码" else "",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    when {
                        jpeg.isEmpty() -> "没有可发送的 JPEG：请调整图片或改用原有兼容档。"
                        adaptive -> {
                            "导航图片（自适应）不强制最小长度；单图上限 ${NiuBleAdaptiveMaxImageBytes} 字节，" +
                                "当前 ${summary.byteCount} 字节，未超限。"
                        }
                        summary.tooSmall -> "小于 ${settings.minImageBytes} 字节，按规则跳过（示例未发送）。"
                        else -> "≥ ${settings.minImageBytes} 字节，满足示例阈值（未发送）。"
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    "元数据 12 字节（大端）：${summary.metadataHex}",
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace,
                )
                Text(
                    "导航文件信息 13 字节（0x01 + 元数据）：${summary.fileInfoHex}",
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace,
                )
                Text(
                    "协议：$versionLabel；任务 MTU ${settings.mtu}（授权会话提供的 mtu_size，不是系统 maximumWriteValueLength；离线值仅用于估算）。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    "分片：$payloadLabel → ${summary.chunkCount} 块，末块 ${summary.lastChunkBytes} 字节；每组 ${summary.ackGroupSize} 片请求确认，共 ${summary.ackBatches} 批（尾组也确认）。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    "示例 sum16：0x${summary.sum16.toString(16).uppercase().padStart(4, '0')}",
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace,
                )
                Text(
                    "时序示例：低速（<30 km/h）$slowInterval ms；高速（≥30 km/h）$fastInterval ms；每批确认忙碌超时 ${settings.busyTimeoutMs} ms（仅估算）。未读取 GPS 或速度。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(10.dp))
                OutlinedButton(
                    onClick = {
                        if (transferBusy) return@OutlinedButton
                        transferBusy = true
                        cancelRequested = false
                        transferStatus = "文件传输 · 仅本地回环：正在传输 ${jpeg.size} 字节…"
                        val transferVersion = effectiveVersion
                        scope.launch {
                            val outcome = withContext(Dispatchers.Default) {
                                val loopback = NiuBleLocalLoopbackSession(
                                    mtu = settings.mtu,
                                    protocolVersion = transferVersion,
                                    dropOneChunk = true,
                                )
                                val result = NiuBleFileTransfer.transfer(
                                    file = jpeg,
                                    settings = settings,
                                    session = loopback,
                                    verifyReassembled = {
                                        loopback.assembledBytes()?.contentEquals(jpeg) == true
                                    },
                                    isCancelled = { cancelRequested || !scope.isActive },
                                )
                                result to loopback.simulatedLosses
                            }
                            val result = outcome.first
                            val losses = outcome.second
                            transferStatus = when {
                                result.skipped -> "文件传输 · 仅本地回环：已跳过（${result.reason}）"
                                result.success -> "文件传输 · 仅本地回环：成功\n" +
                                    "JPEG ${result.bytes} 字节 · ${result.chunks} 片 · ${result.ackGroups} 组 ACK · " +
                                    "重传 ${result.retransmits} 片 · 模拟丢失 $losses 片 · 完整性：一致"
                                else -> "文件传输 · 仅本地回环：失败（${result.reason}）"
                            }
                            onLog(
                                "蓝牙图片回环：${if (result.success) "成功" else if (result.skipped) "跳过" else "失败"} · " +
                                    "${result.bytes} 字节 · ${result.chunks} 片 · ${result.ackGroups} 组 ACK",
                            )
                            transferBusy = false
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !transferBusy && jpeg.isNotEmpty(),
                ) {
                    Text(if (transferBusy) "本地回环传输中…" else "本地文件传输测试")
                }
                OutlinedButton(
                    onClick = {
                        if (transferBusy) return@OutlinedButton
                        if (jpeg.isEmpty() || overAdaptiveLimit) {
                            transferStatus = "没有可发送的合规 JPEG，已拒绝。"
                            return@OutlinedButton
                        }
                        val live = NiuAuthorizedIntegration.imageAvailability()
                        val session = live.session
                        if (!live.available || session == null) {
                            transferStatus = "真实发送不可用：${live.reason}"
                            return@OutlinedButton
                        }
                        transferBusy = true
                        cancelRequested = false
                        transferStatus = "已授权图片传输：正在发送 ${jpeg.size} 字节…"
                        scope.launch {
                            val result = withContext(Dispatchers.Default) {
                                NiuBleFileTransfer.transfer(
                                    file = jpeg,
                                    settings = settings,
                                    session = session,
                                    isCancelled = { cancelRequested || !scope.isActive },
                                )
                            }
                            transferStatus = when {
                                result.skipped -> "已授权图片传输：已跳过（${result.reason}）"
                                result.success -> "已授权图片传输：适配器报告成功\n" +
                                    "JPEG ${result.bytes} 字节 · ${result.chunks} 片 · ${result.ackGroups} 组 ACK · " +
                                    "重传 ${result.retransmits} 片 · 完整性：${if (result.integrity) "一致" else "未验证"}"
                                else -> "已授权图片传输：失败（${result.reason}）"
                            }
                            onLog(
                                "蓝牙图片授权传输：${if (result.success) "成功" else "失败"} · " +
                                    "${result.bytes} 字节 · ${result.chunks} 片 · ${result.ackGroups} 组 ACK",
                            )
                            transferBusy = false
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !transferBusy && availability.available && !summary.tooSmall &&
                        jpeg.isNotEmpty() && !overAdaptiveLimit,
                ) {
                    Text(if (availability.available) "通过已授权适配器发送" else "真实发送不可用")
                }
                Text(
                    if (availability.available) {
                        "已绑定并确认就绪的授权适配器；发送仍走现有语义分片、ACK 和缺片重传。"
                    } else {
                        "真实发送不可用：${availability.reason} 未绑定适配器时不会声称已发送到车辆。"
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (transferBusy) {
                    TextButton(onClick = {
                        cancelRequested = true
                        NiuAuthorizedIntegration.stopImageTransport()
                    }) { Text("停止/取消传输") }
                }
                Text(
                    transferStatus ?: "本地回环不连接车辆、不读写 BLE、不发送网络数据；会模拟丢失 1 片以验证选择性重传。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(8.dp))
                Text(
                    "图片准备、离线回环均为本地诊断；只有成功绑定授权适配器后，按钮才会调用现有文件发送器。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss) { Text("关闭") }
        },
    )
}
