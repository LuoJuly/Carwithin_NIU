package com.example.carwithin

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class StabilityTest {
    @Test fun cycloneProfilesDoNotChangeOtherModels() {
        val rt = InstrumentModel.ZONGSHEN_RT250
        val rc = InstrumentModel.ZONGSHEN_RC401
        assertTrue(rt.matches("DIRECT-ZS_1234"))
        assertFalse(rt.matches("DIRECT-other"))
        assertFalse(rc.matchesP2p("ZS_1234", true))
        assertEquals(1024, rt.profile!!.width())
        assertEquals(528, rt.profile.height())
        assertEquals(StreamProfile.Scale.STRETCH, rt.profile.scale())
        assertEquals(StreamProfile.Scale.FIT, InstrumentModel.ZONGSHEN_RT150E.profile!!.scale())
        assertTrue(rc.profile!!.easyConn())
        assertEquals("net.easyconn.carman.neutral", rc.profile.pxcPackage(""))
        assertEquals("net.easyconn.carman.easyride", rt.profile.pxcPackage(""))
        assertFalse(rt.profile.rc401())
    }

    @Test fun rcOnlyAcceptsAnExplicitPrivateClientOnSameSubnet() {
        val local = Rc401Hotspot.parse("192.168.43.1")!!
        for (bad in listOf("localhost", "192.168.43.256", "127.0.0.1", "8.8.8.8", "192.168.043.1"))
            assertNull(Rc401Hotspot.parse(bad))
        for (bad in listOf("192.168.42.2", "192.168.43.1", "192.168.43.0", "192.168.43.255"))
            assertFalse(Rc401Hotspot.accepts(local, Rc401Hotspot.parse(bad)!!, 24))
        assertTrue(Rc401Hotspot.accepts(local, Rc401Hotspot.parse("192.168.43.9")!!, 24))
    }

    @Test fun leaseRejectsForeignAndReplacedGroups() {
        val lease = GroupLease()
        assertFalse(lease.confirm("other","secret","iface"))
        assertFalse(lease.owns("other","secret","iface"))
        lease.created("target","session1")
        assertFalse(lease.confirm("other","secret","iface"))
        assertTrue(lease.confirm("target","session1","iface"))
        assertFalse(lease.owns("target","session2","iface"))
        assertFalse(lease.owns("target","session1","other"))
        assertTrue(lease.owns("target","session1","iface"))
        val legacy = GroupLease()
        legacy.created()
        assertFalse(legacy.owns(null,null,null))
        assertTrue(legacy.confirm("assigned","s","if0"))
        assertFalse(legacy.confirm("changed","s","if0"))
    }

    @Test fun retryBudgetIsForConsecutiveFailures() {
        val recovery = NinebotRecovery()
        repeat(10) {
            assertEquals(1000L, recovery.nextDelay())
            recovery.beginTransport()
            for (i in 0..15) recovery.acknowledged(i * 1000L)
        }
        for (delay in listOf(1000L, 2000L, 4000L, 8000L, 8000L)) {
            assertEquals(delay, recovery.nextDelay())
            recovery.beginTransport()
            recovery.acknowledged(1)
            recovery.acknowledged(16000)
        }
        assertNull(recovery.nextDelay())
        recovery.reset()
        assertEquals(1000L, recovery.nextDelay())
    }

    @Test fun failureRetriesAfterFifteenMinutesButHonorsSnooze() {
        val next = 100L + 900000L
        assertFalse(AndroidUpdates.due(next - 1, 100, true, 0))
        assertTrue(AndroidUpdates.due(next, 100, true, 0))
        assertFalse(AndroidUpdates.due(next, 100, false, 0))
        assertFalse(AndroidUpdates.due(next, 100, true, next + 1))
    }

    private fun release(tag: String): JSONObject {
        val assets = JSONArray()
        for (name in listOf("update.json", "CarWithin-Android-${tag.substringAfter('v')}.apk")) {
            assets.put(JSONObject().put("name", name).put("size", 10)
                .put("browser_download_url", "${AndroidUpdates.REPO}/releases/download/$tag/$name"))
        }
        return JSONObject().put("tag_name", tag).put("published_at", "2026-01-01T00:00:00Z")
            .put("assets", assets)
    }

    private val list = JSONArray().put(release("android-v1.1.9")).put(release("v1.1.10"))
        .put(release("android-v1.1.10")).put(release("android-v1.2.0").put("prerelease", true)).toString()
    private val manifest = JSONObject().put("versionName","1.1.10").put("versionCode",16)
        .put("apkName","CarWithin-Android-1.1.10.apk").put("sha256","1".repeat(64))

    @Test fun readsOnlyTheNewestStableAndroidManifest() {
        var calls = 0
        val result = AndroidUpdates.inspectWith { url, _ ->
            if (++calls == 1) list else {
                assertTrue(url.endsWith("/android-v1.1.10/update.json"))
                manifest.toString()
            }
        }
        assertEquals(16, result?.update?.build)
        assertEquals(2, calls)
    }

    @Test fun rejectedLatestDoesNotAdvertiseOlderRelease() {
        var calls = 0
        assertThrows(IllegalStateException::class.java) {
            AndroidUpdates.inspectWith { _, _ ->
                if (++calls == 1) list else manifest.put("size", 45).toString()
            }
        }
        assertEquals(2, calls)
    }
}
