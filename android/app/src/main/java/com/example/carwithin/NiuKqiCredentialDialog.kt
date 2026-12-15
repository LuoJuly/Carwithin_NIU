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
    standalone: Boolean = false,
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
    var choices by remember { mutableStateOf<List<NiuKqiBoundVehicle>>(emptyList()) }
    var cloud by remember { mutableStateOf<NiuKqiCloudSession?>(null) }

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

    fun selectVehicle(session: NiuKqiCloudSession, selected: NiuKqiBoundVehicle) {
        busy = true
        failed = false
        message = "正在读取车辆凭据…"
        scope.launch {
            val result = withContext(Dispatchers.IO) {
                NiuKqiCloud.fetchBySerial(session, selected.sn)
            }
            result.onSuccess {
                saveCredential(it.copy(vehicleLabel = selected.selectionLabel))
            }.onFailure {
                busy = false
                failed = true
                message = "车辆凭据获取失败，请检查网络和绑定状态。"
            }
        }
    }

    fun signIn() {
        if (account.isBlank() || password.isEmpty()) {
            message = "请输入账号和密码"
            failed = true
            return
        }
        busy = true
        message = "正在获取车辆…"
        failed = false
        val user = account.trim()
        val secret = password
        password = ""
        val sn = serial.trim()
        val selectedRegion = region
        scope.launch {
            var signedIn = false
            try {
                val session = withContext(Dispatchers.IO) {
                    NiuKqiCloud.login(user, secret, selectedRegion).getOrThrow()
                }
                signedIn = true
                val list = if (sn.isEmpty()) withContext(Dispatchers.IO) {
                    NiuKqiCloud.fetchBoundVehicles(session).getOrThrow()
                } else listOf(NiuKqiBoundVehicle(sn, "指定车辆", ""))
                when (list.size) {
                    0 -> {
                        busy = false
                        failed = true
                        message = "未找到绑定车辆，可填写车辆 SN 后重试。"
                    }
                    1 -> selectVehicle(session, list.single())
                    else -> {
                        cloud = session
                        choices = list
                        busy = false
                        message = null
                    }
                }
            } catch (cancelled: kotlinx.coroutines.CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                busy = false
                failed = true
                message = if (signedIn) "账户已登录，读取车辆列表失败。请重试或填写车辆 SN。"
                    else "登录失败，请检查账号、密码、区域和网络。"
            }
        }
    }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text(if (choices.isNotEmpty()) "选择车辆" else if (standalone) "小牛账户登录（实验）" else "车辆凭据") },
        text = {
            Column(
                Modifier
                    .heightIn(max = 560.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    "仅在本机加密保存所选车辆的蓝牙凭据，不保存账号密码或登录令牌。单辆车自动选中，切车会替换旧凭据，不会修改仪表预设。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (choices.isNotEmpty()) {
                    choices.forEach { vehicle ->
                        androidx.compose.material3.OutlinedButton(
                            onClick = { cloud?.let { selectVehicle(it, vehicle) } },
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth()
                        ) { Text(vehicle.selectionLabel) }
                    }
                } else {
                    if (!standalone) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip(
                            enabled = !busy,
                            selected = accountMode,
                            onClick = { accountMode = true },
                            label = { Text("账号登录") },
                        )
                        FilterChip(
                            enabled = !busy,
                            selected = !accountMode,
                            onClick = { accountMode = false },
                            label = { Text("粘贴 JSON") },
                        )
                    }
                    if (accountMode) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            FilterChip(
                                enabled = !busy,
                                selected = region == NiuKqiRegion.DOMESTIC,
                                onClick = { region = NiuKqiRegion.DOMESTIC },
                                label = { Text("国内") },
                            )
                            FilterChip(
                                enabled = !busy,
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
                            label = { Text("车辆 SN（选填，留空读取车辆列表）") },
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
                    if (standalone) {
                        Text(NiuKqiCredentialVault.describe(), style = MaterialTheme.typography.bodySmall)
                        TextButton(enabled = !busy, onClick = {
                            busy = true
                            scope.launch {
                                val ok = withContext(Dispatchers.IO) { NiuKqiCredentialVault.clear() }
                                busy = false
                                if (ok) onDismiss() else {
                                    failed = true
                                    message = "未完全移除，请重试。"
                                }
                            }
                        }) { Text("移除本机车辆凭据") }
                    }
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
            if (choices.isEmpty()) Button(
                enabled = !busy,
                onClick = { if (accountMode) signIn() else loadJson() },
            ) { Text(if (busy) "获取中…" else if (accountMode) "登录并获取车辆" else "获取并保存") }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !busy) { Text("取消") }
        },
    )
}
