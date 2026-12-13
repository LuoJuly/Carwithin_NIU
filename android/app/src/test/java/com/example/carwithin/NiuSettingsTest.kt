package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuSettingsTest {
    private val model = InstrumentModel.NIU_OS_FIVE
    private val models = listOf(
        InstrumentModel.NIU_NXT_HYPER,
        InstrumentModel.NIU_OS_FIVE,
        InstrumentModel.NIU_480,
        InstrumentModel.NIU_1024,
    )

    @Test
    fun standardDefaultsAreSixMbpsSixtyFpsOneSecondCountdown() {
        val expected = mapOf(
            InstrumentModel.NIU_NXT_HYPER to (800 to 336),
            InstrumentModel.NIU_OS_FIVE to (800 to 480),
            InstrumentModel.NIU_480 to (480 to 192),
            InstrumentModel.NIU_1024 to (1024 to 600),
        )
        for ((candidate, size) in expected) {
            val settings = NiuSettings.defaultFor(candidate)
            assertEquals(size.first, settings.width)
            assertEquals(size.second, settings.height)
            assertEquals(NiuPresetKind.STANDARD, settings.preset)
            assertEquals(60, settings.fps)
            assertFalse(settings.autoBitrate)
            assertEquals(6, settings.fixedMbps)
            assertEquals(6_000_000, settings.effectiveBitrate)
            assertEquals(1, settings.gopSeconds)
            assertTrue(settings.fragmentedWrite)
            assertEquals(1, settings.fragmentDelayMs)
            assertEquals(3000, settings.autoRefreshMs)
            assertTrue(settings.refreshAfterMotion)
            assertTrue(settings.checksum)
            assertEquals(0, settings.spsLevel)
            assertEquals(NiuPacketFormat.COUNTDOWN, settings.packetFormat)
            assertNull(settings.validationMessage(candidate))
        }
    }

    @Test
    fun newDefaultDelayIsOneButSavedZeroAndMigrationChoicesStay() {
        val base = NiuSettings.defaultFor(model)
        assertEquals(1, base.fragmentDelayMs)
        val savedZero = NiuSettingsCodec.decode(
            NiuSettingsCodec.encode(base.copy(fragmentDelayMs = 0)),
            base,
            model,
        )
        assertEquals(0, savedZero.fragmentDelayMs)
        assertEquals(1, niuMigrationSettings(model).fragmentDelayMs)
    }

    @Test
    fun freshCustomSizeKeepsIndependentDefaults() {
        val base = NiuSettings.defaultFor(model)
        val custom = NiuSettings.customFor(model, 720, 432, base)
        assertEquals(NiuPresetKind.CUSTOM, custom.preset)
        assertEquals(720, custom.width)
        assertEquals(432, custom.height)
        assertEquals(60, custom.fps)
        assertEquals(6_000_000, custom.effectiveBitrate)
        assertEquals(1, custom.gopSeconds)
        assertEquals(NiuPacketFormat.COUNTDOWN, custom.packetFormat)
        assertTrue(custom.checksum)
    }

    @Test
    fun everySendingControlCanChangeWithoutTouchingTheOthers() {
        val base = NiuSettings.defaultFor(model)
        val changed = base.copy(
            fps = 30,
            autoBitrate = true,
            quality = NiuQuality.SHARP,
            gopSeconds = 2,
            spsLevel = 31,
            packetFormat = NiuPacketFormat.TIMESTAMP,
            fragmentDelayMs = 12,
            autoRefreshMs = 10000,
            refreshAfterMotion = false,
            checksum = false,
            width = 720,
            height = 432,
            preset = NiuPresetKind.CUSTOM,
        )
        assertEquals(30, changed.fps)
        assertEquals(NiuQuality.SHARP, changed.quality)
        assertEquals(2, changed.gopSeconds)
        assertEquals(31, changed.spsLevel)
        assertEquals(NiuPacketFormat.TIMESTAMP, changed.packetFormat)
        assertEquals(12, changed.fragmentDelayMs)
        assertEquals(10000, changed.autoRefreshMs)
        assertFalse(changed.refreshAfterMotion)
        assertFalse(changed.checksum)
        assertEquals(720, changed.width)
        assertEquals(432, changed.height)
        assertNull(changed.validationMessage(model))
        assertEquals(StreamProfile.Transport.NIU_NX2025_TCP, changed.toStreamProfile(model).transport())
        val options = changed.toStreamOptions()
        assertFalse(options.checksum())
        assertEquals(12, options.fragmentDelayMs())
        assertEquals(10000, options.autoRefreshMs())
        assertFalse(options.refreshAfterMotion())
        assertEquals(2, options.keyframeSeconds())
        assertEquals(31, options.spsLevel())
    }

    @Test
    fun changingFormatPreservesChecksumAndMarginsAreNotPartOfSettings() {
        val base = NiuSettings.defaultFor(model).copy(checksum = false, fragmentDelayMs = 3)
        val timestamp = base.copy(packetFormat = NiuPacketFormat.TIMESTAMP)
        assertEquals(NiuPacketFormat.TIMESTAMP, timestamp.packetFormat)
        assertFalse(timestamp.checksum)
        assertEquals(3, timestamp.fragmentDelayMs)
        assertEquals(StreamProfile.Transport.NIU_NX2025_TCP, timestamp.toStreamProfile(model).transport())
        val back = timestamp.copy(packetFormat = NiuPacketFormat.COUNTDOWN)
        assertFalse(back.checksum)
        assertEquals(3, back.fragmentDelayMs)
        assertEquals(StreamProfile.Transport.NIU_TCP, back.toStreamProfile(model).transport())
        assertFalse(back.toStreamOptions().checksum())
    }

    @Test
    fun presetSelectionIsUnambiguousAndOnlyStandardResetClearsFormat() {
        val custom = NiuSettings.customFor(model, 640, 384, NiuSettings.defaultFor(model).copy(
            packetFormat = NiuPacketFormat.TIMESTAMP, checksum = false, spsLevel = 42,
        ))
        assertEquals(NiuPresetKind.CUSTOM, custom.preset)
        assertEquals(NiuPacketFormat.TIMESTAMP, custom.packetFormat)
        assertFalse(custom.checksum)
        assertEquals(42, custom.spsLevel)

        val reset = NiuSettings.standardFor(model, custom)
        assertEquals(NiuPresetKind.STANDARD, reset.preset)
        assertEquals(800, reset.width)
        assertEquals(480, reset.height)
        assertEquals(60, reset.fps)
        assertEquals(6_000_000, reset.effectiveBitrate)
        assertEquals(1, reset.gopSeconds)
        assertEquals(NiuPacketFormat.COUNTDOWN, reset.packetFormat)
        assertTrue(reset.checksum)
        assertEquals(0, reset.spsLevel)
    }

    @Test
    fun sizeRulesAcceptOfficialAndCustomEvenSizes() {
        assertTrue(NiuResolutionRules.valid(240, 240))
        assertTrue(NiuResolutionRules.valid(480, 192))
        assertTrue(NiuResolutionRules.valid(800, 480))
        assertTrue(NiuResolutionRules.valid(1920, 1080))
        assertTrue(NiuResolutionRules.valid(240, 722))
        assertTrue(NiuResolutionRules.valid(722, 240))
        assertTrue(NiuResolutionRules.valid(1920, 240))
        assertTrue(NiuResolutionRules.valid(240, 1920))
        assertNotNull(NiuResolutionRules.validationMessage(239, 240))
        assertNotNull(NiuResolutionRules.validationMessage(800, 481))
        assertNotNull(NiuResolutionRules.validationMessage(1920, 1082))
        assertNotNull(NiuResolutionRules.validationMessage(240, 721))
        assertNotNull(NiuResolutionRules.validationMessage(0, 480))
    }

    @Test
    fun autoBitrateRoundsAndClamps() {
        assertEquals(921_600, NiuSettings(
            width = 800, height = 480, fps = 15, autoBitrate = true, quality = NiuQuality.STANDARD,
        ).effectiveBitrate)
        assertEquals(NIU_MIN_BITRATE, NiuSettings(
            width = 240, height = 240, fps = 10, autoBitrate = true, quality = NiuQuality.SAVER,
        ).effectiveBitrate)
        assertEquals(NIU_MAX_BITRATE, NiuSettings(
            width = 1920, height = 1080, fps = 60, autoBitrate = true, quality = NiuQuality.EXTREME,
        ).effectiveBitrate)
        assertEquals(4_423_680, NiuSettings(
            width = 1024, height = 600, fps = 30, autoBitrate = true, quality = NiuQuality.SHARP,
        ).effectiveBitrate)
    }

    @Test
    fun codecRoundTripKeepsAllIndependentValues() {
        val settings = NiuSettings.defaultFor(model).copy(
            width = 720,
            height = 432,
            preset = NiuPresetKind.CUSTOM,
            fps = 50,
            autoBitrate = true,
            quality = NiuQuality.ULTRA,
            gopSeconds = 2,
            spsLevel = 40,
            packetFormat = NiuPacketFormat.TIMESTAMP,
            fragmentedWrite = false,
            fragmentDelayMs = 25,
            autoRefreshMs = 15000,
            refreshAfterMotion = false,
            checksum = false,
            ipOverride = "192.168.1.23",
        )
        val decoded = NiuSettingsCodec.decode(NiuSettingsCodec.encode(settings), NiuSettings.defaultFor(model), model)
        assertEquals(settings, decoded)
    }

    @Test
    fun corruptStoredValuesFallBackSafely() {
        val json = """
            {"preset":"CUSTOM","w":721,"h":432,"fps":999,"auto":false,"mbps":9,
             "quality":"UNKNOWN","gop":3,"frag":false,"delay":999,"refresh":123,
             "motion":false,"checksum":false,"level":33,"format":"UNKNOWN","ip":"999.1.1.1"}
        """.trimIndent()
        val decoded = NiuSettingsCodec.decode(json, NiuSettings.defaultFor(model), model)
        assertEquals(NiuPresetKind.STANDARD, decoded.preset)
        assertEquals(800, decoded.width)
        assertEquals(480, decoded.height)
        assertEquals(60, decoded.fps)
        assertEquals(6, decoded.fixedMbps)
        assertEquals(NiuQuality.EXTREME, decoded.quality)
        assertEquals(1, decoded.gopSeconds)
        assertFalse(decoded.fragmentedWrite)
        assertEquals(1, decoded.fragmentDelayMs)
        assertEquals(3000, decoded.autoRefreshMs)
        assertFalse(decoded.refreshAfterMotion)
        assertFalse(decoded.checksum)
        assertEquals(0, decoded.spsLevel)
        assertEquals(NiuPacketFormat.COUNTDOWN, decoded.packetFormat)
        assertEquals("", decoded.ipOverride)
    }

    @Test
    fun oldSavedNx2025ModelMigratesToStandardFiveInchTimestamp() {
        assertEquals(InstrumentModel.NIU_OS_FIVE, niuMigratedModel("NIU_NX_2025"))
        assertNull(niuMigratedModel("NIU_OS_FIVE"))
        val migrated = niuMigrationSettings(InstrumentModel.NIU_OS_FIVE)
        assertEquals(NiuPresetKind.STANDARD, migrated.preset)
        assertEquals(800, migrated.width)
        assertEquals(480, migrated.height)
        assertEquals(15, migrated.fps)
        assertEquals(1_000_000, migrated.effectiveBitrate)
        assertEquals(1, migrated.gopSeconds)
        assertEquals(NiuPacketFormat.TIMESTAMP, migrated.packetFormat)
    }

    @Test
    fun oldExperimentalPresetNameMigratesToCustomSizeWithoutTouchingOtherValues() {
        val json = """
            {"preset":"NX2025","w":800,"h":480,"fps":15,"auto":false,"mbps":1,
             "quality":"SAVER","gop":2,"frag":true,"delay":4,"refresh":5000,
             "motion":true,"checksum":true,"level":30,"format":"COUNTDOWN","ip":""}
        """.trimIndent()
        val decoded = NiuSettingsCodec.decode(json, NiuSettings.defaultFor(model), model)
        assertEquals(NiuPresetKind.CUSTOM, decoded.preset)
        assertEquals(800, decoded.width)
        assertEquals(480, decoded.height)
        assertEquals(15, decoded.fps)
        assertEquals(1, decoded.fixedMbps)
        assertEquals(NiuQuality.SAVER, decoded.quality)
        assertEquals(2, decoded.gopSeconds)
        assertEquals(4, decoded.fragmentDelayMs)
        assertEquals(5000, decoded.autoRefreshMs)
        assertEquals(30, decoded.spsLevel)
        assertEquals(NiuPacketFormat.COUNTDOWN, decoded.packetFormat)
    }

    @Test
    fun checksumChoiceIsIndependentAndDefaultsToCrc16() {
        val base = NiuSettings.defaultFor(model)
        assertTrue(base.checksum)
        assertTrue(base.toStreamOptions().checksum())
        val zero = base.copy(checksum = false)
        assertFalse(zero.checksum)
        assertFalse(zero.toStreamOptions().checksum())
        assertEquals(NiuPacketFormat.COUNTDOWN, zero.packetFormat)
        assertEquals(StreamProfile.Transport.NIU_TCP, zero.toStreamProfile(model).transport())
    }

    @Test
    fun ipv4ValidationRejectsInvalidSelfMulticastBroadcastAndOtherSubnets() {
        val local = requireNotNull(NiuIpv4.parse("192.168.1.10"))
        assertNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("192.168.1.1")), 24))
        assertNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("192.168.1.254")), 24))
        assertNotNull(NiuIpv4.parse("255.255.255.255"))
        assertNull(NiuIpv4.parse("192.168.1"))
        assertNull(NiuIpv4.parse("192.168.1.256"))
        assertNull(NiuIpv4.parse("192.168.1.1.1"))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("0.0.0.0")), 24))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("127.0.0.1")), 24))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("169.254.1.2")), 24))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("224.0.0.1")), 24))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("255.255.255.255")), 24))
        assertNotNull(niuAddressProblem(local, local, 24))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("192.168.1.255")), 24))
        assertNotNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("10.0.0.1")), 24))
        assertNull(niuAddressProblem(local, requireNotNull(NiuIpv4.parse("192.168.2.1")), 16))
    }

    @Test
    fun customLevelAndGopAreValidatedIndependently() {
        val base = NiuSettings.defaultFor(model)
        assertEquals(0, base.spsLevel)
        for (level in niuSpsLevels) {
            assertNull(base.copy(spsLevel = level).validationMessage(model))
        }
        assertNotNull(base.copy(spsLevel = 33).validationMessage(model))
        assertNotNull(base.copy(gopSeconds = 3).validationMessage(model))
        assertEquals(0, base.copy(spsLevel = 33).sanitizedFor(model).spsLevel)
        assertEquals(1, base.copy(gopSeconds = 3).sanitizedFor(model).gopSeconds)
    }

    @Test
    fun modelsWithTimestampFormatStillResolveTheSameDimensions() {
        for (candidate in models) {
            val settings = NiuSettings.defaultFor(candidate)
            val timestamp = settings.copy(packetFormat = NiuPacketFormat.TIMESTAMP)
            assertEquals(settings.width, timestamp.toStreamProfile(candidate).width())
            assertEquals(settings.height, timestamp.toStreamProfile(candidate).height())
            assertEquals(StreamProfile.Transport.NIU_NX2025_TCP, timestamp.toStreamProfile(candidate).transport())
        }
    }
}
