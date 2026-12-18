package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuMapInfoBoxOpacityTest {
    @Test fun defaultTransparencyIsThirtyFourPercentWithOpaqueAlphaZeroPointSixSix() {
        assertEquals(34, NIU_INFO_BOX_TRANSPARENCY_DEFAULT_PERCENT)
        assertEquals(34, NiuNavigationState().mapInfoBoxTransparencyPercent)
        assertEquals(168, niuInfoBoxBackgroundAlpha(NIU_INFO_BOX_TRANSPARENCY_DEFAULT_PERCENT))
        val color = niuInfoBoxBackgroundColor(NIU_INFO_BOX_TRANSPARENCY_DEFAULT_PERCENT)
        assertEquals(0, color and 0x00FFFFFF) // pure black background
        assertEquals(168, (color ushr 24) and 0xFF)
        assertTrue(kotlin.math.abs(((color ushr 24) and 0xFF) / 255.0 - 0.66) < 0.01)
        assertEquals(224, NIU_INFO_BOX_TEXT_SECONDARY_ALPHA)
        assertEquals(255, (NIU_INFO_BOX_TEXT_PRIMARY ushr 24) and 0xFF)
    }

    @Test fun transparencyConversionHandlesBoundsAndRoundTripsPercent() {
        assertEquals(255, niuInfoBoxBackgroundAlpha(0))
        assertEquals(0, niuInfoBoxBackgroundAlpha(100))
        assertEquals(128, niuInfoBoxBackgroundAlpha(50))
        assertEquals(204, niuInfoBoxBackgroundAlpha(20))
        assertEquals(0, niuNormalizeInfoBoxTransparencyPercent(-20))
        assertEquals(0, niuNormalizeInfoBoxTransparencyPercent(Int.MIN_VALUE))
        assertEquals(100, niuNormalizeInfoBoxTransparencyPercent(120))
        assertEquals(100, niuNormalizeInfoBoxTransparencyPercent(Int.MAX_VALUE))
        assertEquals(255, niuInfoBoxBackgroundAlpha(-20))
        assertEquals(0, niuInfoBoxBackgroundAlpha(120))
        for (percent in 0..100) {
            val normalized = niuNormalizeInfoBoxTransparencyPercent(percent)
            val alpha = niuInfoBoxBackgroundAlpha(percent)
            assertEquals(percent, normalized)
            assertTrue(alpha in 0..255)
            assertTrue(kotlin.math.abs((1.0 - percent / 100.0) - alpha / 255.0) < 0.01)
        }
    }
}
