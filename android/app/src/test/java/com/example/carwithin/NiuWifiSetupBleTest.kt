package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuWifiSetupBleTest {
    private val credentials = NiuKqiCredentials(
        bleMac = "aa:bb:cc:dd:ee:ff",
        blePassword = "test-only",
        protocolVersion = 20,
    )
    private val address = "AA:BB:CC:DD:EE:FF"
    private val digest = niuBleDeviceDigest(address)

    private fun readiness(
        creds: NiuKqiCredentials? = credentials,
        selected: String? = digest,
        permission: Boolean = true,
        bluetooth: Boolean = true,
        otherSession: Boolean = false,
    ) = niuSetupBleReadiness(creds, selected, permission, bluetooth, otherSession)

    @Test fun targetUsesOnlySavedSelectedCredentialAddress() {
        assertEquals(address, niuSetupBleAddress(credentials))
        assertTrue(readiness() is NiuSetupBleReadiness.Ready)
        assertTrue(readiness(creds = null) is NiuSetupBleReadiness.NeedLogin)
        assertTrue(readiness(creds = credentials.copy(blePassword = "")) is NiuSetupBleReadiness.NeedLogin)
        assertTrue(readiness(selected = null) is NiuSetupBleReadiness.NeedDevice)
        assertTrue(readiness(selected = niuBleDeviceDigest("11:22:33:44:55:66")) is NiuSetupBleReadiness.Mismatch)
        assertTrue(readiness(permission = false) is NiuSetupBleReadiness.NeedPermission)
        assertTrue(readiness(bluetooth = false) is NiuSetupBleReadiness.BluetoothOff)
        assertTrue(readiness(otherSession = true) is NiuSetupBleReadiness.Busy)
        assertEquals(address, (readiness() as NiuSetupBleReadiness.Ready).address)
    }

    private inner class Harness {
        var notifyCalls = 0
        var authorizeCalls = 0
        var session = NiuSetupBleSession(address, digest,
            requestNotify = { notifyCalls++ }, requestAuthorize = { authorizeCalls++ }, timeoutMs = 10_000L)
        var now = 0L
        var readyCalls = 0
        fun begin() = session.begin(now)
        fun poll(
            stillSelected: Boolean = true,
            connected: String? = null,
            roles: Boolean = false,
            protocol: Boolean = false,
            notifyListening: Boolean = false,
            notifyFailed: Boolean = false,
            connFailed: Boolean = false,
            authorized: Boolean = false,
            projectionBound: Boolean = false,
            authFatal: Boolean = false,
            authMessage: String = "",
        ) = session.poll(now, stillSelected, connected, roles, protocol, notifyListening, notifyFailed,
            connFailed, authorized, projectionBound, authFatal, authMessage) { readyCalls++ }
    }

    @Test fun autoConnectAdvancesOnceThroughNotifyAndAuthorizationToReady() {
        val h = Harness()
        assertTrue(h.begin())
        assertEquals(NiuSetupBlePhase.DISCOVERING, h.poll(connected = address))
        assertEquals(NiuSetupBlePhase.NOTIFYING, h.poll(connected = address, roles = true, protocol = true))
        assertEquals(1, h.notifyCalls)
        assertEquals(0, h.authorizeCalls)
        // Duplicate observation must not notify twice.
        h.poll(connected = address, roles = true, protocol = true)
        assertEquals(1, h.notifyCalls)
        assertEquals(NiuSetupBlePhase.AUTHORIZING, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true))
        assertEquals(1, h.authorizeCalls)
        assertEquals(NiuSetupBlePhase.AUTHORIZING, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true))
        assertEquals(0, h.readyCalls)
        assertEquals(NiuSetupBlePhase.READY, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(1, h.readyCalls)
        // Late/duplicate authorized callbacks must never deliver READY twice.
        assertEquals(NiuSetupBlePhase.READY, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(1, h.readyCalls)
        assertEquals(1, h.authorizeCalls)
        assertEquals(1, h.notifyCalls)
    }

    @Test fun unrelatedDeviceProtocolAndConnectionErrorsNeverReachAuthorization() {
        val wrong = Harness()
        wrong.begin()
        wrong.poll(connected = "11:22:33:44:55:66", roles = true, protocol = true)
        assertEquals(0, wrong.notifyCalls)
        val noProtocol = Harness()
        noProtocol.begin()
        assertEquals(NiuSetupBlePhase.FAILED,
            noProtocol.poll(connected = address, roles = true, protocol = false))
        assertFalse(noProtocol.session.message.contains(address))
        val failed = Harness()
        failed.begin()
        assertEquals(NiuSetupBlePhase.FAILED, failed.poll(connFailed = true))
        assertEquals(0, failed.notifyCalls)
    }

    @Test fun cancelChangeAndTimeoutPreventSendingAndIgnoreLateCallbacks() {
        val canceled = Harness()
        canceled.begin()
        canceled.poll(connected = address, roles = true, protocol = true, notifyListening = true)
        canceled.session.cancel("用户取消")
        assertEquals(NiuSetupBlePhase.CANCELLED, canceled.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(0, canceled.readyCalls)

        val changed = Harness()
        changed.begin()
        changed.poll(connected = address, roles = true, protocol = true)
        assertEquals(NiuSetupBlePhase.FAILED, changed.poll(stillSelected = false, connected = address,
            roles = true, protocol = true))
        assertTrue(changed.session.message.contains("未发送"))

        val timedOut = Harness()
        timedOut.begin()
        timedOut.now = 10_001L
        assertEquals(NiuSetupBlePhase.FAILED, timedOut.poll(connected = address))
        assertTrue(timedOut.session.message.contains("超时"))
        assertEquals(NiuSetupBlePhase.FAILED, timedOut.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(0, timedOut.notifyCalls)
        assertEquals(0, timedOut.readyCalls)
    }

    @Test fun authorizationFailureAndMissingCapabilityFailClosed() {
        val denied = Harness()
        denied.begin()
        denied.poll(connected = address, roles = true, protocol = true)
        assertEquals(NiuSetupBlePhase.AUTHORIZING, denied.poll(connected = address, roles = true,
            protocol = true, notifyListening = true))
        val phase = denied.poll(connected = address, roles = true, protocol = true, notifyListening = true,
            authFatal = true, authMessage = "车辆明确拒绝授权，未发送网络信息。")
        assertEquals(NiuSetupBlePhase.FAILED, phase)
        assertTrue(denied.session.message.contains("拒绝"))
        assertEquals(0, denied.readyCalls)

        val noCapability = Harness()
        noCapability.begin()
        noCapability.poll(connected = address, roles = true, protocol = true)
        noCapability.poll(connected = address, roles = true, protocol = true, notifyListening = true)
        assertEquals(NiuSetupBlePhase.FAILED, noCapability.poll(connected = address, roles = true,
            protocol = true, notifyListening = true, authorized = true, projectionBound = false))
        assertTrue(noCapability.session.message.contains("未提供"))
        assertEquals(0, noCapability.readyCalls)
    }

    @Test fun sessionRequiresExplicitBeginBeforeAnyCallback() {
        val h = Harness()
        assertEquals(NiuSetupBlePhase.IDLE, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(0, h.readyCalls)
        assertTrue(h.begin())
        assertFalse(h.begin())
    }

    @Test fun vehicleStatusSummaryIsReadOnlyAndDistinguishesLocalHistory() {
        val info = NiuVehicleProjectionInfo(
            NiuIpv4.parse("192.168.43.2")!!, NiuVehicleHotspotState.CONNECTED, true)
        val busy = niuVehicleNetworkStatusSummary(NiuProjectionSessionState.BUSY, info, true, true)
        assertTrue(busy.contains("忙"))
        assertTrue(busy.contains("断开"))
        val unsupported = niuVehicleNetworkStatusSummary(NiuProjectionSessionState.USABLE, info, false, false)
        assertTrue(unsupported.contains("不支持"))
        val connected = niuVehicleNetworkStatusSummary(NiuProjectionSessionState.USABLE, info, false, true)
        assertTrue(connected.contains("192.168.43.2"))
        assertTrue(connected.contains("不支持强切"))
        val idle = niuVehicleNetworkStatusSummary(NiuProjectionSessionState.WAITING_NETWORK, null, false, true)
        assertTrue(idle.contains("本机历史"))
        assertTrue(idle.contains("车端"))
        val waitingTcp = niuVehicleNetworkStatusSummary(NiuProjectionSessionState.WAITING_TCP,
            info.copy(tcpReady = false), false, true)
        assertTrue(waitingTcp.contains("TCP"))
    }

    @Test fun dashboardAutoLinkDoesNotRequireExternalProfileValidation() {
        assertTrue(niuSetupAutoLinkModeSupported(NiuConnectionMode.DASHBOARD_WIFI))
        assertTrue(niuSetupAutoLinkModeSupported(NiuConnectionMode.PHONE_HOTSPOT))
        assertTrue(niuSetupAutoLinkModeSupported(NiuConnectionMode.CONFIGURED_NETWORK))
        assertFalse(niuSetupAutoLinkModeSupported(NiuConnectionMode.WIFI_DIRECT_P2P))
        assertFalse(niuSetupNeedsExternalProfile(NiuConnectionMode.DASHBOARD_WIFI))
        assertTrue(niuSetupNeedsExternalProfile(NiuConnectionMode.PHONE_HOTSPOT))
        assertTrue(niuSetupNeedsExternalProfile(NiuConnectionMode.CONFIGURED_NETWORK))
        // Dashboard only requests the AP / joins the bound preset; it never sends a password.
        assertTrue(NiuJoinProfile("ap", "").valid())
    }

    @Test fun pendingConfirmationMustMatchInputTargetForegroundAndPermissions() {
        val draft = NiuSetupDraft("Hotspot", "test-only-pass", null, true, false)
        val ready = NiuSetupBleReadiness.Ready(address, digest)
        fun ok(
            pending: NiuSetupDraft? = draft,
            name: String = draft.name,
            password: String = draft.password,
            origin: String? = draft.presetOrigin,
            start: Boolean = draft.startAfterSetup,
            join: Boolean = draft.joinPreset,
            page: Boolean = true,
            resumed: Boolean = true,
            readiness: NiuSetupBleReadiness = ready,
            targetAddress: String = address,
            targetDigest: String = digest,
        ) = niuSetupDraftStillConfirmed(
            pending, name, password, origin, start, join, page, resumed, readiness, targetAddress, targetDigest,
        )
        assertTrue(ok())
        assertFalse(ok(pending = null))
        assertFalse(ok(name = "Other"))
        assertFalse(ok(password = "changed"))
        assertFalse(ok(origin = "preset"))
        assertFalse(ok(start = false))
        assertFalse(ok(join = true))
        assertFalse(ok(page = false))
        assertFalse(ok(resumed = false))
        assertFalse(ok(readiness = NiuSetupBleReadiness.NeedPermission))
        assertFalse(ok(readiness = NiuSetupBleReadiness.BluetoothOff))
        assertFalse(ok(readiness = NiuSetupBleReadiness.Busy))
        assertFalse(ok(readiness = NiuSetupBleReadiness.Mismatch))
        assertFalse(ok(targetAddress = "11:22:33:44:55:66"))
        assertFalse(ok(targetDigest = niuBleDeviceDigest("11:22:33:44:55:66")))
        assertFalse(draft.toString().contains("test-only-pass"))
    }

    private fun Harness.reachReady() {
        assertTrue(begin())
        poll(connected = address, roles = true, protocol = true)
        poll(connected = address, roles = true, protocol = true, notifyListening = true)
        assertEquals(NiuSetupBlePhase.READY, poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
    }

    @Test fun readyLinkStaysMonitoredWithoutRepeatingReadyAndIgnoresPreReadyTimeout() {
        val h = Harness()
        h.reachReady()
        assertEquals(1, h.readyCalls)
        h.now = 60_000L
        assertEquals(NiuSetupBlePhase.READY, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(1, h.readyCalls)
        // Context/auth loss after READY must revoke the retained session.
        for (loss in listOf(
            "disconnect" to { x: Harness -> x.poll(connected = null, roles = true, protocol = true,
                notifyListening = true, authorized = true, projectionBound = true) },
            "notify" to { x: Harness -> x.poll(connected = address, roles = true, protocol = true,
                notifyListening = false, authorized = true, projectionBound = true) },
            "authorized" to { x: Harness -> x.poll(connected = address, roles = true, protocol = true,
                notifyListening = true, authorized = false, projectionBound = true) },
            "projection" to { x: Harness -> x.poll(connected = address, roles = true, protocol = true,
                notifyListening = true, authorized = true, projectionBound = false) },
            "selection" to { x: Harness -> x.poll(stillSelected = false, connected = address, roles = true,
                protocol = true, notifyListening = true, authorized = true, projectionBound = true) },
        )) {
            val target = Harness()
            target.reachReady()
            assertEquals("loss=${loss.first}", NiuSetupBlePhase.FAILED, loss.second(target))
            assertEquals(1, target.readyCalls)
            // Late READY observations are inert after revocation.
            assertEquals(NiuSetupBlePhase.FAILED, target.poll(connected = address, roles = true, protocol = true,
                notifyListening = true, authorized = true, projectionBound = true))
            assertEquals(1, target.readyCalls)
        }
    }

    @Test fun readyLinkCanBeCancelledByServiceAndReleasesMessage() {
        val h = Harness()
        h.reachReady()
        h.session.cancel("本次配网与启动结束，已释放自动连接")
        assertEquals(NiuSetupBlePhase.CANCELLED, h.session.phase)
        assertTrue(h.session.message.contains("已释放"))
        assertEquals(NiuSetupBlePhase.CANCELLED, h.poll(connected = address, roles = true, protocol = true,
            notifyListening = true, authorized = true, projectionBound = true))
        assertEquals(1, h.readyCalls)
        assertTrue(h.session.terminal)
        // Second cancel is idempotent and keeps the first reason.
        h.session.cancel("重复释放")
        assertEquals(NiuSetupBlePhase.CANCELLED, h.session.phase)
        assertTrue(h.session.message.contains("已释放"))
    }

    @Test fun detachedReadyGuardRequiresEveryContextAndAuthorizationCheck() {
        assertTrue(niuSetupReadyStillValid(true, true, true, true))
        assertFalse(niuSetupReadyStillValid(false, true, true, true))
        assertFalse(niuSetupReadyStillValid(true, false, true, true))
        assertFalse(niuSetupReadyStillValid(true, true, false, true))
        assertFalse(niuSetupReadyStillValid(true, true, true, false))
    }
}
