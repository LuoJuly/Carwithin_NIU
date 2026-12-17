package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NiuCurrentWifiTest {
    private val a = NiuJoinProfile("NIU Link+ A", "test-only")
    private val b = NiuJoinProfile("NIU Link+ B", "test-only")

    @Test fun autoCurrentWifiMatchesOnlySavedSameNetworkProfile() {
        val saved = listOf(a, b)
        val match = niuCurrentWifiPresetFor(
            autoEnabled = true, permissionGranted = true,
            mode = NiuConnectionMode.DASHBOARD_WIFI,
            currentSsid = "NIU Link+ B", savedProfiles = saved, currentPrimary = a,
        )
        assertEquals("NIU Link+ B", match?.name)
        assertEquals("test-only", match?.password)

        // No change when the current preset already matches.
        assertNull(niuCurrentWifiPresetFor(
            true, true, NiuConnectionMode.DASHBOARD_WIFI, "NIU Link+ A", saved, a,
        ))
        // Configured network uses the same strict matching path.
        assertEquals("NIU Link+ B", niuCurrentWifiPresetFor(
            true, true, NiuConnectionMode.CONFIGURED_NETWORK, "NIU Link+ B", saved, null,
        )?.name)
    }

    @Test fun autoCurrentWifiFailsClosedForDefaultPermissionAndMode() {
        val saved = listOf(a, b)
        assertNull(niuCurrentWifiPresetFor(false, true, NiuConnectionMode.DASHBOARD_WIFI, "NIU Link+ B", saved, a))
        assertNull(niuCurrentWifiPresetFor(true, false, NiuConnectionMode.DASHBOARD_WIFI, "NIU Link+ B", saved, a))
        assertNull(niuCurrentWifiPresetFor(true, true, NiuConnectionMode.PHONE_HOTSPOT, "NIU Link+ B", saved, a))
        assertNull(niuCurrentWifiPresetFor(true, true, NiuConnectionMode.WIFI_DIRECT_P2P, "NIU Link+ B", saved, a))
        assertNull(niuCurrentWifiPresetFor(true, true, NiuConnectionMode.DASHBOARD_WIFI, "", saved, a))
        assertNull(niuCurrentWifiPresetFor(true, true, NiuConnectionMode.DASHBOARD_WIFI, NIU_SSID_EXAMPLE, saved, a))
        assertNull(niuCurrentWifiPresetFor(true, true, NiuConnectionMode.DASHBOARD_WIFI, "other", saved, a))
        // Invalid/example saved profiles are never selected.
        assertNull(niuCurrentWifiPresetFor(true, true, NiuConnectionMode.DASHBOARD_WIFI, "NIU Link+ A",
            listOf(NiuJoinProfile(NIU_SSID_EXAMPLE, "test-only")), null))
    }

    @Test fun currentWifiPresetStoreIsPerModelAndModeKey() {
        val model = InstrumentModel.NIU_NX_HYPER
        val ap = niuJoinKey(model, NiuConnectionMode.DASHBOARD_WIFI)
        val lan = niuJoinKey(model, NiuConnectionMode.CONFIGURED_NETWORK)
        assertNotEquals(ap, lan)
        assertNotEquals(ap, niuJoinKey(InstrumentModel.NIU_U3_2026, NiuConnectionMode.DASHBOARD_WIFI))
        assertNull(niuJoinKey(model, NiuConnectionMode.PHONE_HOTSPOT))
        assertNull(niuJoinKey(model, NiuConnectionMode.WIFI_DIRECT_P2P))
    }
}
