package com.example.carwithin

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBleTransferPolicyTest {
    private val firstDigest = "a".repeat(64)
    private val secondDigest = "b".repeat(64)

    @Test fun defaultsAreProtocolSpecificAndCompatibilityTimingIsEditable() {
        val p20 = niuBleDefaultTransferConfig(NiuPhotoModel.PLAY, 20)
        assertEquals(NiuBleTransferMode.AUTO, p20.mode)
        assertFalse(p20.autoFallbackOnAckTimeout)
        assertFalse(p20.autoNavigationEntryExit)
        assertFalse(p20.staticKeepAlive)
        assertEquals(2_000, p20.staticKeepAliveIntervalMs)
        assertFalse(p20.overlayCleanupEnabled)
        assertEquals(5_000, p20.overlayCleanupIntervalMs)
        assertEquals(3_500, p20.compatImageLimitBytes)
        assertEquals(1_300, p20.firstImageWaitMs)
        assertEquals(150, p20.infoOffsetMs)
        assertEquals(240, p20.firstChunkOffsetMs)
        assertEquals(16, p20.chunkIntervalMs)
        assertEquals(450, p20.refreshIntervalMs)
        assertEquals(1_000, p20.receiptTimeoutMs)
        assertNull(p20.validationMessage())

        val p21 = niuBleDefaultTransferConfig(NiuPhotoModel.NXT2_CITI_2026, 21)
        assertEquals(1_000, p21.firstImageWaitMs)
        assertEquals(160, p21.infoOffsetMs)
        assertEquals(260, p21.firstChunkOffsetMs)
        assertEquals(18, p21.chunkIntervalMs)
        assertEquals(2_000, p21.refreshIntervalMs)
        assertEquals(3_000, p21.receiptTimeoutMs)
        assertEquals(3_500, p21.compatImageLimitBytes)
        assertFalse(p21.overlayCleanupEnabled)
        assertNull(p21.validationMessage())
    }

    @Test fun autoResolverHonorsConfirmedStrategyThenPlayAndNxt2Defaults() {
        val play20 = niuBleResolveTransferStrategy(niuBleDefaultTransferConfig(NiuPhotoModel.PLAY, 20), NiuPhotoModel.PLAY, 20)
        assertEquals(NiuBleTransferStrategy.COMPATIBLE, play20.strategy)
        assertTrue(play20.reason.contains("NXT Play"))

        val nxt2 = niuBleResolveTransferStrategy(
            niuBleDefaultTransferConfig(NiuPhotoModel.NXT2_CITI_2026, 21),
            NiuPhotoModel.NXT2_CITI_2026,
            21,
        )
        assertEquals(NiuBleTransferStrategy.STANDARD, nxt2.strategy)
        assertTrue(nxt2.reason.contains("NXT2"))
        val nxt2Sport = niuBleResolveTransferStrategy(
            niuBleDefaultTransferConfig(NiuPhotoModel.NXT2_SPORT_2026, 21),
            NiuPhotoModel.NXT2_SPORT_2026,
            21,
        )
        assertEquals(NiuBleTransferStrategy.STANDARD, nxt2Sport.strategy)

        val wind20 = niuBleResolveTransferStrategy(niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 20), NiuPhotoModel.WIND, 20)
        assertEquals(NiuBleTransferStrategy.STANDARD, wind20.strategy)

        for (model in listOf(NiuPhotoModel.NX_WIND_PLUS, NiuPhotoModel.FX_WIND_PLUS)) {
            val auto20 = niuBleResolveTransferStrategy(
                niuBleDefaultTransferConfig(model, 20),
                model,
                20,
            )
            assertEquals(NiuBleTransferStrategy.COMPATIBLE, auto20.strategy)
            assertTrue(auto20.reason.contains("未验证"))
            val live21 = niuBleResolveTransferStrategy(
                niuBleDefaultTransferConfig(model, 21),
                model,
                21,
            )
            assertEquals(NiuBleTransferStrategy.STANDARD, live21.strategy)
            val manual = niuBleResolveTransferStrategy(
                niuBleDefaultTransferConfig(model, 20).copy(mode = NiuBleTransferMode.STANDARD),
                model,
                20,
            )
            assertEquals(NiuBleTransferStrategy.STANDARD, manual.strategy)
            val confirmed = niuBleResolveTransferStrategy(
                niuBleDefaultTransferConfig(model, 20).copy(
                    confirmedStrategy = NiuBleTransferStrategy.STANDARD,
                ),
                model,
                20,
            )
            assertEquals(NiuBleTransferStrategy.STANDARD, confirmed.strategy)
            assertTrue(confirmed.confirmed)
        }

        val confirmed = niuBleDefaultTransferConfig(NiuPhotoModel.PLAY, 20).copy(
            confirmedStrategy = NiuBleTransferStrategy.STANDARD,
        )
        val confirmedDecision = niuBleResolveTransferStrategy(confirmed, NiuPhotoModel.PLAY, 20)
        assertEquals(NiuBleTransferStrategy.STANDARD, confirmedDecision.strategy)
        assertTrue(confirmedDecision.confirmed)
        assertTrue(confirmedDecision.reason.contains("用户确认"))

        val confirmedCompat = niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 20).copy(
            confirmedStrategy = NiuBleTransferStrategy.COMPATIBLE,
        )
        assertEquals(
            NiuBleTransferStrategy.COMPATIBLE,
            niuBleResolveTransferStrategy(confirmedCompat, NiuPhotoModel.WIND, 20).strategy,
        )
    }

    @Test fun manualModesOverrideModelDefaultsAndOtherProtocolsStayUnaffected() {
        val playStandard = niuBleDefaultTransferConfig(NiuPhotoModel.PLAY, 20).copy(
            mode = NiuBleTransferMode.STANDARD,
        )
        val standard = niuBleResolveTransferStrategy(playStandard, NiuPhotoModel.PLAY, 20)
        assertEquals(NiuBleTransferStrategy.STANDARD, standard.strategy)
        assertTrue(standard.manual)
        assertFalse(standard.autoFallbackAvailable)

        val windCompat = niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 20).copy(
            mode = NiuBleTransferMode.COMPATIBLE,
        )
        val compat = niuBleResolveTransferStrategy(windCompat, NiuPhotoModel.WIND, 20)
        assertEquals(NiuBleTransferStrategy.COMPATIBLE, compat.strategy)
        assertTrue(compat.manual)

        val legacy = niuBleResolveTransferStrategy(
            niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 10).copy(autoFallbackOnAckTimeout = true),
            NiuPhotoModel.WIND,
            10,
        )
        assertEquals(NiuBleTransferStrategy.STANDARD, legacy.strategy)
        assertFalse(legacy.autoFallbackAvailable)
    }

    @Test fun autoFallbackIsOnlyOfferedInAutoStandardModeAndNeverForPlay() {
        val base = niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 20)
        val enabled = base.copy(autoFallbackOnAckTimeout = true)
        assertTrue(niuBleResolveTransferStrategy(enabled, NiuPhotoModel.WIND, 20).autoFallbackAvailable)
        assertTrue(
            niuBleResolveTransferStrategy(
                enabled.copy(mode = NiuBleTransferMode.STANDARD),
                NiuPhotoModel.WIND,
                20,
            ).autoFallbackAvailable == false,
        )
        assertTrue(
            niuBleResolveTransferStrategy(
                enabled.copy(mode = NiuBleTransferMode.COMPATIBLE),
                NiuPhotoModel.WIND,
                20,
            ).autoFallbackAvailable == false,
        )
        assertTrue(
            niuBleResolveTransferStrategy(
                enabled.copy(confirmedStrategy = NiuBleTransferStrategy.COMPATIBLE),
                NiuPhotoModel.WIND,
                20,
            ).autoFallbackAvailable == false,
        )
        assertFalse(
            niuBleResolveTransferStrategy(
                enabled,
                NiuPhotoModel.PLAY,
                20,
            ).autoFallbackAvailable,
        )
    }

    @Test fun validationAndSanitizeEnforceRangesAndTimingOrder() {
        val badRange = NiuBleTransferConfig(
            staticKeepAliveIntervalMs = 10,
            overlayCleanupIntervalMs = 100,
            compatImageLimitBytes = 9_999,
            firstImageWaitMs = 20_000,
            infoOffsetMs = 6_000,
            firstChunkOffsetMs = 6_000,
            chunkIntervalMs = 0,
            refreshIntervalMs = -1,
            receiptTimeoutMs = 10,
        )
        assertNotNull(badRange.validationMessage())
        val safe = badRange.sanitized(21)
        assertNull(safe.validationMessage())
        assertEquals(2_000, safe.staticKeepAliveIntervalMs)
        assertEquals(5_000, safe.overlayCleanupIntervalMs)
        assertEquals(3_500, safe.compatImageLimitBytes)
        assertEquals(1_000, safe.firstImageWaitMs)
        assertEquals(160, safe.infoOffsetMs)
        assertEquals(260, safe.firstChunkOffsetMs)
        assertEquals(18, safe.chunkIntervalMs)
        assertEquals(2_000, safe.refreshIntervalMs)
        assertEquals(3_000, safe.receiptTimeoutMs)

        val badOrder = niuBleDefaultTransferConfig(null, 21).copy(infoOffsetMs = 300, firstChunkOffsetMs = 300)
        assertTrue(badOrder.validationMessage()!!.contains("小于"))
        val ordered = badOrder.sanitized(21)
        assertTrue(ordered.infoOffsetMs < ordered.firstChunkOffsetMs)
        assertNull(ordered.validationMessage())

        val lowRefresh = niuBleDefaultTransferConfig(null, 20).copy(refreshIntervalMs = 99)
        assertNotNull(lowRefresh.validationMessage())
        assertNull(niuBleDefaultTransferConfig(null, 20).copy(refreshIntervalMs = 100).validationMessage())
        val zeroFirstChunk = niuBleDefaultTransferConfig(null, 21).copy(infoOffsetMs = 0, firstChunkOffsetMs = 0)
        assertNotNull(zeroFirstChunk.validationMessage())
    }

    @Test fun codecRoundTripsAndRejectsCorruptOrInapplicableFields() {
            val config = NiuBleTransferConfig(
            mode = NiuBleTransferMode.COMPATIBLE,
            autoFallbackOnAckTimeout = true,
            autoNavigationEntryExit = true,
            staticKeepAlive = true,
            staticKeepAliveIntervalMs = 2_500,
            overlayCleanupEnabled = true,
            overlayCleanupIntervalMs = 6_000,
            compatImageLimitBytes = 6_144,
            firstImageWaitMs = 1_200,
            infoOffsetMs = 170,
            firstChunkOffsetMs = 280,
            chunkIntervalMs = 20,
            refreshIntervalMs = 2_200,
            receiptTimeoutMs = 3_500,
            confirmedStrategy = NiuBleTransferStrategy.COMPATIBLE,
        )
        val raw = NiuBleTransferConfigCodec.encode(config)
        assertEquals(config, NiuBleTransferConfigCodec.decode(raw, 21))

        val decoded20 = NiuBleTransferConfigCodec.decode(raw, 20)
        assertFalse(decoded20.autoNavigationEntryExit)
        assertFalse(decoded20.overlayCleanupEnabled)
        assertEquals(1_200, decoded20.firstImageWaitMs)

        assertEquals(niuBleDefaultTransferConfig(null, 21), NiuBleTransferConfigCodec.decode("bad", 21))
        val corrupt = raw.replace("compatLimit=6144", "compatLimit=1")
        val safe = NiuBleTransferConfigCodec.decode(corrupt, 21)
        assertEquals(3_500, safe.compatImageLimitBytes)
    }

    @Test fun storeIsolatesDigestModelAndProtocolAndForgetClearsOnlyThatDevice() {
        val prefs = MemoryPrefs()
        val first = NiuBlePreset(firstDigest, "仪表一")
        val second = NiuBlePreset(secondDigest, "仪表二")
        NiuBlePresets.select(prefs, first)
        NiuBlePresets.select(prefs, second)
        val wind20 = NiuBleTransferConfig(mode = NiuBleTransferMode.STANDARD, firstImageWaitMs = 1_400)
        val wind21 = NiuBleTransferConfig(mode = NiuBleTransferMode.COMPATIBLE, firstImageWaitMs = 1_100)
        val play20 = NiuBleTransferConfig(mode = NiuBleTransferMode.COMPATIBLE, firstImageWaitMs = 1_350)
        val other20 = NiuBleTransferConfig(mode = NiuBleTransferMode.STANDARD, firstImageWaitMs = 1_450)
        val nxPlus20 = NiuBleTransferConfig(mode = NiuBleTransferMode.COMPATIBLE, firstImageWaitMs = 1_250)
        val fxPlus20 = NiuBleTransferConfig(mode = NiuBleTransferMode.COMPATIBLE, firstImageWaitMs = 1_260)
        assertTrue(NiuBleTransferConfigStore.save(prefs, firstDigest, NiuPhotoModel.WIND, 20, wind20))
        assertTrue(NiuBleTransferConfigStore.save(prefs, firstDigest, NiuPhotoModel.WIND, 21, wind21))
        assertTrue(NiuBleTransferConfigStore.save(prefs, firstDigest, NiuPhotoModel.PLAY, 20, play20))
        assertTrue(NiuBleTransferConfigStore.save(prefs, firstDigest, NiuPhotoModel.NX_WIND_PLUS, 20, nxPlus20))
        assertTrue(NiuBleTransferConfigStore.save(prefs, firstDigest, NiuPhotoModel.FX_WIND_PLUS, 20, fxPlus20))
        assertTrue(NiuBleTransferConfigStore.save(prefs, secondDigest, NiuPhotoModel.WIND, 20, other20))

        assertEquals(wind20, NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.WIND, 20))
        assertEquals(wind21, NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.WIND, 21))
        assertEquals(play20, NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.PLAY, 20))
        assertEquals(nxPlus20, NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.NX_WIND_PLUS, 20))
        assertEquals(fxPlus20, NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.FX_WIND_PLUS, 20))
        assertEquals(other20, NiuBleTransferConfigStore.load(prefs, secondDigest, NiuPhotoModel.WIND, 20))
        assertEquals(
            niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 20),
            NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.NXT_SPORT, 20),
        )
        assertFalse(NiuBleTransferConfigStore.save(prefs, firstDigest, NiuPhotoModel.WIND, 10, wind20))

        NiuBlePresets.forget(prefs, first)
        assertEquals(
            niuBleDefaultTransferConfig(NiuPhotoModel.WIND, 20),
            NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.WIND, 20),
        )
        assertEquals(
            niuBleDefaultTransferConfig(NiuPhotoModel.PLAY, 20),
            NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.PLAY, 20),
        )
        assertEquals(
            niuBleDefaultTransferConfig(NiuPhotoModel.NX_WIND_PLUS, 20),
            NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.NX_WIND_PLUS, 20),
        )
        assertEquals(
            niuBleDefaultTransferConfig(NiuPhotoModel.FX_WIND_PLUS, 20),
            NiuBleTransferConfigStore.load(prefs, firstDigest, NiuPhotoModel.FX_WIND_PLUS, 20),
        )
        assertEquals(other20, NiuBleTransferConfigStore.load(prefs, secondDigest, NiuPhotoModel.WIND, 20))
        assertTrue(prefs.all.keys.none { it.startsWith("meta.transferConfig.$firstDigest.") })
    }

    @Test fun entryAndExitReplyTimeoutsAre1500Millis() {
        assertEquals(1_500L, NiuPhotoEntryFrame.ENTRY_REPLY_TIMEOUT_MILLIS)
        assertEquals(1_500L, NiuPhotoEntryFrame.EXIT_REPLY_TIMEOUT_MILLIS)
    }

    @Test fun keepAliveRequiresEnabledLatestFrameAndConfiguredInterval() {
        assertFalse(niuBleKeepAliveDue(false, true, 10_000, 2_000))
        assertFalse(niuBleKeepAliveDue(true, false, 10_000, 2_000))
        assertFalse(niuBleKeepAliveDue(true, true, 1_999, 2_000))
        assertTrue(niuBleKeepAliveDue(true, true, 2_000, 2_000))
        assertFalse(niuBleKeepAliveDue(true, true, 499, 10))
        assertTrue(niuBleKeepAliveDue(true, true, 500, 10))
    }

    private class MemoryPrefs : SharedPreferences {
        private val values = mutableMapOf<String, Any?>()
        override fun getAll(): MutableMap<String, *> = HashMap(values)
        override fun getString(key: String?, defValue: String?): String? = values[key] as? String ?: defValue
        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? = defValues
        override fun getInt(key: String?, defValue: Int): Int = values[key] as? Int ?: defValue
        override fun getLong(key: String?, defValue: Long): Long = values[key] as? Long ?: defValue
        override fun getFloat(key: String?, defValue: Float): Float = values[key] as? Float ?: defValue
        override fun getBoolean(key: String?, defValue: Boolean): Boolean = values[key] as? Boolean ?: defValue
        override fun contains(key: String?): Boolean = values.containsKey(key)
        override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
            private val pending = mutableMapOf<String, Any?>()
            private val removed = mutableSetOf<String>()
            private var clearAll = false
            override fun putString(key: String?, value: String?): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }; return this
            }
            override fun putStringSet(key: String?, values: MutableSet<String>?): SharedPreferences.Editor = this
            override fun putInt(key: String?, value: Int): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }; return this
            }
            override fun putLong(key: String?, value: Long): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }; return this
            }
            override fun putFloat(key: String?, value: Float): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }; return this
            }
            override fun putBoolean(key: String?, value: Boolean): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }; return this
            }
            override fun remove(key: String?): SharedPreferences.Editor {
                key?.let { removed.add(it) }; return this
            }
            override fun clear(): SharedPreferences.Editor { clearAll = true; return this }
            override fun commit(): Boolean {
                if (clearAll) values.clear()
                removed.forEach { values.remove(it) }
                values.putAll(pending)
                return true
            }
            override fun apply() { commit() }
        }
        override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
        override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    }
}
