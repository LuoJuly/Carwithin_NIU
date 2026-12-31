package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuRideRecoveryTest {
    @Test fun localRecoverySwitchesAreIndependentForAllNiuProfiles() {
        for (model in InstrumentModel.entries.filter { it.usesNiu && it.profile != null }) {
            val base = NiuSettings.defaultFor(model)
            val legacy = org.json.JSONObject(NiuSettingsCodec.encode(base)).apply {
                remove("frameWriteTimeout")
                remove("sameVehicleReauth")
            }
            val old = NiuSettingsCodec.decode(legacy.toString(), base, model)
            assertTrue(old.frameWriteTimeout && old.sameVehicleReauth)
            for (timeout in listOf(false, true)) {
                val local = base.copy(frameWriteTimeout = timeout, sameVehicleReauth = !timeout)
                val saved = NiuSettingsCodec.decode(NiuSettingsCodec.encode(local), base, model)
                assertEquals(!timeout, saved.sameVehicleReauth)
                assertEquals(base.autoReconnectOnStall, saved.autoReconnectOnStall)
                for (mode in NiuConnectionMode.entries) {
                    val stream = saved.copy(connectionMode = mode,
                        dashboardApRequested = mode == NiuConnectionMode.DASHBOARD_WIFI,
                        frames = NiuFrameOptions(efficientVideo = false)).toStreamOptions()
                    assertEquals(timeout, stream.frameWriteTimeout())
                    val guard = NiuFrameProtection(stream, 1_000_000, 15)
                    assertTrue(guard.sessionSettings.contains("efficientVideo=false"))
                    assertTrue(guard.sessionSettings.contains(if (timeout) "writeTimeoutMs=4000" else "writeTimeoutMs=0"))
                    assertEquals(stream.dashboardAP() || stream.phoneHotspot(), guard.adaptive)
                }
            }
        }
    }

    @Test fun requiresPreviouslyStreamingSameVehicleWithUnclaimedLinkAndRetryBudget() {
        fun allowed(sent: Boolean = true, attempts: Int = 0, launch: String? = "A",
                    live: String? = "A", same: Boolean = true, free: Boolean = true, ip: String = "") =
            NiuPhoneRecovery.eligible(sent, attempts, launch, live, same, free, ip)
        assertTrue(allowed())
        assertTrue(allowed(attempts = 4))
        assertFalse(allowed(attempts = 5))
        assertFalse(allowed(sent = false))
        assertFalse(allowed(live = "B"))
        assertFalse(allowed(launch = null, live = null))
        assertFalse(allowed(same = false))
        assertFalse(allowed(free = false))
        assertFalse(allowed(ip = "192.168.1.2"))
    }

    @Test fun dropLateVideoUntilFreshIndependentFrameAndBypassIntentionalDelay() {
        val stream = NiuFreshFrames(true)
        assertTrue(stream.accept(400, 50, false))
        assertFalse(stream.accept(401, 50, false))
        assertTrue(stream.needsIdr)
        assertFalse(stream.accept(402, 401, false))
        assertFalse(stream.accept(403, 50, true))
        assertTrue(stream.accept(430, 422, true))
        assertFalse(stream.needsIdr)
        assertEquals(3L, stream.skipped)
        assertTrue(NiuFreshFrames(false).accept(2200, 20, false))
        assertFalse(stream.accept(2800, 2000, true))
        assertTrue(stream.accept(3850, 3000, true))
    }

    @Test fun boundedStatsKeepPeakAndUnknownQueueDistinctFromZero() {
        val stream = NiuFreshFrames(true)
        stream.encoded(35, 12)
        assertNull(stream.report(50, 500, -1, 0))
        assertNull(stream.report(10049, 5, -1, 8))
        val summary = stream.report(10050, 10, -1, 42)!!
        assertTrue(summary.contains("maxWriteMs=500"))
        assertTrue(summary.contains("maxQueuedBytes=-1"))
        assertTrue(summary.contains("maxInputMs=35 maxEncodeMs=12"))
        assertTrue(summary.contains("replyAgeMs=42"))
        assertTrue(stream.report(20050, 10, 0, 30)!!.contains("maxWriteMs=10"))
    }
}
