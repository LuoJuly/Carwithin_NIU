package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidUiReviewTest {
    @Test fun settingsSearchHasShortPlaceholderInBothLanguages() {
        val previous = java.util.Locale.getDefault()
        try {
            java.util.Locale.setDefault(java.util.Locale.SIMPLIFIED_CHINESE)
            assertEquals("搜索设置", NiuLoc.tr("搜索设置"))
            java.util.Locale.setDefault(java.util.Locale.ENGLISH)
            assertEquals("Search settings", NiuLoc.tr("搜索设置"))
            assertEquals("Brand and Projection Mode", NiuLoc.tr("品牌与投屏方式"))
        } finally {
            java.util.Locale.setDefault(previous)
        }
    }

    @Test fun imageResetKeepsDisplayAndReconnectFieldsForEveryModel() {
        NiuPhotoModel.entries.forEach { model ->
            val image = NiuPhotoReset.IMAGE.keys(model)
            val all = NiuPhotoReset.ALL.keys(model)
            val prefix = model.name + "."
            assertEquals(setOf("autoReconnect", "stretchVideo", "aspectEnabled", "aspectX", "aspectY")
                .mapTo(mutableSetOf()) { prefix + it }, all - image)
            assertTrue(all.containsAll(image))
            assertTrue(NiuPhotoField.entries.all { prefix + it.name in image })
            assertTrue(image.all { it.startsWith(prefix) || it == "fast" })
            assertEquals(model == NiuPhotoModel.WIND, "fast" in image)
        }
    }

    @Test fun protocolDraftsRetainIncompleteTextAndOnlySaveTheSelectedProtocol() {
        val defaults = NiuBleTransferConfig()
        val drafts = listOf(20, 21).associateWith { NiuBleModelDraft(defaults) }
        val field = NiuBleTransferNumericField.CHUNK_INTERVAL_MS
        drafts.getValue(20).apply {
            numbers.value = numbers.value + (field to "")
            config.value = config.value.copy(staticKeepAlive = true)
            assertTrue(modified)
        }
        drafts.getValue(21).apply {
            assertFalse(modified)
            restore(defaults.copy(autoNavigationEntry = true))
            assertTrue(modified)
            restore(config.value, committed = true)
            assertFalse(modified)
        }
        drafts.getValue(20).apply {
            assertTrue(modified)
            assertEquals("", numbers.value[field])
            assertTrue(config.value.staticKeepAlive)
            restore(defaults)
            assertFalse(modified)
        }
    }

    @Test fun advancedSearchOverridesCollapsedStateOnlyForMatchingDestinations() {
        listOf("高级传输", "时序与保活", "回执与超时", "有限自动重连").forEach { target ->
            assertTrue(bleAdvancedAfterSearch(false, target))
        }
        assertFalse(bleAdvancedAfterSearch(false, null))
        assertFalse(bleAdvancedAfterSearch(false, "图片参数"))
        assertTrue(bleAdvancedAfterSearch(true, null))
        assertTrue(wifiAdvancedAfterSearch(false, "高级传输", null))
        assertTrue(wifiAdvancedAfterSearch(false, "大帧动态压缩", WifiOutputPanel.PROTECT))
        assertTrue(wifiAdvancedAfterSearch(false, "主动延迟", WifiOutputPanel.FRAGMENTS))
        assertTrue(wifiAdvancedAfterSearch(false, "启动与握手", WifiOutputPanel.HANDSHAKE))
        assertTrue(wifiAdvancedAfterSearch(false, "链路卡顿自动重连", WifiOutputPanel.HEARTBEAT))
        assertFalse(wifiAdvancedAfterSearch(false, "发送帧率", WifiOutputPanel.SIZE))
        assertFalse(wifiAdvancedAfterSearch(false, "固定码率", WifiOutputPanel.ENCODING))
        assertTrue(wifiAdvancedAfterSearch(true, null, null))
    }

    @Test fun hiddenInvalidIntervalsFallBackToSavedValuesButValidEditsSurvive() {
        val keepAlive = NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS
        val overlay = NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS
        val config = NiuBleTransferConfig(staticKeepAliveIntervalMs = 1300, overlayCleanupIntervalMs = 4700,
            staticKeepAlive = false, autoNavigationEntry = true, overlayCleanupEnabled = false)
        listOf(null, BleTransferFocus.TIMING, BleTransferFocus.ALL).forEach { focus ->
            val form = NiuBleTransferForm(config, 21, focus)
            val values = mapOf(keepAlive to "", overlay to "999", NiuBleTransferNumericField.CHUNK_INTERVAL_MS to "30")
            assertEquals(config.copy(chunkIntervalMs = 30), form.validate(values).config)
            assertEquals(config.copy(staticKeepAliveIntervalMs = 2500, overlayCleanupIntervalMs = 7200),
                form.validate(mapOf(keepAlive to "2500", overlay to "7200")).config)
            val enabled = NiuBleTransferForm(config.copy(staticKeepAlive = true, overlayCleanupEnabled = true), 21, focus)
            assertEquals(setOf(keepAlive, overlay), enabled.validate(values).errors.keys)
        }
    }

    @Test fun deviceTimingReceiptAndProtocolSpecificEditorsOnlyRequireVisibleFields() {
        val fields = NiuBleTransferNumericField.entries
        val empty = fields.associateWith { "" }
        val receipt = NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS
        val overlay = NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS
        val keepAlive = NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS
        val config = NiuBleTransferConfig(mode = NiuBleTransferMode.STANDARD, staticKeepAlive = true,
            autoNavigationEntry = false, overlayCleanupEnabled = true)
        assertEquals(setOf(receipt), NiuBleTransferForm(config, 21, BleTransferFocus.RECEIPT).validate(empty).errors.keys)
        assertEquals(setOf(keepAlive), NiuBleTransferForm(config, 21, BleTransferFocus.TIMING).validate(empty).errors.keys)
        assertEquals(setOf(keepAlive, receipt), NiuBleTransferForm(config, 21, BleTransferFocus.ALL).validate(empty).errors.keys)
        assertEquals(fields.toSet(), NiuBleTransferForm(config, 21).validate(empty).errors.keys)
        assertEquals(fields.toSet() - overlay, NiuBleTransferForm(config, 20).validate(empty).errors.keys)
    }

    @Test fun invalidOffsetPairIsRejectedWhenVisibleAndRestoredWhenHidden() {
        val config = NiuBleTransferConfig(mode = NiuBleTransferMode.STANDARD, infoOffsetMs = 120, firstChunkOffsetMs = 290)
        val pair = mapOf(NiuBleTransferNumericField.INFO_OFFSET_MS to "200",
            NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS to "180")
        val values = pair + (NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS to "2300")
        assertEquals(config.copy(receiptTimeoutMs = 2300), NiuBleTransferForm(config, 21, BleTransferFocus.ALL).validate(values).config)
        assertEquals(pair.keys, NiuBleTransferForm(config, 21).validate(values).errors.keys)
    }

    @Test fun pickerSearchFiltersBrandsAndModelsIgnoringCaseAndPunctuation() {
        val aliases = listOf("小牛", "NX Pro 2025")
        fun matches(text: String) = matchesPickerSearch(settingsSearchKey(text), "Wi-Fi", aliases)
        assertTrue(matches(""))
        assertTrue(matches("小牛"))
        assertTrue(matches("nx-pro 2025"))
        assertTrue(matches("wifi"))
        assertFalse(matches("820R"))
    }
}
