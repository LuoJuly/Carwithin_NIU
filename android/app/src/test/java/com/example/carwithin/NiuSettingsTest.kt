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
    fun nxPro2025DefaultsAreIndependentOfSizeAndP2p() {
        val nx = InstrumentModel.NIU_NX_PRO_2025
        val settings = NiuSettings.defaultFor(nx)
        assertEquals(NiuConnectionMode.PHONE_HOTSPOT, settings.connectionMode)
        assertEquals(800, settings.width)
        assertEquals(336, settings.height)
        assertEquals(15, settings.effectiveFps())
        assertEquals(1_000_000, settings.effectiveBitrate)
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, settings.effectivePacketFormat)
        val options = settings.toStreamOptions()
        assertTrue(options.strictNavigation() && options.checksum() && options.fragmentedWrite())
        assertFalse(options.heartbeatEnabled())
        assertEquals(1, options.fragmentDelayMs())
        assertEquals(31, options.spsLevel())
        assertEquals(30, options.sourceFps())
        assertTrue(options.separateParameterSets())
        assertNull(settings.validationMessage(nx))
        assertEquals(settings, NiuSettingsCodec.decode(NiuSettingsCodec.encode(settings), settings, nx))
        assertFalse(settings.sanitizedFor(model).toStreamOptions().separateParameterSets())
        assertFalse(NiuSettings.defaultFor(model).toStreamOptions().separateParameterSets())
    }

    @Test
    fun fxPro2025NewDefaultsUse800x33615Fps1MbpsAndPreserveOldOrCustomSettings() {
        val fx = InstrumentModel.NIU_FX_PRO_2025
        val nx = InstrumentModel.NIU_NX_PRO_2025
        for (candidate in listOf(nx, fx)) {
            val defaults = NiuSettings.defaultFor(candidate)
            assertEquals(800, defaults.width)
            assertEquals(336, defaults.height)
            assertEquals(15, defaults.fps)
            assertFalse(defaults.autoBitrate)
            assertEquals(1, defaults.fixedMbps)
            assertEquals(1_000_000, defaults.effectiveBitrate)
            assertEquals(1, defaults.gopSeconds)
            assertEquals(NiuPresetKind.STANDARD, defaults.preset)
            assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, defaults.effectivePacketFormat)
            assertTrue(defaults.strictNavigation)
            assertEquals(NiuSourceFrameRate.FPS30, defaults.sourceFrameRate)
            assertEquals(NiuConnectionMode.PHONE_HOTSPOT, defaults.connectionMode)
            assertNull(defaults.validationMessage(candidate))
            // New standard round-trips without becoming a custom preset.
            val roundTrip = NiuSettingsCodec.decode(NiuSettingsCodec.encode(defaults), defaults, candidate)
            assertEquals(NiuPresetKind.STANDARD, roundTrip.preset)
            assertEquals(800, roundTrip.width)
            assertEquals(336, roundTrip.height)
            assertEquals(15, roundTrip.fps)
            assertEquals(1, roundTrip.fixedMbps)

            // Reset/default restores 800×336 / 15 FPS / 1 Mbps while keeping manual network fields.
            val custom = NiuSettings.customFor(candidate, 640, 384, defaults.copy(
                connectionMode = NiuConnectionMode.CONFIGURED_NETWORK,
                configuredIpOverride = "10.0.0.5", fps = 30, fixedMbps = 4,
            ))
            val reset = NiuSettings.standardFor(candidate, custom)
            assertEquals(NiuPresetKind.STANDARD, reset.preset)
            assertEquals(800, reset.width)
            assertEquals(336, reset.height)
            assertEquals(15, reset.fps)
            assertEquals(1, reset.fixedMbps)
            assertNull(reset.validationMessage(candidate))
            assertEquals(NiuConnectionMode.CONFIGURED_NETWORK, reset.connectionMode)
            assertEquals("10.0.0.5", reset.configuredIpOverride)

            // Previous saved old defaults (800×480) and saved custom sizes are never overwritten.
            for (version in listOf(1, 2)) {
                val legacy = """
                    {"v":$version,"preset":"STANDARD","w":800,"h":480,"fps":20,"auto":false,"mbps":2,
                     "quality":"EXTREME","gop":1,"frag":true,"delay":1,"refresh":3000,
                     "motion":true,"checksum":true,"level":31,"format":"TIMESTAMP_COUNTDOWN","ip":""}
                """.trimIndent()
                val decoded = NiuSettingsCodec.decode(legacy, defaults, candidate)
                assertEquals(NiuPresetKind.CUSTOM, decoded.preset)
                assertEquals(800, decoded.width)
                assertEquals(480, decoded.height)
                assertEquals(20, decoded.fps)
                assertEquals(2, decoded.fixedMbps)
            }
            val customJson = NiuSettingsCodec.encode(custom.copy(width = 480, height = 192))
            val decodedCustom = NiuSettingsCodec.decode(customJson, defaults, candidate)
            assertEquals(NiuPresetKind.CUSTOM, decodedCustom.preset)
            assertEquals(480, decodedCustom.width)
            assertEquals(192, decodedCustom.height)
        }
        // FX-specific strict/heartbeat/merge and NX/other model defaults stay untouched.
        val fxDefaults = NiuSettings.defaultFor(fx)
        assertTrue(fxDefaults.heartbeatEnabled)
        assertEquals(3, fxDefaults.heartbeatIntervalSeconds)
        assertEquals(15, fxDefaults.heartbeatTimeoutSeconds)
        assertTrue(fxDefaults.replyLogging)
        assertTrue(fxDefaults.toStreamOptions().sendParameterSetsOnChange())
        assertFalse(NiuSettings.defaultFor(nx).heartbeatEnabled)
        assertEquals(31, NiuSettings.defaultFor(nx).spsLevel)
        assertFalse(NiuSettings.defaultFor(nx).toStreamOptions().sendParameterSetsOnChange())
        // Physical profiles used by capability panels remain 800×480.
        assertEquals(800, nx.profile!!.width())
        assertEquals(480, nx.profile!!.height())
        assertEquals(800, fx.profile!!.width())
        assertEquals(480, fx.profile!!.height())
        // Other models keep their previous video defaults.
        assertEquals(480, NiuSettings.defaultFor(InstrumentModel.NIU_OS_FIVE).height)
        assertEquals(60, NiuSettings.defaultFor(InstrumentModel.NIU_OS_FIVE).fps)
        assertEquals(6, NiuSettings.defaultFor(InstrumentModel.NIU_OS_FIVE).fixedMbps)
        assertEquals(260, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).height)
        assertEquals(800, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_MASTER_2025).width)
        assertEquals(336, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_MASTER_2025).height)
        assertEquals(15, NiuSettings.defaultFor(InstrumentModel.NIU_NXT_MASTER_2025).fps)
    }

    @Test
    fun nxProDefaultsUseP2pStrictTimestampCountdownAndNoActiveHeartbeat() {
        val settings = NiuSettings.defaultFor(InstrumentModel.NIU_OS_FIVE)
        assertTrue(settings.nxPro2026)
        assertEquals(NiuConnectionMode.WIFI_DIRECT_P2P, settings.connectionMode)
        assertEquals(800, settings.width)
        assertEquals(480, settings.height)
        assertEquals(60, settings.fps)
        assertEquals(6_000_000, settings.effectiveBitrate)
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, settings.packetFormat)
        assertTrue(settings.strictNavigation)
        assertFalse(settings.heartbeatEnabled)
        assertEquals(2, settings.heartbeatIntervalSeconds)
        assertEquals(0, settings.heartbeatTimeoutSeconds)
        assertEquals(NiuSourceFrameRate.AUTO, settings.sourceFrameRate)
        assertNull(settings.validationMessage(InstrumentModel.NIU_OS_FIVE))
        assertTrue(settings.p2pTransmitActive)
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, settings.effectivePacketFormat)
        assertTrue(settings.effectiveChecksum)
        assertTrue(settings.effectiveStrictNavigation)
        assertFalse(settings.effectiveHeartbeatEnabled)
        val profile = settings.toStreamProfile(InstrumentModel.NIU_OS_FIVE)
        assertEquals(StreamProfile.Transport.NIU_TIMESTAMP_COUNTDOWN_TCP, profile.transport())
        val options = settings.toStreamOptions()
        assertTrue(options.checksum())
        assertTrue(options.strictNavigation())
        assertFalse(options.heartbeatEnabled())
        assertEquals(2, options.heartbeatIntervalSeconds())
        assertEquals(0, options.heartbeatTimeoutSeconds())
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
            connectionMode = NiuConnectionMode.DASHBOARD_WIFI,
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
        val base = NiuSettings.defaultFor(model).copy(connectionMode = NiuConnectionMode.DASHBOARD_WIFI)
        val custom = NiuSettings.customFor(model, 720, 432, base)
        assertEquals(NiuPresetKind.CUSTOM, custom.preset)
        assertEquals(720, custom.width)
        assertEquals(432, custom.height)
        assertEquals(60, custom.fps)
        assertEquals(6_000_000, custom.effectiveBitrate)
        assertEquals(1, custom.gopSeconds)
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, custom.packetFormat)
        assertTrue(custom.checksum)
    }

    @Test
    fun everySendingControlCanChangeWithoutTouchingTheOthers() {
        val base = NiuSettings.defaultFor(model).copy(connectionMode = NiuConnectionMode.DASHBOARD_WIFI)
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
        val base = NiuSettings.defaultFor(model).copy(
            connectionMode = NiuConnectionMode.DASHBOARD_WIFI,
            checksum = false,
            fragmentDelayMs = 3,
        )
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
            connectionMode = NiuConnectionMode.DASHBOARD_WIFI,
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
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, reset.packetFormat)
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
            connectionMode = NiuConnectionMode.DASHBOARD_WIFI,
            strictNavigation = true,
            heartbeatEnabled = false,
            heartbeatIntervalSeconds = 5,
            heartbeatTimeoutSeconds = 15,
            replyLogging = true,
            sourceFrameRate = NiuSourceFrameRate.FPS60,
        )
        val decoded = NiuSettingsCodec.decode(NiuSettingsCodec.encode(settings), NiuSettings.defaultFor(model), model)
        assertEquals(settings, decoded)
        assertTrue(decoded.nxPro2026)
        assertEquals(NiuConnectionMode.DASHBOARD_WIFI, decoded.connectionMode)
    }

    @Test
    fun corruptStoredValuesFallBackSafely() {
        val json = """
            {"preset":"CUSTOM","w":721,"h":432,"fps":999,"auto":false,"mbps":9,
             "quality":"UNKNOWN","gop":3,"frag":false,"delay":999,"refresh":123,
             "motion":false,"checksum":false,"level":33,"format":"UNKNOWN","ip":"999.1.1.1",
             "mode":"DASHBOARD_WIFI"}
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
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, decoded.packetFormat)
        assertEquals("", decoded.ipOverride)
        assertEquals(NiuConnectionMode.DASHBOARD_WIFI, decoded.connectionMode)
        assertTrue(decoded.nxPro2026)
        assertTrue(decoded.strictNavigation)
        assertFalse(decoded.heartbeatEnabled)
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
        val base = NiuSettings.defaultFor(model).copy(
            connectionMode = NiuConnectionMode.DASHBOARD_WIFI,
            packetFormat = NiuPacketFormat.COUNTDOWN,
        )
        assertTrue(base.checksum)
        assertTrue(base.toStreamOptions().checksum())
        val zero = base.copy(checksum = false)
        assertFalse(zero.checksum)
        assertFalse(zero.toStreamOptions().checksum())
        assertEquals(NiuPacketFormat.COUNTDOWN, zero.packetFormat)
        assertEquals(StreamProfile.Transport.NIU_TCP, zero.toStreamProfile(model).transport())
    }

    @Test
    fun p2pOverridesStaleSavedChoicesWithoutOverwritingThemAndRestoresThemOnLeave() {
        val stale = NiuSettings.defaultFor(model).copy(
            connectionMode = NiuConnectionMode.WIFI_DIRECT_P2P,
            packetFormat = NiuPacketFormat.COUNTDOWN,
            checksum = false,
            strictNavigation = false,
            heartbeatEnabled = true,
            heartbeatIntervalSeconds = 5,
            heartbeatTimeoutSeconds = 30,
            replyLogging = true,
            fragmentDelayMs = 12,
            spsLevel = 31,
        )
        assertTrue(stale.nxPro2026)
        assertEquals(NiuConnectionMode.WIFI_DIRECT_P2P, stale.connectionMode)
        assertEquals(NiuPacketFormat.COUNTDOWN, stale.packetFormat)
        assertFalse(stale.checksum)
        assertFalse(stale.strictNavigation)
        assertTrue(stale.heartbeatEnabled)
        assertTrue(stale.p2pTransmitActive)
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, stale.effectivePacketFormat)
        assertTrue(stale.effectiveChecksum)
        assertTrue(stale.effectiveStrictNavigation)
        assertFalse(stale.effectiveHeartbeatEnabled)

        val profile = stale.toStreamProfile(model)
        assertEquals(StreamProfile.Transport.NIU_TIMESTAMP_COUNTDOWN_TCP, profile.transport())
        val options = stale.toStreamOptions()
        assertTrue(options.checksum())
        assertTrue(options.strictNavigation())
        assertFalse(options.heartbeatEnabled())
        assertEquals(5, options.heartbeatIntervalSeconds())
        assertEquals(30, options.heartbeatTimeoutSeconds())
        assertTrue(options.replyLogging())
        assertEquals(12, options.fragmentDelayMs())
        assertEquals(31, options.spsLevel())
        assertEquals("时间戳＋倒计数", stale.packetFormatLabel)
        val summary = stale.detailSummary(model, stale.resolvedSourceFps())
        assertTrue(summary.contains("时间戳＋倒计数 TCP"))
        assertTrue(summary.contains("CRC16（固定）"))

        val decoded = NiuSettingsCodec.decode(
            NiuSettingsCodec.encode(stale),
            NiuSettings.defaultFor(model),
            model,
        )
        assertEquals(stale, decoded)
        assertTrue(decoded.nxPro2026)
        assertEquals(NiuPacketFormat.COUNTDOWN, decoded.packetFormat)
        assertFalse(decoded.checksum)
        assertFalse(decoded.strictNavigation)
        assertTrue(decoded.heartbeatEnabled)

        val back = decoded.copy(connectionMode = NiuConnectionMode.DASHBOARD_WIFI)
        assertFalse(back.p2pTransmitActive)
        assertEquals(NiuPacketFormat.COUNTDOWN, back.effectivePacketFormat)
        assertEquals(StreamProfile.Transport.NIU_TCP, back.toStreamProfile(model).transport())
        val backOptions = back.toStreamOptions()
        assertFalse(backOptions.checksum())
        assertFalse(backOptions.strictNavigation())
        assertTrue(backOptions.heartbeatEnabled())
        assertEquals(5, backOptions.heartbeatIntervalSeconds())
        assertEquals(30, backOptions.heartbeatTimeoutSeconds())
        assertTrue(backOptions.replyLogging())
        assertEquals("倒计数（标准）", back.packetFormatLabel)
    }

    @Test
    fun sanitizedForUsesModelIdentityNotDimensions() {
        val nx = NiuSettings.defaultFor(model).copy(nxPro2026 = false).sanitizedFor(model)
        assertTrue(nx.nxPro2026)
        val other = NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).copy(
            nxPro2026 = true,
            preset = NiuPresetKind.CUSTOM,
            width = 800,
            height = 480,
        ).sanitizedFor(InstrumentModel.NIU_NXT_HYPER)
        assertFalse(other.nxPro2026)
        assertEquals(800, other.width)
        assertEquals(480, other.height)
    }

    @Test
    fun sameSizeNonNxP2pKeepsSavedManualPolicy() {
        val settings = NiuSettings.customFor(
            InstrumentModel.NIU_NXT_HYPER,
            800,
            480,
            NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).copy(
                connectionMode = NiuConnectionMode.WIFI_DIRECT_P2P,
                packetFormat = NiuPacketFormat.COUNTDOWN,
                checksum = false,
                strictNavigation = false,
                heartbeatEnabled = true,
            ),
        )
        assertFalse(settings.nxPro2026)
        assertEquals(800, settings.width)
        assertEquals(480, settings.height)
        assertFalse(settings.p2pTransmitActive)
        assertEquals(NiuPacketFormat.COUNTDOWN, settings.effectivePacketFormat)
        assertFalse(settings.effectiveChecksum)
        assertFalse(settings.effectiveStrictNavigation)
        assertTrue(settings.effectiveHeartbeatEnabled)
        assertEquals(StreamProfile.Transport.NIU_TCP, settings.toStreamProfile(InstrumentModel.NIU_NXT_HYPER).transport())
        val options = settings.toStreamOptions()
        assertFalse(options.checksum())
        assertFalse(options.strictNavigation())
        assertTrue(options.heartbeatEnabled())
    }

    @Test
    fun u3P2pRetainsItsOwnSessionControls() {
        val settings = NiuSettings.defaultFor(InstrumentModel.NIU_U3_2026)
            .copy(connectionMode = NiuConnectionMode.WIFI_DIRECT_P2P)
        assertFalse(settings.nxPro2026)
        assertFalse(settings.p2pTransmitActive)
        assertEquals(NiuPacketFormat.TIMESTAMP_COUNTDOWN, settings.effectivePacketFormat)
        assertTrue(settings.effectiveChecksum)
        assertTrue(settings.effectiveStrictNavigation)
        assertTrue(settings.effectiveHeartbeatEnabled)
        val options = settings.toStreamOptions()
        assertTrue(options.checksum())
        assertTrue(options.strictNavigation())
        assertTrue(options.heartbeatEnabled())
        assertEquals(3, options.heartbeatIntervalSeconds())
        assertEquals(10, options.heartbeatTimeoutSeconds())
    }

    @Test
    fun h264AvcLevelForNiuTracksEightHundredByFourEightyFrameRate() {
        assertEquals(30, StreamProfile.avcLevelForNiu(800, 480, 27))
        assertEquals(31, StreamProfile.avcLevelForNiu(800, 480, 30))
        assertEquals(31, StreamProfile.avcLevelForNiu(800, 480, 60))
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
    fun fxProKeyframeMergeIsOptInPersistentResetOffAndNeverTouchesOtherModelsOrCodecDefaults() {
        val fx = InstrumentModel.NIU_FX_PRO_2025
        val other = InstrumentModel.NIU_NXT_HYPER
        for (candidate in InstrumentModel.entries.filter { it.usesNiu }) {
            val defaults = NiuSettings.defaultFor(candidate)
            assertFalse("$candidate merge must default off", defaults.keyframeMergeEnabled)
            assertFalse("$candidate effective merge must default off", defaults.effectiveKeyframeMerge)
            assertFalse(defaults.toStreamOptions().keyframeMergeEnabled())
        }
        val base = NiuSettings.defaultFor(fx)
        val before = base.toStreamOptions()
        val enabled = base.copy(keyframeMergeEnabled = true)
        assertTrue(enabled.effectiveKeyframeMerge)
        val options = enabled.toStreamOptions()
        assertTrue(options.keyframeMergeEnabled())
        // Existing protocol/codec defaults and parameter-set fields stay exactly unchanged.
        assertTrue(options.strictNavigation())
        assertTrue(options.separateParameterSets())
        assertTrue(options.sendParameterSetsOnChange())
        assertEquals(before.spsLevel(), options.spsLevel())
        assertEquals(before.keyframeSeconds(), options.keyframeSeconds())
        assertEquals(before.heartbeatEnabled(), options.heartbeatEnabled())
        assertEquals(before.heartbeatIntervalSeconds(), options.heartbeatIntervalSeconds())
        assertEquals(before.heartbeatTimeoutSeconds(), options.heartbeatTimeoutSeconds())
        assertEquals(before.fragmentDelayMs(), options.fragmentDelayMs())
        assertEquals(before.replyLogging(), options.replyLogging())

        // Persisted for FX Pro 2025 only; legacy JSON defaults off.
        val decoded = NiuSettingsCodec.decode(NiuSettingsCodec.encode(enabled), base, fx)
        assertTrue(decoded.keyframeMergeEnabled)
        assertTrue(decoded.toStreamOptions().keyframeMergeEnabled())
        val legacy = NiuSettingsCodec.decode(
            """{"v":2,"preset":"STANDARD","w":800,"h":480,"mode":"PHONE_HOTSPOT"}""",
            base, fx,
        )
        assertFalse(legacy.keyframeMergeEnabled)
        // Standard/reset defaults turn it off.
        assertFalse(NiuSettings.standardFor(fx, enabled).keyframeMergeEnabled)
        assertFalse(NiuSettings.standardFor(fx, enabled).toStreamOptions().keyframeMergeEnabled())

        // Other models never gain the switch, even from persisted or copied settings.
        val otherEnabled = NiuSettings.defaultFor(other).copy(keyframeMergeEnabled = true)
        assertFalse(otherEnabled.effectiveKeyframeMerge)
        assertFalse(otherEnabled.sanitizedFor(other).keyframeMergeEnabled)
        assertFalse(otherEnabled.toStreamOptions().keyframeMergeEnabled())
        val otherDecoded = NiuSettingsCodec.decode(
            NiuSettingsCodec.encode(otherEnabled), NiuSettings.defaultFor(other), other,
        )
        assertFalse(otherDecoded.keyframeMergeEnabled)
        assertFalse(otherDecoded.toStreamOptions().keyframeMergeEnabled())
        val injected = NiuSettingsCodec.decode(
            NiuSettingsCodec.encode(enabled), NiuSettings.defaultFor(other), other,
        )
        assertFalse(injected.keyframeMergeEnabled)
        assertFalse(injected.toStreamOptions().keyframeMergeEnabled())
        // Sanitizing FX settings for another model keeps its switch off.
        assertFalse(enabled.sanitizedFor(other).keyframeMergeEnabled)
    }

    @Test
    fun nxAndFxPhoneHotspotDefaultsKeepManualChoicesAcrossReloadAndLeaveOthersUnchanged() {
        for (candidate in listOf(InstrumentModel.NIU_NX_PRO_2025, InstrumentModel.NIU_FX_PRO_2025)) {
            val defaults = NiuSettings.defaultFor(candidate)
            assertEquals(NiuConnectionMode.PHONE_HOTSPOT, defaults.connectionMode)
            for (mode in listOf(
                NiuConnectionMode.DASHBOARD_WIFI,
                NiuConnectionMode.CONFIGURED_NETWORK,
                NiuConnectionMode.PHONE_HOTSPOT,
                NiuConnectionMode.WIFI_DIRECT_P2P,
            )) {
                val saved = defaults.copy(connectionMode = mode)
                assertEquals(mode, NiuSettingsCodec.decode(NiuSettingsCodec.encode(saved), defaults, candidate).connectionMode)
                // Standard/default reset preserves the user's manual network mode.
                assertEquals(mode, NiuSettings.standardFor(candidate, saved).connectionMode)
            }
            val legacy = NiuSettingsCodec.decode(
                """{"v":2,"preset":"STANDARD","w":800,"h":480}""", defaults, candidate,
            )
            assertEquals(NiuConnectionMode.PHONE_HOTSPOT, legacy.connectionMode)
        }
        assertEquals(NiuConnectionMode.DASHBOARD_WIFI,
            NiuSettings.defaultFor(InstrumentModel.NIU_NXT_HYPER).connectionMode)
        assertEquals(NiuConnectionMode.WIFI_DIRECT_P2P,
            NiuSettings.defaultFor(InstrumentModel.NIU_OS_FIVE).connectionMode)
        assertEquals(NiuConnectionMode.DASHBOARD_WIFI,
            NiuSettings.defaultFor(InstrumentModel.NIU_NXT_MASTER_2025).connectionMode)
        assertEquals(NiuConnectionMode.DASHBOARD_WIFI,
            NiuSettings.defaultFor(InstrumentModel.NIU_U3_2026).connectionMode)
    }

    @Test
    fun modelsWithTimestampFormatStillResolveTheSameDimensions() {
        for (candidate in models) {
            val settings = NiuSettings.defaultFor(candidate)
            val timestamp = settings.copy(
                connectionMode = NiuConnectionMode.DASHBOARD_WIFI,
                packetFormat = NiuPacketFormat.TIMESTAMP,
            )
            assertEquals(settings.width, timestamp.toStreamProfile(candidate).width())
            assertEquals(settings.height, timestamp.toStreamProfile(candidate).height())
            assertEquals(StreamProfile.Transport.NIU_NX2025_TCP, timestamp.toStreamProfile(candidate).transport())
        }
    }
}
