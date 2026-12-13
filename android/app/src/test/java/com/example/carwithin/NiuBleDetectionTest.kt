package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleDetectionTest {
    private fun service(
        uuid: String,
        characteristicsChecked: Boolean = true,
        vararg characteristics: String,
    ) = NiuBleService(
        uuid = uuid,
        characteristics = characteristics.map { NiuBleCharacteristic(it, 0) },
        characteristicsChecked = characteristicsChecked,
    )

    @Test fun exactSuffixesMapToVersionsTenTwentyTwentyOne() {
        val matches = niuBleDetectServices(
            listOf(
                service("8ec94e30-f315-4f60-9fb8-838830daea50", true,
                    "8ec94e31-f315-4f60-9fb8-838830daea50",
                    "8ec94e32-f315-4f60-9fb8-838830daea50"),
                service("8EC94E30-F315-4F60-9FB8-838830DAEA51", true,
                    "8EC94E31-F315-4F60-9FB8-838830DAEA51",
                    "8EC94E32-F315-4F60-9FB8-838830DAEA51"),
                service("8ec94e30-f315-4f60-9fb8-838830daea52", true,
                    "8ec94e31-f315-4f60-9fb8-838830daea52",
                    "8ec94e32-f315-4f60-9fb8-838830daea52"),
            ),
        )
        assertEquals(listOf(10, 20, 21), matches.map { it.protocolVersion })
        assertTrue(matches.all { it.hasBothCharacteristics == true })
        assertEquals(10, niuBleDetectedProtocolVersion(matches))
    }

    @Test fun wrongSuffixBaseAndHidNeverIdentifyAnNiuService() {
        assertTrue(
            niuBleDetectServices(
                listOf(
                    service("8ec94e30-f315-4f60-9fb8-838830daea53", true,
                        "8ec94e31-f315-4f60-9fb8-838830daea53",
                        "8ec94e32-f315-4f60-9fb8-838830daea53"),
                    service("8ec94e31-f315-4f60-9fb8-838830daea50", true,
                        "8ec94e31-f315-4f60-9fb8-838830daea50",
                        "8ec94e32-f315-4f60-9fb8-838830daea50"),
                    service("00001812-0000-1000-8000-00805f9b34fb", true,
                        "00002a4d-0000-1000-8000-00805f9b34fb"),
                ),
            ).isEmpty(),
        )
    }

    @Test fun missingOrUncheckedPairedCharacteristicsAreDistinguished() {
        val missing = niuBleDetectServices(
            listOf(service("8ec94e30-f315-4f60-9fb8-838830daea51", true,
                "8ec94e31-f315-4f60-9fb8-838830daea51")),
        ).single()
        assertEquals(20, missing.protocolVersion)
        assertEquals(false, missing.hasBothCharacteristics)
        assertEquals("配套特征：缺少配套特征", niuBleMatchStatus(missing))

        val unchecked = niuBleDetectServices(
            listOf(service("8ec94e30-f315-4f60-9fb8-838830daea52", false)),
        ).single()
        assertNull(unchecked.hasBothCharacteristics)
        assertEquals("配套特征：还未检查", niuBleMatchStatus(unchecked))
    }

    @Test fun wrongCharacteristicSuffixDoesNotPairWithTheService() {
        val match = niuBleDetectServices(
            listOf(service("8ec94e30-f315-4f60-9fb8-838830daea52", true,
                "8ec94e31-f315-4f60-9fb8-838830daea51",
                "8ec94e32-f315-4f60-9fb8-838830daea52")),
        ).single()
        assertEquals(false, match.hasBothCharacteristics)
        assertTrue(match.requiredCharacteristicUuids.all { it.endsWith("daea52") })
    }

    @Test fun bothCharacteristicsAreRequiredEvenWhenCaseDiffers() {
        val match = niuBleDetectServices(
            listOf(service("8ec94e30-f315-4f60-9fb8-838830daea50", true,
                "8EC94E31-F315-4F60-9FB8-838830DAEA50",
                "8EC94E32-F315-4F60-9FB8-838830DAEA50")),
        ).single()
        assertEquals(true, match.hasBothCharacteristics)
        assertEquals(10, match.protocolVersion)
        assertFalse(niuBleMatchStatus(match).contains("缺少"))
    }
}
