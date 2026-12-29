package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleHdJpegTest {
    private fun sizedJpeg(
        targetBytes: Int,
        sampling: ByteArray = byteArrayOf(0x22, 0x11, 0x11),
    ): ByteArray {
        val empty = jpeg(sampling = sampling, entropy = ByteArray(0))
        require(targetBytes >= empty.size)
        return jpeg(sampling = sampling, entropy = ByteArray(targetBytes - empty.size))
    }

    @Test fun hdRaisesTowardStartPlusTwentyAndCapsAtOneHundred() {
        val requested = mutableListOf<Int>()
        val result = NiuHdJpeg.search(
            maxBytes = 9 * 1024,
            startQuality = 40,
            previousQuality = null,
            adaptive = false,
            encode = { quality ->
                requested += quality
                sizedJpeg(quality * 100)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertNotNull(result.bytes)
        assertEquals(60, result.quality)
        assertEquals(6000, result.bytes!!.size)
        assertEquals(requested.size, result.attempts)
        assertTrue(requested.all { it in 1..60 })
        assertTrue(result.attempts <= NiuHdJpeg.maximumAttempts)

        val capped = mutableListOf<Int>()
        val atTop = NiuHdJpeg.search(
            maxBytes = 9 * 1024,
            startQuality = 90,
            previousQuality = null,
            adaptive = false,
            encode = { quality ->
                capped += quality
                sizedJpeg(quality * 50)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertEquals(100, atTop.quality)
        assertTrue(capped.all { it in 1..100 })
    }

    @Test fun hdLowersBelowStartWhenTheBudgetRequiresIt() {
        val requested = mutableListOf<Int>()
        val result = NiuHdJpeg.search(
            maxBytes = 5000,
            startQuality = 60,
            previousQuality = null,
            adaptive = false,
            encode = { quality ->
                requested += quality
                sizedJpeg(quality * 100)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertEquals(50, result.quality)
        assertEquals(5000, result.bytes!!.size)
        assertEquals(60, requested.first())
        assertTrue(result.attempts <= NiuHdJpeg.maximumAttempts)
    }

    @Test fun hdUsesPreviousQualityHintToReduceEncodes() {
        val hintedCalls = mutableListOf<Int>()
        val hinted = NiuHdJpeg.search(
            maxBytes = 5000,
            startQuality = 40,
            previousQuality = 50,
            adaptive = false,
            encode = { quality ->
                hintedCalls += quality
                sizedJpeg(quality * 100)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertEquals(50, hinted.quality)
        assertEquals(2, hinted.attempts)
        assertEquals(listOf(50, 51), hintedCalls)

        val coldCalls = mutableListOf<Int>()
        val cold = NiuHdJpeg.search(
            maxBytes = 5000,
            startQuality = 40,
            previousQuality = null,
            adaptive = false,
            encode = { quality ->
                coldCalls += quality
                sizedJpeg(quality * 100)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertEquals(50, cold.quality)
        assertTrue(cold.attempts > hinted.attempts)
    }

    @Test fun adaptiveFrameNeverExceedsItsCurrentQualityCeiling() {
        val requested = mutableListOf<Int>()
        val result = NiuHdJpeg.search(
            maxBytes = 9 * 1024,
            startQuality = 50,
            previousQuality = 90,
            adaptive = true,
            encode = { quality ->
                requested += quality
                sizedJpeg(quality * 40)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertEquals(50, result.quality)
        assertEquals(1, result.attempts)
        assertEquals(listOf(50), requested)
    }

    @Test fun hdSkipsInvalidAndOversizedCandidatesThenFallsBack() {
        val formatResult = NiuHdJpeg.search(
            maxBytes = 9 * 1024,
            startQuality = 40,
            previousQuality = null,
            adaptive = false,
            encode = { quality ->
                sizedJpeg(
                    500,
                    sampling = if (quality >= 45) {
                        byteArrayOf(0x21, 0x11, 0x11)
                    } else {
                        byteArrayOf(0x22, 0x11, 0x11)
                    },
                )
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertEquals(44, formatResult.quality)
        assertTrue(NiuHdJpeg.compatible(formatResult.bytes!!, 345, 255))
        assertTrue(formatResult.attempts <= NiuHdJpeg.maximumAttempts)

        val overBudget = NiuHdJpeg.search(
            maxBytes = 499,
            startQuality = 40,
            previousQuality = null,
            adaptive = false,
            encode = { sizedJpeg(500) },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertNull(overBudget.bytes)
        assertNull(overBudget.quality)
        assertTrue(overBudget.attempts <= NiuHdJpeg.maximumAttempts)

        val fallbackCalls = mutableListOf<Int>()
        val selection = niuBleSelectAdaptiveJpeg(
            hdEnabled = true,
            maxBytes = 9 * 1024,
            startQuality = 40,
            previousHdQuality = null,
            adaptive = false,
            encode = { quality ->
                fallbackCalls += quality
                sizedJpeg(500, sampling = byteArrayOf(0x21, 0x11, 0x11))
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertFalse(selection.hd)
        assertTrue(selection.result.success)
        assertEquals(40, selection.result.quality)
        assertTrue(fallbackCalls.size <= NiuHdJpeg.maximumAttempts + 1)
    }

    @Test fun hdOffKeepsOrdinaryPathAndHdActuallySearchesHigher() {
        val ordinaryCalls = mutableListOf<Int>()
        val ordinary = niuBleSelectAdaptiveJpeg(
            hdEnabled = false,
            maxBytes = 9 * 1024,
            startQuality = 40,
            previousHdQuality = null,
            adaptive = false,
            encode = { quality ->
                ordinaryCalls += quality
                sizedJpeg(quality * 100)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertFalse(ordinary.hd)
        assertEquals(40, ordinary.result.quality)
        assertEquals(listOf(40), ordinaryCalls)

        val hd = niuBleSelectAdaptiveJpeg(
            hdEnabled = true,
            maxBytes = 9 * 1024,
            startQuality = 40,
            previousHdQuality = null,
            adaptive = false,
            encode = { quality -> sizedJpeg(quality * 100) },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
        )
        assertTrue(hd.hd)
        assertEquals(60, hd.result.quality)
        assertTrue(hd.result.quality!! > ordinary.result.quality!!)
    }

    @Test fun hdWithoutExplicitChoiceUsesSjpeg() {
        val selection = niuBleSelectAdaptiveJpeg(
            hdEnabled = true, maxBytes = 9216, startQuality = 40,
            previousHdQuality = null, adaptive = false,
            encode = { error("Unexpected system fallback") },
            nativeEncode = { codec, _ ->
                assertEquals(NiuHdJpeg.sjpegEncoder, codec)
                sizedJpeg(500)
            },
        )
        assertEquals(NiuHdJpeg.sjpegEncoder, selection.actualEncoder)
        assertFalse(selection.encoderFallback)
    }

    @Test fun hdSelectedNativeEncoderIsPassedThroughWithoutCallingSystem() {
        for (codec in 1..3) {
            val nativeCalls = mutableListOf<Pair<Int, Int>>()
            var systemCalls = 0
            val selection = niuBleSelectAdaptiveJpeg(
                hdEnabled = true,
                maxBytes = 9 * 1024,
                startQuality = 40,
                previousHdQuality = null,
                adaptive = false,
                encode = { systemCalls++; sizedJpeg(500, sampling = byteArrayOf(0x21, 0x11, 0x11)) },
                accept = { NiuHdJpeg.compatible(it, 345, 255) },
                hdEncoder = codec,
                nativeEncode = { requested, quality ->
                    nativeCalls += requested to quality
                    sizedJpeg(quality * 100)
                },
            )
            assertTrue(selection.hd)
            assertEquals(codec, selection.requestedEncoder)
            assertEquals(codec, selection.actualEncoder)
            assertFalse(selection.encoderFallback)
            assertTrue(nativeCalls.isNotEmpty())
            assertTrue(nativeCalls.all { it.first == codec })
            assertEquals(0, systemCalls)
            assertEquals(60, selection.result.quality)
            assertEquals(6000, selection.result.bytes!!.size)
        }
    }

    @Test fun hdNativeFailureOrInvalidFallsBackToSystemAndMarksIt() {
        for (nativeResult in listOf<(Int) -> ByteArray?>(
            { _ -> null },
            { _ -> sizedJpeg(10 * 1024) },
            { _ -> sizedJpeg(500, byteArrayOf(0x21, 0x11, 0x11)) },
        )) {
            val nativeCalls = mutableListOf<Int>()
            val systemCalls = mutableListOf<Int>()
            val selection = niuBleSelectAdaptiveJpeg(
                hdEnabled = true,
                maxBytes = 9 * 1024,
                startQuality = 40,
                previousHdQuality = null,
                adaptive = false,
                encode = { quality ->
                    systemCalls += quality
                    sizedJpeg(quality * 100)
                },
                accept = { NiuHdJpeg.compatible(it, 345, 255) },
                hdEncoder = 2,
                nativeEncode = { _, quality ->
                    nativeCalls += quality
                    nativeResult(quality)
                },
            )
            assertTrue(selection.hd)
            assertEquals(2, selection.requestedEncoder)
            assertEquals(0, selection.actualEncoder)
            assertTrue(selection.encoderFallback)
            assertEquals(60, selection.result.quality)
            assertEquals(6000, selection.result.bytes!!.size)
            assertTrue(nativeCalls.size <= NiuHdJpeg.maximumAttempts)
            assertTrue(systemCalls.size <= NiuHdJpeg.maximumAttempts)
        }
    }

    @Test fun hdOffIgnoresSelectedNativeEncoderAndUsesOrdinarySystem() {
        var nativeCalls = 0
        val systemCalls = mutableListOf<Int>()
        val selection = niuBleSelectAdaptiveJpeg(
            hdEnabled = false,
            maxBytes = 9 * 1024,
            startQuality = 40,
            previousHdQuality = null,
            adaptive = false,
            encode = { quality ->
                systemCalls += quality
                sizedJpeg(quality * 100)
            },
            accept = { NiuHdJpeg.compatible(it, 345, 255) },
            hdEncoder = 3,
            nativeEncode = { _, quality ->
                nativeCalls++
                sizedJpeg(quality * 100)
            },
        )
        assertFalse(selection.hd)
        assertEquals(3, selection.requestedEncoder)
        assertEquals(0, selection.actualEncoder)
        assertFalse(selection.encoderFallback)
        assertEquals(0, nativeCalls)
        assertEquals(listOf(40), systemCalls)
        assertEquals(40, selection.result.quality)
        assertEquals(0, NiuHdJpeg.normalizeEncoder(99))
        assertEquals("MozJPEG", NiuHdJpeg.encoderTitle(3))
    }
}
