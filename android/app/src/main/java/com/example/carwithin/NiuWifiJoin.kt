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
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import java.net.Inet4Address
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal const val NIU_SSID_EXAMPLE = "NIU Link+ XXXXXX"

internal fun niuSuggestedSsid(id: String, existing: String?, hidden: Boolean, connected: String? = null): String {
    if (existing != null) return existing
    if (hidden || !id.endsWith("." + NiuConnectionMode.DASHBOARD_WIFI.name)) return ""
    val name = connected?.removeSurrounding("\"")
    return name?.takeIf { it.startsWith("NIU Link+ ") && it.removePrefix("NIU Link+ ").isNotBlank() &&
        NiuJoinProfile(it, "").valid() } ?: NIU_SSID_EXAMPLE
}

@Suppress("DEPRECATION")
private fun currentDashboardSsid(service: ProjectionService): String? = runCatching {
    service.applicationContext.getSystemService(android.net.wifi.WifiManager::class.java)?.connectionInfo?.ssid
}.getOrNull()

/** Never include passwords in data-class descriptions or the projection settings JSON. */
internal class NiuJoinProfile(val name: String, val password: String) {
    fun valid() = name != NIU_SSID_EXAMPLE && name.isNotBlank() && !name.contains('\u0000') && name.toByteArray().size in 1..32 &&
        (password.isEmpty() || (password.length in 8..63 && password.all { it.code in 32..126 }))
}

internal enum class NiuDashboardJoinStatus { NONE, MISSING_PASSWORD, READY }

internal data class NiuDashboardJoinInfo(val ssid: String?, val status: NiuDashboardJoinStatus)

internal fun niuDashboardJoinInfo(profile: NiuJoinProfile?): NiuDashboardJoinInfo {
    if (profile == null) return NiuDashboardJoinInfo(null, NiuDashboardJoinStatus.NONE)
    val ssid = profile.name
    if (ssid == NIU_SSID_EXAMPLE || !profile.valid() || ssid.isBlank()) {
        return NiuDashboardJoinInfo(null, NiuDashboardJoinStatus.NONE)
    }
    if (profile.password.isEmpty()) return NiuDashboardJoinInfo(ssid, NiuDashboardJoinStatus.MISSING_PASSWORD)
    return NiuDashboardJoinInfo(ssid, NiuDashboardJoinStatus.READY)
}

internal fun niuDashboardJoinProfileForAutoJoin(expectedSsid: String?, profile: NiuJoinProfile?): NiuJoinProfile? {
    if (expectedSsid == null || expectedSsid == NIU_SSID_EXAMPLE) return null
    return profile?.takeIf {
        it.name == expectedSsid && it.valid() && it.password.isNotEmpty()
    }
}

internal fun niuDashboardAutoJoinAllowed(
    requested: Boolean,
    requestedSsid: String?,
    currentBindingSsid: String?,
    boundSsid: String?,
    preset: NiuJoinProfile?,
    requestConfirmed: Boolean,
    tcpReady: Boolean,
    live: Boolean,
): Boolean {
    if (!requested || !requestConfirmed || !tcpReady || !live) return false
    val expected = requestedSsid ?: return false
    if (expected == NIU_SSID_EXAMPLE || currentBindingSsid != expected || boundSsid != expected) return false
    return niuDashboardJoinProfileForAutoJoin(expected, preset)?.name == expected
}

/** Only a confirmed, routable IPv4 address may complete a system Wi-Fi join. */
internal fun niuJoinLocalIpv4Valid(address: String?): Boolean {
    if (address == null) return false
    val parts = address.split('.')
    if (parts.size != 4) return false
    val octets = IntArray(4)
    for (index in parts.indices) {
        val part = parts[index]
        if (part.isEmpty() || part.length > 3 || part.any { it !in '0'..'9' } ||
            (part.length > 1 && part.startsWith('0'))) return false
        octets[index] = part.toIntOrNull()?.takeIf { it in 0..255 } ?: return false
    }
    if (octets[0] == 0 || octets[0] == 127) return false
    if (octets[0] == 169 && octets[1] == 254) return false
    if (octets[0] >= 224) return false
    return !octets.all { it == 255 }
}

internal class NiuDashboardJoinSnapshot internal constructor(
    internal val id: String,
    internal val ssid: String,
    internal val profile: NiuJoinProfile,
) {
    internal fun sameAs(current: NiuJoinProfile?): Boolean =
        current != null && current.name == ssid && profile.name == ssid &&
            profile.valid() && profile.password.isNotEmpty() &&
            current.password == profile.password && current.valid()

    override fun toString() = "NiuDashboardJoinSnapshot(ssid=$ssid)"
}

internal sealed interface NiuDashboardJoinOutcome {
    data class Joined(val ssid: String) : NiuDashboardJoinOutcome
    data class Failed(val message: String) : NiuDashboardJoinOutcome
    data object Stale : NiuDashboardJoinOutcome
}

internal fun niuJoinKey(model: InstrumentModel, mode: NiuConnectionMode): String? =
    if (model.usesNiu && (mode == NiuConnectionMode.DASHBOARD_WIFI || mode == NiuConnectionMode.CONFIGURED_NETWORK))
        "niu.join." + model.name + "." + mode.name
    else null

internal class NiuJoinStore(private val prefs: SharedPreferences) {
    fun exampleHidden(id: String) = prefs.getBoolean("$id.hideExample", false)
    fun hideExample(id: String) { prefs.edit().putBoolean("$id.hideExample", true).apply() }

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
    private var timeout: Runnable? = null
    var generation = 0L
        private set
    var network: Network? = null
        private set
    val pending get() = callback != null && network == null

    /** Release the current request. Passing a stale generation leaves newer requests untouched. */
    fun release(expectedGeneration: Long? = null): Boolean {
        if (expectedGeneration != null && expectedGeneration != generation) return false
        generation++
        timeout?.let(main::removeCallbacks)
        timeout = null
        val old = callback
        callback = null
        network = null
        if (old != null) runCatching { manager.unregisterNetworkCallback(old) }
        return true
    }

    fun start(profile: NiuJoinProfile, ready: () -> Unit, failed: (String, Long) -> Unit): Long {
        release()
        val token = ++generation
        if (Build.VERSION.SDK_INT < 29 || !profile.valid()) {
            failed("请在系统设置中加入目标 Wi-Fi", token)
            return token
        }
        val listener = object : ConnectivityManager.NetworkCallback() {
            private fun owns() = callback === this && generation == token

            override fun onLinkPropertiesChanged(net: Network, properties: LinkProperties) {
                if (!owns() || network != null) return
                val valid = properties.linkAddresses.any {
                    val address = it.address
                    address is Inet4Address && niuJoinLocalIpv4Valid(address.hostAddress)
                }
                if (!valid) return
                timeout?.let(main::removeCallbacks)
                timeout = null
                network = net
                ready()
            }

            override fun onUnavailable() {
                if (!owns() || network != null) return
                release(token)
                failed("未能加入指定 Wi-Fi，请检查权限、网络名称和密码，或使用当前网络", token)
            }

            override fun onLost(net: Network) {
                if (!owns() || network != net) return
                release(token)
                failed("已失去指定 Wi-Fi，请重新连接", token)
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
            val watchdog = Runnable {
                if (callback === listener && generation == token && network == null) {
                    release(token)
                    failed("目标 Wi-Fi 未分配有效 IPv4，请重试", token)
                }
            }
            timeout = watchdog
            main.postDelayed(watchdog, 42_000L)
        } catch (_: Exception) {
            release(token)
            failed("系统未允许请求网络，请检查 Wi-Fi 和附近设备权限，或改为手动连接", token)
        }
        return token
    }
}

@Composable
internal fun NiuWifiJoinDialog(service: ProjectionService, id: String, dismiss: () -> Unit) {
    val previous = remember(id) { runCatching { service.niuJoinStore.read(id) } }
    var name by remember(id) { mutableStateOf(niuSuggestedSsid(id, previous.getOrNull()?.name,
        previous.isFailure || service.niuJoinStore.exampleHidden(id),
        if (id.endsWith("." + NiuConnectionMode.DASHBOARD_WIFI.name)) currentDashboardSsid(service) else null)) }
    var password by remember(id) { mutableStateOf("") }
    var open by remember(id) { mutableStateOf(previous.getOrNull()?.password?.isEmpty() == true) }
    var issue by remember(id) { mutableStateOf(if (previous.isFailure) "请重新配置或移除无法读取的预设" else "") }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val required = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES
            else Manifest.permission.ACCESS_FINE_LOCATION
        if (it[required] == true) dismiss()
        else issue = "预设已保存。请允许附近设备或定位权限，或选择仅使用当前网络。"
    }
    var scan by remember(id) { mutableStateOf(false) }
    if (scan) {
        InstrumentQrDialog(onUseWifi = { qr ->
            name = qr.ssid
            password = qr.password
            open = false
            issue = if (qr.password.isEmpty()) "未提供密码，请核实后填写或手动选择开放网络。" else ""
            scan = false
        }) { scan = false }
        return
    }
    NiuPresetDialog(
        title = "启动时加入 Wi-Fi",
        onDismissRequest = dismiss,
        confirmText = "保存并启用",
        onConfirm = {
            val saved = previous.getOrNull()?.takeIf { it.name == name }?.password.orEmpty()
            val profile = NiuJoinProfile(name, if (open) "" else password.ifEmpty { saved })
            if (name == NIU_SSID_EXAMPLE) {
                issue = "请填写实际 Wi-Fi 名称"
            } else if (!profile.valid() || (!open && profile.password.isEmpty())) {
                issue = "名称限 1–32 字节，WPA2 密码限 8–63 个可打印 ASCII 字符"
            } else if (runCatching { service.niuJoinStore.save(id, profile) }.isFailure) {
                issue = "无法加密保存，请使用系统 Wi-Fi 设置"
            } else {
                permissions.launch(if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
                    else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            }
        },
        dismissText = "取消",
        onDismiss = dismiss,
    ) {
        val fieldColors = OutlinedTextFieldDefaults.colors(
            focusedTextColor = MaterialTheme.colorScheme.onSurface,
            unfocusedTextColor = MaterialTheme.colorScheme.onSurface,
            focusedContainerColor = MaterialTheme.colorScheme.surface,
            unfocusedContainerColor = MaterialTheme.colorScheme.surface,
            cursorColor = MaterialTheme.colorScheme.primary,
            focusedBorderColor = MaterialTheme.colorScheme.primary,
            unfocusedBorderColor = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.9f),
            focusedLabelColor = MaterialTheme.colorScheme.primary,
            unfocusedLabelColor = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text("仅用于当前小牛车型和连接方式。系统可能要求确认。密码由 Android 密钥库保护，不会写入车辆。",
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        TextButton(onClick = { scan = true }) { Text("从 Wi-Fi 二维码填入") }
        OutlinedTextField(name, {
            if (it.isEmpty()) service.niuJoinStore.hideExample(id)
            name = it
            issue = ""
        }, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp),
            label = { Text("准确的 Wi-Fi 名称") }, singleLine = true, colors = fieldColors)
        if (name == NIU_SSID_EXAMPLE) Text("请将 XXXXXX 换成仪表实际后缀，或清空后输入完整名称。")
        val stored = previous.getOrNull()
        val reusing = stored != null && stored.name == name && stored.password.isNotEmpty()
        if (!open) OutlinedTextField(password, { password = it },
            modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp),
            label = { Text(if (reusing) "WPA2 密码（留空保留已保存的密码）" else "WPA2 密码") },
            singleLine = true, visualTransformation = PasswordVisualTransformation(), colors = fieldColors)
        TextButton(onClick = { open = !open }) { Text(if (open) "✓ 开放网络" else "使用开放网络") }
        if (issue.isNotEmpty()) Text(issue, color = MaterialTheme.colorScheme.error)
        TextButton(onClick = {
            service.niuJoinStore.hideExample(id)
            service.niuJoinStore.save(id, null)
            dismiss()
        }) { Text("移除预设，仅使用当前网络") }
    }
}

/** Optional capability on the same authorized source that owns projection status.
 * Implementations must check generation and navigation availability at write time,
 * respect the timeout and report only the matching vehicle acknowledgement. */
internal enum class NiuNetworkWaitRoute(val budgetMs: Long) {
    HOTSPOT(20_000L), TCP(15_000L);

    fun delayMs(first: Boolean): Long = when (this) {
        HOTSPOT -> 1_000L
        TCP -> if (first) 2_000L else 500L
    }
}

internal interface NiuAuthorizedNetworkSetup {
    val networkWaitRoute: NiuNetworkWaitRoute get() = NiuNetworkWaitRoute.HOTSPOT
    val setupVehicleName: String
    fun supportsSetup(mode: NiuConnectionMode): Boolean
    fun submitNetwork(request: NiuNetworkRequest, generation: Long, timeoutMillis: Long): NiuNetworkReply
}

/**
 * Business operations of one already authenticated BLE session. The owner must
 * check generation and the idle navigation slot again at the actual write, and
 * return only the matching vehicle response, never a local GATT write result.
 */
internal interface NiuHotspotBusiness {
    val canPrepareDashboard: Boolean get() = false
    fun prepareDashboard(generation: Long, timeoutMs: Long): NiuNetworkReply = NiuNetworkReply.Rejected
    val vehicleName: String
    val generation: Long
    val supportsVehicleNetwork: Boolean?
    fun authorized(): Boolean
    fun navigationIdle(): Boolean
    fun startHotConfig(profile: NiuJoinProfile, type: Int, generation: Long, timeoutMs: Long): NiuNetworkReply
    fun startVehicleNetwork(profile: NiuJoinProfile, generation: Long, timeoutMs: Long): NiuNetworkReply
    fun readHotspotStatus(generation: Long, timeoutMs: Long): NiuAuthorizedProjectionStatusReply?
    fun readTcpStatus(type: Int, generation: Long, timeoutMs: Long): NiuAuthorizedProjectionStatusReply?
}

/** Register as the authorized projection source only when the negotiated SDK
 * supplies the business operations above. Never use a cloud flag as authorization. */
internal class NiuHotspotAdapter(private val link: NiuHotspotBusiness) :
    NiuAuthorizedProjectionEventSource, NiuAuthorizedNetworkSetup {
    @Volatile private var stopped = false
    override fun stop() { stopped = true }
    private val bound = link.generation
    private val vehicleNetwork = link.supportsVehicleNetwork
    override val setupVehicleName = link.vehicleName
    override val networkWaitRoute = if (vehicleNetwork == false) NiuNetworkWaitRoute.TCP else NiuNetworkWaitRoute.HOTSPOT

    override fun activeGeneration() = bound
    override fun isAuthorized() = !stopped && bound > 0 && link.authorized() && link.generation == bound &&
        setupVehicleName.isNotBlank() && setupVehicleName == link.vehicleName &&
        vehicleNetwork != null && vehicleNetwork == link.supportsVehicleNetwork
    override fun isTcpReady(rawStatus: Int) = rawStatus == 2
    override fun supportsSetup(mode: NiuConnectionMode) = isAuthorized() && link.navigationIdle() &&
        (mode == NiuConnectionMode.PHONE_HOTSPOT ||
            (mode == NiuConnectionMode.DASHBOARD_WIFI && link.canPrepareDashboard) ||
            (mode == NiuConnectionMode.CONFIGURED_NETWORK && vehicleNetwork == true))

    @Synchronized override fun submitNetwork(request: NiuNetworkRequest, generation: Long, timeoutMillis: Long): NiuNetworkReply {
        if (request === NiuNetworkRequest.PrepareDashboard) {
            val mode = NiuConnectionMode.DASHBOARD_WIFI
            if (generation != bound || timeoutMillis <= 0 || !supportsSetup(mode)) return NiuNetworkReply.Rejected
            val reply = link.prepareDashboard(bound, timeoutMillis)
            return if (supportsSetup(mode)) reply else NiuNetworkReply.Rejected
        }
        val (mode, profile) = when (request) {
            is NiuNetworkRequest.JoinPhoneHotspot -> NiuConnectionMode.PHONE_HOTSPOT to request.profile
            is NiuNetworkRequest.JoinConfiguredNetwork -> NiuConnectionMode.CONFIGURED_NETWORK to request.profile
            else -> return NiuNetworkReply.Rejected
        }
        if (generation != bound || timeoutMillis <= 0 || !profile.valid() || profile.password.isEmpty() ||
            !supportsSetup(mode)) return NiuNetworkReply.Rejected
        val reply = if (vehicleNetwork == true) {
            link.startVehicleNetwork(profile, bound, timeoutMillis)
        } else link.startHotConfig(profile, 1, bound, timeoutMillis)
        return if (supportsSetup(mode)) reply else NiuNetworkReply.Rejected
    }

    @Synchronized override fun requestProjectionStatus(timeoutMillis: Long): NiuAuthorizedProjectionStatusReply? {
        if (!isAuthorized() || timeoutMillis <= 0) return null
        if (!link.navigationIdle()) return NiuAuthorizedProjectionStatusReply(bound, NiuProjectionNavigationReply.BUSY, byteArrayOf())
        val reply = when (networkWaitRoute) {
            NiuNetworkWaitRoute.HOTSPOT -> link.readHotspotStatus(bound, timeoutMillis)
            NiuNetworkWaitRoute.TCP -> link.readTcpStatus(1, bound, timeoutMillis)
        }
        return reply?.takeIf { it.generation == bound && isAuthorized() && link.navigationIdle() }
    }

    // An AP reports its own TCP service separately from client-mode hotspot association.
    @Synchronized fun dashboardTcpReady(timeoutMillis: Long): Boolean {
        if (!supportsSetup(NiuConnectionMode.DASHBOARD_WIFI)) return false
        val reply = requestProjectionStatus(timeoutMillis) ?: return false
        if (reply.navigation != NiuProjectionNavigationReply.ALLOWED_IDLE) return false
        var ready = false
        niuDecodeProjectionStatus(reply.data, onTcpStatus = { ready = it == 2 })
        return ready
    }
}

internal sealed interface NiuNetworkRequest {
    data object PrepareDashboard : NiuNetworkRequest
    class JoinPhoneHotspot(val profile: NiuJoinProfile) : NiuNetworkRequest
    class JoinConfiguredNetwork(val profile: NiuJoinProfile) : NiuNetworkRequest
}

internal sealed interface NiuNetworkReply {
    class DashboardReady(val profile: NiuJoinProfile) : NiuNetworkReply
    data object DashboardRequested : NiuNetworkReply
    // These two preflight results require fresh status reads. Neither sent credentials.
    data object Observing : NiuNetworkReply
    data object Reusing : NiuNetworkReply
    data object ChannelOccupied : NiuNetworkReply
    data object BluetoothOccupied : NiuNetworkReply
    data class StatusCode(val code: Int) : NiuNetworkReply
    data class Abnormal(val code: Int) : NiuNetworkReply
    data object Accepted : NiuNetworkReply
    data object Rejected : NiuNetworkReply
}

/** Fixed, redacted labels for the shared diagnostic log; never include profile fields. */
internal fun niuNetworkReplyLogLabel(reply: NiuNetworkReply): String = when (reply) {
    is NiuNetworkReply.DashboardReady -> "DashboardReady"
    NiuNetworkReply.DashboardRequested -> "DashboardRequested"
    NiuNetworkReply.Observing -> "Observing"
    NiuNetworkReply.Reusing -> "Reusing"
    NiuNetworkReply.ChannelOccupied -> "ChannelOccupied"
    NiuNetworkReply.BluetoothOccupied -> "BluetoothOccupied"
    is NiuNetworkReply.StatusCode -> "StatusCode=${reply.code}"
    is NiuNetworkReply.Abnormal -> "Abnormal=${reply.code}"
    NiuNetworkReply.Accepted -> "Accepted"
    NiuNetworkReply.Rejected -> "Rejected"
}

internal class NiuNetworkSetupAttempt(
    val session: NiuAuthorizedVehicleProjectionSession,
    val mode: NiuConnectionMode,
    val model: InstrumentModel,
    val setup: NiuAuthorizedNetworkSetup,
) {
    val generation = session.generation()
    val vehicle = setup.setupVehicleName
    private var submitted = false
    private var completed = false
    var accepted = false
        private set

    fun live(current: NiuAuthorizedVehicleProjectionSession?) = runCatching {
        generation > 0 && session === current && session.isReady() && session.generation() == generation &&
            vehicle.isNotBlank() && vehicle == setup.setupVehicleName && setup.supportsSetup(mode) &&
            networkSetupFor(session) === setup
    }.getOrDefault(false)

    fun request(current: NiuAuthorizedVehicleProjectionSession?, profile: NiuJoinProfile?): NiuNetworkRequest? {
        if (submitted || !live(current)) return null
        val request = when (mode) {
            NiuConnectionMode.DASHBOARD_WIFI ->
                if (profile == null) NiuNetworkRequest.PrepareDashboard else return null
            NiuConnectionMode.WIFI_DIRECT_P2P -> return null
            else -> {
                if (profile == null || !profile.valid() || profile.password.isEmpty()) return null
                if (mode == NiuConnectionMode.PHONE_HOTSPOT) NiuNetworkRequest.JoinPhoneHotspot(profile)
                else NiuNetworkRequest.JoinConfiguredNetwork(profile)
            }
        }
        submitted = true
        return request
    }

    fun accept(current: NiuAuthorizedVehicleProjectionSession?, reply: NiuNetworkReply): Boolean {
        if (!submitted || completed || !live(current)) return false
        completed = true
        accepted = when (mode) {
            NiuConnectionMode.DASHBOARD_WIFI -> reply === NiuNetworkReply.DashboardRequested ||
                reply is NiuNetworkReply.StatusCode ||
                (reply is NiuNetworkReply.DashboardReady && reply.profile.valid() && reply.profile.password.isNotEmpty())
            NiuConnectionMode.PHONE_HOTSPOT, NiuConnectionMode.CONFIGURED_NETWORK -> reply === NiuNetworkReply.Accepted ||
                reply === NiuNetworkReply.Observing || reply === NiuNetworkReply.Reusing ||
                reply is NiuNetworkReply.StatusCode
            NiuConnectionMode.WIFI_DIRECT_P2P -> false
        }
        return accepted
    }
}

internal fun networkSetupFor(session: NiuAuthorizedVehicleProjectionSession) =
    (session as? NiuProjectionSessionCoordinator)?.networkSetup ?: session as? NiuAuthorizedNetworkSetup

@Composable
internal fun NiuNetworkSetupDialog(
    service: ProjectionService, model: InstrumentModel, mode: NiuConnectionMode, dismiss: () -> Unit,
) {
    val attempt = remember(model, mode) { service.newNiuNetworkSetup(model, mode) }
    if (attempt == null) {
        if (mode == NiuConnectionMode.DASHBOARD_WIFI && Build.VERSION.SDK_INT >= 29) {
            niuJoinKey(model, mode)?.let { id ->
                NiuWifiJoinDialog(service, id, dismiss)
                return
            }
        }
        AlertDialog(onDismissRequest = dismiss, title = { Text("车辆 Wi-Fi 配网") },
            text = { Text(if (mode == NiuConnectionMode.PHONE_HOTSPOT)
                "当前蓝牙会话无法下发热点，未发送密码。请先连接并授权车辆。若仍不可用，可用小牛电动让仪表入网，保持它在后台，避免同时开启两路投屏。"
                else "当前会话不提供此方式的车辆配网。仪表热点可用「启动时加入 Wi-Fi」。已配置网络可查找或手填仪表 IP。未发送网络信息。") },
            confirmButton = {
                if (mode == NiuConnectionMode.PHONE_HOTSPOT || mode == NiuConnectionMode.CONFIGURED_NETWORK) {
                    TextButton(onClick = { dismiss(); service.requestNiuVehicleAddressForUi() }) { Text("已配网，查找仪表") }
                }
            }, dismissButton = { TextButton(onClick = dismiss) { Text("关闭") } })
        return
    }
    val dashboard = mode == NiuConnectionMode.DASHBOARD_WIFI
    val joinId = niuJoinKey(model, mode)
    val scope = rememberCoroutineScope()
    var name by remember(attempt) { mutableStateOf("") }
    var password by remember(attempt) { mutableStateOf("") }
    var status by remember(attempt) { mutableStateOf("") }
    var busy by remember(attempt) { mutableStateOf(false) }
    var sent by remember(attempt) { mutableStateOf(false) }
    var scanNetwork by remember(attempt) { mutableStateOf(false) }
    var presetRefresh by remember(attempt) { mutableStateOf(0) }
    var configurePreset by remember(attempt) { mutableStateOf(false) }
    val boundProfile = remember(attempt, joinId, presetRefresh) {
        if (dashboard && joinId != null) runCatching { service.niuJoinStore.read(joinId) }.getOrNull() else null
    }
    val boundInfo = remember(boundProfile) { niuDashboardJoinInfo(boundProfile) }
    if (scanNetwork) {
        InstrumentQrDialog(onUseWifi = { qr ->
            scanNetwork = false
            if (attempt.live(service.setupSession(attempt))) {
                name = qr.ssid
                password = qr.password
                status = "请核对网络名称和车辆，确认后才会发送。"
            } else {
                password = ""
                status = "车辆会话已变化，请重新打开配网。"
            }
        }) { scanNetwork = false }
        return
    }
    var ap by remember(attempt) { mutableStateOf<NiuJoinProfile?>(null) }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val required = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION
        if (it[required] == true) dismiss() else status = "热点已保存。请在系统设置中允许附近设备或定位权限。"
    }
    if (configurePreset && dashboard && joinId != null) {
        NiuWifiJoinDialog(service, joinId, dismiss = {
            configurePreset = false
            presetRefresh++
        })
        return
    }
    fun startSetup(joinPreset: Boolean) {
        val profile = if (dashboard) null else NiuJoinProfile(name, password)
        if (profile != null && (!profile.valid() || password.isEmpty())) {
            service.niuBleLog.record("蓝牙配网：未发起（参数无效）")
            status = "名称限 1–32 字节，WPA2 密码限 8–63 个可打印 ASCII 字符"
            return
        }
        val joinSnapshot = if (dashboard && joinPreset && boundInfo.status == NiuDashboardJoinStatus.READY) {
            runCatching { service.captureNiuDashboardJoinPreset(attempt, boundInfo.ssid.orEmpty()) }.getOrNull()
        } else null
        if (dashboard && joinPreset && joinSnapshot == null) {
            service.niuBleLog.record("蓝牙配网：未发起（预设不可用）")
            status = "绑定的仪表热点预设已变更或缺少可用密码，未请求加入。"
            return
        }
        sent = true
        busy = true
        password = ""
        val joinLabel = if (dashboard) {
            if (joinPreset) "请求并加入" else "仅请求"
        } else "提交"
        service.niuBleLog.record("蓝牙配网：发起（" + mode.name + " · " + joinLabel + "）")
        scope.launch {
            var pendingJoin: NiuDashboardJoinSnapshot? = null
            try {
                withTimeout(27_000L) setup@{
                    status = "等待车辆确认…"
                    val request = attempt.request(service.setupSession(attempt), profile)
                    if (request == null) {
                        service.niuBleLog.record("蓝牙配网：未发起（会话或参数不可用）")
                        status = "车辆或连接方式已变化，请重新选择。"
                        return@setup
                    }
                    service.resetNiuSetupAddress()
                    val reply = runInterruptible(Dispatchers.IO) {
                        if (!attempt.live(service.setupSession(attempt))) NiuNetworkReply.Rejected
                        else attempt.setup.submitNetwork(request, attempt.generation, 5_000L)
                    }
                    service.niuBleLog.record("蓝牙配网回执：" + niuNetworkReplyLogLabel(reply))
                    if (!attempt.accept(service.setupSession(attempt), reply)) {
                        service.niuBleLog.record("蓝牙配网：失败（回执未确认）")
                        status = when (reply) {
                            NiuNetworkReply.ChannelOccupied ->
                                "车辆报告 Wi-Fi 通道被占用。请先结束其他投屏，再手动重试。"
                            NiuNetworkReply.BluetoothOccupied ->
                                "车辆报告蓝牙通道被占用。请先结束其他蓝牙连接，再手动重试。"
                            is NiuNetworkReply.Abnormal ->
                                "仪表返回异常状态码 ${reply.code}，未获配网确认。"
                            else -> "未获配网确认。请核对蓝牙连接、仪表状态与协议，勿反复提交。"
                        }
                    } else if (reply === NiuNetworkReply.DashboardRequested ||
                        (dashboard && reply is NiuNetworkReply.StatusCode)) {
                        status = if (reply is NiuNetworkReply.StatusCode)
                            "仪表返回状态码 ${reply.code}，正在复查网络…"
                        else "仪表已接受热点请求，正在检查 TCP 服务…"
                        val adapter = attempt.setup as? NiuHotspotAdapter
                        if (adapter == null) {
                            service.niuBleLog.record("蓝牙配网：失败（配网适配器不可用）")
                            return@setup
                        }
                        val ready = withTimeoutOrNull(15_000L) {
                            delay(2500L)
                            while (attempt.live(service.setupSession(attempt))) {
                                delay(500L)
                                if (runInterruptible(Dispatchers.IO) { adapter.dashboardTcpReady(1500L) }) {
                                    return@withTimeoutOrNull true
                                }
                            }
                            false
                        }
                        if (ready == true && dashboard && joinSnapshot != null &&
                            reply === NiuNetworkReply.DashboardRequested) {
                            pendingJoin = joinSnapshot
                            status = "仪表报告 TCP 已就绪，正在加入绑定的仪表热点预设…"
                        } else {
                            service.niuBleLog.record(when {
                                !attempt.live(service.setupSession(attempt)) -> "蓝牙配网：取消（会话已变化）"
                                ready == true -> "蓝牙配网：成功（TCP 已就绪）"
                                else -> "蓝牙配网：失败（未确认 TCP 就绪）"
                            })
                            status = when {
                                !attempt.live(service.setupSession(attempt)) -> "车辆会话已变化，停止等待。"
                                ready == true -> "仪表报告 TCP 已就绪。请用「启动时加入 Wi-Fi」扫码或选择仪表热点，再启动投屏。"
                                else -> "未确认 TCP 就绪。请检查仪表热点是否可见，未自动重发。"
                            }
                        }
                    } else if (reply is NiuNetworkReply.DashboardReady) {
                        service.niuBleLog.record("蓝牙配网：成功（仪表热点已返回）")
                        status = ""
                        ap = reply.profile
                    } else {
                        val submitted = reply === NiuNetworkReply.Accepted
                        val waiting = when (reply) {
                            NiuNetworkReply.Reusing -> "仪表已有连接，正在复核 IP 和本机网络，未发送新配置。"
                            NiuNetworkReply.Observing -> "仪表正在入网或等待 TCP，仅读取状态，未发送新配置。"
                            is NiuNetworkReply.StatusCode ->
                                "仪表返回状态码 ${reply.code}，正在复查网络…"
                            else -> "车辆已确认，等待连接网络和 TCP 服务…"
                        }
                        status = waiting
                        val route = attempt.setup.networkWaitRoute
                        if (submitted) delay(1_000L)
                        withTimeout(route.budgetMs) waitStatus@{
                            var first = submitted
                            while (attempt.live(service.setupSession(attempt))) {
                                delay(route.delayMs(first))
                                first = false
                                if (!attempt.live(service.setupSession(attempt))) break
                                val info = runInterruptible(Dispatchers.IO) {
                                    attempt.session.queryProjectionInfo(1_500L)
                                }
                                if (!attempt.live(service.setupSession(attempt))) break
                                val phase = (attempt.session as? NiuProjectionSessionCoordinator)?.state
                                if (phase == NiuProjectionSessionState.BUSY || phase == NiuProjectionSessionState.NETWORK_FAILED ||
                                    info?.hotspotState == NiuVehicleHotspotState.FAILED) {
                                    service.niuBleLog.record("蓝牙配网：失败（车辆忙或网络失败）")
                                    status = if (phase == NiuProjectionSessionState.BUSY) phase.text else "仪表入网失败，请检查热点名称与密码。"
                                    return@waitStatus
                                }
                                status = when {
                                    phase == NiuProjectionSessionState.WAITING_TCP ||
                                        (info?.hotspotState == NiuVehicleHotspotState.CONNECTED && !info.tcpReady) ->
                                        "仪表已入网，等待 TCP 服务就绪…"
                                    info?.tcpReady == true -> "正在核对仪表 IP 和本机网络…"
                                    else -> waiting
                                }
                                if (service.applyNiuSetupStatus(attempt, info)) {
                                    service.niuBleLog.record("蓝牙配网：成功（TCP 已确认）")
                                    status = "仪表已入网，TCP 服务就绪。请启动投屏，手填 IP 仍优先。"
                                    return@waitStatus
                                }
                            }
                            service.niuBleLog.record("蓝牙配网：取消（会话已变化）")
                            status = "车辆会话已变化，停止等待。"
                        }
                    }
                }
                val snapshot = pendingJoin
                if (snapshot != null) {
                    val autoOutcome = withTimeoutOrNull(45_000L) {
                        service.joinNiuDashboardSetupPreset(attempt, snapshot)
                    }
                    val outcome = autoOutcome ?: NiuDashboardJoinOutcome.Failed("入网超时，未确认已加入目标 Wi-Fi。")
                    service.niuBleLog.record(when {
                        autoOutcome == null -> "蓝牙配网：超时（自动加入未确认）"
                        outcome is NiuDashboardJoinOutcome.Joined -> "蓝牙配网：成功（已确认加入仪表热点预设）"
                        outcome is NiuDashboardJoinOutcome.Failed -> "蓝牙配网：失败（自动加入未完成）"
                        else -> "蓝牙配网：取消（会话、模式或预设已变化）"
                    })
                    status = when (outcome) {
                        is NiuDashboardJoinOutcome.Joined ->
                            "已确认加入仪表热点「${outcome.ssid}」，未自动启动投屏。请按需手动启动。"
                        is NiuDashboardJoinOutcome.Failed -> outcome.message
                        NiuDashboardJoinOutcome.Stale ->
                            "车辆会话、连接方式或预设绑定已变化，已取消自动入网。"
                    }
                }
            } catch (_: TimeoutCancellationException) {
                service.niuBleLog.record("蓝牙配网：超时（等待回执或 TCP 状态）")
                status = "车辆未在时限内确认网络和 TCP 状态，未自动重发。"
            } catch (e: CancellationException) {
                service.niuBleLog.record("蓝牙配网：取消（等待被中断）")
                throw e
            } catch (_: Exception) {
                service.niuBleLog.record("蓝牙配网：失败（异常）")
                status = "配网未完成，请检查车辆连接。"
            } finally { busy = false }
        }
    }
    AlertDialog(onDismissRequest = dismiss, title = { Text(mode.title + " · " + attempt.vehicle) },
        text = {
            Column {
                if (!sent && !dashboard) {
                    Text(if (mode == NiuConnectionMode.PHONE_HOTSPOT) "停车后开启手机热点，核对车辆与热点名称。"
                        else "请先让手机加入目标 Wi-Fi，并核对车辆与网络名称。")
                    Text("确认后仅提交一次，不保存密码。配网数据未做应用层加密，建议使用临时密码。")
                    TextButton(onClick = { scanNetwork = true }) { Text("从 Wi-Fi 二维码填入") }
                    OutlinedTextField(name, { name = it }, label = { Text("网络名称") }, singleLine = true)
                    OutlinedTextField(password, { password = it }, label = { Text("WPA2 密码") },
                        singleLine = true, visualTransformation = PasswordVisualTransformation())
                } else if (!sent) {
                    Text("停车后请求仪表开启热点（实验）。不发送密码。")
                    when (boundInfo.status) {
                        NiuDashboardJoinStatus.READY -> Text(
                            "已绑定预设：${boundInfo.ssid}。选择「请求并加入」后，仅在该请求被确认并收到新 TCP 就绪状态时自动加入，不会自动启动投屏。"
                        )
                        NiuDashboardJoinStatus.MISSING_PASSWORD -> Text(
                            "已绑定预设「${boundInfo.ssid}」，但缺少可用密码，无法自动加入。请先重新保存预设或仅请求热点。"
                        )
                        NiuDashboardJoinStatus.NONE -> Text(
                            "尚未绑定此车型的仪表热点预设。首次使用可先配置预设，或仅请求热点。"
                        )
                    }
                    if (joinId != null) {
                        TextButton(onClick = { configurePreset = true }) {
                            Text(if (boundInfo.status == NiuDashboardJoinStatus.READY) "修改 Wi-Fi 预设" else "配置 Wi-Fi 预设")
                        }
                    }
                }
                ap?.let { Text("绑定仪表热点「" + it.name + "」？启动时会请求加入，不会覆盖已有预设。") }
                if (status.isNotEmpty()) Text(status)
            }
        },
        confirmButton = {
            if (!sent) {
                if (dashboard) {
                    if (boundInfo.status == NiuDashboardJoinStatus.READY) {
                        Row {
                            TextButton(onClick = { startSetup(false) }) { Text("仅请求") }
                            TextButton(onClick = { startSetup(true) }) { Text("请求并加入") }
                        }
                    } else {
                        TextButton(onClick = { startSetup(false) }) { Text("请求热点") }
                    }
                } else {
                    TextButton(onClick = { startSetup(false) }) { Text("确认发送") }
                }
            }
            ap?.let { network ->
                TextButton(onClick = {
                    val id = niuJoinKey(model, mode)
                    if (id == null || !attempt.live(service.setupSession(attempt)) || service.hasNiuJoinProfile(id)) {
                        status = "会话已变化或存在预设，请先核对「启动时加入 Wi-Fi」。"
                    } else if (runCatching { service.niuJoinStore.save(id, network) }.isSuccess) {
                        ap = null
                        permissions.launch(if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES)
                            else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
                    } else status = "未能加密保存仪表热点。"
                }) { Text("保存并绑定") }
            }
        }, dismissButton = { TextButton(onClick = dismiss) { Text(if (busy) "停止等待" else "关闭") } })
}
