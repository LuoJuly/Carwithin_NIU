package com.example.carwithin

import org.junit.Assert.*
import org.junit.Test
import java.util.Locale

class UltraMapTest {
    private val defaults = UltraOptions(enabled = true, quality = UltraQuality.HD)
    private val map = UltraBox(275f, 68f, 250f, 200f) // Fixed decoder fixture.

    @Test fun mapOnlyRestoresPreviousLayoutAndUnlocksBottomTouches() {
        assertFalse(defaults.mapOnly)
        for (style in UltraStyle.entries) {
            val previous = defaults.copy(style = style, pressure = true, music = true, mapMode = UltraMapMode.FULL)
            val options = previous.copy(mapOnly = true)
            val layout = options.layout(800f, 260f)
            assertFalse(options.showMusic)
            assertEquals(UltraBox(0f, 0f, 800f, 260f), layout.map)
            assertEquals(layout.videoMap, layout.map)
            assertEquals(1f, layout.mapFraction, 0f)
            assertNull(layout.footer)
            assertEquals(0f, layout.left.w + layout.right.w, 0f)
            val view = ultraViewport(layout.videoMap, 800, 260, options, null, touchBottom = layout.map.h)
            assertEquals(0f, view.cornerRadius, 0f)
            assertNotNull(view.touch(400f, 259f))
            val local = options.withMapSource(true)
            assertEquals(ultraIndependentFrame(800f, 260f, local, true),
                ultraIndependentFrame(800f, 260f, local, false))
            assertEquals(previous, options.copy(mapOnly = false))
        }
    }

    @Test fun mediaPaddingPreservesNavigationAndRejectsEdgeTouches() {
        val options = defaults.copy(style = UltraStyle.MEDIA, pressure = true)
        for (width in listOf(800f, 640f)) {
            val layout = ultraLayout(width, 260f, true, options.style, options.proportion)
            val box = layout.videoMap
            val view = ultraViewport(box, 1280, 400, options, UltraMapMode.LEFT, 63, touchBottom = layout.map.h)
            assertEquals(260f, box.h, 0f)
            assertEquals(211f, layout.map.h, 0f)
            assertEquals(UltraBox(63f, 0f, 1217f, 400f), view.source)
            val window = view.window
            assertEquals(1217f / 400f, window.w / window.h, .0001f)
            assertEquals(box.cx, window.cx, .001f)
            assertEquals(box.cy, window.cy, .001f)
            assertEquals((63f + 1217f / 2) / 1280f, view.touch(box.cx, box.cy)!!.first, .0001f)
            if (width == 800f) {
                assertTrue(window.x in 4f..5f)
                assertNull(view.touch(1f, box.cy))
                assertNull(view.touch(width - 1f, box.cy))
            } else {
                assertNull(view.touch(box.cx, 1f))
                assertNull(view.touch(box.cx, box.h - 1f))
            }
        }
    }

    @Test fun mediaUsesFullNavigationHeightButKeepsControlsAboveTheStrip() {
        val options = UltraOptions(enabled = true, style = UltraStyle.MEDIA, pressure = true)
        val layout = ultraLayout(640f, 260f, true, options.style, options.proportion)
        val independent = options.withMapSource(true)
        val frame = ultraIndependentFrame(640f, 260f, independent, full = false)
        assertEquals(1280 to 520, frame.size)
        assertEquals(422f, frame.mapFraction * 520, .001f)
        assertEquals(1f, ultraIndependentFrame(640f, 260f, independent, full = true).mapFraction, 0f)
        val view = ultraViewport(layout.videoMap, 1352, 520, options, UltraMapMode.LEFT, 72,
            outputScaleX = 1.25f, touchBottom = layout.map.h)
        val hit = UltraHit(UltraBox(0f, 0f, 1f, 1f), null, 640f, 260f, view, null)
        assertEquals(72f / 1352f, hit.touch(0f, .5f)!!.first, .0001f)
        assertEquals(210f / 260f, hit.touch(.5f, 210f / 260f)!!.second, .0001f)
        assertNull(hit.touch(.5f, 211f / 260f))
        assertNull(hit.touch(.5f, .99f))
        val music = hit.copy(music = layout.map)
        assertNull(music.touch(.5f, .5f))
        assertEquals(1, music.mediaButton(.5f, layout.map.cy / 260f))
        assertNull(music.mediaButton(.5f, .92f))
    }

    @Test fun actualCropMatchesTheVisibleEdge() {
        val frame = UltraBox(0f, 0f, 1280f, 528f)
        val left = ultraMapSource(map, 1280, 528, defaults, UltraMapMode.LEFT, 96)
        assertEquals(UltraCropReport(1280, 528, UltraMapMode.LEFT, 96), UltraCropReport.from(1280, 528, left))
        assertEquals(UltraMapMode.RIGHT, UltraCropReport.from(1280, 528, frame.copy(w=1184f)).edge)
        assertEquals(UltraMapMode.BOTTOM, UltraCropReport.from(1280, 528, frame.copy(h=432f)).edge)
        assertEquals(UltraMapMode.FULL, UltraCropReport.from(1280, 528, frame).edge)
        val full = ultraCanvasSizes(UltraBox(0f,0f,640f,260f), UltraOptions(independentMap=true)).first()
        assertEquals(1280 to 520, full)
    }

    @Test fun defaultAndRecoveryOrder() {
        assertEquals(UltraMapMode.AUTO, defaults.mapMode)
        assertEquals(UltraQuality.SMOOTH, UltraOptions().quality)
        assertEquals(UltraProportion.GOLDEN, UltraOptions().proportion)
        assertEquals(UltraBarLayout.SIDE, UltraOptions().barLayout)
        assertEquals(552 to 400, ultraCanvasSizes(map, UltraOptions()).first())
        assertEquals(listOf(832 to 600, 552 to 400, 848 to 480), ultraCanvasSizes(map, defaults))
        assertTrue(ultraCanvasSizes(map, defaults.copy(mapMode = UltraMapMode.FILL)).isEmpty())
        assertEquals(752 to 600, ultraCanvasSizes(map, defaults.copy(mapMode = UltraMapMode.FULL)).first())
    }

    @Test fun independentFramesFollowRealMapGeometryWithoutMenuOrTouchForwarding() {
        val options = UltraOptions(enabled = true, independentMap = true, menuPercent = 28,
            mapMode = UltraMapMode.BOTTOM, barLayout = UltraBarLayout.BOTTOM)
        val golden = ultraLayout(800f,336f,false,proportion = UltraProportion.GOLDEN)
        assertEquals(616 to 648, ultraCanvasSizes(golden.map, options).first())
        assertEquals(616 to 648, niuOverviewRequestSize(616,648))
        assertEquals(1024 to 416, niuOverviewRequestSize(1600,650))
        assertEquals(512 to 1024, niuOverviewRequestSize(768,1536))
        for ((w,h) in listOf(800 to 336,800 to 260,800 to 480,480 to 192,1024 to 600))
            for (style in UltraStyle.entries) for (ratio in UltraProportion.entries)
                for (pressure in listOf(false,true)) for (q in UltraQuality.entries) {
                    val choice = options.copy(style = style, proportion = ratio, pressure = pressure, quality = q)
                    val window = ultraLayout(w.toFloat(),h.toFloat(),pressure,style,ratio).videoMap
                    val size = ultraCanvasSizes(window,choice).first()
                    assertEquals(ultraCanvasSizes(window, choice.copy(independentMap = false,
                        mapMode = UltraMapMode.FULL)).first(), size)
                    val (x,y) = size
                    val view = ultraViewport(window,x,y,choice,UltraMapMode.LEFT,95)
                    assertEquals(UltraBox(0f,0f,x.toFloat(),y.toFloat()), view.source)
                    assertEquals(window,view.window)
                }
        val pair = UltraHit(UltraBox(.25f,0f,.5f,.5f),UltraBox(0f,.5f,1f,.5f),800f,336f,null,null)
        assertNull(pair.touch(.5f,.25f))
        assertEquals(.5f to .5f, pair.touch(.5f,.75f))
    }

    @Test fun phoneAndVehicleTouchStayIndependent() {
        val panel = ultraLayout(800f,336f,false,proportion = UltraProportion.GOLDEN)
        val map = panel.map
        val options = UltraOptions(enabled = true)
        val (w,h) = ultraCanvasSizes(map,options).first()
        assertEquals(704 to 648, w to h)
        val view = ultraViewport(map,w,h,options,UltraMapMode.LEFT)
        val box = UltraBox(0f,0f,1f,1f)
        val phone = UltraHit(box,null,800f,336f,view,null)
        val car = phone.copy(cluster=UltraBox(.25f,0f,.5f,.5f),main=UltraBox(.3f,.5f,.4f,.5f))
        assertEquals(phone.touch(.5f,.5f),car.touch(.5f,.25f))
        assertTrue(phone.touch(.5f,.5f)!!.first > .5f)
        assertNull(phone.touch(.1f,.5f))
        assertNull(car.touch(.15f,.75f))
        assertEquals(.5f,car.touch(.5f,.75f)!!.first,.001f)
        val music = phone.copy(music=map)
        assertNull(music.touch(.5f,.5f))
        assertEquals(1,music.mediaButton(.5f,.5f))
        assertNull(music.mediaButton(.2f,.5f))
    }

    @Test fun proportionsMatchPreviewAndNegotiation() {
        val a = ultraLayout(800f,336f,false)
        val b = ultraLayout(800f,336f,false,proportion = UltraProportion.GOLDEN)
        assertEquals(UltraBox(268f,19f,264f,298f),a.map)
        assertEquals(UltraBox(247f,7f,306f,322f),b.map)
        assertEquals(252f,a.left.w)
        assertEquals(231f,b.left.w)
        for ((w,h) in listOf(800 to 336,800 to 260,800 to 480,480 to 192,1024 to 600))
        for (style in UltraStyle.entries) for (p in UltraProportion.entries) for (pressure in listOf(false,true)) {
            val panel = ultraLayout(w.toFloat(),h.toFloat(),pressure,style,p)
            val opts = defaults.copy(style=style,proportion=p,pressure=pressure)
            val box = panel.videoMap
            assertTrue(box.x >= 0 && box.y >= 0 && box.x+box.w <= w && box.y+box.h <= h)
            if (pressure) assertTrue(panel.footer!!.y >= panel.map.y+panel.map.h)
            if (style != UltraStyle.MEDIA) assertEquals(panel.map, box)
            val (x,y) = ultraCanvasSizes(box,opts).first()
            val src = ultraMapSource(box,x,y,opts,null)
            assertEquals(box.w/box.h,src.w/src.h,.025f)
            if (!style.single && style!=UltraStyle.MEDIA) {
                assertEquals(panel.left.w,panel.right.h)
                assertTrue(panel.left.x+panel.left.w<=box.x && panel.right.x>=box.x+box.w)
            }
        }
    }

    @Test fun alignedVideoFillsSubpixelGapsWithoutLosingTouchCoordinates() {
        val dock = UltraMapMode.LEFT
        val view = ultraViewport(map, 832, 600, defaults, dock)
        assertEquals(map, view.window)
        assertEquals(UltraBox(82f, 0f, 750f, 600f), view.source)
        assertEquals(82f / 832, view.touch(map.x, map.cy)!!.first, .0001f)
        assertEquals(0f, view.touch(map.cx, map.y)!!.second, .0001f)
        val wide = ultraViewport(map, 848, 600, defaults, dock)
        assertEquals(98f, wide.source.x)
        assertEquals(map, wide.window)
    }

    @Test fun resolutionAndDockSideAreIndependent() {
        val bottom = defaults.copy(barLayout = UltraBarLayout.BOTTOM)
        val learned = defaults.copy(barLayout = UltraBarLayout.AUTO, lastDock = UltraMapMode.BOTTOM)
        assertEquals(752 to 696, ultraCanvasSizes(map, bottom).first())
        assertEquals(ultraCanvasSizes(map, bottom), ultraCanvasSizes(map, learned))
        assertEquals(832 to 600, ultraCanvasSizes(map, learned.copy(barLayout = UltraBarLayout.SIDE)).first())
        assertEquals(602f, ultraViewport(map, 752, 696, defaults, null).source.h)
        assertEquals(82f, ultraViewport(map, 832, 600, bottom, null).source.x)
        assertEquals(602f, ultraViewport(map, 752, 696, defaults.copy(barLayout = UltraBarLayout.SIDE), null).source.h)
        assertEquals(82f, ultraViewport(map, 832, 600, defaults, null).source.x)
        assertEquals(0f, ultraViewport(map, 750, 600, defaults, null).source.x)
        assertEquals(96f, ultraViewport(map, 1920, 720, defaults, null).source.x)
        val right = ultraViewport(map, 832, 600, bottom, UltraMapMode.RIGHT)
        assertEquals(UltraBox(0f, 0f, 750f, 600f), right.source)
        assertEquals(120f, ultraViewport(map, 832, 600, defaults.copy(menuPercent = 20), null).source.x)
        assertEquals(520f, ultraViewport(map, 832, 600, defaults, UltraMapMode.BOTTOM).source.h)
        assertEquals(82f, ultraViewport(map, 832, 600, defaults.copy(mapMode = UltraMapMode.LEFT), UltraMapMode.RIGHT).source.x)
    }

    @Test fun allLayoutsUseTheirOwnWindow() {
        assertEquals(9, UltraStyle.entries.size)
        for (style in UltraStyle.entries) for (pressure in listOf(true, false)) {
            for ((w,h) in listOf(800 to 336, 800 to 480, 345 to 255, 480 to 192, 1024 to 600)) {
                val box = ultraLayout(w.toFloat(), h.toFloat(), pressure, style).videoMap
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
                        for (pref in listOf(UltraBarLayout.SIDE, UltraBarLayout.BOTTOM)) {
                            val configured = options.copy(barLayout = pref)
                            val (videoW, videoH) = ultraCanvasSizes(box, configured).first()
                            val source = ultraViewport(box, videoW, videoH, configured, null).source
                            assertEquals(box.w / box.h, source.w / source.h, .02f)
                            if (pref == UltraBarLayout.SIDE) assertTrue(source.x > 0)
                            else assertTrue(source.h < videoH)
                        }
                        val (x,y) = plans.first()
                        val ratio = (x - minOf(x, y) * 2f / 15) / y
                        assertEquals(box.w / box.h, ratio, .03f)
                        if (style.single && !pressure && quality == UltraQuality.HD) assertEquals(968, y)
                        if (style == UltraStyle.MEDIA && quality != UltraQuality.SMOOTH) assertEquals(1920, x)
                    }
                }
            }
        }
    }

    @Test fun factoryCornersMatchEachVisibleWindowAndRejectMaskedTouches() {
        for (style in UltraStyle.entries) for (pressure in listOf(false, true)) {
            val layout = ultraLayout(800f, 336f, pressure, style)
            val box = layout.videoMap
            for (mode in UltraMapMode.entries) {
                val options = defaults.copy(style = style, mapMode = mode, pressure = pressure)
                val view = ultraViewport(box, 1000, 720, options, UltraMapMode.LEFT,
                    touchBottom = layout.map.y + layout.map.h)
                val window = view.window
                assertEquals(if (options.fill) box else view.destination, window)
                assertNotNull(view.touch(window.cx, window.cy))
                assertNotNull(view.touch(window.x, window.cy))
                assertNotNull(view.touch(window.cx, window.y))
                assertNotNull(view.touch(window.x + window.w - .1f, window.cy))
                if (style == UltraStyle.MEDIA) {
                    assertEquals(0f, view.cornerRadius, 0f)
                    assertNotNull(view.touch(window.x + 1, window.y + 1))
                    assertNull(view.touch(window.cx, window.y + window.h - .1f))
                } else {
                    assertNotNull(view.touch(window.cx, window.y + window.h - .1f))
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
        val view = ultraViewport(map, 1000, 720, defaults, UltraMapMode.LEFT)
        assertEquals(100f, view.source.x)
        assertEquals(900f, view.source.w)
        assertEquals(.55f, view.touch(map.cx, map.cy)!!.first, .0001f)
        assertNull(view.touch(10f, map.cy))
        val full = ultraViewport(map, 848, 480, defaults.copy(mapMode = UltraMapMode.FULL), null)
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

    @Test fun floatingNightDockProtectsMapFromResidualIcons() {
        val zone = UltraBox(306f,7f,487f,213f)
        val detector = UltraDockDetector()
        fun sample(depth: Int, icons: Boolean = true) = detector.sample(IntArray(320 * 131) { i ->
            val x = i % 320
            when {
                x < 2 || x >= depth -> 0xff142e38.toInt()
                icons && x in 6..19 && i / 320 % 22 < 10 -> 0xfff0ffff.toInt()
                else -> 0xff243a44.toInt()
            }
        }, 320, 131)
        repeat(2) { assertNull(sample(24, false)) }
        assertNull(sample(19))
        assertNull(sample(24))
        val edge = sample(24)
        assertEquals(UltraMapMode.LEFT, edge)
        val boundary = detector.innerBoundary(1280, 527)
        assertEquals(100, boundary)
        assertEquals(75f, ultraMapSource(zone, 1280, 527, defaults, edge).x)
        val view = ultraViewport(zone, 1280, 527, defaults, edge, boundary)
        assertEquals(100f, view.source.x)
        assertEquals(60f, ultraMapSource(zone, 1280, 527, defaults, edge, 60).x)
        val center = view.touch(zone.x + zone.w / 2, zone.y + zone.h / 2)!!
        assertEquals(690f / 1280, center.first, .0001f)
        assertEquals(53f, ultraMapSource(zone, 1280, 527, defaults.copy(menuPercent = 10), edge, boundary).x)
        assertEquals(75f, ultraMapSource(zone, 1280, 527, defaults.copy(mapMode = UltraMapMode.LEFT), edge, boundary).x)
        assertEquals(0f, ultraMapSource(zone, 1280, 527, defaults.copy(mapMode = UltraMapMode.FULL), edge, boundary).x)
        detector.reset()
        assertEquals(0, detector.innerBoundary(1280, 527))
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
            assertEquals(side, stable)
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
        val dock = UltraMapMode.LEFT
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
            for (s in UltraMapMode.entries.map { it.title } + UltraQuality.entries.map { it.title } +
                UltraBarLayout.entries.map { it.title } + listOf("主屏布局", "仪表菜单栏裁切", "手动裁切比例", "自动计算",
                    "裁切比例", "手动", "布局示例", "实时预览", "四边归零", "恢复车型默认", "导入 GPX", "配置在线路线",
                    "添加照片", "更换照片", "投屏地图", "投屏仪表", "整屏", "共享手机屏幕")) {
                assertNotEquals(s, NiuLoc.tr(s))
            }
        } finally { Locale.setDefault(old) }
    }
}
