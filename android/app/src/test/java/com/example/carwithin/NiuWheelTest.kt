package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuWheelTest {
    @Test fun classicAndLegacyCustomMappingsStaySeparate() {
        assertEquals(BarMapping.CLASSIC, BarMapping.resolve(null, false))
        assertEquals(BarMapping.CUSTOM, BarMapping.resolve(null, true))
        val classic = BarMapping.resolve("CLASSIC", true)
        assertEquals(BarMapping.CLASSIC, classic)
        assertEquals(BarGesture.PLUS.default, classic.action(BarGesture.PLUS, "BACK"))
        assertEquals(HandlebarAction.BACK, BarMapping.CUSTOM.action(BarGesture.PLUS, "BACK"))
        assertEquals(HandlebarAction.NONE, BarMapping.CUSTOM.action(BarGesture.DOUBLE_PLUS, "NONE"))
    }

    @Test fun settingsTakeEffectWithoutReplacingTheAuthorizedWheelSession() {
        val sent = mutableListOf<BarGesture>()
        val wheel = NiuWheelIntegration(true, false, sent::add)
        wheel.bindSession(Session())
        wheel.submit(2)
        wheel.update(false, true)
        assertEquals(NiuWheelOutcome.DISABLED, wheel.submit(2).outcome)
        wheel.update(true, true)
        wheel.submit(2)
        assertEquals(listOf(BarGesture.PLUS, BarGesture.MINUS), sent)
    }

    @Test fun bleWheelSettingsAndGestureDirectionStayIndependentFromWifi() {
        val defaults = NiuBleWheelSettings()
        assertTrue(defaults.wheelZoomEnabled)
        assertFalse(defaults.wheelInvert)
        assertEquals(HandlebarAction.NONE, defaults.wheelDoubleAction)
        assertEquals(NiuWheelMediaKey.NEXT, defaults.wheelDoubleKey)

        val prefs = MemoryPrefs()
        val saved = NiuBleWheelSettings(
            wheelZoomEnabled = true,
            wheelInvert = true,
            wheelDoubleAction = HandlebarAction.BACK,
            wheelDoubleKey = NiuWheelMediaKey.PREVIOUS,
        )
        NiuBleWheelSettingsStore.save(prefs, saved)
        assertEquals(saved, NiuBleWheelSettingsStore.load(prefs))
        prefs.edit().putString("wheelDoubleAction", "UNKNOWN")
            .putString("wheelDoubleKey", "UNKNOWN").apply()
        val safe = NiuBleWheelSettingsStore.load(prefs)
        assertEquals(HandlebarAction.NONE, safe.wheelDoubleAction)
        assertEquals(NiuWheelMediaKey.NEXT, safe.wheelDoubleKey)

        assertEquals(BarGesture.PLUS, NiuWheelDirection.ZOOM_IN.carLifeGesture(inverted = false))
        assertEquals(BarGesture.MINUS, NiuWheelDirection.ZOOM_IN.carLifeGesture(inverted = true))
        assertEquals(BarGesture.MINUS, NiuWheelDirection.ZOOM_OUT.carLifeGesture(inverted = false))
        assertEquals(BarGesture.PLUS, NiuWheelDirection.ZOOM_OUT.carLifeGesture(inverted = true))
        assertEquals(2, NiuWheelDirection.ZOOM_IN.mapZoomStep(2, inverted = false, enabled = true))
        assertEquals(-2, NiuWheelDirection.ZOOM_OUT.mapZoomStep(-2, inverted = false, enabled = true))
        assertEquals(1, NiuWheelDirection.ZOOM_IN.mapZoomStep(1, inverted = true, enabled = false))
    }

    @Test fun bleWheelDispatchHonorsOwnerModeInvertMapToggleAndStop() {
        val enabled = NiuBleWheelSettings()
        assertEquals(
            NiuBleWheelDispatch.Ignored,
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled, sessionReady = false,
                mapActive = true, mapZoomEnabled = true, mapStep = 0, carLifeActive = true),
        )
        assertEquals(
            NiuBleWheelDispatch.Ignored,
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled.copy(wheelZoomEnabled = false),
                sessionReady = true, mapActive = true, mapZoomEnabled = true, mapStep = 0, carLifeActive = true),
        )
        assertEquals(
            NiuBleWheelDispatch.MapZoom(1),
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled, sessionReady = true,
                mapActive = true, mapZoomEnabled = true, mapStep = 0, carLifeActive = true),
        )
        assertEquals(
            NiuBleWheelDispatch.MapZoom(-1),
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled.copy(wheelInvert = true), sessionReady = true,
                mapActive = true, mapZoomEnabled = true, mapStep = 0, carLifeActive = false),
        )
        assertEquals(
            NiuBleWheelDispatch.Ignored,
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled, sessionReady = true,
                mapActive = true, mapZoomEnabled = false, mapStep = 0, carLifeActive = true),
        )
        // Map zoom bounds/off still return ignored without drifting.
        assertEquals(
            NiuBleWheelDispatch.Ignored,
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled, sessionReady = true,
                mapActive = true, mapZoomEnabled = true, mapStep = 2, carLifeActive = false),
        )
        // Stopping map/CarLife owners falls back to ignored; no stale active owner.
        assertEquals(
            NiuBleWheelDispatch.Ignored,
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_OUT, enabled, sessionReady = true,
                mapActive = false, mapZoomEnabled = true, mapStep = 0, carLifeActive = false),
        )
        assertEquals(
            NiuBleWheelDispatch.CarLife(BarGesture.MINUS),
            niuBleDispatchWheel(NiuWheelDirection.ZOOM_IN, enabled.copy(wheelInvert = true), sessionReady = true,
                mapActive = false, mapZoomEnabled = true, mapStep = 0, carLifeActive = true),
        )
    }

    @Test fun mapZoomToggleRespectsDirectionAndBounds() {
        for (direction in NiuWheelDirection.entries) {
            for (inverted in listOf(false, true)) {
                assertEquals(1, direction.mapZoomStep(1, inverted, enabled = false))
                assertEquals(direction.zoomDelta(inverted), direction.mapZoomStep(0, inverted, enabled = true))
            }
        }
        assertEquals(2, NiuWheelDirection.ZOOM_IN.mapZoomStep(2, false, true))
        assertEquals(-2, NiuWheelDirection.ZOOM_OUT.mapZoomStep(-2, false, true))
    }

    @Test fun mediaKeysMatchOnlyDashboardOrSelectedDevice() {
        assertTrue(niuWheelDeviceMatches("NIU Link 9A43", "NIU Link+ 3A9A43"))
        assertTrue(niuWheelDeviceMatches("My dashboard", "My dashboard"))
        assertFalse(niuWheelDeviceMatches("NIU Link 0000", "NIU Link 9A43"))
        assertFalse(niuWheelDeviceMatches("Headphones", "NIU Link 9A43"))
        assertFalse(niuWheelDeviceMatches("", null))
    }

    @Test fun hidDownRepeatAndUpAreOneActionAndOtherKeysPassThrough() {
        val gate = NiuWheelMediaPress()
        var sent = 0
        val key = NiuWheelMediaKey.NEXT.code
        assertTrue(gate.handle(7, key, true, 0) { sent++; true })
        assertTrue(gate.handle(7, key, true, 1) { error("repeat") })
        assertFalse(gate.handle(9, key, false, 0) { error("unrelated release") })
        assertTrue(gate.handle(7, key, false, 0) { error("release") })
        assertFalse(gate.handle(7, key, true, 0) { false })
        assertFalse(gate.handle(7, key, false, 0) { error("unmapped release") })
        assertEquals(1, sent)
        assertTrue(gate.handle(7, key, true, 0) { true })
        gate.reset()
        assertFalse(gate.handle(7, key, false, 0) { error("stale release") })
    }

    @Test fun dashboardFramesValidateFieldLengthChecksumAndDirection() {
        val out = byteArrayOf(90, -91, 0, 8, 2, 67, 51, -78, 51, 52, -104, -106)
        val inside = out.copyOf().apply { this[9] = 53; this[10] = -103 }
        assertEquals(NiuWheelDirection.ZOOM_OUT, niuWheelNotification(out))
        assertEquals(NiuWheelDirection.ZOOM_IN, niuWheelNotification(inside))
        assertEquals(-1, niuWheelNotification(out)!!.zoomDelta(false))
        assertEquals(1, niuWheelNotification(inside)!!.zoomDelta(false))
        assertEquals(-1, niuWheelNotification(inside)!!.zoomDelta(true))
        for (i in out.indices) assertNull(niuWheelNotification(out.copyOf().apply { this[i]++ }))
        assertNull(niuWheelNotification(out.copyOf(11)))
        assertNull(niuWheelNotification(out + inside))
        assertNull(niuWheelNotification(out.copyOf().apply { this[9] = 54; this[10] = -102 }))
    }

    @Test fun ordinaryAndCanWheelFramesValidateStrictly() {
        val out = byteArrayOf(90, -91, 0, 8, 2, 67, 51, -78, 51, 52, -104, -106)
        val inside = out.copyOf().apply { this[9] = 53; this[10] = -103 }
        assertEquals(NiuWheelField.ORDINARY, niuWheelFrame(out)?.field)
        assertEquals(NiuWheelDirection.ZOOM_OUT, niuWheelNotification(out))
        assertEquals(NiuWheelDirection.ZOOM_IN, niuWheelNotification(inside))
        val canOut = byteArrayOf(90, -91, 0, 8, 2, 56, 51, 107, 51, 52, 70, -106)
        val canIn = canOut.copyOf().apply { this[9] = 53; this[10] = 71 }
        assertEquals(NiuWheelFrame(NiuWheelField.CAN, NiuWheelDirection.ZOOM_OUT), niuWheelFrame(canOut))
        assertEquals(NiuWheelFrame(NiuWheelField.CAN, NiuWheelDirection.ZOOM_IN), niuWheelFrame(canIn))
        assertEquals(-1, niuWheelNotification(canOut)!!.zoomDelta(false))
        assertEquals(1, niuWheelNotification(canIn)!!.zoomDelta(false))
        assertEquals(-1, niuWheelNotification(canIn)!!.zoomDelta(true))
        for (frame in listOf(out, inside, canOut, canIn)) {
            for (i in frame.indices) assertNull(niuWheelFrame(frame.copyOf().apply { this[i]++ }))
            assertNull(niuWheelFrame(frame.copyOf(frame.size - 1)))
            assertNull(niuWheelFrame(frame + 0))
            assertNull(niuWheelFrame(frame.copyOf().apply { this[9] = 54; this[10] = (this[10] + 1).toByte() }))
        }
        // Mismatched field prefix with another field's checksum must never decode.
        val mismatched = canOut.copyOf().apply { this[5] = 67; this[6] = 51; this[7] = -78; this[8] = 51 }
        assertNull(niuWheelFrame(mismatched))
    }

    @Test fun captureCountsRealFramesAndRedactsUnknownPackets() {
        NiuWheelCapture.resetForTest()
        val ordinaryIn = byteArrayOf(90, -91, 0, 8, 2, 67, 51, -78, 51, 53, -103, -106)
        val canOut = byteArrayOf(90, -91, 0, 8, 2, 56, 51, 107, 51, 52, 70, -106)
        val secret = "SECRET-TOKEN-123".toByteArray()
        NiuWheelCapture.record(ordinaryIn, 20, false, "LISTENING", at = 1000L)
        assertEquals(0, NiuWheelCapture.snapshot().zoomIn)
        NiuWheelCapture.updateStatus(false, "未连接", null, null)
        assertTrue(NiuWheelCapture.liveStatusText().contains("未连接"))
        NiuWheelCapture.start()
        assertEquals(0, NiuWheelCapture.snapshot().zoomIn + NiuWheelCapture.snapshot().zoomOut + NiuWheelCapture.snapshot().unknown)
        assertEquals(1, NiuWheelCapture.snapshot().entries.size)
        NiuWheelCapture.record(ordinaryIn, 20, false, "LISTENING", at = 1000L)
        NiuWheelCapture.record(canOut, 21, true, "LISTENING", at = 1100L)
        NiuWheelCapture.record(secret, 20, null, "LISTENING", at = 1200L)
        NiuWheelCapture.updateStatus(true, "监听中", 21, true, sourceId = 1)
        NiuWheelCapture.updateStatus(false, "未连接", null, null, sourceId = 2)
        assertTrue(NiuWheelCapture.liveStatusText().contains("已连接"))
        assertTrue(NiuWheelCapture.liveStatusText().contains("监听中"))
        val snap = NiuWheelCapture.snapshot()
        assertTrue(snap.capturing)
        assertEquals(1, snap.zoomIn)
        assertEquals(1, snap.zoomOut)
        assertEquals(1, snap.unknown)
        assertTrue(snap.entries.any { it.contains("开始抓取") })
        assertTrue(snap.entries.any { it.contains("普通 U16 10 00 7F") && it.contains("值 2") })
        assertTrue(snap.entries.any { it.contains("CAN U16 05 00 38") && it.contains("值 1") })
        assertTrue(snap.entries.any { it.contains("未知通知") })
        assertTrue(snap.entries.any { it.contains("监听中") && it.contains("v21") && it.contains("CAN") })
        assertFalse(snap.entries.any { it.contains("SECRET-TOKEN-123") })
        NiuWheelCapture.updateStatus(false, "未连接", null, null, sourceId = 1)
        NiuWheelCapture.stop()
        NiuWheelCapture.record(ordinaryIn, 20, false, "LISTENING", at = 1300L)
        assertFalse(NiuWheelCapture.snapshot().capturing)
        val exported = NiuWheelCapture.exportText()
        assertTrue(exported.contains("本机测试按钮不计入"))
        assertTrue(exported.contains("开始抓取"))
        assertTrue(exported.contains("停止抓取"))
        assertTrue(exported.contains("连接状态：未连接"))
        assertTrue(exported.contains("放大 1"))
        assertTrue(exported.contains("缩小 1"))
        assertTrue(exported.contains("未知通知 1"))
        assertFalse(exported.contains("SECRET-TOKEN-123"))
        NiuWheelCapture.resetForTest()
        NiuWheelCapture.start()
        NiuWheelCapture.stop()
        val zero = NiuWheelCapture.exportText()
        assertTrue(zero.contains("放大 0") && zero.contains("缩小 0") && zero.contains("未知通知 0"))
        NiuWheelCapture.resetForTest()
    }

    @Test fun auxiliaryLinkOnlyForPlainInstrumentWifiWithoutConflict() {
        fun eligible(
            mode: NiuConnectionMode? = NiuConnectionMode.DASHBOARD_WIFI,
            compat: Boolean = false,
            wheel: Boolean = true,
            preset: String? = "aa",
            vehicle: String? = "aa",
            other: Boolean = false,
            setup: Boolean = false,
            running: Boolean = true,
            independent: Boolean = false,
            test: Boolean = false,
        ) = niuWheelAuxiliaryEligible(
            usesNiu = true, outputRunning = running, connectionMode = mode,
            dashboardCompatibility = compat, wheelEnabled = wheel,
            selectedPresetDigest = preset, currentVehicleDigest = vehicle,
            otherBleSessionActive = other, setupBleActive = setup,
            independentNavigationActive = independent, testPattern = test,
        )
        assertTrue(eligible())
        assertTrue(eligible(running = false, independent = true))
        assertFalse(eligible(running = false))
        assertFalse(eligible(running = false, independent = true, test = true))
        assertFalse(eligible(mode = NiuConnectionMode.PHONE_HOTSPOT))
        assertFalse(eligible(mode = NiuConnectionMode.WIFI_DIRECT_P2P))
        assertFalse(eligible(mode = NiuConnectionMode.CONFIGURED_NETWORK))
        assertFalse(eligible(compat = true))
        assertFalse(eligible(wheel = false))
        assertFalse(eligible(preset = null))
        assertFalse(eligible(vehicle = null))
        assertFalse(eligible(preset = "aa", vehicle = "bb"))
        assertFalse(eligible(other = true))
        assertFalse(eligible(setup = true))
        assertFalse(eligible(running = false))
    }

    @Test fun liveRotationRequiresCurrentGrantAndDoesNotReplaceAdapter() {
        val sent = mutableListOf<BarGesture>()
        val integration = NiuWheelIntegration(true, false, sent::add)
        var current = true
        val grant = NiuLiveWheelSession { current }
        repeat(2) { integration.submit(2, grant) }
        current = false
        assertEquals(NiuWheelOutcome.NOT_READY, integration.submit(2, grant).outcome)
        assertEquals(NiuWheelOutcome.NOT_BOUND, integration.submit(2).outcome)
        assertEquals(listOf(BarGesture.PLUS, BarGesture.PLUS), sent)
    }

    private class MemoryPrefs : android.content.SharedPreferences {
        private val values = mutableMapOf<String, Any?>()
        override fun getAll(): MutableMap<String, *> = HashMap(values)
        override fun getString(key: String?, defValue: String?): String? =
            values[key] as? String ?: defValue
        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? =
            defValues
        override fun getInt(key: String?, defValue: Int): Int =
            values[key] as? Int ?: defValue
        override fun getLong(key: String?, defValue: Long): Long =
            values[key] as? Long ?: defValue
        override fun getFloat(key: String?, defValue: Float): Float =
            values[key] as? Float ?: defValue
        override fun getBoolean(key: String?, defValue: Boolean): Boolean =
            values[key] as? Boolean ?: defValue
        override fun contains(key: String?): Boolean = values.containsKey(key)
        override fun edit(): android.content.SharedPreferences.Editor = object : android.content.SharedPreferences.Editor {
            private val pending = mutableMapOf<String, Any?>()
            private val removed = mutableSetOf<String>()
            override fun putString(key: String?, value: String?) =
                apply { key?.let { pending[it] = value; removed.remove(it) } }
            override fun putStringSet(key: String?, values: MutableSet<String>?) =
                apply { key?.let { pending[it] = values; removed.remove(it) } }
            override fun putInt(key: String?, value: Int) =
                apply { key?.let { pending[it] = value; removed.remove(it) } }
            override fun putLong(key: String?, value: Long) =
                apply { key?.let { pending[it] = value; removed.remove(it) } }
            override fun putFloat(key: String?, value: Float) =
                apply { key?.let { pending[it] = value; removed.remove(it) } }
            override fun putBoolean(key: String?, value: Boolean) =
                apply { key?.let { pending[it] = value; removed.remove(it) } }
            override fun remove(key: String?) = apply { key?.let { removed.add(it) } }
            override fun clear() = apply { values.clear() }
            override fun commit(): Boolean {
                removed.forEach { values.remove(it) }
                values.putAll(pending)
                return true
            }
            override fun apply() { commit() }
        }
        override fun registerOnSharedPreferenceChangeListener(
            listener: android.content.SharedPreferences.OnSharedPreferenceChangeListener?,
        ) = Unit
        override fun unregisterOnSharedPreferenceChangeListener(
            listener: android.content.SharedPreferences.OnSharedPreferenceChangeListener?,
        ) = Unit
    }

    private class Session(private var ready: Boolean = true) : NiuAuthorizedWheelSession {
        var stopped = false
        override fun isReady(): Boolean = ready
        override fun stop() { stopped = true }
    }

    @Test fun onlyRotationOneAndTwoMapToDirections() {
        assertEquals(NiuWheelDirection.ZOOM_OUT, NiuWheelDirection.fromDbAppCmd(1))
        assertEquals(NiuWheelDirection.ZOOM_IN, NiuWheelDirection.fromDbAppCmd(2))
        for (raw in listOf(0, 3, 4, 9, -1)) assertNull(NiuWheelDirection.fromDbAppCmd(raw))
    }

    @Test fun carLifeReadsTheCurrentMappingAndRespectsInversion() {
        val bindings = mutableMapOf(BarGesture.PLUS to HandlebarAction.BACK, BarGesture.MINUS to HandlebarAction.VOICE)
        val sent = mutableListOf<HandlebarAction>()
        fun controller(inverted: Boolean) = NiuWheelIntegration(true, inverted) { sent.add(bindings.getValue(it)) }
        val normal = controller(false)
        val reversed = controller(true)
        for (wheel in listOf(normal, reversed)) {
            wheel.bindSession(Session())
            wheel.submit(2)
            wheel.submit(1)
        }
        bindings[BarGesture.PLUS] = HandlebarAction.OK
        normal.submit(2)
        assertEquals(listOf(HandlebarAction.BACK, HandlebarAction.VOICE, HandlebarAction.VOICE,
            HandlebarAction.BACK, HandlebarAction.OK), sent)
    }

    @Test fun rejectedRotationsNeverSendCarLifeActions() {
        val disabled = NiuWheelIntegration(false, false) { error("disabled") }
        assertEquals(NiuWheelOutcome.DISABLED, disabled.submit(2, Session()).outcome)
        val wheel = NiuWheelIntegration(true, false) { error("invalid") }
        assertEquals(NiuWheelOutcome.NOT_BOUND, wheel.submit(2).outcome)
        assertEquals(NiuWheelOutcome.NOT_READY, wheel.submit(2, Session(false)).outcome)
        assertEquals(NiuWheelOutcome.IGNORED_COMMAND, wheel.submit(7, Session()).outcome)
        val session = Session()
        wheel.bindSession(session)
        wheel.stop()
        assertTrue(session.stopped)
        assertEquals(NiuWheelOutcome.NOT_BOUND, wheel.submit(1, session).outcome)
    }
}
