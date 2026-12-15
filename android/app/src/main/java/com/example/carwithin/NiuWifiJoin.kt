package com.example.carwithin

import android.Manifest
import android.content.SharedPreferences
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.text.input.PasswordVisualTransformation
import java.net.Inet4Address
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Never include passwords in data-class descriptions or the projection settings JSON. */
internal class NiuJoinProfile(val name: String, val password: String) {
    fun valid() = name.isNotBlank() && name.toByteArray().size in 1..32 &&
        (password.isEmpty() || (password.length in 8..63 && password.all { it.code in 32..126 }))
}

internal fun niuJoinKey(model: InstrumentModel, mode: NiuConnectionMode): String? =
    if (model.usesNiu && (mode == NiuConnectionMode.DASHBOARD_WIFI || mode == NiuConnectionMode.CONFIGURED_NETWORK))
        "niu.join." + model.name + "." + mode.name
    else null

internal class NiuJoinStore(private val prefs: SharedPreferences) {
    private fun key(create: Boolean): SecretKey {
        val alias = "niu-wifi-join-v1"
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(spec)
            generateKey()
        }
    }

    fun save(id: String, profile: NiuJoinProfile?) {
        if (profile == null) {
            prefs.edit().remove(id).apply()
            return
        }
        require(profile.valid())
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        cipher.updateAAD(id.toByteArray())
        val name = profile.name.toByteArray()
        val raw = byteArrayOf(name.size.toByte()) + name + profile.password.toByteArray()
        val encoded = Base64.encodeToString(cipher.iv + cipher.doFinal(raw), Base64.NO_WRAP)
        prefs.edit().putString(id, encoded).apply()
    }

    fun read(id: String): NiuJoinProfile? {
        val raw = prefs.getString(id, null) ?: return null
        val bytes = Base64.decode(raw, Base64.NO_WRAP)
        require(bytes.size >= 30)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes.copyOf(12)))
        cipher.updateAAD(id.toByteArray())
        val clear = cipher.doFinal(bytes, 12, bytes.size - 12)
        val split = 1 + clear[0].toInt()
        require(split in 2..clear.size)
        return NiuJoinProfile(clear.decodeToString(1, split), clear.decodeToString(split)).also { require(it.valid()) }
    }
}

/** The request is held for the life of the route. Never change the process default network. */
internal class NiuWifiJoin(private val manager: ConnectivityManager, private val main: Handler) {
    private var callback: ConnectivityManager.NetworkCallback? = null
    var network: Network? = null
        private set
    val pending get() = callback != null && network == null

    fun release() {
        val old = callback
        callback = null
        network = null
        if (old != null) runCatching { manager.unregisterNetworkCallback(old) }
    }

    fun start(profile: NiuJoinProfile, ready: () -> Unit, failed: (String) -> Unit) {
        release()
        if (Build.VERSION.SDK_INT < 29 || !profile.valid()) return failed("请在系统设置中加入目标 Wi-Fi")
        val listener = object : ConnectivityManager.NetworkCallback() {
            override fun onLinkPropertiesChanged(net: Network, properties: LinkProperties) {
                if (callback !== this || network != null) return
                if (properties.linkAddresses.none { it.address is Inet4Address }) return
                network = net
                ready()
            }

            override fun onUnavailable() {
                if (callback === this) failed("未能加入指定 Wi-Fi，请检查权限、网络名称和密码，或使用当前网络")
            }

            override fun onLost(net: Network) {
                if (callback === this && network == net) failed("已失去指定 Wi-Fi，请重新连接")
            }
        }
        try {
            val wifi = WifiNetworkSpecifier.Builder().setSsid(profile.name)
            if (profile.password.isNotEmpty()) wifi.setWpa2Passphrase(profile.password)
            val request = NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .setNetworkSpecifier(wifi.build()).build()
            callback = listener
            manager.requestNetwork(request, listener, main, 40_000)
            main.postDelayed({
                if (callback === listener && network == null) failed("目标 Wi-Fi 未分配 IPv4，请重试")
            }, 42_000L)
        } catch (_: Exception) {
            failed("系统未允许请求网络，请检查 Wi-Fi 和附近设备权限，或改为手动连接")
        }
    }
}

@Composable
internal fun NiuWifiJoinDialog(service: ProjectionService, id: String, dismiss: () -> Unit) {
    val previous = remember(id) { runCatching { service.niuJoinStore.read(id) } }
    var name by remember(id) { mutableStateOf(previous.getOrNull()?.name.orEmpty()) }
    var password by remember(id) { mutableStateOf("") }
    var open by remember(id) { mutableStateOf(previous.getOrNull()?.password?.isEmpty() == true) }
    var issue by remember(id) { mutableStateOf(if (previous.isFailure) "请重新配置或移除无法读取的预设" else "") }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val required = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES
            else Manifest.permission.ACCESS_FINE_LOCATION
        if (it[required] == true) dismiss()
        else issue = "预设已保存。请允许附近设备或定位权限，或选择仅使用当前网络。"
    }
    AlertDialog(onDismissRequest = dismiss, title = { Text("启动时加入 Wi-Fi") }, text = {
        Column {
            Text("仅用于当前小牛车型和连接方式。系统可能要求确认。密码由 Android 密钥库保护，不会写入车辆。")
            OutlinedTextField(name, { name = it }, label = { Text("准确的 Wi-Fi 名称") }, singleLine = true)
            if (!open) OutlinedTextField(password, { password = it }, label = { Text("WPA2 密码") },
                singleLine = true, visualTransformation = PasswordVisualTransformation())
            TextButton(onClick = { open = !open }) { Text(if (open) "✓ 开放网络" else "使用开放网络") }
            if (issue.isNotEmpty()) Text(issue, color = MaterialTheme.colorScheme.error)
            TextButton(onClick = {
                service.niuJoinStore.save(id, null)
                dismiss()
            }) { Text("移除预设，仅使用当前网络") }
        }
    }, confirmButton = {
        TextButton(onClick = {
            val profile = NiuJoinProfile(name, if (open) "" else password)
            if (!profile.valid() || (!open && password.isEmpty())) {
                issue = "名称限 1–32 字节，WPA2 密码限 8–63 个可打印 ASCII 字符"
            } else if (runCatching { service.niuJoinStore.save(id, profile) }.isFailure) {
                issue = "无法加密保存，请使用系统 Wi-Fi 设置"
            } else {
                permissions.launch(if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
                    else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            }
        }) { Text("保存并启用") }
    }, dismissButton = { TextButton(onClick = dismiss) { Text("取消") } })
}
