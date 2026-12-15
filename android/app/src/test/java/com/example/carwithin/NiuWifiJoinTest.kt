package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuWifiJoinTest {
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
}
