package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class NiuReadyPlanTest {
    private val key = "0123456789abcdef"
    private val now = 1700000000L

    @Test fun allRoutesQueryHidOnlyOnce() {
        for (v in listOf(20, 21)) {
            val writes = NiuReadyPlan.make(v, key, now)
            assertEquals(listOf(NiuReadyStep.HID, NiuReadyStep.CLOCK, NiuReadyStep.READ_BASIC), writes.map { it.step })
            assertTrue(writes.all { it.bytes.size <= 20 })
            assertTrue(writes.first().bytes.take(3) == listOf<Byte>(1, 5, 0))
            assertFalse(writes.first().bytes.contentEquals(NiuReadyPlan.make(v, key, now + 1)[0].bytes))
        }
    }

    @Test fun legacyUsesExistingHidAndTimestampFrames() {
        val specs = NiuBlePlayCompat.initializationSpecs(now)!!
        val plan = NiuReadyPlan.make(20, key, now)
        for (i in 0..1) {
            val spec = specs[1+i]
            val expected = NiuBlePlayCompat.encodeProtected(spec.header, spec.plaintext) {
                NiuKqiCrypto.hexToBytes(NiuKqiCrypto.aesEncryptHex(NiuKqiCrypto.bytesToHex(it), key))
            }
            assertArrayEquals(expected, plan[i].bytes)
        }
        assertEquals(listOf(5, 34, 33), plan.map { it.bytes[1].toInt() })
    }

    @Test fun longFramesNeverSendNetworkSetup() {
        val plan = NiuReadyPlan.make(21, key, now)
        assertArrayEquals(NiuHotspot20.bigFrameBytes(2, NiuKqiCrypto.hexToBytes("40004f6553f100")), plan[1].bytes)
        assertArrayEquals(NiuHotspot20.bigFrameBytes(1, NiuKqiCrypto.hexToBytes("40004d400109410008100000")), plan[2].bytes)
        assertEquals(28, NiuReadyPlan.make(21, key, now, 28).last().bytes.size)
        for (v in listOf(null,10,19,22)) assertTrue(NiuReadyPlan.make(v, key, now).isEmpty())
    }

    private fun prep(sent: Set<NiuReadyStep>) =
        NiuFxHotspotProtocol.plan(NiuJoinProfile("Test", "abcdefgh"), key, now, sent).prepFrames

    @Test fun hotspotOnlyRequestsMissingFieldsAndPreservesOtherQueries() {
        val original = prep(emptySet())
        val extras = NiuHotspot20.bigFrameBytes(1, NiuKqiCrypto.hexToBytes("10000610000710000c"))
        for (limit in listOf(20, 27, 28, 128)) {
            val sent = NiuReadyPlan.make(21, key, now, limit).map { it.step }.toSet()
            val frames = prep(sent)
            assertEquals(if (limit < 28) 3 else 2, frames.size)
            assertArrayEquals(original[2], frames[0])
            assertArrayEquals(original[3], frames[1])
            if (limit < 28) assertArrayEquals(extras, frames[2])
        }
    }

    @Test fun failedStepsAndNewSessionsRetainTheOriginalSetup() {
        val old = prep(emptySet())
        val onlyHid = prep(setOf(NiuReadyStep.HID))
        assertEquals(5, onlyHid.size)
        onlyHid.forEachIndexed { i, bytes -> assertArrayEquals(old[i + 1], bytes) }
        val onlyClock = prep(setOf(NiuReadyStep.CLOCK))
        assertArrayEquals(old.first(), onlyClock.first())
        assertEquals(2, prep(NiuReadyStep.entries.toSet()).size)
        assertEquals(6, prep(emptySet()).size)
    }

    @Test fun playReplacesBothSplitReadsWithoutDroppingNavigationOrLeavingFragments() {
        val sent = NiuReadyPlan.make(20, key, now, 128).map { it.step }.toSet()
        val plan = NiuBlePlayCompat.initializationSpecs(now, sent)!!
        assertEquals(listOf(337L, 509L, 664L, 825L, 1210L), plan.map { it.offsetMs })
        assertArrayEquals(NiuKqiCrypto.hexToBytes("012100"), plan[2].header)
        assertArrayEquals(NiuKqiCrypto.hexToBytes("10000610000710000c").copyOf(16), plan[2].plaintext)
        val original = NiuBlePlayCompat.initializationSpecs(now)!!
        assertEquals(10, original.size)
        for (item in plan.filter { it.offsetMs != 664L }) {
            val ref = original.single { it.offsetMs == item.offsetMs }
            assertArrayEquals(ref.header, item.header)
            assertArrayEquals(ref.plaintext, item.plaintext)
        }
        val noRead = NiuBlePlayCompat.initializationSpecs(now, sent - NiuReadyStep.READ_BASIC)!!
        assertEquals(original.drop(3).map { it.offsetMs }, noRead.drop(1).map { it.offsetMs })
    }

    @Test fun optionalRepliesAreScoped() {
        assertEquals("C5", niuReadyReply(byteArrayOf(1, 0xc5.toByte()).copyOf(20)))
        assertNull(niuReadyReply(byteArrayOf(1, 0x94.toByte()).copyOf(20)))
    }
}
