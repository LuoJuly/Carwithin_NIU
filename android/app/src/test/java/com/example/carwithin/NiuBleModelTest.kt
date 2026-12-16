package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleModelTest {
    @Test fun linkNamesAreRankedWithoutMatchingOtherBrands() {
        listOf("NIU Link 9913", " nIu   link+ 12 ", "NIU-Link", "NIU_LINK123").forEach {
            assertTrue(niuIsLinkName(it))
        }
        listOf(null, "NIU", "other NIU Link", "NIU Linker", "midea").forEach {
            assertFalse(niuIsLinkName(it))
        }
    }

    @Test fun lateLinkDisplacesOnlyAnOrdinaryDeviceInPresetMode() {
        val ordinary = NiuBleDevice("01", null, -45)
        val saved = NiuBleDevice("02", "saved", -50)
        val link = NiuBleDevice("03", "NIU Link 9913", -85)
        val preferred = niuBleDeviceDigest(saved.address)
        val devices = listOf(ordinary, saved)
        assertSame(devices, niuBleMergeDevice(devices, link, 2, preferred))
        val merged = niuBleMergeDevice(devices, link, 2, preferred, preferLink = true)
        assertEquals(listOf(saved, link), merged)
        assertSame(merged, niuBleMergeDevice(merged, link.copy(name = "cached"), 2, preferred, true))
        assertSame(merged, niuBleMergeDevice(merged, link.copy(address = "04"), 2, preferred, true))
    }

    @Test fun savedDeviceCanArriveAfterTheDisplayLimit() {
        val other = NiuBleDevice("AA:BB:CC:DD:EE:01", "Same name", -52)
        val saved = other.copy(address = "AA:BB:CC:DD:EE:02")
        val preferred = niuBleDeviceDigest(saved.address)
        assertEquals(listOf(saved), niuBleMergeDevice(listOf(other), saved, 1, preferred))
        assertEquals(listOf(saved), niuBleMergeDevice(listOf(saved), other, 1, preferred))
    }

    @Test fun unnamedDevicesGetAStableFallback() {
        assertEquals("未命名设备", niuBleDisplayName(null))
        assertEquals("未命名设备", niuBleDisplayName(""))
        assertEquals("未命名设备", niuBleDisplayName("   "))
        assertEquals("NIU Link+", niuBleDisplayName("  NIU Link+  "))
    }

    @Test fun shortIdKeepsOnlyTheDistinguishingTail() {
        assertEquals("…EEFF", niuBleShortId("AA:BB:CC:DD:EE:FF"))
        assertEquals("…EEFF", niuBleShortId("aa-bb-cc-dd-ee-ff"))
        assertEquals("1234", niuBleShortId("1234"))
        assertEquals("----", niuBleShortId(""))
    }

    @Test fun duplicateScanResultsReplaceRssiInPlaceAndKeepKnownName() {
        val first = NiuBleDevice("AA:BB:CC:DD:EE:01", "NIU Link+", -80)
        val second = NiuBleDevice("AA:BB:CC:DD:EE:02", null, -70)
        val devices = listOf(first, second)
        val merged = niuBleMergeDevice(
            devices,
            NiuBleDevice("aa:bb:cc:dd:ee:01", null, -55),
        )
        assertEquals(2, merged.size)
        assertEquals(first.address, merged[0].address)
        assertEquals("NIU Link+", merged[0].name)
        assertEquals(-55, merged[0].rssi)
        assertSame(second, merged[1])
    }

    @Test fun identicalDuplicateDoesNotReallocateTheList() {
        val device = NiuBleDevice("AA:BB:CC:DD:EE:01", "NIU", -60)
        val devices = listOf(device)
        assertSame(devices, niuBleMergeDevice(devices, device.copy()))
    }

    @Test fun listIsCappedAfterDeduplication() {
        val devices = listOf(
            NiuBleDevice("AA:BB:CC:DD:EE:01", "A", -40),
            NiuBleDevice("AA:BB:CC:DD:EE:02", "B", -50),
        )
        val capped = niuBleMergeDevice(
            devices,
            NiuBleDevice("AA:BB:CC:DD:EE:03", "C", -60),
            max = 2,
        )
        assertSame(devices, capped)
        val updated = niuBleMergeDevice(
            capped,
            NiuBleDevice("AA:BB:CC:DD:EE:02", "B", -45),
            max = 2,
        )
        assertEquals(2, updated.size)
        assertEquals(-45, updated[1].rssi)
    }

    @Test fun blankAddressesAreIgnored() {
        val devices = listOf(NiuBleDevice("AA:BB:CC:DD:EE:01", "A", -40))
        assertSame(devices, niuBleMergeDevice(devices, NiuBleDevice("  ", "B", -50)))
        assertSame(devices, niuBleMergeDevice(devices, NiuBleDevice("AA:BB:CC:DD:EE:02", "B", -50), max = 0))
    }

    @Test fun oldGenerationCallbacksBecomeStaleAfterCancelOrReconnect() {
        val generation = NiuBleGeneration()
        val first = generation.next()
        assertTrue(generation.isCurrent(first))
        val second = generation.next()
        assertFalse(generation.isCurrent(first))
        assertTrue(generation.isCurrent(second))
        generation.invalidate()
        assertFalse(generation.isCurrent(second))
    }
}
