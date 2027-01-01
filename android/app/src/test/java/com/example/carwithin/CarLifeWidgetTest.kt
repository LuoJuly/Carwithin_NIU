package com.example.carwithin

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CarLifeWidgetTest {
    @Test fun localPictureAloneDoesNotImplyNiuCasting() {
        val live = ProjectionState(model = InstrumentModel.NIU_NXT_MASTER_2025,
            carLifeRunning = true, pictureReady = true)
        assertEquals(CarLifeWidgetStatus.PREVIEW, CarLifeWidgetStatus.from(live))
        assertEquals(CarLifeWidgetStatus.CONNECTING, CarLifeWidgetStatus.from(live.copy(connecting = true)))
        val casting = live.copy(connected = true, outputRunning = true)
        assertEquals(CarLifeWidgetStatus.CASTING, CarLifeWidgetStatus.from(casting))
        assertEquals(CarLifeWidgetStatus.PREVIEW, CarLifeWidgetStatus.from(casting.copy(connected = false)))
        assertEquals(CarLifeWidgetStatus.PREVIEW, CarLifeWidgetStatus.from(casting.copy(testPattern = true)))
        assertEquals(CarLifeWidgetStatus.IDLE, CarLifeWidgetStatus.from(live.copy(carLifeRunning = false)))
        assertEquals(CarLifeWidgetStatus.CASTING, CarLifeWidgetStatus.from(live.copy(model = InstrumentModel.BROWSER)))
    }

    @Test fun adaptsToCurrentBounds() {
        assertEquals(WidgetSize.SMALL, WidgetSize.forBounds(145, 150))
        assertEquals(WidgetSize.WIDE, WidgetSize.forBounds(330, 155))
        assertEquals(WidgetSize.LARGE, WidgetSize.forBounds(310, 325))
    }

    @Test fun readingExpiresAfterFifteenMinutes() {
        val reading = WidgetReading(NiuKqiBatteryInfo(0, 0), 100L)
        assertFalse(reading.fresh(99L))
        assertTrue(reading.fresh(900099L))
        assertFalse(reading.fresh(900100L))
    }

    @Test fun homeCachesOnlyTheSelectedAngleAcrossThemesAndRejectsOtherVehicles() {
        val art = NiuWidgetArt(listOf("side"), listOf("side-dark"), listOf("front"), listOf("front-dark", "front"))
        assertEquals(listOf("front", "front-dark"), art.homeImages)
        assertTrue(NiuWidgetArt(day = listOf("side")).homeImages.isEmpty())
        val bytes = NiuHomePortrait.owner("vehicleA") + byteArrayOf(7)
        fun read(sn: String?) = bytes.inputStream().let { java.io.DataInputStream(it) }.use {
            if (NiuHomePortrait.accepts(it, sn?.let(NiuHomePortrait::owner))) it.read() else null
        }
        assertEquals(7, read("vehicleA"))
        assertNull(read("vehicleB"))
        assertEquals(7, read(null))
    }

    @Test fun selectOnlyPublicNiuAssets() {
        val art = NiuWidgetArt.parse(JSONObject().put("index_scooter_img", "//img.niu.com/car.png")
            .put("list_scooter_img", "http://img.niucache.com/list.png")
            .put("index_scooter_img_dark", "https://cdn.niu.net/dark.png"))
        assertEquals(listOf("https://img.niu.com/car.png", "https://img.niucache.com/list.png"), art.day)
        assertEquals(listOf("https://cdn.niu.net/dark.png"), art.night)
        assertEquals("https://img.niucache.com/list.png", art.preferred(false).first())
        assertEquals("https://img.niucache.com/list.png", art.preferred(true).first())
        assertEquals(3, art.preferred(true).size)
        assertEquals("U MAX" to "动力版", niuHomeVehicleLabel("U MAX · U MAX 动力版 · SN …1234"))
        assertEquals(null, niuHomeVehicleLabel(null))
        listOf("https://niu.com.example.org/a", "https://user@niu.com/a", "file:///a", "https://badniu.com/a", "")
            .forEach { assertTrue(NiuWidgetArt.parse(JSONObject().put("index_scooter_img", it)).day.isEmpty()) }
    }
}
