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
    AlertDialog(onDismissRequest = dismiss, title = { Text("启动时加入 Wi-Fi") }, text = {
        Column {
            Text("仅用于当前小牛车型和连接方式。系统可能要求确认。密码由 Android 密钥库保护，不会写入车辆。")
            TextButton(onClick = { scan = true }) { Text("从 Wi-Fi 二维码填入") }
            OutlinedTextField(name, {
                if (it.isEmpty()) service.niuJoinStore.hideExample(id)
                name = it
                issue = ""
            }, label = { Text("准确的 Wi-Fi 名称") }, singleLine = true)
            if (name == NIU_SSID_EXAMPLE) Text("请将 XXXXXX 换成仪表实际后缀，或清空后输入完整名称。")
            val stored = previous.getOrNull()
            val reusing = stored != null && stored.name == name && stored.password.isNotEmpty()
            if (!open) OutlinedTextField(password, { password = it },
                label = { Text(if (reusing) "WPA2 密码（留空保留已保存的密码）" else "WPA2 密码") },
                singleLine = true, visualTransformation = PasswordVisualTransformation())
            TextButton(onClick = { open = !open }) { Text(if (open) "✓ 开放网络" else "使用开放网络") }
            if (issue.isNotEmpty()) Text(issue, color = MaterialTheme.colorScheme.error)
            TextButton(onClick = {
                service.niuJoinStore.hideExample(id)
                service.niuJoinStore.save(id, null)
                dismiss()
            }) { Text("移除预设，仅使用当前网络") }
        }
    }, confirmButton = {
        TextButton(onClick = {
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
        }) { Text("保存并启用") }
    }, dismissButton = { TextButton(onClick = dismiss) { Text("取消") } })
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
    data object Accepted : NiuNetworkReply
    data object Rejected : NiuNetworkReply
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
                (reply is NiuNetworkReply.DashboardReady && reply.profile.valid() && reply.profile.password.isNotEmpty())
            NiuConnectionMode.PHONE_HOTSPOT, NiuConnectionMode.CONFIGURED_NETWORK -> reply === NiuNetworkReply.Accepted ||
                reply === NiuNetworkReply.Observing || reply === NiuNetworkReply.Reusing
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
    val scope = rememberCoroutineScope()
    var name by remember(attempt) { mutableStateOf("") }
    var password by remember(attempt) { mutableStateOf("") }
    var status by remember(attempt) { mutableStateOf("") }
    var busy by remember(attempt) { mutableStateOf(false) }
    var sent by remember(attempt) { mutableStateOf(false) }
    var scanNetwork by remember(attempt) { mutableStateOf(false) }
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
                } else if (!sent) Text("停车后请求仪表开启热点（实验）。不发送密码。请使用仪表二维码或已保存的预设加入网络。")
                ap?.let { Text("绑定仪表热点「" + it.name + "」？启动时会请求加入，不会覆盖已有预设。") }
                if (status.isNotEmpty()) Text(status)
            }
        },
        confirmButton = {
            if (!sent) TextButton(onClick = {
                val profile = if (dashboard) null else NiuJoinProfile(name, password)
                if (profile != null && (!profile.valid() || password.isEmpty())) {
                    status = "名称限 1–32 字节，WPA2 密码限 8–63 个可打印 ASCII 字符"
                    return@TextButton
                }
                sent = true
                busy = true
                password = ""
                scope.launch {
                    try {
                        withTimeout(27_000L) setup@{
                            status = "等待车辆确认…"
                            val request = attempt.request(service.setupSession(attempt), profile)
                            if (request == null) {
                                status = "车辆或连接方式已变化，请重新选择。"
                                return@setup
                            }
                            service.resetNiuSetupAddress()
                            val reply = runInterruptible(Dispatchers.IO) {
                                if (!attempt.live(service.setupSession(attempt))) NiuNetworkReply.Rejected
                                else attempt.setup.submitNetwork(request, attempt.generation, 5_000L)
                            }
                            if (!attempt.accept(service.setupSession(attempt), reply)) {
                                status = if (reply === NiuNetworkReply.ChannelOccupied)
                                    "车辆报告 Wi-Fi 通道被占用。请先结束其他投屏，再手动重试。"
                                else "未获配网确认。请核对蓝牙连接、仪表状态与协议，勿反复提交。"
                            } else if (reply === NiuNetworkReply.DashboardRequested) {
                                status = "仪表已接受热点请求，正在检查 TCP 服务…"
                                val adapter = attempt.setup as? NiuHotspotAdapter ?: return@setup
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
                                status = when {
                                    !attempt.live(service.setupSession(attempt)) -> "车辆会话已变化，停止等待。"
                                    ready == true -> "仪表报告 TCP 已就绪。请用「启动时加入 Wi-Fi」扫码或选择仪表热点，再启动投屏。"
                                    else -> "未确认 TCP 就绪。请检查仪表热点是否可见，未自动重发。"
                                }
                            } else if (reply is NiuNetworkReply.DashboardReady) {
                                status = ""
                                ap = reply.profile
                            } else {
                                val submitted = reply === NiuNetworkReply.Accepted
                                val waiting = when (reply) {
                                    NiuNetworkReply.Reusing -> "仪表已有连接，正在复核 IP 和本机网络，未发送新配置。"
                                    NiuNetworkReply.Observing -> "仪表正在入网或等待 TCP，仅读取状态，未发送新配置。"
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
                                            status = "仪表已入网，TCP 服务就绪。请启动投屏，手填 IP 仍优先。"
                                            return@waitStatus
                                        }
                                    }
                                    status = "车辆会话已变化，停止等待。"
                                }
                            }
                        }
                    } catch (_: TimeoutCancellationException) {
                        status = "车辆未在时限内确认网络和 TCP 状态，未自动重发。"
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        status = "配网未完成，请检查车辆连接。"
                    } finally { busy = false }
                }
            }) { Text(if (dashboard) "请求热点" else "确认发送") }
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
