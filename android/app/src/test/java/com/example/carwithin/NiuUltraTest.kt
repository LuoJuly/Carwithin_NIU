package com.example.carwithin

import java.io.File
import java.util.Locale
import java.util.zip.ZipFile
import org.json.JSONObject
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

class NiuUltraTest {
    @Test fun pressureRowHasEqualMarginsIncludingTheUnitAcrossStyles() {
        val edge = UltraPressureRow.valueOffset + 36f / 2
        assertEquals(-edge, UltraPressureRow.iconOffset - 16f / 2, .01f)
        assertEquals(-(UltraPressureRow.unitX + 8), UltraPressureRow.frontCenter - edge, .01f)
        assertTrue(UltraPressureRow.frontCenter + edge < UltraPressureRow.rearCenter - edge)
        assertTrue(UltraPressureRow.rearCenter + edge < UltraPressureRow.unitX - 8)
        assertTrue(UltraPressureRow.unitX + 8 < 78)
        for ((w, h) in listOf(345f to 255f, 800f to 260f, 800f to 480f)) {
            for (style in UltraStyle.values()) for (ratio in UltraProportion.values()) {
                val footer = requireNotNull(ultraLayout(w, h, true, style, ratio).footer)
                assertEquals(w / 2, footer.cx, .01f)
            }
        }
    }

    @Test fun mediaPressureStaysInsideGlassOnBothScreenShapes() {
        for ((w,h) in listOf(345f to 255f, 800f to 260f, 800f to 480f)) {
            for (ratio in UltraProportion.values()) {
                val layout = ultraLayout(w,h,true,UltraStyle.MEDIA,ratio)
                val footer = requireNotNull(layout.footer)
                assertEquals(UltraBox(0f, 0f, w, h), layout.videoMap)
                assertEquals(layout.map.h, layout.left.y, .001f)
                assertEquals(h, layout.left.y + layout.left.h, .001f)
                assertEquals(w/2, layout.left.cx, .01f)
                assertEquals(w/2, footer.cx, .01f)
                assertTrue(footer.y >= layout.left.y && footer.y + footer.h <= h)
            }
        }
    }

    @Test fun mediaSpeedMovesWithoutChangingFactoryScale() {
        val src = UltraMediaSpeed.source
        for ((w,h) in listOf(345f to 255f, 640f to 260f, 800f to 260f, 800f to 480f,
                             1920f to 720f, 1280f to 260f)) {
            for (ratio in UltraProportion.values()) {
                val off = ultraLayout(w, h, false, UltraStyle.MEDIA, ratio)
                val on = ultraLayout(w, h, true, UltraStyle.MEDIA, ratio)
                val single = UltraMediaSpeed.frame(off.left, off.footer != null)
                val raised = UltraMediaSpeed.frame(on.left, on.footer != null)
                val scale = raised.w / src.w
                assertEquals(single.w, raised.w, .001f)
                assertEquals(single.h, raised.h, .001f)
                assertEquals(scale, raised.h / src.h, .001f)
                if (w == 1920f) assertEquals(1f, scale, .001f)
                assertEquals(w / 2, raised.cx, .001f)
                assertEquals(single.cx, raised.cx, .001f)
                assertEquals(off.left.cy, single.cy, .001f)
                assertEquals(on.left.h * .215f, single.cy - raised.cy, .001f)
                assertEquals(off.left, on.left)
                if (h == 260f) {
                    assertEquals(if (ratio == UltraProportion.GOLDEN) 49f else 57f, on.left.h, 0f)
                    if (w == 640f) assertEquals(1f / 3, scale, .001f)
                }
                // The glyphs occupy 64 px of the 106 px source slot.
                assertTrue(raised.cy - 32f * scale >= on.left.y)
                assertTrue(raised.cy + 32f * scale <= requireNotNull(on.footer).y)
            }
        }
    }

    @Test fun mediaMissingSpeedAndPressureAreDisplayOnly() {
        val strip = UltraBox(0f, 211f, 640f, 49f)
        val empty = UltraReadings.from(NiuRideStats(), NiuDashValues(), true)
        assertNull(empty.speed)
        assertEquals("0", empty.mediaSpeedText)
        assertFalse(empty.hasMediaPressure)
        val centered = UltraMediaSpeed.frame(strip, empty.hasMediaPressure)
        assertEquals(strip.cy, centered.cy, .001f)
        val wheels = NiuDashValues(backPressureBar = 2.4)
        val live = UltraReadings.from(NiuRideStats(speedKmh = 32.0, hasRecentFix = true), wheels, true)
        assertEquals("32", live.mediaSpeedText)
        assertTrue(live.hasMediaPressure)
        val raised = UltraMediaSpeed.frame(strip, live.hasMediaPressure)
        assertTrue(raised.cy < centered.cy)
        assertEquals(raised.h, centered.h, .001f)
        assertFalse(UltraReadings.from(NiuRideStats(), wheels, false).hasMediaPressure)
        assertTrue(UltraReadings.from(NiuRideStats(), NiuDashValues(
            frontPressureBar = 2.3, frontWheelHistorical = true), true).hasMediaPressure)
        assertFalse(UltraReadings.from(NiuRideStats(), NiuDashValues(
            frontPressureBar = Double.NaN, backPressureBar = -1.0), true).hasMediaPressure)
    }

    @Test fun mediaStripFollowsMapAndKeepsItsPaletteNearTwilight() {
        assertTrue(ultraMediaNight(40, false))
        assertFalse(ultraMediaNight(210, true))
        assertTrue(ultraMediaNight(128, true))
        assertFalse(ultraMediaNight(128, false))
    }

    @Test fun keepStreamingUntilNewestSceneHasAFrame() {
        val state = UltraSceneSwitch<String>()
        val a = UltraOptions(enabled = true, archive = UltraThemes.supported.first(), style = UltraStyle.RING)
        val b = a.copy(style = UltraStyle.SINGLE_RING, archive = UltraThemes.supported.first { it.includesSingle })
        val original = state.select(a, false)!!
        assertTrue(state.publish(original, "a"))
        val other = state.select(b, false)!!
        assertTrue(state.publish(original, "a2"))
        assertEquals(a to "a2", state.visible)
        assertNull(state.select(a, false))
        val newest = state.select(b, false)!!
        assertFalse(state.publish(other, "stale"))
        assertNull(state.select(b.copy(pressure = true), false))
        assertEquals(a.copy(pressure = true) to "a2", state.visible)
        assertTrue(state.publish(newest, "b"))
        assertFalse(state.publish(original, "late"))
        assertEquals(b.copy(pressure = true) to "b", state.visible)
        val reload = state.select(b, true)!!
        assertTrue(state.failed(reload))
        assertFalse(state.publish(reload, "invalid"))
        assertTrue(state.publish(newest, "b2"))
        assertEquals(b to "b2", state.visible)
        val recolor = state.select(b.copy(color = "red"), false)!!
        assertTrue(state.publish(recolor, "red"))
        assertEquals("red", state.visible?.first?.palette)
    }

    @Test fun failedActiveThemeDropsBakedSpeedAndCanReload() {
        val state = UltraSceneSwitch<String>()
        val options = UltraOptions(enabled = true, archive = UltraThemes.supported.first())
        val active = state.select(options, false)!!
        assertTrue(state.publish(active, "28 km/h"))
        assertTrue(state.failed(active))
        assertNull(state.active)
        assertEquals(options to null, state.visible)
        assertFalse(state.publish(active, "late"))
        val retry = state.select(options, true)!!
        assertTrue(state.publish(retry, "0 km/h"))
        assertEquals(options to "0 km/h", state.visible)
    }

    @Test fun losingActiveThemeWhileSwitchingDoesNotCancelReplacement() {
        val state = UltraSceneSwitch<String>()
        val a = UltraOptions(enabled = true, archive = UltraThemes.supported.first())
        val b = a.copy(pressure = true, scale = a.scale + 10)
        val active = state.select(a, false)!!
        assertTrue(state.publish(active, "moving"))
        val pending = state.select(b, false)!!
        assertTrue(state.failed(active))
        assertEquals(b to null, state.visible)
        assertEquals(pending, state.pending)
        assertTrue(state.publish(pending, "stopped"))
        assertFalse(state.failed(active))
        assertEquals(b to "stopped", state.visible)
    }

    @Test fun liveSpeedSupersedesDelayedDataAndClearsOnFixLoss() {
        val old = UltraReadings(speed = 28, charge = 75, range = 115)
        val stopped = NiuRideStats(speedKmh = 0.0, hasRecentFix = true)
        assertEquals(old.copy(speed = 0), old.withSpeedFrom(stopped))
        assertEquals(old.copy(speed = null), old.withSpeedFrom(stopped.copy(hasRecentFix = false)))
        assertSame(old, old.withSpeedFrom(stopped.copy(speedKmh = 28.1)))
    }

    @Test fun independentMapPacingIncludesDrawTimeAndYieldsOnOverrun() {
        assertEquals(100L, ultraMapDelayMs(0))
        assertEquals(70L, ultraMapDelayMs(30))
        assertEquals(1L, ultraMapDelayMs(150))
    }

    @Test fun localLayoutChangesNeverRenegotiateVideo() {
        val a = UltraOptions(enabled = true)
        for (style in UltraStyle.entries) for (color in style.colors) {
            val next = a.copy(style = style, archive = UltraThemes.supported.last(),
                color = color, pressure = true, proportion = UltraProportion.LARGE, singlePower = true)
            assertFalse(a.changesVideoRequest(next))
        }
        assertTrue(a.changesVideoRequest(a.copy(menuPercent = 12)))
        assertTrue(a.changesVideoRequest(a.copy(quality = UltraQuality.entries.first { it != a.quality })))
    }

    @Test fun independentMapChangesOnlyTheMapSlot() {
        val options = UltraOptions(enabled = true, music = true, phoneCluster = true,
            vehicle = UltraOutput.MAIN, mapMode = UltraMapMode.RIGHT, menuPercent = 12)
        val local = options.withMapSource(true)
        assertEquals(options.copy(independentMap = true, music = false), local)
        assertEquals(options.copy(music = false), local.withMapSource(false))
    }

    @Test fun independentNiuSourceRoundTrip() {
        val cluster = UltraOptions(enabled = true, style = UltraStyle.SINGLE_RING,
            singlePower = true, color = "blue", pressure = true)
        val map = cluster.withMapSource(true)
        assertEquals(NiuWifiSourceMode.NAVIGATION, map.projectionSource())
        assertEquals(cluster, map.onProjectionSelected(NiuWifiSourceMode.CARLIFE))
        assertEquals(map, map.onProjectionSelected(NiuWifiSourceMode.DASHBOARD))
        assertEquals(NiuWifiSourceMode.CARLIFE, map.copy(enabled = false).projectionSource())
        assertEquals(NiuWifiSourceMode.CARLIFE, cluster.projectionSource())
    }

    @Test fun stockModeAndSupportedOutputs() {
        assertFalse(UltraOptions().enabled)
        assertFalse(UltraOptions().fill)
        assertTrue(InstrumentModel.NIU_BLE.isNiuProjection)
        assertFalse(InstrumentModel.BROWSER.isNiuProjection)
        assertTrue(InstrumentModel.entries.any { it.usesNiu && it.isNiuProjection })
    }

    @Test fun landscapeAndCompactLayout() {
        for (w in listOf(64, 345, 480, 800, 1024, 1920)) for (h in listOf(64, 255, 336, 420, 480, 720)) {
            for (pressure in listOf(true, false)) {
                val layout = ultraLayout(w.toFloat(), h.toFloat(), pressure)
                val boxes = listOfNotNull(layout.left, layout.map, layout.right, layout.footer)
                assertEquals(pressure, layout.footer != null)
                assertEquals(layout.left.w, layout.left.h, .001f)
                for ((index, a) in boxes.withIndex()) {
                    assertTrue(a.x >= 0 && a.y >= 0 && a.w > 0 && a.h > 0)
                    assertTrue(a.x + a.w <= w + .01f && a.y + a.h <= h + .01f)
                    for (b in boxes.drop(index + 1)) {
                        assertTrue("$w × $h $a / $b", a.x + a.w <= b.x + .01f || a.y + a.h <= b.y + .01f ||
                            b.x + b.w <= a.x + .01f || b.y + b.h <= a.y + .01f)
                    }
                }
            }
        }
        val wide = ultraLayout(800f, 336f, true)
        assertEquals(400f, wide.map.cx, .001f)
        assertTrue(wide.left.cx < wide.map.x && wide.map.cx < wide.right.x)
        for ((w, h) in listOf(800 to 480, 800 to 336, 480 to 192)) {
            val panel = ultraLayout(w.toFloat(), h.toFloat(), false)
            assertTrue(panel.left.cx < panel.map.x && panel.right.x > panel.map.cx)
            assertEquals(w / 2f, panel.map.cx, .01f)
            assertTrue(panel.map.w / panel.map.h >= .88f)
        }
        val narrow = ultraLayout(345f, 255f, false)
        assertTrue(narrow.map.cy < narrow.left.y)
    }

    @Test fun previewRouteFitsAllInstrumentWindows() {
        for ((w, h) in listOf(800 to 336, 800 to 260, 800 to 480, 480 to 192, 1024 to 600)) {
            val scale = minOf(960f / w, 600f / h)
            for (style in UltraStyle.entries) for (ratio in UltraProportion.entries) {
                for (pressure in listOf(false, true)) {
                    val layout = ultraLayout((w * scale).toInt().toFloat(), (h * scale).toInt().toFloat(),
                        pressure, style, ratio)
                    val map = layout.videoMap
                    val route = UltraPreviewRoute(map.w, map.h, layout.mapFraction)
                    for (box in listOf(route.turn, route.demo, route.logo, route.arrow)) {
                        assertTrue(box.x >= 0 && box.y >= 0)
                        assertTrue(box.x + box.w <= route.w && box.y + box.h <= route.visibleH)
                    }
                    assertTrue(route.turn.x + route.turn.w < route.demo.x)
                    assertTrue(route.turn.y + route.turn.h < route.bendY)
                    assertTrue(route.arrow.y > route.bendY + 18)
                    assertTrue(route.arrow.x + route.arrow.w < route.logo.x)
                    val options = UltraOptions(style = style, pressure = pressure, proportion = ratio,
                        mapMode = UltraMapMode.FILL)
                    val view = ultraViewport(map, map.w.toInt(), map.h.toInt(), options, null)
                    assertEquals(map, view.window)
                    assertEquals(0f, view.source.x, .001f)
                    assertEquals(map.w, view.source.w, .001f)
                    assertEquals(map.h, view.source.h, .001f)
                }
            }
        }
    }

    @Test fun fitKeepsEveryEdgeAndFillCropsSymmetrically() {
        val map = ultraLayout(800f, 336f, false).map
        for ((width, height) in listOf(848 to 480, 800 to 336, 720 to 1280, 345 to 255)) {
            val fit = map.place(width, height, false)
            val crop = map.place(width, height, true)
            assertTrue(fit.w <= map.w + .001f && fit.h <= map.h + .001f)
            assertTrue(crop.w >= map.w - .001f && crop.h >= map.h - .001f)
            for (box in listOf(fit, crop)) {
                assertEquals(width.toFloat() / height, box.w / box.h, .001f)
                assertEquals(map.cx, box.cx, .001f)
                assertEquals(map.cy, box.cy, .001f)
            }
        }
    }

    @Test fun telemetryAndEnglish() {
        val previous = Locale.getDefault()
        try {
            Locale.setDefault(Locale.US)
            assertEquals("CarLife mode", NiuLoc.tr("CarLife 模式"))
            for (s in NiuLocTable064.entries.keys.filterNot { it.contains("{") })
                assertEquals(NiuLocTable064.entries[s], NiuLoc.tr(s))
            val stale = UltraReadings.from(NiuRideStats(speedKmh = 53.0), NiuDashValues(soc = 141), false)
            assertNull(stale.speed)
            assertNull(stale.charge)
            assertNull(stale.pressure)
            val fresh = UltraReadings.from(NiuRideStats(speedKmh = 28.7, hasRecentFix = true),
                NiuDashValues(soc = 0, socIsLastKnown = true, frontPressureBar = 2.3, frontWheelHistorical = true), true)
            assertEquals(29, fresh.speed)
            assertEquals(0, fresh.charge)
            assertTrue(fresh.lastKnown)
            assertEquals("Front 2.30   Rear — bar", fresh.pressure)
            val previous = UltraReadings.from(NiuRideStats(), NiuDashValues(
                frontPressureBar = 2.24, frontWheelHistorical = true,
                backPressureBar = 2.29, backWheelHistorical = true), true)
            assertEquals("Front 2.24   Rear 2.29 bar", previous.pressure)
            Locale.setDefault(Locale.SIMPLIFIED_CHINESE)
            assertEquals("主题库", NiuLoc.tr("主题库"))
        } finally { Locale.setDefault(previous) }
    }

    @Test fun catalogueAndLayoutSwitching() {
        val all = UltraThemes.supported
        assertEquals(5, all.size)
        assertEquals(36, all.sumOf { it.styles.size })
        assertEquals(9, all.flatMap { it.styles }.distinct().size)
        val single = all.first { it.includesSingle }
        val dual = all.first { !it.includesSingle }
        for (style in single.styles) {
            val options = UltraOptions(style = style).select(single)
            assertEquals(style, options.style)
            val switched = options.select(dual)
            assertTrue(switched.style in switched.available)
            assertFalse(switched.style.single)
            for (width in listOf(345f, 800f, 1920f)) {
                val layout = ultraLayout(width, 336f, true, style)
                val map = layout.map
                assertTrue(map.w > 0 && map.h > 0)
                assertTrue(map.y + map.h <= layout.footer!!.y + .01f)
                val d = layout.left
                assertTrue(map.x >= d.x + d.w - .01f || map.y + map.h <= d.y + .01f)
            }
        }
    }

    @Test fun rejectsUnknownArchive() {
        val bad = File.createTempFile("invalid-ultra", ".zip")
        try {
            assertTrue(runCatching { UltraThemes.verify(bad) }.isFailure)
        } finally { bad.delete() }
    }

    // Optional local integration test. No assets are bundled in the APK or repository.
    private fun verifyCatalogue(file: File, pack: UltraArchive) {
        ZipFile(file).use { zip ->
            fun read(name: String): JSONObject {
                val entry = zip.getEntry("AssetData/CarPlayPhone.assets/$name.json")
                return zip.getInputStream(entry).bufferedReader().use { JSONObject(it.readText()) }
            }
            val displays = read("package").getJSONArray("displays")
            val cluster = (0 until displays.length()).map { displays.getJSONObject(it) }
                .single { it.getString("type") == "cluster" }
            val layouts = cluster.getJSONArray("layouts")
            val theme = read("theme")
            assertEquals(pack.styles.size, layouts.length())
            for (index in 0 until layouts.length()) {
                val layout = layouts.getJSONObject(index)
                val key = layout.getString("layoutStyleID")
                val style = pack.styles.single { it.layoutId == layout.getString("id") }
                assertEquals(theme.getJSONObject("defaultPaletteIDs").getString(key), style.palette)
                assertEquals(theme.getJSONObject("layoutStyles").getJSONObject(key).keys().asSequence().toSet(),
                    style.colors.toSet())
            }
        }
    }

    @Test fun singlePowerTracksLiveBmsWithoutChangingSpeed() {
        val stats = NiuRideStats(speedKmh = 42.0, hasRecentFix = true)
        val data = NiuDashValues(powerWatts = -950.0, bmsFresh = true)
        val live = UltraReadings.from(stats, data, false)
        val stale = UltraReadings.from(stats, data.copy(bmsFresh = false), false)
        assertEquals("-0.95", live.powerText())
        assertEquals("—", stale.powerText())
        assertEquals("0.00", live.copy(powerWatts = 0.0).powerText())
        for (style in UltraStyle.entries) {
            val speed = UltraOptions(style = style)
            val power = speed.copy(singlePower = true)
            assertEquals(42, live.dialValue(speed))
            assertEquals(if (style.single) 48 else 42, live.dialValue(power))
            assertEquals(!style.single, power.sameScene(speed))
            if (style.single) {
                assertNull(stale.dialValue(power))
                assertEquals(100, live.copy(powerWatts = 3100.0).dialValue(power))
                assertEquals(32, live.dialValue(power.copy(powerLimit = 3000)))
            }
        }
    }

    @Test fun factoryArchivesOnHost() {
        val directory = System.getenv("CARWITHIN_ULTRA_TEST_DIR")
        assumeTrue(directory != null)
        System.load(File("build/ultra-host/Release", System.mapLibraryName("ultraluau")).absolutePath)
        val archives = File(checkNotNull(directory)).listFiles().orEmpty().filter { file ->
            file.name.startsWith("Apple-CarDDP-") && file.extension == "zip" &&
                UltraThemes.supported.any { it.size.toLong() == file.length() }
        }
        assertTrue(archives.isNotEmpty())
        val verified = archives.associateWith { UltraThemes.verify(it) }
        verified.forEach { (file, pack) -> verifyCatalogue(file, pack) }
        runBlocking {
            for ((archive, pack) in verified) for (theme in pack.styles) {
                var speedBytes = 0
                for (power in if (theme.single) listOf(false, true) else listOf(false)) {
                    val vm = UltraBridge.create()
                    assertNotEquals(0L, vm)
                    try {
                        UltraThemes.populate(archive) { name, bytes -> UltraBridge.add(vm, name, bytes) }
                        val scale = if (theme.single) 100 else UltraStyle.scales[theme.ordinal % UltraStyle.scales.size]
                        assertTrue("${archive.name} $theme", UltraBridge.start(vm, theme.layoutId, theme.palette, scale, power))
                        var before = byteArrayOf()
                        var after = byteArrayOf()
                        repeat(72) { tick ->
                            val first = tick < 36
                            val bytes = checkNotNull(UltraBridge.render(vm, tick / 30.0,
                                if (first) 12 else 45, if (first || power) 87 else 12, 98))
                            if (first) before = bytes else after = bytes
                        }
                        assertTrue("${archive.name} $theme", before.size > 1000 && after.size > 1000)
                        assertFalse("${archive.name} $theme", before.contentEquals(after))
                        if (!power) speedBytes = before.size
                        else assertTrue("Speed layers still present in $theme", before.size < speedBytes)
                        println("${archive.name} ${theme.name} power=$power ${before.size} -> ${after.size}")
                    } finally { UltraBridge.destroy(vm) }
                }
            }
        }
    }
}
