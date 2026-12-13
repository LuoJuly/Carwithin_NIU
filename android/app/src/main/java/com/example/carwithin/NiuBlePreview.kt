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
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import java.io.ByteArrayOutputStream

/** Offline sample graphic rendered locally; it does not depend on Bluetooth or GPS. */
internal fun niuBleSampleRouteJpeg(quality: Int): ByteArray {
    val bitmap = Bitmap.createBitmap(NiuBleImageWidth, NiuBleImageHeight, Bitmap.Config.ARGB_8888)
    try {
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        canvas.drawColor(Color.rgb(12, 18, 26))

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
        canvas.drawText("345 × 255 JPEG", 18f, 244f, paint)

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
    detectedProtocolVersion: Int?,
    onDismiss: () -> Unit,
) {
    val previews = remember {
        listOf(
            50 to niuBleSampleRouteJpeg(50),
            70 to niuBleSampleRouteJpeg(70),
        )
    }
    var quality by remember { mutableStateOf(50) }
    val selected = previews.first { it.first == quality }
    val jpeg = selected.second
    val protocolVersion = detectedProtocolVersion ?: NiuBleExampleProtocolVersion
    val summary = remember(quality, protocolVersion) {
        niuBleImageSummary(jpeg, quality, protocolVersion = protocolVersion)
    }
    val versionLabel = if (detectedProtocolVersion != null) {
        "协议 v$protocolVersion（BLE 检测）"
    } else {
        "未检测到小牛服务，示例假设协议 v$protocolVersion"
    }
    val image = remember(quality) {
        BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size)?.asImageBitmap()
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("蓝牙导航图片预览（离线）") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 540.dp)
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
                        selected = quality == 50,
                        onClick = { quality = 50 },
                        label = { Text("首张 Q50") },
                    )
                    FilterChip(
                        selected = quality == 70,
                        onClick = { quality = 70 },
                        label = { Text("后续 Q70") },
                    )
                }
                Text(
                    "Q50 ${previews[0].second.size} 字节 · Q70 ${previews[1].second.size} 字节",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Spacer(Modifier.height(8.dp))
                if (image != null) {
                    Image(
                        bitmap = image,
                        contentDescription = "345×255 离线示例导航路线 JPEG",
                        modifier = Modifier
                            .fillMaxWidth()
                            .aspectRatio(NiuBleImageWidth.toFloat() / NiuBleImageHeight)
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
                    "JPEG $NiuBleImageWidth×$NiuBleImageHeight · ${summary.byteCount} 字节 · 质量 ${summary.quality}",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Text(
                    if (summary.tooSmall) {
                        "小于 $NiuBleImageMinBytes 字节，按规则跳过（示例未发送）。"
                    } else {
                        "≥ $NiuBleImageMinBytes 字节，满足示例阈值（未发送）。"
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
                    "示例：$versionLabel / 假设 MTU $NiuBleExampleMtu / payload ${summary.payloadBudget} → ${summary.chunkCount} 块，末块 ${summary.lastChunkBytes} 字节；每 30 块请求确认，共 ${summary.ackBatches} 批（尾组也确认）。仅示例，真实 MTU 未协商。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text(
                    "示例 sum16：0x${summary.sum16.toString(16).uppercase().padStart(4, '0')}",
                    style = MaterialTheme.typography.bodySmall,
                    fontFamily = FontFamily.Monospace,
                )
                Text(
                    "限速规则：<30 km/h 为 2 秒；≥30 km/h 为 3 秒；无速度输入按 3 秒。未读取 GPS 或速度。",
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
