package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuProjectionRecommendationTest {
    private val wifi = mapOf("wifi_navigation" to true, "p2p_navigation" to false)
    private val direct = wifi + ("p2p_navigation" to true)

    private fun suggest(sku: String, size: String?, flags: Map<String, Boolean> = wifi) =
        NiuProjectionRecommendation.suggest("测试车 · $sku · SN …TEST", size, flags)

    @Test fun configuredNetworkRequiresMatchingProfileAndExplicitCapability() {
        val shared = wifi + ("sup_conf_network" to true)
        val advice = suggest("NX Pro 2025", "800×480", shared)
        val model = requireNotNull(advice.model)
        assertEquals(NiuConnectionMode.CONFIGURED_NETWORK, advice.preferredMode)
        val settings = NiuProjectionRecommendation.settingsFor(model, NiuSettings.defaultFor(model), advice.preferredMode)
        assertEquals(NiuConnectionMode.CONFIGURED_NETWORK, settings.connectionMode)
        assertNull(suggest("NX Pro 2025", "800×260", shared).preferredMode)
        assertNull(suggest("NX Pro 2025", "800×480", wifi).preferredMode)
        assertNull(suggest("NX 2026 风速Pro", "800×480", shared + direct).preferredMode)
    }

    @Test fun fxTopUsesHotspotWithoutDirectOrBluetooth() {
        val advice = suggest("FX 顶配版 活力橙", "800×480")
        assertEquals(InstrumentModel.NIU_FX_PRO_2025, advice.model)
        assertEquals(advice, suggest("小牛 FX Pro 2025", "800×480"))
        val settings = NiuSettings.defaultFor(requireNotNull(advice.model))
        assertEquals(NiuConnectionMode.PHONE_HOTSPOT, settings.connectionMode)
        assertTrue(settings.heartbeatEnabled)
        assertEquals(3, settings.heartbeatIntervalSeconds)
        assertEquals(15, settings.heartbeatTimeoutSeconds)
        assertEquals(10, settings.fps)
        assertEquals(1, settings.fixedMbps)
        val options = settings.toStreamOptions()
        assertTrue(options.strictNavigation() && options.separateParameterSets() && options.sendParameterSetsOnChange())
        assertTrue(options.replyLogging())
        assertFalse(NiuSettings.defaultFor(InstrumentModel.NIU_NX_PRO_2025).toStreamOptions().sendParameterSetsOnChange())
        assertNull(suggest("FX Pro 2026", "800×480").model)
        assertNull(suggest("FX 顶配版", "800×336").model)
        assertNull(suggest("FX 顶配版", "800×480", direct).model)
    }

    @Test fun windProUsesDirectWithoutGeneralNavigationFlag() {
        val advice = suggest("NX 2026 风速Pro 冰川白", "800×480", direct)
        assertEquals(InstrumentModel.NIU_OS_FIVE, advice.model)
        assertEquals("Wi-Fi 直连（P2P）", advice.title)
        assertTrue(advice.preview!!.contains("800×480 · 60 FPS · 6 Mbps"))
        assertEquals(advice, suggest("NX 风速 Pro 2026", "800×480", direct))
    }

    @Test fun modifiedVehicleAndUnrecognizedModelsKeepManualPreset() {
        val advice = suggest("U MAX 动力版", null, wifi + ("bluetooth_navigation" to true))
        assertEquals("仪表 Wi-Fi", advice.title)
        assertNull(advice.model)
        assertNull(NiuProjectionRecommendation.suggest("NX Pro 2025 · U MAX · SN …TEST", "800×480", wifi).model)
        assertNull(NiuProjectionRecommendation.suggest("NX 2026 风速Pro · SN …TEST", "800×480", direct).model)
        assertNull(suggest("NX 2026 风速", "800×480", direct).model)
        assertNull(suggest("NX Pro", "800×480").model)
        assertNull(suggest("NXT Hyper 2027", "800×260").model)
    }

    @Test fun explicitPresetsUseExistingDefaults() {
        val old = suggest("NX Pro 2025", "800×480")
        assertEquals(InstrumentModel.NIU_NX_PRO_2025, old.model)
        assertTrue(old.preview!!.contains("20 FPS · 2 Mbps"))
        assertEquals(InstrumentModel.NIU_NXT_HYPER, suggest("NXT Hyper", null).model)
        assertEquals(InstrumentModel.NIU_NXT_MASTER_2025, suggest("NXT 2025 大师版", "800×336").model)
        assertEquals(InstrumentModel.NIU_NXT_MASTER_2025, suggest("NXT Ultra", "800×336").model)
        assertEquals(InstrumentModel.NIU_U3_2026, suggest("U3 Pro 2026", "480×192").model)
    }

    @Test fun applyRestoresModelRouteButPreservesSavedAddressesAndControls() {
        val model = InstrumentModel.NIU_OS_FIVE
        val current = NiuSettings.defaultFor(model).copy(
            connectionMode = NiuConnectionMode.PHONE_HOTSPOT, hotspotIpOverride = "192.168.50.2",
            configuredIpOverride = "192.168.60.2", ipOverride = "192.168.1.2",
            wheelZoomEnabled = true, fps = NIU_DYNAMIC_FPS, fixedMbps = 3,
        )
        val next = NiuProjectionRecommendation.settingsFor(model, current)
        assertEquals(NiuConnectionMode.WIFI_DIRECT_P2P, next.connectionMode)
        assertEquals(current.ipOverride, next.ipOverride)
        assertEquals(current.hotspotIpOverride, next.hotspotIpOverride)
        assertEquals(current.configuredIpOverride, next.configuredIpOverride)
        assertTrue(next.wheelZoomEnabled && next.dynamicFps)
        assertEquals(6, next.fixedMbps)
        val old = NiuProjectionRecommendation.settingsFor(InstrumentModel.NIU_NX_PRO_2025, current)
        assertEquals(NiuConnectionMode.DASHBOARD_WIFI, old.connectionMode)
        assertEquals(20, old.fps)
    }

    @Test fun conflictingOrMissingCapabilitiesCannotChangeSettings() {
        assertNull(suggest("NX 2026 风速Pro", "800×480").model)
        assertNull(suggest("NX 2026 风速Pro", "800×336", direct).model)
        assertNull(suggest("NX 2026 风速Pro", null, direct + ("wifi_navigation" to false)).model)
        assertNull(suggest("NX Pro 2025", "800×480", direct).model)
        assertNull(suggest("NX Pro 2025", null, emptyMap()).model)
        assertNull(suggest("NX 2026 风速Pro", null, mapOf("p2p_navigation" to true)).model)
    }

    @Test fun windWithoutProRecommendsBluetoothPicturesAndNoWifiPreset() {
        val flags = mapOf("wifi_navigation" to false, "p2p_navigation" to false,
            "bluetooth_pic_navigation" to true, "bluetooth_navigation" to true, "sup_conf_network" to false)
        val wind = suggest("NX 风速 幻影紫", "480×272", flags)
        assertEquals("蓝牙图片投屏（实验）", wind.title)
        assertNull(wind.model)
        assertNull(wind.preview)
    }

    @Test fun bluetoothHintsAndProvisioningAloneDoNotImplyImageSupport() {
        val hints = mapOf("bluetooth_navigation" to true, "cast_navigation" to true, "sup_conf_network" to true)
        assertEquals("手动选择", suggest("U MAX", null, hints).title)
        val picture = hints + ("bluetooth_pic_navigation" to true)
        val advice = suggest("U MAX", null, picture)
        assertEquals("蓝牙图片投屏（实验）", advice.title)
        assertNull(advice.model)
        assertEquals("仪表 Wi-Fi", suggest("U MAX", null, picture + wifi).title)
    }
}
