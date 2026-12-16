package com.example.carwithin

import android.bluetooth.BluetoothManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/**
 * Readiness for the one-shot BLE path used by the Wi-Fi setup dialog. It only ever targets
 * the already saved preset that matches the stored vehicle credential; no scan or nearby
 * device is started here.
 */
internal sealed interface NiuSetupBleReadiness {
    val message: String

    data object NeedLogin : NiuSetupBleReadiness {
        override val message = "未登录车辆凭据：请先导入小牛车辆凭据并选择车辆，未发送网络信息。"
    }
    data object NeedDevice : NiuSetupBleReadiness {
        override val message = "未选择蓝牙设备：请先在「小牛蓝牙连接」中保存并选择自己的蓝牙预设，未发送网络信息。"
    }
    data object Mismatch : NiuSetupBleReadiness {
        override val message = "已选蓝牙预设与当前登录车辆不一致：请重新选择自己的蓝牙设备，未发送网络信息。"
    }
    data object NeedPermission : NiuSetupBleReadiness {
        override val message = "缺少蓝牙连接权限：请授权后重试，未发送网络信息。"
    }
    data object BluetoothOff : NiuSetupBleReadiness {
        override val message = "系统蓝牙未开启：请先开启蓝牙后重试，未发送网络信息。"
    }
    data object Busy : NiuSetupBleReadiness {
        override val message = "已有其他蓝牙连接或授权会话正在进行，未覆盖；请先等待完成或断开后重试。"
    }
    data class Ready(val address: String, val digest: String) : NiuSetupBleReadiness {
        override val message = "将使用已选的蓝牙设备自动连接、开启通知并完成车辆授权，仅在授权成功后发送本次配网信息。"
    }
}

/** Android addresses are upper-case colon separated; credentials accept either form. */
internal fun niuSetupBleAddress(credentials: NiuKqiCredentials?): String? {
    if (credentials == null || !credentials.validForStorage()) return null
    val mac = credentials.normalizedMac
    if (!mac.matches(Regex("[0-9a-f]{12}"))) return null
    return mac.chunked(2).joinToString(":") { it.uppercase() }
}

internal fun niuSetupBleReadiness(
    credentials: NiuKqiCredentials?,
    selectedDigest: String?,
    permissionGranted: Boolean,
    bluetoothEnabled: Boolean,
    otherSessionActive: Boolean,
): NiuSetupBleReadiness {
    val address = niuSetupBleAddress(credentials) ?: return NiuSetupBleReadiness.NeedLogin
    if (selectedDigest == null) return NiuSetupBleReadiness.NeedDevice
    if (niuBleDeviceDigest(address) != selectedDigest) return NiuSetupBleReadiness.Mismatch
    if (otherSessionActive) return NiuSetupBleReadiness.Busy
    if (!permissionGranted) return NiuSetupBleReadiness.NeedPermission
    if (!bluetoothEnabled) return NiuSetupBleReadiness.BluetoothOff
    return NiuSetupBleReadiness.Ready(address, selectedDigest)
}

internal data class NiuSetupDraft(
    val name: String,
    val password: String,
    val presetOrigin: String?,
    val startAfterSetup: Boolean,
    val joinPreset: Boolean,
) {
    override fun toString() =
        "NiuSetupDraft(name=$name, origin=$presetOrigin, start=$startAfterSetup, join=$joinPreset)"
}

internal fun niuSetupAutoLinkModeSupported(mode: NiuConnectionMode): Boolean =
    mode == NiuConnectionMode.PHONE_HOTSPOT || mode == NiuConnectionMode.CONFIGURED_NETWORK ||
        mode == NiuConnectionMode.DASHBOARD_WIFI

internal fun niuSetupNeedsExternalProfile(mode: NiuConnectionMode): Boolean =
    mode == NiuConnectionMode.PHONE_HOTSPOT || mode == NiuConnectionMode.CONFIGURED_NETWORK

/** The exact user-confirmed input, foreground page, target and permissions must still match. */
internal fun niuSetupDraftStillConfirmed(
    pending: NiuSetupDraft?,
    name: String,
    password: String,
    presetOrigin: String?,
    startAfterSetup: Boolean,
    joinPreset: Boolean,
    pageActive: Boolean,
    lifecycleResumed: Boolean,
    readiness: NiuSetupBleReadiness,
    expectedAddress: String,
    expectedDigest: String,
): Boolean = pending != null && pageActive && lifecycleResumed &&
    pending == NiuSetupDraft(name, password, presetOrigin, startAfterSetup, joinPreset) &&
    readiness is NiuSetupBleReadiness.Ready &&
    readiness.address == expectedAddress && readiness.digest == expectedDigest

internal fun niuSetupBleBluetoothEnabled(context: Context): Boolean = runCatching {
    (context.applicationContext.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)
        ?.adapter?.isEnabled == true
}.getOrDefault(false)

internal fun niuSetupBleReadiness(context: Context): NiuSetupBleReadiness {
    val app = context.applicationContext
    val selected = NiuBlePresets.selected(app)?.digest
    val credentials = NiuKqiCredentialVault.current()
    val permission = NiuBleController.hasPermissions(app, NiuBleController.connectPermissions())
    val other = NiuAuthorizedSdkRegistry.factory() != null
    return niuSetupBleReadiness(
        credentials = credentials,
        selectedDigest = selected,
        permissionGranted = permission,
        bluetoothEnabled = niuSetupBleBluetoothEnabled(app),
        otherSessionActive = other,
    )
}

internal enum class NiuSetupBlePhase(val text: String) {
    IDLE("尚未开始蓝牙连接"),
    CONNECTING("正在连接已选蓝牙设备…"),
    DISCOVERING("已连接，正在发现并匹配服务…"),
    NOTIFYING("正在开启通知…"),
    AUTHORIZING("通知已开启，等待车辆授权…"),
    READY("车辆已授权，可发送本次配网信息。"),
    FAILED("蓝牙连接或授权未完成"),
    CANCELLED("已取消，未发送网络信息"),
}

/**
 * Pure, main-confined state machine for one explicit setup attempt. It never connects or
 * scans by itself: the Android connector feeds observations on every tick, and only the
 * exact saved address, preset and still-current page/vehicle may advance to READY.
 * Cancel, context change, timeout and late/duplicate observations are inert.
 */
internal class NiuSetupBleSession(
    val address: String,
    val digest: String,
    private val requestNotify: () -> Unit,
    private val requestAuthorize: () -> Unit,
    private val timeoutMs: Long = 45_000L,
) {
    var phase: NiuSetupBlePhase = NiuSetupBlePhase.IDLE
        private set
    var message: String = ""
        private set
    var token: Long = 0L
        private set
    private var startedAt = 0L
    private var notifyRequested = false
    private var authorizeRequested = false
    private var readyDelivered = false

    /** READY is still monitored for context/authorization loss and can be cancelled. */
    val terminal: Boolean
        get() = phase == NiuSetupBlePhase.FAILED || phase == NiuSetupBlePhase.CANCELLED

    @Synchronized
    fun begin(now: Long): Boolean {
        if (phase != NiuSetupBlePhase.IDLE) return false
        token++
        startedAt = now
        notifyRequested = false
        authorizeRequested = false
        readyDelivered = false
        phase = NiuSetupBlePhase.CONNECTING
        message = NiuSetupBlePhase.CONNECTING.text
        return true
    }

    /**
     * Call on the main thread. [stillSelected] covers selected preset, vehicle credentials,
     * vehicle/model/mode/page and request generation. Returns the resulting phase.
     */
    @Synchronized
    fun poll(
        now: Long,
        stillSelected: Boolean,
        connectedAddress: String?,
        rolesReady: Boolean,
        protocolMatched: Boolean,
        notifyListening: Boolean,
        notifyFailed: Boolean,
        connectionFailed: Boolean,
        authAuthorized: Boolean,
        projectionBound: Boolean,
        authFatal: Boolean,
        authMessage: String,
        onReady: () -> Unit,
    ): NiuSetupBlePhase {
        if (terminal) return phase
        if (phase == NiuSetupBlePhase.IDLE) return phase
        if (!stillSelected) return fail("所选蓝牙设备、车辆、车型或连接方式已变化，已取消自动连接，未发送网络信息。")
        // A ready link is kept alive by the service; only pre-ready waits expire.
        if (phase != NiuSetupBlePhase.READY && now - startedAt > timeoutMs) {
            return fail("蓝牙连接或车辆授权超时，未发送网络信息。")
        }
        val connected = connectedAddress?.equals(address, ignoreCase = true) == true
        if (connectionFailed && !connected) return fail("蓝牙连接失败，未发送网络信息。")
        when (phase) {
            NiuSetupBlePhase.CONNECTING, NiuSetupBlePhase.DISCOVERING -> {
                if (connected && !rolesReady) {
                    phase = NiuSetupBlePhase.DISCOVERING
                    message = NiuSetupBlePhase.DISCOVERING.text
                } else if (connected && rolesReady && !protocolMatched) {
                    return fail("未匹配到受支持的车辆蓝牙协议，未发送网络信息。")
                } else if (connected && rolesReady && protocolMatched) {
                    phase = NiuSetupBlePhase.NOTIFYING
                    message = NiuSetupBlePhase.NOTIFYING.text
                    if (!notifyRequested) {
                        notifyRequested = true
                        requestNotify()
                    }
                }
            }
            NiuSetupBlePhase.NOTIFYING -> {
                if (!connected) return fail("蓝牙连接已断开，未发送网络信息。")
                if (notifyFailed) return fail("开启通知失败，未发送网络信息。")
                if (notifyListening) {
                    phase = NiuSetupBlePhase.AUTHORIZING
                    message = NiuSetupBlePhase.AUTHORIZING.text
                    if (!authorizeRequested) {
                        authorizeRequested = true
                        requestAuthorize()
                    }
                }
            }
            NiuSetupBlePhase.AUTHORIZING -> {
                if (!connected || !notifyListening) return fail("蓝牙连接或通知已失效，未发送网络信息。")
                if (authFatal) return fail(authMessage.ifBlank { "车辆授权未通过，未发送网络信息。" })
                if (authAuthorized) {
                    if (!projectionBound) {
                        return fail("车辆已授权，但当前车辆或协议未提供该配网方式所需能力，未发送网络信息。")
                    }
                    phase = NiuSetupBlePhase.READY
                    message = NiuSetupBlePhase.READY.text
                    if (!readyDelivered) {
                        readyDelivered = true
                        onReady()
                    }
                }
            }
            NiuSetupBlePhase.READY -> {
                if (!connected || !notifyListening || !authAuthorized || !projectionBound || authFatal) {
                    return fail("配网前蓝牙连接、授权或当前车辆会话已变化，已释放自动连接，未发送新的网络信息。")
                }
            }
            else -> Unit
        }
        return phase
    }

    @Synchronized
    fun cancel(reason: String) {
        if (terminal) return
        token++
        phase = NiuSetupBlePhase.CANCELLED
        message = reason.ifBlank { "已取消，未发送网络信息。" }
    }

    private fun fail(reason: String): NiuSetupBlePhase {
        token++
        phase = NiuSetupBlePhase.FAILED
        message = reason
        return phase
    }
}

/** Pure fail-closed check for a READY link after it has been detached from the dialog UI. */
internal fun niuSetupReadyStillValid(
    guardValid: Boolean,
    liveContextMatches: Boolean,
    authorized: Boolean,
    projectionBound: Boolean,
): Boolean = guardValid && liveContextMatches && authorized && projectionBound

/** Real Android connector that reuses the existing controller, authorization host and Kqi adapter. */
internal class NiuSetupBleLink(
    context: Context,
    diagnostics: NiuBleDiagnosticLog,
    stillValid: (() -> Boolean)?,
    onPhase: ((NiuSetupBlePhase, String) -> Unit)?,
) {
    private val main = Handler(Looper.getMainLooper())
    private val appContext = context.applicationContext
    private val controller = NiuBleController(appContext, diagnostics)
    private val liveHost = NiuLiveAuthorizationHost(dispatch = { block -> main.post(block) })
    // No image handoff is wired here: setup must not start Bluetooth image business.
    private val factory = NiuKqiAuthorizedSdkFactory(
        host = object : NiuKqiAuthHost {
            override val networkController: NiuBleController = controller
            override fun authenticate(
                credentials: NiuKqiCredentials,
                generation: Long,
                callback: (NiuKqiAuthResult) -> Unit,
            ): Boolean = controller.authenticateWithKqi(credentials, generation, callback)
        },
        capabilityProvider = NiuKqiCapabilityProvider { NiuAuthorizedSdkCapabilities() },
        windEnabled = false,
    )
    var onReady: (() -> Unit)? = null
    private var uiValid: (() -> Boolean)? = stillValid
    private var uiPhase: ((NiuSetupBlePhase, String) -> Unit)? = onPhase
    private var serviceGuard: (() -> Boolean)? = null
    private var detached = false
    private var readyContext: NiuLiveConnectionContext? = null
    private var session: NiuSetupBleSession? = null
    private var startedAt = 0L
    private var boundCredentials: NiuKqiCredentials? = null
    private var authStartIssue: String? = null
    private var sawConnecting = false
    private var released = false
    private var lastPhase: NiuSetupBlePhase? = null
    private var lastMessage = ""

    val isReleased: Boolean get() = released

    /**
     * Drops every dialog/form/Activity callback and keeps only the service guard plus the
     * internal BLE context, credential, preset and authorization checks.
     */
    fun detachUi(serviceGuard: () -> Boolean) {
        if (released) return
        uiValid = null
        uiPhase = null
        onReady = null
        this.serviceGuard = serviceGuard
        detached = true
    }

    private fun contextStillValidNow(): Boolean {
        if (!detached) return uiValid?.invoke() == true
        val baseline = readyContext ?: return false
        val live = controller.liveConnectionContext() ?: return false
        val auth = liveHost.state
        return niuSetupReadyStillValid(
            guardValid = serviceGuard?.invoke() == true,
            liveContextMatches = live.sameAs(baseline),
            authorized = auth.authorized,
            projectionBound = auth.projection == NiuLiveCapabilityState.BOUND &&
                auth.context?.sameAs(baseline) == true,
        )
    }

    private val ticker = object : Runnable {
        override fun run() {
            if (!released) tick()
        }
    }

    fun begin(address: String, digest: String): Boolean {
        if (session != null || released) return false
        val currentCredentials = NiuKqiCredentialVault.current()
        if (currentCredentials == null || niuSetupBleAddress(currentCredentials) != address ||
            niuBleDeviceDigest(address) != digest) {
            report(NiuSetupBlePhase.FAILED, NiuSetupBleReadiness.Mismatch.message)
            return false
        }
        boundCredentials = currentCredentials
        if (!NiuAuthorizedSdkRegistry.install(factory)) {
            report(NiuSetupBlePhase.FAILED, "已有其他蓝牙连接或授权会话正在进行，未覆盖；请先等待完成或断开后重试。")
            return false
        }
        liveHost.onStateChanged = onState@{ state ->
            if (released) return@onState
            val context = state.context
            if (state.authorized && context != null) {
                controller.publishLiveAuthorizationBinding(
                    NiuBleLiveAuthorizationBinding(
                        generation = context.generation,
                        projection = state.projection == NiuLiveCapabilityState.BOUND,
                        image = false,
                        navigation = state.navigation == NiuLiveCapabilityState.BOUND,
                    ),
                )
            } else {
                controller.clearLiveAuthorizationBinding()
            }
        }
        val active = NiuSetupBleSession(
            address = address,
            digest = digest,
            requestNotify = { controller.startNotifications() },
            requestAuthorize = {
                val binding = controller.liveConnectionContext()
                if (binding == null || !binding.peer.equals(address, ignoreCase = true)) {
                    authStartIssue = "蓝牙连接、代次或通知状态已变化，未启动车辆授权，未发送网络信息。"
                } else {
                    liveHost.start(binding)
                }
            },
        )
        session = active
        startedAt = SystemClock.elapsedRealtime()
        if (!active.begin(startedAt)) return false
        report(active.phase, active.message)
        main.post { if (!released) controller.connect(address) }
        main.postDelayed(ticker, 150L)
        return true
    }

    fun cancel(reason: String) {
        if (released) return
        released = true
        main.removeCallbacks(ticker)
        session?.cancel(reason)
        val message = session?.message?.ifBlank { reason } ?: reason
        report(NiuSetupBlePhase.CANCELLED, message)
        releaseResources()
    }

    private fun releaseResources() {
        onReady = null
        liveHost.onStateChanged = null
        liveHost.dispose()
        controller.release()
        NiuAuthorizedSdkRegistry.uninstall(factory)
        uiValid = null
        uiPhase = null
        serviceGuard = null
        readyContext = null
        boundCredentials = null
    }

    private fun tick() {
        if (released) return
        val active = session ?: return
        if (active.terminal) return
        val now = SystemClock.elapsedRealtime()
        if (!contextStillValidNow()) {
            finish(active, NiuSetupBlePhase.CANCELLED, if (detached) {
                "账号、预设、授权、车辆或蓝牙连接已变化，已释放自动连接，未发送新的网络信息。"
            } else {
                "车型、连接方式或配网页已变化，已取消自动连接，未发送网络信息。"
            })
            return
        }
        val presets = NiuBlePresets.selected(appContext)?.digest
        val credentials = NiuKqiCredentialVault.current()
        val stillSelected = presets == active.digest && credentials != null &&
            credentials === boundCredentials &&
            credentials.matchesPeer(active.address) &&
            niuSetupBleAddress(credentials) == active.address
        val current = controller.state.value
        val liveContext = controller.liveConnectionContext()
        liveHost.onObservedConnection(liveContext)
        liveHost.tick(250L)
        val authNow = liveHost.state
        if (current.connectingAddress != null) sawConnecting = true
        val connected = current.connectedAddress?.equals(active.address, ignoreCase = true) == true
        val failed = !connected && current.connectingAddress == null &&
            (current.phase == NiuBleConnectionPhase.ERROR || current.phase == NiuBleConnectionPhase.DISCONNECTED) &&
            (sawConnecting || now - startedAt > 1500L)
        val baseline = readyContext
        val authContext = authNow.context
        val authContextMatches = liveContext != null && authContext != null &&
            liveContext.sameAs(authContext) &&
            (baseline == null || liveContext.sameAs(baseline))
        val authAuthorized = authNow.authorized && authContextMatches
        val authFatal = authNow.status in fatalStatuses || !stillSelected
        val next = active.poll(
            now = now,
            stillSelected = stillSelected && contextStillValidNow(),
            connectedAddress = current.connectedAddress,
            rolesReady = current.gattRoles != null,
            protocolMatched = niuBlePrimaryCompleteMatch(current.protocolMatches, current.detectedProtocolVersion) != null,
            notifyListening = current.notify.listening,
            notifyFailed = current.notify.phase == NiuBleNotifyPhase.ERROR ||
                current.notify.phase == NiuBleNotifyPhase.TIMEOUT,
            connectionFailed = failed,
            authAuthorized = authAuthorized,
            projectionBound = authAuthorized && authNow.projection == NiuLiveCapabilityState.BOUND,
            authFatal = authFatal || authStartIssue != null,
            authMessage = authStartIssue ?: when (authNow.status) {
                NiuLiveAuthorizationStatus.NO_SDK -> "未载入可用车辆凭据或厂家适配器不可用，未发送网络信息。"
                NiuLiveAuthorizationStatus.DENIED -> "车辆明确拒绝授权，未发送网络信息。"
                NiuLiveAuthorizationStatus.TIMED_OUT -> "车辆授权超时，未发送网络信息。"
                NiuLiveAuthorizationStatus.RETRY_EXHAUSTED -> "车辆授权重试耗尽，未发送网络信息。"
                NiuLiveAuthorizationStatus.DISCONNECTED -> "蓝牙连接已断开，授权已失效，未发送网络信息。"
                else -> authNow.reason.ifBlank { authNow.status.text + "，未发送网络信息。" }
            },
            onReady = {
                val callback = onReady
                onReady = null
                readyContext = liveContext
                if (!released && !detached && uiValid?.invoke() == true) {
                    callback?.invoke()
                } else if (!detached) {
                    active.cancel("页面或车辆已变化，已取消，未发送网络信息。")
                }
            },
        )
        if (next != lastPhase || active.message != lastMessage) report(next, active.message)
        if (next == NiuSetupBlePhase.FAILED || next == NiuSetupBlePhase.CANCELLED) {
            finish(active, next, active.message)
            return
        }
        // READY keeps the link alive (slower tick) until the dialog or service releases it.
        main.postDelayed(ticker, if (next == NiuSetupBlePhase.READY) 500L else 200L)
    }

    private fun finish(active: NiuSetupBleSession, phase: NiuSetupBlePhase, message: String) {
        if (released) return
        active.cancel(message)
        released = true
        main.removeCallbacks(ticker)
        report(phase, message)
        releaseResources()
    }

    private fun report(phase: NiuSetupBlePhase, message: String) {
        lastPhase = phase
        lastMessage = message
        uiPhase?.invoke(phase, message)
    }

    private val fatalStatuses = setOf(
        NiuLiveAuthorizationStatus.NO_SDK,
        NiuLiveAuthorizationStatus.BLOCKED,
        NiuLiveAuthorizationStatus.DENIED,
        NiuLiveAuthorizationStatus.TIMED_OUT,
        NiuLiveAuthorizationStatus.RETRY_EXHAUSTED,
        NiuLiveAuthorizationStatus.CANCELLED,
        NiuLiveAuthorizationStatus.EXPIRED,
        NiuLiveAuthorizationStatus.DISCONNECTED,
        NiuLiveAuthorizationStatus.UNAVAILABLE,
    )
}

/** Read-only summary for the already-authorized setup session; never writes network config. */
internal fun niuVehicleNetworkStatusSummary(
    phase: NiuProjectionSessionState?,
    info: NiuVehicleProjectionInfo?,
    busy: Boolean,
    setupSupported: Boolean,
): String = when {
    busy || phase == NiuProjectionSessionState.BUSY ->
        "车端状态：车辆导航或投屏忙，暂不可查询/切换；请先在车端或本机断开当前连接，未发送网络信息。"
    !setupSupported ->
        "车端状态：当前车辆或连接方式不支持该配网操作（仅可查询状态），未发送网络信息。"
    phase == NiuProjectionSessionState.NETWORK_FAILED ->
        "车端状态：仪表上次入网失败，请检查热点名称与密码；未发送网络信息。"
    info != null && info.hotspotState == NiuVehicleHotspotState.CONNECTED && info.tcpReady ->
        "车端状态：已入网且 TCP 就绪，仪表 IP ${info.serverAddress}。如需切换网络，请先在仪表端断开当前网络；不支持强切。"
    info != null && info.hotspotState == NiuVehicleHotspotState.CONNECTED ->
        "车端状态：已入网，等待 TCP 服务就绪；如需切换网络，请先在仪表端断开当前网络；不支持强切。"
    phase == NiuProjectionSessionState.WAITING_NETWORK ->
        "车端状态：仪表当前未入网或正在入网，可发送本次配置；本机历史列表只是手机保存，不代表车端列表。"
    phase == NiuProjectionSessionState.WAITING_TCP ->
        "车端状态：已入网，等待 TCP 服务就绪；未发送网络信息。"
    else ->
        "车端状态：空闲或未入网，可发送本次配置；本机历史列表只是手机保存，无法读取或替换车端已保存网络。"
}
