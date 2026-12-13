package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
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

@Composable
internal fun NiuBleImagePreviewDialog(
    settings: NiuBleSettings,
    detectedProtocolVersion: Int?,
    localProfileVersion: Int?,
    onDismiss: () -> Unit,
) {
    val firstJpeg = remember(settings.imageWidth, settings.imageHeight, settings.firstQuality) {
        niuBleSampleRouteJpeg(settings.firstQuality, settings.imageWidth, settings.imageHeight)
    }
    val subsequentJpeg = remember(
        settings.imageWidth,
        settings.imageHeight,
        settings.subsequentQuality,
    ) {
        niuBleSampleRouteJpeg(settings.subsequentQuality, settings.imageWidth, settings.imageHeight)
    }
    var firstFrame by remember { mutableStateOf(true) }
    val jpeg = if (firstFrame) firstJpeg else subsequentJpeg
    val quality = if (firstFrame) settings.firstQuality else settings.subsequentQuality
    val summary = remember(firstFrame, settings, detectedProtocolVersion, localProfileVersion) {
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
    val calculatedBudget = niuBlePayloadBudget(settings.mtu, effectiveVersion)
    val payloadLabel = if (settings.payloadLimit > 0) {
        "手动上限 ${settings.payloadLimit}，有效预算 ${summary.payloadBudget} = min(手动, 协议预算 $calculatedBudget)"
    } else {
        "自动预算 ${summary.payloadBudget}（协议预算 $calculatedBudget）"
    }
    val slowInterval = settings.intervalMillis(29.9)
    val fastInterval = settings.intervalMillis(30.0)
    val image = remember(firstFrame, settings) {
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)?.asImageBitmap()
    }
    val scope = rememberCoroutineScope()
    var transferBusy by remember { mutableStateOf(false) }
    var transferStatus by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(jpeg, settings) {
        transferBusy = false
        transferStatus = null
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("蓝牙导航图片预览（离线）") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 560.dp)
                    .verticalScroll(rememberScrollState()),
            ) {
                Text(
                    "本地生成示例路线图；不连接蓝牙、不读取 GPS/速度、不发送任何数据。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = firstFrame,
                        onClick = { firstFrame = true },
                        enabled = !transferBusy,
                        label = { Text("首帧 Q${settings.firstQuality}") },
                    )
                    FilterChip(
                        selected = !firstFrame,
                        onClick = { firstFrame = false },
                        enabled = !transferBusy,
                        label = { Text("后续 Q${settings.subsequentQuality}") },
                    )
                }
                Text(
                    "首帧 ${firstJpeg.size} 字节 · 后续 ${subsequentJpeg.size} 字节",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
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
                        "预览解码失败。",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
                Spacer(Modifier.height(8.dp))
                Text(
                    "JPEG ${settings.imageWidth}×${settings.imageHeight} · ${summary.byteCount} 字节 · 质量 ${summary.quality}",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    if (summary.tooSmall) {
                        "小于 ${settings.minImageBytes} 字节，按规则跳过（示例未发送）。"
                    } else {
                        "≥ ${settings.minImageBytes} 字节，满足示例阈值（未发送）。"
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
                    "协议：$versionLabel；假设 MTU ${settings.mtu}（仅估算，不请求或修改真实射频 MTU）。",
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
                                    isCancelled = { !scope.isActive },
                                )
                                result to loopback.simulatedLosses
                            }
                            val result = outcome.first
                            val losses = outcome.second
                            transferStatus = when {
                                result.skipped -> "文件传输 · 仅本地回环：已跳过（${result.reason}）"
                                result.success -> "文件传输 · 仅本地回环：成功\n" +
                                    "${result.bytes} 字节 · ${result.chunks} 片 · ${result.ackGroups} 组 ACK · " +
                                    "重传 ${result.retransmits} 片 · 模拟丢失 $losses 片 · 完整性：一致"
                                else -> "文件传输 · 仅本地回环：失败（${result.reason}）"
                            }
                            transferBusy = false
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !transferBusy,
                ) {
                    Text(if (transferBusy) "本地回环传输中…" else "本地文件传输测试")
                }
                Text(
                    transferStatus ?: "仅本地回环，不连接车辆、不读写 BLE、不发送网络数据；会模拟丢失 1 片以验证选择性重传。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(8.dp))
                Text(
                    "以上都是离线预览与说明，未写入任何蓝牙特征，也未发送给设备。",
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
