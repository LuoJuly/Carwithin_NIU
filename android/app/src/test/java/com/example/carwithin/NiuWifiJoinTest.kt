package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuWifiJoinTest {
    @Test fun exampleIsEditableButNeverAnActualNetwork() {
        val ap = niuJoinKey(InstrumentModel.NIU_NXT_HYPER, NiuConnectionMode.DASHBOARD_WIFI)!!
        val lan = niuJoinKey(InstrumentModel.NIU_NXT_HYPER, NiuConnectionMode.CONFIGURED_NETWORK)!!
        assertEquals("NIU Link+ XXXXXX", niuSuggestedSsid(ap, null, false))
        assertEquals("", niuSuggestedSsid(ap, null, true))
        assertEquals("", niuSuggestedSsid(lan, null, false))
        assertEquals("existing", niuSuggestedSsid(ap, "existing", false))
        assertEquals("NIU Link+ 123ABC", niuSuggestedSsid(ap, null, false, "\"NIU Link+ 123ABC\""))
        assertEquals(NIU_SSID_EXAMPLE, niuSuggestedSsid(ap, null, false, "home"))
        assertEquals("saved", niuSuggestedSsid(ap, "saved", false, "NIU Link+ 123ABC"))
        assertEquals("", niuSuggestedSsid(ap, null, true, "NIU Link+ 123ABC"))
        assertEquals("", niuSuggestedSsid(lan, null, false, "NIU Link+ 123ABC"))
        assertFalse(NiuJoinProfile(NIU_SSID_EXAMPLE, "").valid())
        assertTrue(NiuJoinProfile("NIU Link+ 123ABC", "").valid())
    }

    @Test fun profilesStaySeparate() {
        val model = InstrumentModel.NIU_NXT_HYPER
        val ap = niuJoinKey(model, NiuConnectionMode.DASHBOARD_WIFI)
        assertNotNull(ap)
        assertNotEquals(ap, niuJoinKey(model, NiuConnectionMode.CONFIGURED_NETWORK))
        assertNotEquals(ap, niuJoinKey(InstrumentModel.NIU_NXT_MASTER_2025, NiuConnectionMode.DASHBOARD_WIFI))
        assertNull(niuJoinKey(model, NiuConnectionMode.PHONE_HOTSPOT))
        assertNull(niuJoinKey(model, NiuConnectionMode.WIFI_DIRECT_P2P))
    }

    @Test fun networkInputLimits() {
        assertFalse(NiuJoinProfile("", "").valid())
        assertFalse(NiuJoinProfile("车".repeat(11), "").valid())
        assertTrue(NiuJoinProfile("车".repeat(10), "").valid())
        assertTrue(NiuJoinProfile("a".repeat(32), "x".repeat(63)).valid())
        assertFalse(NiuJoinProfile("ap", "x".repeat(64)).valid())
        assertFalse(NiuJoinProfile("ap", "x".repeat(7)).valid())
        assertFalse(NiuJoinProfile("ap", "x".repeat(8) + "\n").valid())
        assertFalse(NiuJoinProfile("ap", "do-not-log").toString().contains("do-not-log"))
    }

    @Test fun dashboardPresetSourceAndAutoJoinFailClosed() {
        val bound = NiuJoinProfile("NIU Link+ 123456", "test-only")
        assertEquals(NiuDashboardJoinStatus.NONE, niuDashboardJoinInfo(null).status)
        assertEquals(NiuDashboardJoinStatus.NONE, niuDashboardJoinInfo(NiuJoinProfile(NIU_SSID_EXAMPLE, "test-only")).status)
        val open = niuDashboardJoinInfo(NiuJoinProfile("NIU Link+ 123456", ""))
        assertEquals(NiuDashboardJoinStatus.MISSING_PASSWORD, open.status)
        assertEquals("NIU Link+ 123456", open.ssid)
        val ready = niuDashboardJoinInfo(bound)
        assertEquals(NiuDashboardJoinStatus.READY, ready.status)
        assertEquals("NIU Link+ 123456", ready.ssid)
        assertFalse(ready.toString().contains("test-only"))
        assertSame(bound, niuDashboardJoinProfileForAutoJoin("NIU Link+ 123456", bound))
        assertNull(niuDashboardJoinProfileForAutoJoin("other", bound))
        assertNull(niuDashboardJoinProfileForAutoJoin("NIU Link+ 123456", NiuJoinProfile("NIU Link+ 123456", "")))
        assertNull(niuDashboardJoinProfileForAutoJoin(NIU_SSID_EXAMPLE, NiuJoinProfile(NIU_SSID_EXAMPLE, "test-only")))
        fun allowed(
            requested: Boolean = true, current: String = bound.name, boundSsid: String = bound.name,
            preset: NiuJoinProfile? = bound, requestConfirmed: Boolean = true, tcpReady: Boolean = true,
            live: Boolean = true,
        ) = niuDashboardAutoJoinAllowed(
            requested, bound.name, current, boundSsid, preset, requestConfirmed, tcpReady, live,
        )
        assertTrue(allowed())
        assertFalse(allowed(requested = false))
        assertFalse(allowed(requestConfirmed = false))
        assertFalse(allowed(tcpReady = false))
        assertFalse(allowed(live = false))
        assertFalse(allowed(current = "other"))
        assertFalse(allowed(boundSsid = "other"))
        assertFalse(allowed(preset = null))
        assertFalse(allowed(preset = NiuJoinProfile(bound.name, "")))
        assertFalse(allowed(preset = NiuJoinProfile(NIU_SSID_EXAMPLE, "test-only")))
    }

    @Test fun joinLocalIpv4RejectsUnusableAddresses() {
        for (valid in listOf("192.168.1.20", "10.0.0.2", "172.20.10.2")) assertTrue(valid, niuJoinLocalIpv4Valid(valid))
        for (bad in listOf(null, "", "192.168.1", "192.168.1.256", "192.168.01.2", "abc", "0.0.0.0", "0.1.2.3",
            "127.0.0.1", "169.254.1.1", "224.0.0.1", "255.255.255.255")) {
            assertFalse(bad.toString(), niuJoinLocalIpv4Valid(bad))
        }
    }

    @Test fun modelTitlesIncludeVerifiedScreens() {
        assertEquals("小牛 FX Pro 2025 5 寸（实验）", InstrumentModel.NIU_FX_PRO_2025.title)
        assertEquals("小牛 NX 风速 2025 4.3 寸", NiuPhotoModel.WIND.title)
        assertEquals("小牛 NXT Play 2024 5 寸", NiuPhotoModel.PLAY.title)
    }

    private class Vehicle : NiuAuthorizedVehicleProjectionSession, NiuAuthorizedNetworkSetup {
        var id = 42L
        var ready = true
        override val setupVehicleName = "test"
        override fun generation() = id
        override fun isReady() = ready
        override fun supportsSetup(mode: NiuConnectionMode) = true
        var reads = 0
        var duringRead: () -> NiuVehicleProjectionInfo? = { null }
        override fun queryProjectionInfo(timeoutMillis: Long): NiuVehicleProjectionInfo? {
            reads++
            return duringRead()
        }
        override fun stop() { ready = false }
        override fun submitNetwork(request: NiuNetworkRequest, generation: Long, timeoutMillis: Long) =
            NiuNetworkReply.Rejected
        fun attempt(mode: NiuConnectionMode) = NiuNetworkSetupAttempt(
            this, mode, InstrumentModel.NIU_NXT_HYPER, this)
    }

    private val profile = NiuJoinProfile("lab", "test-only")

    private class Business(override val supportsVehicleNetwork: Boolean?) : NiuHotspotBusiness {
        override val vehicleName = "fixture"
        override var generation = 42L
        var idle = true
        var onWrite = {}
        val events = mutableListOf<String>()
        override fun authorized() = true
        override fun navigationIdle() = idle
        override fun startHotConfig(profile: NiuJoinProfile, type: Int, generation: Long, timeoutMs: Long): NiuNetworkReply {
            events.add("phone$type")
            onWrite()
            return NiuNetworkReply.Accepted
        }
        override fun startVehicleNetwork(profile: NiuJoinProfile, generation: Long, timeoutMs: Long): NiuNetworkReply {
            events.add("vehicle")
            onWrite()
            return NiuNetworkReply.Accepted
        }
        private fun status() = NiuAuthorizedProjectionStatusReply(generation, NiuProjectionNavigationReply.ALLOWED_IDLE,
            """{"db_wifi_projection_info":{"tcpServreIP":"10.1.2.3","tcpServerStatus":2,"hotspotConnectionStatus":3}}""".encodeToByteArray())
        override fun readHotspotStatus(generation: Long, timeoutMs: Long) = status().also { events.add("readHotspot") }
        override fun readTcpStatus(type: Int, generation: Long, timeoutMs: Long) = status().also { events.add("readTcp$type") }
    }

    @Test fun eachHotspotRouteWritesOnceThenOnlyReads() {
        for (flag in listOf(false, true)) {
            val link = Business(flag)
            val adapter = NiuHotspotAdapter(link)
            val session = NiuProjectionSessionCoordinator(adapter, 42)
            val attempt = NiuNetworkSetupAttempt(session, NiuConnectionMode.PHONE_HOTSPOT,
                InstrumentModel.NIU_FX_PRO_2025, requireNotNull(session.networkSetup))
            val request = requireNotNull(attempt.request(session, profile))
            assertTrue(attempt.accept(session, adapter.submitNetwork(request, 42, 5000)))
            assertNull(attempt.request(session, profile))
            repeat(2) { assertTrue(session.queryProjectionInfo(1500)?.tcpReady == true) }
            assertEquals(if (flag) listOf("vehicle", "readHotspot", "readHotspot")
                else listOf("phone1", "readTcp1", "readTcp1"), link.events)
            adapter.stop()
            assertNull(session.queryProjectionInfo(1500))
        }
    }

    @Test fun staleBusyAndUnknownSessionsNeverGrantSetup() {
        val link = Business(false)
        val adapter = NiuHotspotAdapter(link)
        val request = NiuNetworkRequest.JoinPhoneHotspot(profile)
        assertFalse(NiuHotspotAdapter(Business(null)).supportsSetup(NiuConnectionMode.PHONE_HOTSPOT))
        assertFalse(adapter.supportsSetup(NiuConnectionMode.CONFIGURED_NETWORK))
        assertEquals(NiuNetworkReply.Rejected, adapter.submitNetwork(request, 41, 5000))
        link.idle = false
        assertEquals(NiuNetworkReply.Rejected, adapter.submitNetwork(request, 42, 5000))
        assertTrue(link.events.isEmpty())
        link.idle = true
        link.onWrite = { link.generation = 43L }
        assertEquals(NiuNetworkReply.Rejected, adapter.submitNetwork(request, 42, 5000))
        assertNull(adapter.requestProjectionStatus(1500))
        assertEquals(listOf("phone1"), link.events)
    }

    @Test fun setupIsSingleUseAndModeSpecific() {
        val vehicle = Vehicle()
        for (mode in NiuConnectionMode.entries) {
            val attempt = vehicle.attempt(mode)
            assertFalse(attempt.accept(vehicle, NiuNetworkReply.Accepted))
            assertNull(attempt.request(Vehicle(), profile))
            when (mode) {
                NiuConnectionMode.DASHBOARD_WIFI -> {
                    assertNull(attempt.request(vehicle, profile))
                    assertSame(NiuNetworkRequest.PrepareDashboard, attempt.request(vehicle, null))
                    assertTrue(attempt.accept(vehicle, NiuNetworkReply.DashboardReady(profile)))
                }
                NiuConnectionMode.WIFI_DIRECT_P2P -> {
                    assertNull(attempt.request(vehicle, null))
                    assertNull(attempt.request(vehicle, profile))
                    continue
                }
                else -> {
                    assertNull(attempt.request(vehicle, NiuJoinProfile("ap", "")))
                    val request = attempt.request(vehicle, profile)
                    if (mode == NiuConnectionMode.PHONE_HOTSPOT)
                        assertTrue(request is NiuNetworkRequest.JoinPhoneHotspot)
                    else assertTrue(request is NiuNetworkRequest.JoinConfiguredNetwork)
                    assertTrue(attempt.accept(vehicle, NiuNetworkReply.Accepted))
                }
            }
            assertTrue(attempt.accepted)
            assertNull(attempt.request(vehicle, profile))
            assertFalse(attempt.accept(vehicle, NiuNetworkReply.Accepted))
        }
    }

    @Test fun readOnlyPreflightIsSingleUseAndOnlyForTheCurrentSession() {
        for (reply in listOf(NiuNetworkReply.Observing, NiuNetworkReply.Reusing)) {
            val vehicle = Vehicle()
            for (mode in listOf(NiuConnectionMode.PHONE_HOTSPOT, NiuConnectionMode.CONFIGURED_NETWORK)) {
                val attempt = vehicle.attempt(mode)
                assertNotNull(attempt.request(vehicle, profile))
                assertTrue(attempt.accept(vehicle, reply))
                assertFalse(attempt.accept(vehicle, reply))
                assertNull(attempt.request(vehicle, profile))
            }
            val stale = vehicle.attempt(NiuConnectionMode.PHONE_HOTSPOT)
            assertNotNull(stale.request(vehicle, profile))
            vehicle.id++
            assertFalse(stale.accept(vehicle, reply))
        }
    }

    @Test fun staleOrRejectedSetupCannotSucceed() {
        val vehicle = Vehicle()
        val stale = vehicle.attempt(NiuConnectionMode.CONFIGURED_NETWORK)
        assertNotNull(stale.request(vehicle, profile))
        vehicle.id++
        assertFalse(stale.accept(vehicle, NiuNetworkReply.Accepted))
        assertFalse(stale.accepted)
        val refused = vehicle.attempt(NiuConnectionMode.PHONE_HOTSPOT)
        assertNotNull(refused.request(vehicle, profile))
        assertFalse(refused.accept(vehicle, NiuNetworkReply.Rejected))
        assertFalse(refused.accept(vehicle, NiuNetworkReply.Accepted))
        val ap = vehicle.attempt(NiuConnectionMode.DASHBOARD_WIFI)
        assertNotNull(ap.request(vehicle, null))
        assertFalse(ap.accept(vehicle, NiuNetworkReply.DashboardReady(NiuJoinProfile("open", ""))))
        val stopped = vehicle.attempt(NiuConnectionMode.PHONE_HOTSPOT)
        vehicle.stop()
        assertNull(stopped.request(vehicle, profile))
    }

    @Test fun automaticLookupWaitsForTcpAndDropsStaleReplies() {
        val vehicle = Vehicle()
        var elapsed = 0L
        val ready = NiuVehicleProjectionInfo(NiuIpv4.parse("192.168.11.9"), NiuVehicleHotspotState.CONNECTED, true)
        fun lookup(automatic: Boolean) = pollNiuProjectionStatus(vehicle, 42L, automatic, 10_000,
            active = { true }, elapsed = { elapsed }, pause = { elapsed += it })
        vehicle.duringRead = { if (vehicle.reads == 3) ready else ready.copy(tcpReady = false) }
        assertEquals(ready, lookup(true))
        assertEquals(3, vehicle.reads)
        vehicle.duringRead = { null }
        assertNull(lookup(false))
        assertEquals(4, vehicle.reads)
        vehicle.duringRead = { vehicle.id++; ready }
        assertNull(lookup(true))
        assertEquals(5, vehicle.reads)
    }
}
