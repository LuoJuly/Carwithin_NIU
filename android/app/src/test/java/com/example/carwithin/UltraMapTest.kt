package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test
import java.util.Locale
import kotlin.math.abs

class UltraMapTest {
    private val defaults = UltraOptions(enabled = true)
    private val map = ultraLayout(800f, 336f, false).map

    @Test fun defaultAndRecoveryOrder() {
        assertEquals(UltraMapMode.AUTO, defaults.mapMode)
        assertEquals(UltraQuality.HD, defaults.quality)
        assertEquals(listOf(832 to 600, 552 to 400, 848 to 480), ultraCanvasSizes(map, defaults))
        for (mode in listOf(UltraMapMode.FULL, UltraMapMode.FILL)) {
            assertTrue(ultraCanvasSizes(map, defaults.copy(mapMode = mode)).isEmpty())
        }
    }

    @Test fun twinDialsAndPressureShareTheFactoryCanvas() {
        val twins = UltraStyle.entries.filterNot { it.single || it == UltraStyle.MEDIA }
        assertEquals(5, twins.size)
        for (style in twins) {
            val native = ultraLayout(1920f, 720f, true, style)
            assertEquals(UltraBox(660f, 120f, 600f, 480f), native.map)
            assertEquals(UltraBox(660f, 638f, 600f, 74f), native.footer)
            val panel = ultraLayout(800f, 336f, false, style)
            assertEquals(UltraBox(12.5f, 30.5f, 250f, 250f), panel.left)
            assertEquals(UltraBox(537.5f, 30.5f, 250f, 250f), panel.right)
            assertEquals(UltraBox(275f, 68f, 250f, 200f), panel.map)
            val pressure = ultraLayout(800f, 336f, true, style)
            assertEquals(panel, pressure.copy(footer = null))
            assertEquals(299.25f, pressure.footer!!.cy, .001f)
            assertEquals(UltraBox(275f, 140f, 250f, 200f), ultraLayout(800f, 480f, true, style).map)
            assertEquals(UltraBox(700f, 120f, 600f, 480f), ultraLayout(2000f, 720f, false, style).map)
        }
    }

    @Test fun alignedVideoFillsSubpixelGapsWithoutLosingTouchCoordinates() {
        val dock = UltraDock(UltraMapMode.LEFT, 80f / 600)
        val view = ultraViewport(map, 832, 600, defaults, dock)
        assertEquals(map, view.window)
        assertEquals(UltraBox(80f, 0f, 752f, 600f), view.source)
        assertEquals(80f / 832, view.touch(map.x, map.cy)!!.first, .0001f)
        assertEquals(0f, view.touch(map.cx, map.y)!!.second, .0001f)
        val wide = ultraViewport(map, 848, 600, defaults, dock)
        assertTrue(wide.window.h < map.h - 1f)
        assertNull(wide.touch(map.cx, map.y))
    }

    @Test fun allLayoutsUseTheirOwnWindow() {
        assertEquals(9, UltraStyle.entries.size)
        for (style in UltraStyle.entries) for (pressure in listOf(true, false)) {
            for ((w,h) in listOf(800 to 336, 800 to 480, 345 to 255, 480 to 192, 1024 to 600)) {
                val box = ultraLayout(w.toFloat(), h.toFloat(), pressure, style).map
                for (quality in UltraQuality.entries) {
                    val options = defaults.copy(style = style, quality = quality, pressure = pressure)
                    val plans = ultraCanvasSizes(box, options)
                    assertEquals(plans.distinct(), plans)
                    assertEquals(848 to 480, plans.last())
                    for ((x,y) in plans) {
                        assertTrue(x % 8 == 0 && y % 8 == 0)
                        assertTrue(minOf(x,y) in 320..1080 && maxOf(x,y) <= 1920)
                    }
                    if (w == 800 && h == 336) {
                        val (x,y) = plans.first()
                        val ratio = (x - minOf(x, y) * 2f / 15) / y
                        assertEquals(box.w / box.h, ratio, .03f)
                        if (style.single && !pressure && quality == UltraQuality.HD) assertEquals(936, y)
                        if (style == UltraStyle.MEDIA && quality != UltraQuality.SMOOTH) assertEquals(1920, x)
                    }
                }
            }
        }
    }

    @Test fun factoryCornersMatchEachVisibleWindowAndRejectMaskedTouches() {
        for (style in UltraStyle.entries) for (pressure in listOf(false, true)) {
            val box = ultraLayout(800f, 336f, pressure, style).map
            for (mode in UltraMapMode.entries) {
                val options = defaults.copy(style = style, mapMode = mode, pressure = pressure)
                val view = ultraViewport(box, 1000, 720, options, UltraDock(UltraMapMode.LEFT, 100f / 720))
                val window = view.window
                assertEquals(if (options.fill) box else view.destination, window)
                assertNotNull(view.touch(window.cx, window.cy))
                assertNotNull(view.touch(window.x, window.cy))
                assertNotNull(view.touch(window.cx, window.y))
                assertNotNull(view.touch(window.x + window.w - .1f, window.cy))
                assertNotNull(view.touch(window.cx, window.y + window.h - .1f))
                if (style == UltraStyle.MEDIA) {
                    assertEquals(0f, view.cornerRadius, 0f)
                    assertNotNull(view.touch(window.x + 1, window.y + 1))
                } else {
                    assertTrue(view.cornerRadius > 0 && view.cornerRadius < minOf(window.w, window.h) / 2)
                    for (x in listOf(window.x + 1, window.x + window.w - 1))
                        for (y in listOf(window.y + 1, window.y + window.h - 1)) assertNull(view.touch(x, y))
                    assertNotNull(view.touch(window.cx, window.y + 1))
                }
            }
        }
        for (scale in 1..4) {
            val twin = ultraViewport(map, 600 * scale, 480 * scale, defaults, null)
            assertEquals(56f * 250 / 600, twin.cornerRadius, .001f)
            val single = ultraViewport(UltraBox(0f, 0f, 600f, 600f), 600 * scale, 600 * scale,
                defaults.copy(style = UltraStyle.SINGLE_RING), null)
            assertEquals(56f, single.cornerRadius, .001f)
        }
    }

    @Test fun actualFrameControlsCroppingAndInverseTouch() {
        val view = ultraViewport(map, 1000, 720, defaults, UltraDock(UltraMapMode.LEFT, 100f/720))
        assertEquals(100f, view.source.x)
        assertEquals(900f, view.source.w)
        assertEquals(.55f, view.touch(map.cx, map.cy)!!.first, .0001f)
        assertNull(view.touch(10f, map.cy))
        val full = ultraViewport(map, 848, 480, defaults, null)
        assertEquals(848f, full.source.w)
        assertNull(full.touch(map.cx, map.y + 1))
        for (side in listOf(UltraMapMode.LEFT, UltraMapMode.RIGHT, UltraMapMode.BOTTOM)) {
            val opts = defaults.copy(mapMode = side, menuPercent = 15)
            val (x,y) = ultraCanvasSizes(map, opts).first()
            val calibrated = ultraViewport(map, x, y, opts, null)
            val src = calibrated.source
            assertEquals(1.25f, src.w / src.h, .012f)
            val (u,v) = calibrated.touch(map.cx, map.cy)!!
            when (side) {
                UltraMapMode.LEFT -> assertTrue(u > .5f)
                UltraMapMode.RIGHT -> assertTrue(u < .5f)
                else -> assertTrue(v < .5f)
            }
        }
    }

    @Test fun detectOnlyStableBarsWithIcons() {
        val width = 300
        val height = 200
        val plain = IntArray(width * height) { 0xffe8eff5.toInt() }
        for (side in listOf(UltraMapMode.LEFT, UltraMapMode.RIGHT, UltraMapMode.BOTTOM)) {
            val detector = UltraDockDetector()
            fun image(icons: Boolean) = IntArray(width * height) { index ->
                val x = index % width
                val y = index / width
                val (d,t) = when (side) {
                    UltraMapMode.LEFT -> x to y
                    UltraMapMode.RIGHT -> width-1-x to y
                    else -> height-1-y to x
                }
                when {
                    d >= 28 -> plain[index]
                    icons && d in 6..21 && t % 40 in 9..26 -> 0xff37cbff.toInt()
                    else -> 0xff152339.toInt()
                }
            }
            repeat(2) { assertNull(detector.sample(image(false), width, height)) }
            assertNull(detector.sample(image(true), width, height))
            val stable = detector.sample(image(true), width, height)!!
            assertEquals(side, stable.side)
            assertTrue(abs(stable.fraction - .14f) < .001f)
            assertNull(detector.sample(plain, width, height))
            assertNull(detector.sample(image(true), width, height))
            detector.reset()
            assertNull(detector.sample(image(true), width, height))
        }
    }

    @Test fun ambiguousOrMissingMenusLeaveThePhoneFrameIntact() {
        val w = 240
        val h = 144
        val detector = UltraDockDetector()
        val frame = IntArray(w * h) { n ->
            val d = minOf(n % w, w - 1 - n % w)
            when {
                d >= 20 -> 0xff202428.toInt()
                d in 4..15 && n / w % 24 < 12 -> 0xff0099ff.toInt()
                else -> 0xffefefef.toInt()
            }
        }
        val copy = frame.clone()
        repeat(3) { assertNull(detector.sample(frame, w, h)) }
        assertArrayEquals(copy, frame)
        val dock = UltraDock(UltraMapMode.LEFT, .14f)
        val full = ultraViewport(map, w, h, defaults.copy(mapMode = UltraMapMode.FULL), dock)
        assertEquals(UltraBox(0f, 0f, w.toFloat(), h.toFloat()), full.source)
        assertEquals(0f, full.touch(full.destination.x, full.destination.cy)!!.first, .001f)
    }

    @Test fun translatedMapControls() {
        val old = Locale.getDefault()
        try {
            Locale.setDefault(Locale.US)
            assertEquals("Target 1000×720, actual 848×480",
                NiuLoc.template("目标 {1}×{2}，实际 {3}×{4}", 1000, 720, 848, 480))
            for (s in UltraMapMode.entries.map { it.title } + UltraQuality.entries.map { it.title }) {
                assertNotEquals(s, NiuLoc.tr(s))
            }
        } finally { Locale.setDefault(old) }
    }
}
