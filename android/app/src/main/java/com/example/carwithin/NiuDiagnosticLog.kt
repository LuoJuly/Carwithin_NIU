package com.example.carwithin

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Copy/export controls for the diagnostics page. Both actions snapshot the same capped,
 * chronological, redacted text at tap time; nothing is uploaded and the private
 * historical log file is never read.
 */
@Composable
internal fun NiuDiagnosticLogActions(
    logs: List<String>,
    appVersion: String,
    settingsSummary: String?,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var status by remember { mutableStateOf<String?>(null) }
    var pendingText by remember { mutableStateOf<String?>(null) }
    var pendingCount by remember { mutableStateOf(0) }
    val count = minOf(logs.size, NiuDiagnosticLogLimit)

    fun snapshot(): String =
        niuDiagnosticText(logs, appVersion, System.currentTimeMillis(), settingsSummary)

    val exporter = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("text/plain"),
    ) { uri ->
        val text = pendingText
        val savedCount = pendingCount
        pendingText = null
        pendingCount = 0
        if (uri == null) {
            status = "已取消导出"
        } else if (text == null) {
            status = "导出内容已失效，请重试"
        } else {
            scope.launch {
                status = "正在导出…"
                val result = withContext(Dispatchers.IO) {
                    runCatching {
                        context.contentResolver.openOutputStream(uri)?.use { output ->
                            output.write(text.toByteArray(Charsets.UTF_8))
                        } ?: error("无法打开目标文件")
                    }
                }
                status = result.fold(
                    onSuccess = { "已导出 $savedCount 条日志（UTF-8）" },
                    onFailure = { "导出失败：${it.message ?: it.javaClass.simpleName}" },
                )
            }
        }
    }

    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(
                onClick = {
                    if (logs.isEmpty()) {
                        status = "暂无日志可复制"
                    } else {
                        val text = snapshot()
                        val clipboard = context.getSystemService(ClipboardManager::class.java)
                        if (clipboard == null) {
                            status = "剪贴板不可用"
                        } else {
                            clipboard.setPrimaryClip(ClipData.newPlainText("CarWithin 连接日志", text))
                            status = "已复制 $count 条日志"
                        }
                    }
                },
                modifier = Modifier.weight(1f),
            ) {
                Text("复制日志")
            }
            OutlinedButton(
                onClick = {
                    if (logs.isEmpty()) {
                        status = "暂无日志可导出"
                    } else {
                        pendingText = snapshot()
                        pendingCount = count
                        val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(Date())
                        exporter.launch("carwithin-log-$stamp.txt")
                    }
                },
                modifier = Modifier.weight(1f),
            ) {
                Text("导出日志")
            }
        }
        status?.let {
            Text(
                it,
                modifier = Modifier.padding(top = 6.dp),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Text(
            "只复制/导出当前页面最近 $count 条日志（最多 $NiuDiagnosticLogLimit 条），已遮蔽常见网络标识与凭据；不会读取历史私有日志、不会联网上传。分享前请检查。",
            modifier = Modifier.padding(top = 4.dp),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
