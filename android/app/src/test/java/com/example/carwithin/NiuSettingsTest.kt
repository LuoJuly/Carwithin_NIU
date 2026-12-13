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
        InstrumentModel.NIU_NXT_MASTER_2025,
        InstrumentModel.NIU_U3_2026,
        InstrumentModel.NIU_480,
        InstrumentModel.NIU_1024,
    )
    private val legacyModels = listOf(
        InstrumentModel.NIU_NXT_HYPER,
        InstrumentModel.NIU_OS_FIVE,
        InstrumentModel.NIU_480,
        InstrumentModel.NIU_1024,
    )
    private val u3ReferenceModels = listOf(
        InstrumentModel.NIU_NXT_MASTER_2025,
        InstrumentModel.NIU_U3_2026,
    )

    @Test
    fun standardDefaultsAreSixMbpsSixtyFpsOneSecondCountdown() {
        val expected = mapOf(
            InstrumentModel.NIU_NXT_HYPER to (800 to 260),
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
            assertFalse(settings.strictNavigation)
            assertTrue(settings.heartbeatEnabled)
            assertEquals(2, settings.heartbeatIntervalSeconds)
            assertEquals(0, settings.heartbeatTimeoutSeconds)
            assertFalse(settings.replyLogging)
            assertNull(settings.validationMessage(candidate))
        }
    }

    @Test
    fun u3ReferenceModelsUseStrictTimestampCountdownSessionDefaults() {
        val expected = mapOf(
            InstrumentModel.NIU_NXT_MASTER_2025 to (800 to 336),
            InstrumentModel.NIU_U3_2026 to (480 to 192),
        )
        for ((candidate, size) in expected) {
            val settings = NiuSettings.defaultFor(candidate)
            assertEquals(size.first, settings.width)
            assertEquals(size.second, settings.height)
            assertEquals(15, settings.fps)
            assertEquals(1_000_000, settings.effectiveBitrate)
            assertEquals(1, settings.gopSeconds)
            assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, settings.packetFormat)
            assertTrue(settings.strictNavigation)
            assertTrue(settings.heartbeatEnabled)
            assertEquals(3, settings.heartbeatIntervalSeconds)
            assertEquals(10, settings.heartbeatTimeoutSeconds)
            assertFalse(settings.replyLogging)
            assertEquals(NiuSourceFrameRate.FPS30, settings.sourceFrameRate)
            assertEquals(30, settings.resolvedSourceFps())
            assertEquals(15, settings.effectiveFps())
            assertNull(settings.validationMessage(candidate))
            val profile = settings.toStreamProfile(candidate)
            assertEquals(StreamProfile.Transport.NIU_TIMESTAMP_COUNTDOWN_TCP, profile.transport())
            assertEquals(15, profile.fps())
            assertEquals(1_000_000, profile.bitrate())
            val options = settings.toStreamOptions()
            assertTrue(options.strictNavigation())
            assertTrue(options.heartbeatEnabled())
            assertEquals(3, options.heartbeatIntervalSeconds())
            assertEquals(10, options.heartbeatTimeoutSeconds())
            assertFalse(options.dynamicFps())
            assertEquals(30, options.sourceFps())
        }
    }

    @Test
    fun legacyModelsKeepLenientTwoSecondHeartbeatDefaults() {
        for (candidate in legacyModels) {
            val settings = NiuSettings.defaultFor(candidate)
            assertFalse(settings.strictNavigation)
            assertTrue(settings.heartbeatEnabled)
            assertEquals(2, settings.heartbeatIntervalSeconds)
            assertEquals(0, settings.heartbeatTimeoutSeconds)
            assertFalse(settings.replyLogging)
            assertEquals(NiuSourceFrameRate.AUTO, settings.sourceFrameRate)
        }
    }

    @Test
    fun thirdFormatAlwaysMapsToTimestampCountdownTransport() {
        val settings = NiuSettings.defaultFor(model).copy(
            packetFormat = NiuPacketFormat.TIMESTAMP_COUNTDOWN,
            checksum = false,
        )
        assertEquals(StreamProfile.Transport.NIU_TIMESTAMP_COUNTDOWN_TCP, settings.toStreamProfile(model).transport())
        assertFalse(settings.toStreamOptions().checksum())
        assertTrue(settings.toStreamProfile(model).label().contains("倒计数"))
    }

    @Test
    fun dynamicFrameRateNeverProducesZeroFpsOrBitrate() {
        val dynamic = NiuSettings.defaultFor(model).copy(
            fps = NIU_DYNAMIC_FPS,
            autoBitrate = true,
            sourceFrameRate = NiuSourceFrameRate.AUTO,
        )
        assertEquals(60, dynamic.resolvedSourceFps())
        assertEquals(60, dynamic.effectiveFps())
        assertTrue(dynamic.effectiveBitrate > 0)
        assertEquals(60, dynamic.toStreamProfile(model).fps())
        assertTrue(dynamic.toStreamOptions().dynamicFps())
        assertEquals(60, dynamic.toStreamOptions().sourceFps())
        val profile = dynamic.copy(fps = 15, sourceFrameRate = NiuSourceFrameRate.AUTO)
        assertEquals(30, profile.resolvedSourceFps())
        assertEquals(15, profile.toStreamProfile(model).fps())
        assertEquals(30, profile.toStreamOptions().sourceFps())
        assertEquals(1_000_000, profile.copy(autoBitrate = false, fixedMbps = 1).effectiveBitrate)
    }

    @Test
    fun sourceFrameRateAutoResolvesFromFixedOutputRate() {
        assertEquals(30, NiuSourceFrameRateResolver.resolve(NiuSourceFrameRate.AUTO, 15))
        assertEquals(30, NiuSourceFrameRateResolver.resolve(NiuSourceFrameRate.AUTO, 30))
        assertEquals(60, NiuSourceFrameRateResolver.resolve(NiuSourceFrameRate.AUTO, 40))
        assertEquals(60, NiuSourceFrameRateResolver.resolve(NiuSourceFrameRate.AUTO, 60))
        assertEquals(30, NiuSourceFrameRateResolver.resolve(NiuSourceFrameRate.FPS30, 60))
        assertEquals(60, NiuSourceFrameRateResolver.resolve(NiuSourceFrameRate.FPS60, 10))
    }

    @Test
    fun legacySavedSettingsWithoutSourceUseGlobalFallback() {
        val json = """
            {"preset":"STANDARD","w":800,"h":480,"fps":15,"auto":false,"mbps":1,
             "quality":"EXTREME","gop":1,"frag":true,"delay":1,"refresh":3000,
             "motion":true,"checksum":true,"level":0,"format":"TIMESTAMP","ip":""}
        """.trimIndent()
        val from30 = NiuSettingsCodec.decode(json, NiuSettings.defaultFor(model), model, legacySourceFps = 20)
        assertEquals(NiuSourceFrameRate.FPS30, from30.sourceFrameRate)
        assertEquals(30, from30.resolvedSourceFps())
        val from60 = NiuSettingsCodec.decode(json, NiuSettings.defaultFor(model), model, legacySourceFps = 60)
        assertEquals(NiuSourceFrameRate.FPS60, from60.sourceFrameRate)
        assertEquals(60, from60.resolvedSourceFps())
    }

    @Test
    fun fifteenFpsLabelMatchesSmallNiuApp() {
        assertEquals("15 FPS（小牛 APP 原版）", niuFrameRateLabel(15))
        assertEquals("30 FPS", niuFrameRateLabel(30))
        assertEquals("动态（10–60 FPS）", niuFrameRateLabel(NIU_DYNAMIC_FPS))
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
            strictNavigation = true,
            heartbeatEnabled = false,
            heartbeatIntervalSeconds = 5,
            heartbeatTimeoutSeconds = 15,
            replyLogging = true,
            sourceFrameRate = NiuSourceFrameRate.FPS60,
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
        assertFalse(decoded.strictNavigation)
        assertTrue(decoded.heartbeatEnabled)
        assertEquals(2, decoded.heartbeatIntervalSeconds)
        assertEquals(0, decoded.heartbeatTimeoutSeconds)
        assertFalse(decoded.replyLogging)
    }

    @Test
    fun nxtHyperStandardMovedTo800x260ButLegacySaved336StaysCustom() {
        assertEquals(800, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).width)
        assertEquals(260, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).height)
        val reset = NiuSettings.standardFor(
            InstrumentModel.NIU_NXT_HYPER,
            NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).copy(width = 800, height = 336),
        )
        assertEquals(NiuPresetKind.STANDARD, reset.preset)
        assertEquals(800, reset.width)
        assertEquals(260, reset.height)

        for (version in listOf(1, 2)) {
            val json = """
                {"v":$version,"preset":"STANDARD","w":800,"h":336,"fps":15,"auto":false,"mbps":1,
                 "quality":"EXTREME","gop":1,"frag":true,"delay":1,"refresh":3000,
                 "motion":true,"checksum":true,"level":0,"format":"COUNTDOWN","ip":""}
            """.trimIndent()
            val decoded = NiuSettingsCodec.decode(
                json, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER), InstrumentModel.NIU_NXT_HYPER,
            )
            assertEquals(NiuPresetKind.CUSTOM, decoded.preset)
            assertEquals(800, decoded.width)
            assertEquals(336, decoded.height)
            assertEquals(15, decoded.fps)
            assertEquals(1_000_000, decoded.effectiveBitrate)
            assertEquals(NiuPacketFormat.COUNTDOWN, decoded.packetFormat)
        }

        val current = NiuSettingsCodec.decode(
            """{"v":2,"preset":"STANDARD","w":800,"h":260,"fps":60,"format":"COUNTDOWN"}""",
            NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER),
            InstrumentModel.NIU_NXT_HYPER,
        )
        assertEquals(NiuPresetKind.STANDARD, current.preset)
        assertEquals(800, current.width)
        assertEquals(260, current.height)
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
