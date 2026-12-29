package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuU3CitiTest {
    private val model = InstrumentModel.NIU_U3_CITI_2026

    @Test fun distinctPresetAndDirectRoute() {
        val settings = NiuSettings.defaultFor(model)
        assertTrue(model in niuQuickSetupWifiModels)
        assertEquals(2026, model.niuModelYear)
        assertEquals(model, niuShareModelFor(requireNotNull(niuShareModelKey(model))))
        assertEquals("u3Citi", niuShareModelKey(model))
        assertEquals(480 to 192, settings.width to settings.height)
        assertEquals(OutputDisplayArea(), niuDefaultDisplayArea(model, 480, 192))
        assertTrue(settings.wifiDirect)
        assertFalse(settings.p2pTransmitActive)
        assertFalse(settings.dashboardHotspotCompatActive)
        assertEquals(NiuPacketFormat.COUNTDOWN, settings.packetFormat)
        assertTrue(settings.copy(connectionMode = NiuConnectionMode.DASHBOARD_WIFI).forBuiltinSelection(model).wifiDirect)
        val pro = InstrumentModel.NIU_U3_2026
        assertFalse(NiuSettings.defaultFor(pro).wifiDirect)
        assertNotEquals(niuDisplayAreaKey(pro, NiuSettings.defaultFor(pro)), niuDisplayAreaKey(model, settings))
    }

    @Test fun scanShowsNiuPeersWithoutRequiringShowAll() {
        assertTrue(model.matchesP2p("DIRECT-NIU-123ABC", false))
        assertTrue(model.matchesP2p("DIRECT-xy-NIU-123ABC", false))
        assertTrue(model.matchesP2p("NIU Link ABCD", false))
        assertFalse(model.matchesP2p("DIRECT-xy-printer", false))
        assertTrue(model.matchesP2p("DIRECT-xy-printer", true))
    }

    @Test fun requireSkuAndMatchingCapabilities() {
        fun advice(sku: String, direct: Boolean = true, panel: String = "480×192") =
            NiuProjectionRecommendation.suggest("测试车 · $sku · SN …TEST", panel,
                mapOf("wifi_navigation" to true, "p2p_navigation" to direct))
        for (sku in listOf("U3 Citi", "小牛 U3 2026款 Citi", "U3-Citi 2026")) {
            assertEquals(model, advice(sku).model)
            assertEquals(NiuConnectionMode.WIFI_DIRECT_P2P, advice(sku).preferredMode)
        }
        assertNull(advice("U3 Citi", direct = false).model)
        assertNull(advice("U3 Citi", panel = "800×480").model)
        assertNull(advice("U3 CitiPlus").model)
        assertEquals(InstrumentModel.NIU_U3_2026, advice("U3 Pro").model)
    }

    @Test fun v21DirectSetupAndReply() {
        val request = NiuHotspot20.openU3CitiDirect()
        assertEquals(21, request.protocolVersion)
        assertArrayEquals(NiuKqiCrypto.hexToBytes("5aa50015133c333334393f333334343d3333333e333333f096"), request.frame)
        assertNull(request.receive(NiuKqiCrypto.hexToBytes("5aa50004")))
        assertArrayEquals(byteArrayOf(1), request.receive(NiuKqiCrypto.hexToBytes("9333c996")))
        assertEquals(NiuHotspotResult.Success, request.result)
        val broken = NiuHotspot20.openU3CitiDirect()
        broken.receive(NiuKqiCrypto.hexToBytes("5aa5000493330096"))
        assertEquals(NiuHotspotResult.Rejected, broken.result)
    }
}
