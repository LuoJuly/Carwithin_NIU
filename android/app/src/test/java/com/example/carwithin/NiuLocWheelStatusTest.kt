package com.example.carwithin

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

class NiuLocWheelStatusTest {
    private lateinit var previousLocale: Locale

    @Before
    fun setUp() {
        previousLocale = Locale.getDefault()
        NiuWheelCapture.resetForTest()
    }

    @After
    fun tearDown() {
        NiuWheelCapture.resetForTest()
        Locale.setDefault(previousLocale)
    }

    @Test
    fun englishWheelStatusUsesStructuredFieldsAndKeepsRawExportChinese() {
        Locale.setDefault(Locale.US)
        NiuWheelCapture.updateStatus(true, "监听中", 21, false, sourceId = 1)
        val snapshot = NiuWheelCapture.snapshot()
        assertEquals("Connected · Notification Listening · GATT v21 · Bus Normal", snapshot.liveStatusDisplay.displayText())
        assertEquals("已连接 · 通知 监听中 · GATT v21 · 总线 普通", snapshot.liveStatus)
        NiuWheelCapture.start()
        NiuWheelCapture.stop()
        val exported = NiuWheelCapture.exportText()
        assertTrue(exported.contains("连接状态：已连接 · 通知 监听中 · GATT v21 · 总线 普通"))
        assertFalse(exported.contains("Connected · Notification"))
        assertFalse(exported.contains("exported"))
    }

    @Test
    fun englishWheelPanelLabelsCountersAndChooserTitle() {
        Locale.setDefault(Locale.UK)
        assertEquals("Magic Wheel capture", NiuLoc.tr("魔术轮抓取"))
        assertEquals("Export Magic Wheel capture text", NiuLoc.tr("导出魔术轮抓取文本"))
        assertEquals(
            " · zoom in 2 · zoom out 1 · unknown notification 3",
            NiuLoc.template(" · 放大 {1} · 缩小 {2} · 未知通知 {3}", 2, 1, 3),
        )
        assertEquals("Status: Capturing · zoom in 2 · zoom out 1 · unknown notification 3",
            NiuLoc.tr("状态：") + NiuLoc.tr("抓取中") +
                NiuLoc.template(" · 放大 {1} · 缩小 {2} · 未知通知 {3}", 2, 1, 3))
        assertEquals("Bluetooth: ", NiuLoc.pick("蓝牙：", "Bluetooth: "))
    }

    @Test
    fun englishMapsAllWheelConnectionNotificationAndBusStates() {
        Locale.setDefault(Locale.US)
        assertEquals(
            "Not connected · Notification Not connected · GATT Unknown · Bus Unknown",
            NiuWheelLiveStatusDisplay(
                connection = NiuWheelConnectionDisplay.DISCONNECTED,
                notification = NiuWheelNotificationDisplay.NOT_CONNECTED,
            ).displayText(),
        )
        assertEquals(
            "Connecting · Notification Not enabled · GATT Unknown · Bus CAN",
            NiuWheelLiveStatusDisplay(
                connection = NiuWheelConnectionDisplay.CONNECTING,
                notification = NiuWheelNotificationDisplay.OFF,
                bus = NiuWheelBusDisplay.CAN,
            ).displayText(),
        )
        assertEquals(
            "Unknown · Notification Subscribing · GATT v20 · Bus Unknown",
            NiuWheelLiveStatusDisplay(
                connection = NiuWheelConnectionDisplay.UNKNOWN,
                notification = NiuWheelNotificationDisplay.SUBSCRIBING,
                protocolVersion = 20,
            ).displayText(),
        )
        val expected = mapOf(
            NiuWheelNotificationDisplay.STOPPING to "Stopping",
            NiuWheelNotificationDisplay.ERROR to "Error",
            NiuWheelNotificationDisplay.TIMEOUT to "Timed out",
        )
        for ((state, text) in expected) {
            assertEquals(
                "Unknown · Notification $text · GATT Unknown · Bus Unknown",
                NiuWheelLiveStatusDisplay(notification = state).displayText(),
            )
        }
        NiuWheelCapture.updateStatus(false, "未连接", null, null, sourceId = 2)
        assertEquals(
            "Not connected · Notification Not connected · GATT Unknown · Bus Unknown",
            NiuWheelCapture.snapshot().liveStatusDisplay.displayText(),
        )
        NiuWheelCapture.updateStatus(null, "未知", null, null, connectionLabel = "连接中", sourceId = 3)
        assertEquals(
            "Connecting · Notification Unknown · GATT Unknown · Bus Unknown",
            NiuWheelCapture.snapshot().liveStatusDisplay.displayText(),
        )
    }

    @Test
    fun chineseKeepsOriginalWheelDisplayAndPanelText() {
        Locale.setDefault(Locale.SIMPLIFIED_CHINESE)
        NiuWheelCapture.updateStatus(true, "监听中", 21, false, sourceId = 1)
        val snapshot = NiuWheelCapture.snapshot()
        assertEquals("已连接 · 通知 监听中 · GATT v21 · 总线 普通", snapshot.liveStatusDisplay.displayText())
        assertEquals(snapshot.liveStatus, snapshot.liveStatusDisplay.displayText())
        assertEquals("蓝牙：", NiuLoc.pick("蓝牙：", "Bluetooth: "))
        assertEquals("魔术轮抓取", NiuLoc.tr("魔术轮抓取"))
        assertEquals(
            " · 放大 2 · 缩小 1 · 未知通知 3",
            NiuLoc.template(" · 放大 {1} · 缩小 {2} · 未知通知 {3}", 2, 1, 3),
        )
    }
}
