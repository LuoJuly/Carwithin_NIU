package com.example.carwithin

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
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

/** Optional user-selected SAF tree for manual redacted log exports; default disabled. */
internal object NiuLogExportPrefs {
    private const val PREFS = "niu_diagnostic_export"
    private const val KEY_TREE = "tree_uri"

    fun treeUri(context: Context): Uri? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_TREE, null)
            ?: return null
        return runCatching { Uri.parse(raw) }.getOrNull()?.takeIf { it.scheme == "content" }
    }

    fun setTreeUri(context: Context, uri: Uri?) {
        val edit = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        if (uri == null) edit.remove(KEY_TREE) else edit.putString(KEY_TREE, uri.toString())
        edit.apply()
    }
}

internal fun niuDiagnosticExportFileName(nowMillis: Long): String {
    val stamp = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.ROOT).format(Date(nowMillis))
    return "carwithin-log-$stamp.txt"
}

private fun writeDiagnosticToTree(context: Context, treeUri: Uri, name: String, text: String) {
    val resolver = context.contentResolver
    val treeDoc = DocumentsContract.buildDocumentUriUsingTree(
        treeUri, DocumentsContract.getTreeDocumentId(treeUri),
    )
    val document = DocumentsContract.createDocument(resolver, treeDoc, "text/plain", name)
        ?: error("无法在所选目录创建文件")
    resolver.openOutputStream(document)?.use { output ->
        output.write(text.toByteArray(Charsets.UTF_8))
    } ?: error("无法写入所选目录")
}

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
    bluetooth: NiuBleDiagnosticLog = NiuBleDiagnosticLog.shared(),
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var status by remember { mutableStateOf<String?>(null) }
    var pendingText by remember { mutableStateOf<String?>(null) }
    var exportTree by remember { mutableStateOf(NiuLogExportPrefs.treeUri(context)) }
    val count = minOf(logs.size, NiuDiagnosticLogLimit)

    fun snapshot() = niuCompleteDiagnosticText(logs, appVersion, System.currentTimeMillis(),
        settingsSummary, bluetooth?.snapshot())

    val treePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocumentTree(),
    ) { uri ->
        if (uri == null) {
            status = "已取消选择导出目录"
        } else {
            runCatching {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            }
            NiuLogExportPrefs.setTreeUri(context, uri)
            exportTree = uri
            status = "已设置默认导出目录；仅在手动导出时写入，不会自动导出"
        }
    }

    val exporter = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("text/plain"),
    ) { uri ->
        val text = pendingText
        pendingText = null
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
                    onSuccess = { "已导出完整日志（UTF-8）" },
                    onFailure = { "导出失败：${it.message ?: it.javaClass.simpleName}" },
                )
            }
        }
    }

    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(
                onClick = {
                    val text = snapshot()
                    if (text == null) {
                        status = "暂无日志可复制"
                    } else {
                        val clipboard = context.getSystemService(ClipboardManager::class.java)
                        if (clipboard == null) {
                            status = "剪贴板不可用"
                        } else {
                            clipboard.setPrimaryClip(ClipData.newPlainText("CarWithin 连接日志", text))
                            status = "已复制完整日志"
                        }
                    }
                },
                modifier = Modifier.weight(1f),
            ) {
                Text("复制日志")
            }
            OutlinedButton(
                onClick = {
                    val text = snapshot()
                    if (text == null) {
                        status = "暂无日志可导出"
                    } else {
                        val fileName = niuDiagnosticExportFileName(System.currentTimeMillis())
                        val tree = exportTree
                        if (tree != null) {
                            scope.launch {
                                status = "正在导出到默认目录…"
                                val result = withContext(Dispatchers.IO) {
                                    runCatching { writeDiagnosticToTree(context, tree, fileName, text) }
                                }
                                if (result.isSuccess) {
                                    status = "已导出到默认目录（UTF-8）"
                                } else {
                                    // Stale/revoked tree falls back to the system file picker.
                                    NiuLogExportPrefs.setTreeUri(context, null)
                                    exportTree = null
                                    pendingText = text
                                    status = "原导出目录已失效，已回退为系统文件选择：${result.exceptionOrNull()?.message ?: "无法写入"}"
                                    exporter.launch(fileName)
                                }
                            }
                        } else {
                            pendingText = text
                            exporter.launch(fileName)
                        }
                    }
                },
                modifier = Modifier.weight(1f),
            ) {
                Text("导出完整日志")
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(
                onClick = { treePicker.launch(null) },
                modifier = Modifier.weight(1f),
            ) {
                Text(if (exportTree == null) "选择默认导出目录" else "更改默认导出目录")
            }
            if (exportTree != null) {
                OutlinedButton(
                    onClick = {
                        NiuLogExportPrefs.setTreeUri(context, null)
                        exportTree = null
                        status = "已清除默认导出目录；下次导出使用系统文件选择"
                    },
                    modifier = Modifier.weight(1f),
                ) {
                    Text("清除默认目录")
                }
            }
        }
        Text(
            if (exportTree == null) "默认导出目录：未设置（默认关闭，仅手动导出时选择位置）"
            else "默认导出目录：已设置（仅手动导出时写入脱敏日志；不自动导出、不上传）",
            modifier = Modifier.padding(top = 4.dp),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        status?.let {
            Text(
                it,
                modifier = Modifier.padding(top = 6.dp),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Text(
            "包含最近 $count 条连接日志和当前进程保留的全部蓝牙记录（实车通信、收发统计、业务回执、配网及本地测试）。已脱敏，重启 App 后清空，分享前请检查。",
            modifier = Modifier.padding(top = 4.dp),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
