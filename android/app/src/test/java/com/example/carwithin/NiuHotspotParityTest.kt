package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuHotspotParityTest {
    @Test fun serviceStartupRetriesAreBoundedAndDiagnosticsRedactAddresses() {
        val wait = NiuPhoneHotspotTcpWait
        assertEquals(45_000L, wait.BUDGET_MS)
        assertEquals(listOf(1000L, 2000L, 3000L, 5000L, 5000L), (0..4).map(wait::gapAfterFailure))
        assertEquals(175L, wait.connectTimeoutMs(175))
        assertTrue(wait.isTransientConnectError(java.net.ConnectException()))
        assertFalse(wait.isTransientConnectError(IllegalArgumentException()))
        val address = "192.0.2.42"
        val progress = wait.progress(2, 1000, 44000, true, 2000, address)
        assertFalse(progress.diagnostic.contains(address))
    }

    @Test fun pressureLowersFrameRateThenStableWritesRecoverWithoutExceedingUserLimits() {
        val policy = NiuPhoneHotspotAdaptivePolicy(true, 60, 6_000_000)
        assertEquals(15, policy.targetFps)
        assertEquals(1_000_000, policy.bitrate)
        for (tick in 0..12) policy.recordWrite(5.0, 32768, tick * 500L)
        assertEquals(5, policy.targetFps)
        for (tick in 13..120) policy.recordWrite(5.0, 0, tick * 500L)
        assertEquals(15, policy.targetFps)
        assertEquals(3, policy.effectiveFps(3))
        assertEquals(500_000, NiuPhoneHotspotAdaptivePolicy(true, 3, 500_000).bitrate)
        assertEquals(60, NiuPhoneHotspotAdaptivePolicy(false, 60, 6_000_000).targetFps)
    }

    @Test fun ticketRefreshPreservesVehicleAndRejectsDifferentIdentityOrProtocol() {
        val bound = NiuKqiCredentials("00:11:22:33:44:55", "previous", vehicleLabel = "Ultra")
        val fresh = bound.copy(blePassword = "replacement", vehicleLabel = null)
        assertEquals(bound.copy(blePassword = "replacement"), NiuKqiCredentialVault.mergeRefresh(bound, fresh))
        assertNull(NiuKqiCredentialVault.mergeRefresh(bound, fresh.copy(bleMac = "00:11:22:33:44:56")))
        assertNull(NiuKqiCredentialVault.mergeRefresh(bound, fresh.copy(protocolVersion = 21)))
    }
}
