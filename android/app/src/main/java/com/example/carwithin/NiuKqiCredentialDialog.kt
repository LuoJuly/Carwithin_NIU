package com.example.carwithin

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * Loads the caller's own vehicle credentials, either by signing in to the NIU
 * account or by pasting the `bleinfo` JSON produced by the reference tooling.
 *
 * Only the vehicle record is saved by [NiuKqiCredentialVault]. Credentials are never
 * logged. The plaintext password is used once for `md5()` and then dropped.
 */
@Composable
internal fun NiuKqiCredentialDialog(
    onDismiss: () -> Unit,
    onLoaded: (NiuKqiCredentials) -> Unit,
) {
    var accountMode by remember { mutableStateOf(true) }
    var account by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var serial by remember { mutableStateOf("") }
    var region by remember { mutableStateOf(NiuKqiRegion.DOMESTIC) }
    var jsonText by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var failed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    fun saveCredential(value: NiuKqiCredentials) {
        busy = true
        scope.launch {
            val saved = withContext(Dispatchers.IO) { NiuKqiCredentialVault.store(value) }
            busy = false
            if (saved) {
                onLoaded(value)
                onDismiss()
            } else {
                message = "保存失败，请检查车辆凭据或移除旧凭据后重试。"
                failed = true
            }
        }
    }

    fun loadJson() {
        val text = jsonText.trim()
        if (text.isEmpty()) {
            message = "请粘贴 bleinfo JSON"
            failed = true
            return
        }
        val parsed = runCatching {
            val obj = JSONObject(text)
            val mac = obj.optString("bleMac")
            val pwd = obj.optString("blePassword")
            require(mac.isNotBlank() && pwd.isNotBlank()) { "JSON 缺少 bleMac 或 blePassword" }
            NiuKqiCredentials(
                bleMac = mac,
                blePassword = pwd,
                bleAes = obj.optString("bleAes").ifBlank { null },
                bleSign = obj.optString("bleSign").ifBlank { null },
                bleName = obj.optString("bleName").ifBlank { null },
                protocolVersion = when (val value = obj.optInt("bus_protocol_type", 0)) {
                    10, 20, 21 -> value
                    1 -> 10
                    2 -> 20
                    else -> 20
                },
            )
        }
        parsed.onSuccess {
            saveCredential(it)
        }.onFailure {
            message = "JSON 无效或缺少必要字段"
            failed = true
        }
    }

    fun signIn() {
        if (account.isBlank() || password.isEmpty()) {
            message = "请输入账号和密码"
            failed = true
            return
        }
        busy = true
        message = null
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                NiuKqiCloud.login(account.trim(), password, region).fold(
                    onSuccess = { session ->
                        // 官方 App 只凭账号密码就能显示车型并开始蓝牙投屏；
                        // 多辆车时要求明确选择，避免覆盖错误的凭据。
                        val trimmed = serial.trim()
                        if (trimmed.isEmpty()) {
                            NiuKqiCloud.fetchBoundVehicles(session).fold(
                                onSuccess = { vehicles ->
                                    val first = vehicles.firstOrNull()
                                    if (vehicles.size > 1) {
                                        Result.failure(NiuKqiCloudError("绑定了多辆车，请填写目标车辆 SN。"))
                                    } else if (first == null) {
                                        Result.failure(NiuKqiCloudError("该账号没有可用的绑定车辆"))
                                    } else {
                                        NiuKqiCloud.fetchBySerial(session, first.sn)
                                    }
                                },
                                onFailure = { Result.failure(it) },
                            )
                        } else {
                            NiuKqiCloud.fetchBySerial(session, trimmed)
                        }
                    },
                    onFailure = { Result.failure(it) },
                )
            }
            busy = false
            result.onSuccess {
                saveCredential(it)
            }.onFailure {
                message = it.message ?: "获取车辆凭据失败"
                failed = true
            }
        }
    }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("车辆凭据") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 560.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    "仅加密保存当前车辆的蓝牙凭据，不保存账号密码。切换车辆会替换原凭据。多辆车请填写 SN。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = accountMode,
                        onClick = { accountMode = true },
                        label = { Text("账号登录") },
                    )
                    FilterChip(
                        selected = !accountMode,
                        onClick = { accountMode = false },
                        label = { Text("粘贴 JSON") },
                    )
                }
                if (accountMode) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(
                            selected = region == NiuKqiRegion.DOMESTIC,
                            onClick = { region = NiuKqiRegion.DOMESTIC },
                            label = { Text("国内") },
                        )
                        FilterChip(
                            selected = region == NiuKqiRegion.OVERSEAS,
                            onClick = { region = NiuKqiRegion.OVERSEAS },
                            label = { Text("海外") },
                        )
                    }
                    OutlinedTextField(
                        value = account,
                        onValueChange = { account = it },
                        label = { Text("小牛账号") },
                        singleLine = true,
                        enabled = !busy,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text("密码") },
                        singleLine = true,
                        enabled = !busy,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        visualTransformation = PasswordVisualTransformation(),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = serial,
                        onValueChange = { serial = it },
                        label = { Text("车辆 SN（单辆车可留空）") },
                        singleLine = true,
                        enabled = !busy,
                        modifier = Modifier.fillMaxWidth(),
                    )
                } else {
                    OutlinedTextField(
                        value = jsonText,
                        onValueChange = { jsonText = it },
                        label = { Text("bleinfo JSON") },
                        minLines = 6,
                        enabled = !busy,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                message?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (failed) {
                            MaterialTheme.colorScheme.error
                        } else {
                            MaterialTheme.colorScheme.onSurfaceVariant
                        },
                    )
                }
            }
        },
        confirmButton = {
            Button(
                enabled = !busy,
                onClick = { if (accountMode) signIn() else loadJson() },
            ) { Text(if (busy) "获取中…" else "获取并保存") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !busy) { Text("取消") }
        },
    )
}
