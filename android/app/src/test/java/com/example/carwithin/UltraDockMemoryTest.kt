package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test

class UltraDockMemoryTest {
    private val options = UltraOptions(enabled = true, style = UltraStyle.MEDIA, barLayout = UltraBarLayout.AUTO)
    private val map = ultraLayout(640f, 260f, true, options.style, options.proportion).videoMap
    private val left = UltraDockMeasurement.measured(UltraMapMode.LEFT, 44, 400)!!
    private val bottom = UltraDockMeasurement.measured(UltraMapMode.BOTTOM, 72, 400)!!

    @Test fun keysRequireStableIdentityAndSeparateSourceAndOutput() {
        val host = LocalCarLifeHost.BAIDU_CARLIFE
        val wifi = InstrumentModel.NIU_NXT_HYPER
        val digest = "a".repeat(64)
        val key = ultraDockKey(host, wifi, null, digest)
        assertNotNull(key)
        assertFalse(key!!.contains(digest))
        assertEquals(key, ultraDockKey(host, wifi, null, digest))
        assertNotEquals(key, ultraDockKey(LocalCarLifeHost.OPPO, wifi, null, digest))
        assertNotEquals(key, ultraDockKey(host, InstrumentModel.NIU_BLE, null, digest))
        assertNotEquals(key, ultraDockKey(host, wifi, "custom", digest))
        assertNotEquals(key, ultraDockKey(host, wifi, null, "b".repeat(64)))
        assertNull(ultraDockKey(null, wifi, null, digest))
        assertNull(ultraDockKey(host, wifi, null, null))
        assertNull(ultraDockKey(host, wifi, null, "short"))
        assertNull(ultraDockKey(host, InstrumentModel.BROWSER, null, digest))
    }

    @Test fun learnsOnlyFromThreeConsecutiveStableProbes() {
        val detector = UltraDockDetector()
        fun probe(depth: Int) {
            detector.sample(IntArray(300 * 200) { i ->
                val x = i % 300
                when {
                    x >= depth -> 0xffe8eff5.toInt()
                    x in 6..21 && i / 300 % 40 in 9..26 -> 0xff37cbff.toInt()
                    else -> 0xff152339.toInt()
                }
            }, 300, 200)
        }
        repeat(2) { probe(28) }
        // Geometry may already be used for drawing. Re-reading it cannot count as a frame.
        repeat(3) { assertNull(detector.measurement(1200, 800)) }
        probe(0)
        repeat(2) { probe(28) }
        assertNull(detector.measurement(1200, 800))
        probe(28)
        assertEquals(UltraDockMeasurement.measured(UltraMapMode.LEFT, 116, 800), detector.measurement(1200, 800))
        probe(0)
        assertNull(detector.measurement(1200, 800))
        repeat(2) { probe(28) }
        probe(35)
        assertNull(detector.measurement(1200, 800))
        detector.reset()
        probe(28)
        probe(29)
        probe(30)
        assertNull(detector.measurement(1200, 800))
        probe(29)
        assertEquals(UltraDockMeasurement.measured(UltraMapMode.LEFT, 120, 800), detector.measurement(1200, 800))
        detector.reset()
        assertNull(detector.measurement(1200, 800))
    }

    @Test fun memoryIsFrozenUntilReconnectAndRejectsStaleObservations() {
        val writes = mutableListOf<String?>()
        val memory = UltraDockMemory("A", null) { writes.add(it) }
        assertFalse(memory.record("B", options, left, 400))
        assertFalse(memory.record(null, options, left, 400))
        assertFalse(memory.record("A", options, left, 32))
        assertTrue(memory.record("A", options, left, 400))
        assertNull(memory.measurement(options))
        assertTrue(memory.hasRecord)
        for (delta in -2..2) {
            val noise = UltraDockMeasurement.measured(UltraMapMode.LEFT, 44 + delta, 400)!!
            assertFalse(memory.record("A", options, noise, 400))
        }
        assertEquals(listOf(left.encode()), writes)
        val next = UltraDockMemory("A", writes.last()) { writes.add(it) }
        assertEquals(left, next.measurement(options))
        assertTrue(next.record("A", options, bottom, 400))
        assertEquals(left, next.measurement(options))
        val both = UltraDockMemory("A", writes.last()) { writes.add(it) }
        assertEquals(bottom, both.measurement(options))
        assertEquals(left, both.measurement(options.copy(barLayout = UltraBarLayout.SIDE)))
        assertEquals(bottom, both.measurement(options.copy(barLayout = UltraBarLayout.BOTTOM)))
        both.clear()
        assertNull(both.measurement(options))
        assertFalse(both.hasRecord)
        assertFalse(both.record("A", options, bottom, 400))
        assertNull(writes.last())
        val afterReset = UltraDockMemory("A", writes.last()) { writes.add(it) }
        assertTrue(afterReset.record("A", options, left, 400))
    }

    @Test fun malformedOrOutOfRangeMeasurementsAreIgnored() {
        for (invalid in listOf(null, "", "LEFT", "RIGHT:NaN", "TOP:0.2", "LEFT:0.03", "BOTTOM:0.29", "FULL:0.1")) {
            assertNull(UltraDockMeasurement.decode(invalid))
        }
        assertNull(UltraDockMeasurement.measured(UltraMapMode.LEFT, 0, 0))
        assertEquals(bottom, UltraDockMeasurement.decode(bottom.encode()))
    }

    @Test fun explicitCropAndIndependentMapBypassLearningAndPlayback() {
        val memory = UltraDockMemory("A", null) { fail("unexpected write") }
        val bypass = UltraMapMode.entries.filter { it != UltraMapMode.AUTO }.map { options.copy(mapMode = it) } +
            listOf(options.copy(enabled = false), options.copy(independentMap = true), options.copy(menuPercent = 20))
        for (mode in bypass) {
            assertFalse(memory.record("A", mode, left, 400))
            assertEquals(ultraCanvasSizes(map, mode), ultraCanvasSizes(map, mode, left))
        }
        val sideOnly = options.copy(barLayout = UltraBarLayout.SIDE)
        val bottomOnly = options.copy(barLayout = UltraBarLayout.BOTTOM)
        assertEquals(ultraCanvasSizes(map, sideOnly), ultraCanvasSizes(map, sideOnly, bottom))
        assertEquals(ultraCanvasSizes(map, bottomOnly), ultraCanvasSizes(map, bottomOnly, left))
        assertEquals(ultraCanvasSizes(map, options, bottom), ultraCanvasSizes(map, bottomOnly, bottom))
        assertNotEquals(ultraCanvasSizes(map, options), ultraCanvasSizes(map, options, bottom))
    }

    @Test fun compensatedMapUsesActualWindowAndPrefersHigherAlignedHeight() {
        assertEquals(UltraBox(0f, 0f, 640f, 260f), map)
        assertEquals(listOf(1352 to 520, 848 to 480), ultraCanvasSizes(map, options))
        // At 520 high, 1336 minus 60 leaves a 2.5 output-pixel gap. +8 fits
        // without the loss of detail of the other candidate at 512 high.
        val measured = UltraDockMeasurement.measured(UltraMapMode.LEFT, 46, 400)!!
        val learned = ultraCanvasSizes(map, options, measured, 1.25f)
        assertEquals(listOf(1360 to 528, 848 to 480), learned)
        val same = UltraDockMeasurement.measured(UltraMapMode.RIGHT, 92, 800)
        assertEquals(learned, ultraCanvasSizes(map, options, same, 1.25f))
        val higher = ultraCanvasSizes(map, options.copy(quality = UltraQuality.MAX), measured, 1.25f)
        assertTrue(higher.containsAll(learned))
        assertEquals(848 to 480, higher.last())
        assertTrue(higher.all { (w,h) -> w % 8 == 0 && h % 8 == 0 && w in 320..1920 && h in 320..1080 })
    }

    @Test fun onlySubpixelMediaGapsSnapAndTouchUsesTheDrawnRectangle() {
        fun view(cut: Int, scale: Float = 1.25f) =
            ultraViewport(map, 1336, 520, options, UltraMapMode.LEFT, cut, scale)
        val snapped = view(57)
        assertTrue(snapped.snapMedia)
        assertEquals(map, snapped.destination)
        assertEquals(57f / 1336f, snapped.touch(0f, map.cy)!!.first, .00001f)
        assertEquals((57f + 1279f / 2) / 1336f, snapped.touch(map.cx, map.cy)!!.first, .00001f)
        val fit = view(58)
        assertFalse(fit.snapMedia)
        assertTrue(fit.window.w < map.w)
        assertNull(fit.touch(0f, map.cy))
        assertEquals(1278f / 520f, fit.destination.w / fit.destination.h, .0001f)
        assertFalse(view(57, 2.5f).snapMedia)
        assertFalse(ultraViewport(map, 1280, 520, options.copy(independentMap = true), null).snapMedia)
        assertFalse(ultraViewport(map, 1280, 520, options.copy(mapMode = UltraMapMode.FILL), null).snapMedia)
    }
}
