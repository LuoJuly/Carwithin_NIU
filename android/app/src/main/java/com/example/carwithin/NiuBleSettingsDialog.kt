package com.example.carwithin

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

private val niuBleConnectionFields = listOf(
    NiuBleField.SCAN_SECONDS,
    NiuBleField.CONNECT_TIMEOUT_SECONDS,
    NiuBleField.DISCOVERY_TIMEOUT_SECONDS,
    NiuBleField.MAX_DEVICES,
)

private val niuBleImageFields = listOf(
    NiuBleField.IMAGE_WIDTH,
    NiuBleField.IMAGE_HEIGHT,
    NiuBleField.FIRST_QUALITY,
    NiuBleField.SUBSEQUENT_QUALITY,
    NiuBleField.MIN_IMAGE_BYTES,
    NiuBleField.SLOW_INTERVAL_MS,
    NiuBleField.FAST_INTERVAL_MS,
    NiuBleField.BUSY_TIMEOUT_MS,
)

private val niuBleTransportFields = listOf(
    NiuBleField.MTU,
    NiuBleField.PAYLOAD_LIMIT,
    NiuBleField.ACK_GROUP_SIZE,
)

@Composable
internal fun NiuBleSettingsDialog(
    initial: NiuBleSettings,
    onDismiss: () -> Unit,
    onSave: (NiuBleSettings) -> Unit,
) {
    var values by remember(initial) { mutableStateOf(niuBleFieldValues(initial)) }
    var errors by remember { mutableStateOf(emptyMap<NiuBleField, String>()) }

    fun update(field: NiuBleField, value: String) {
        if (value.length <= 6 && value.all { it.isDigit() }) {
            values = values + (field to value)
            errors = errors - field
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("蓝牙参数") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 560.dp)
                    .verticalScroll(rememberScrollState()),
            ) {
                Text(
                    "连接控制在下一次扫描或连接时生效；图片与传输仅用于离线预览，不改变真实射频 MTU、车辆协议或发送行为。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                NiuBleSettingsGroup("连接控制（下次操作生效）")
                niuBleConnectionFields.forEach { field ->
                    NiuBleNumberField(field, values[field].orEmpty(), errors[field]) {
                        update(field, it)
                    }
                }
                Text(
                    "扫描时长、连接超时和服务发现超时也覆盖特征发现；不会在设置页请求蓝牙权限。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )

                NiuBleSettingsGroup("蓝牙导航图片 · 仅离线预览")
                niuBleImageFields.forEach { field ->
                    NiuBleNumberField(field, values[field].orEmpty(), errors[field]) {
                        update(field, it)
                    }
                }
                Text(
                    "图片会按保存的宽高重新生成示例 JPEG；质量、最小长度、低速/高速间隔与忙碌超时仅用于预览和时序估算。不读取 GPS 或速度。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )

                NiuBleSettingsGroup("传输估算（仅预览）")
                Text(
                    "协议版本",
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf(0 to "自动", 10 to "10", 20 to "20", 21 to "21").forEach { (version, label) ->
                        FilterChip(
                            selected = values[NiuBleField.PROTOCOL_VERSION] == version.toString(),
                            onClick = { update(NiuBleField.PROTOCOL_VERSION, version.toString()) },
                            label = { Text(label) },
                        )
                    }
                }
                errors[NiuBleField.PROTOCOL_VERSION]?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
                niuBleTransportFields.forEach { field ->
                    NiuBleNumberField(field, values[field].orEmpty(), errors[field]) {
                        update(field, it)
                    }
                }
                Text(
                    "估算版本优先级：手动版本 > 实时检测 > 离线本地档案 > 示例 21。本地档案只会在没有已连接或正在连接的设备时用于离线预览/回环；实时连接期间不读取缓存版本。手动版本与手动载荷上限只影响估算，不会修改 GATT 检测、真实 MTU 或车辆协议。分片有效载荷上限为 0 时自动取协议预算；手动值不会因切换版本被覆盖，实际取手动值与协议预算的较小值。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )

                TextButton(onClick = {
                    values = niuBleFieldValues(NiuBleSettings())
                    errors = emptyMap()
                }) {
                    Text("恢复默认草稿")
                }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val parsed = niuBleParseSettings(values)
                val settings = parsed.settings
                if (settings == null) {
                    errors = parsed.errors
                } else {
                    onSave(settings)
                }
            }) {
                Text("保存")
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text("取消") }
        },
    )
}

@Composable
private fun NiuBleSettingsGroup(title: String) {
    Spacer(Modifier.height(12.dp))
    Text(
        title,
        style = MaterialTheme.typography.titleSmall,
        fontWeight = FontWeight.SemiBold,
    )
    Spacer(Modifier.height(4.dp))
}

@Composable
private fun NiuBleNumberField(
    field: NiuBleField,
    value: String,
    error: String?,
    onChange: (String) -> Unit,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        modifier = Modifier.fillMaxWidth(),
        singleLine = true,
        label = { Text(field.label) },
        suffix = { if (field.unit.isNotBlank()) Text(field.unit) },
        isError = error != null,
        supportingText = { Text(error ?: field.errorMessage()) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
    )
    Spacer(Modifier.height(4.dp))
}
