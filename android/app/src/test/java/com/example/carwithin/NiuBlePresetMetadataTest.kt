package com.example.carwithin

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuBlePresetMetadataTest {
    private val firstDigest = "a".repeat(64)
    private val secondDigest = "b".repeat(64)

    @Test fun legacyPresetStorageRemainsReadableAndMetadataKeysAreNotPresets() {
        val prefs = MemoryPrefs()
        prefs.edit()
            .putString(firstDigest, "旧仪表")
            .putString("active", firstDigest)
            .putString("meta.note.$firstDigest", "备用")
            .apply()

        val all = NiuBlePresets.all(prefs)
        assertEquals(listOf(NiuBlePreset(firstDigest, "旧仪表")), all)
        assertEquals(NiuBlePreset(firstDigest, "旧仪表"), NiuBlePresets.selected(prefs))
    }

    @Test fun noteEditsTrimClearAndRequireSameSavedDigest() {
        val prefs = MemoryPrefs()
        NiuBlePresets.select(prefs, NiuBlePreset(firstDigest, "仪表一"))

        assertFalse(NiuBlePresets.setNote(prefs, secondDigest, "别的设备"))
        assertNull(NiuBlePresets.note(prefs, secondDigest))

        assertTrue(NiuBlePresets.setNote(prefs, firstDigest, "  备用仪表  "))
        assertEquals("备用仪表", NiuBlePresets.note(prefs, firstDigest))
        assertEquals(1, NiuBlePresets.all(prefs).size)

        assertTrue(NiuBlePresets.setNote(prefs, firstDigest, "   "))
        assertNull(NiuBlePresets.note(prefs, firstDigest))

        assertTrue(NiuBlePresets.setNote(prefs, firstDigest, "备注".repeat(40)))
        assertEquals(60, NiuBlePresets.note(prefs, firstDigest)?.length)
    }

    @Test fun lastGattProtocolOnlyAcceptsObservedLiveValuesForSavedDigest() {
        val prefs = MemoryPrefs()
        NiuBlePresets.select(prefs, NiuBlePreset(firstDigest, "仪表一"))

        assertTrue(NiuBlePresets.recordProtocol(prefs, firstDigest, 20))
        assertEquals(20, NiuBlePresets.lastProtocol(prefs, firstDigest))
        assertTrue(NiuBlePresets.recordProtocol(prefs, firstDigest, 21))
        assertEquals(21, NiuBlePresets.lastProtocol(prefs, firstDigest))

        assertFalse(NiuBlePresets.recordProtocol(prefs, firstDigest, 99))
        assertFalse(NiuBlePresets.recordProtocol(prefs, firstDigest, null))
        assertEquals(21, NiuBlePresets.lastProtocol(prefs, firstDigest))

        assertFalse(NiuBlePresets.recordProtocol(prefs, secondDigest, 20))
        assertNull(NiuBlePresets.lastProtocol(prefs, secondDigest))
        assertEquals(21, NiuBlePresets.lastProtocol(prefs, firstDigest))
    }

    @Test fun forgetClearsPresetActiveNoteAndProtocolWithoutTouchingOtherDevices() {
        val prefs = MemoryPrefs()
        val first = NiuBlePreset(firstDigest, "仪表一")
        val second = NiuBlePreset(secondDigest, "仪表二")
        NiuBlePresets.select(prefs, first)
        NiuBlePresets.recordProtocol(prefs, firstDigest, 20)
        NiuBlePresets.setNote(prefs, firstDigest, "一号备注")
        NiuBlePresets.select(prefs, second)
        NiuBlePresets.recordProtocol(prefs, secondDigest, 21)
        NiuBlePresets.setNote(prefs, secondDigest, "二号备注")
        NiuBlePresets.select(prefs, first)

        NiuBlePresets.forget(prefs, first)

        assertFalse(prefs.contains(firstDigest))
        assertFalse(prefs.contains("active"))
        assertFalse(prefs.contains("meta.note.$firstDigest"))
        assertFalse(prefs.contains("meta.lastGattProtocol.$firstDigest"))
        assertNull(NiuBlePresets.selected(prefs))
        assertNull(NiuBlePresets.note(prefs, firstDigest))
        assertNull(NiuBlePresets.lastProtocol(prefs, firstDigest))

        assertNull(NiuBlePresets.selected(prefs))
        assertTrue(NiuBlePresets.all(prefs).contains(second))
        assertEquals("二号备注", NiuBlePresets.note(prefs, secondDigest))
        assertEquals(21, NiuBlePresets.lastProtocol(prefs, secondDigest))

        // Re-adding the same digest must not inherit stale metadata from an old binding.
        NiuBlePresets.select(prefs, NiuBlePreset(firstDigest, "仪表一"))
        assertNull(NiuBlePresets.note(prefs, firstDigest))
        assertNull(NiuBlePresets.lastProtocol(prefs, firstDigest))
        assertFalse(NiuBlePresets.recordProtocol(prefs, firstDigest, 0))
    }

    @Test fun deletingUnselectedPresetKeepsCurrentSelection() {
        val prefs = MemoryPrefs()
        val first = NiuBlePreset(firstDigest, "仪表一")
        val second = NiuBlePreset(secondDigest, "仪表二")
        NiuBlePresets.select(prefs, first)
        NiuBlePresets.select(prefs, second)
        NiuBlePresets.recordProtocol(prefs, firstDigest, 20)

        NiuBlePresets.forget(prefs, first)

        assertEquals(second, NiuBlePresets.selected(prefs))
        assertNull(NiuBlePresets.lastProtocol(prefs, firstDigest))
        assertEquals(listOf(second), NiuBlePresets.all(prefs))
    }

    @Test fun associatedModelIsStoredByDigestAndClearedOnForget() {
        val prefs = MemoryPrefs()
        val first = NiuBlePreset(firstDigest, "仪表一")
        val second = NiuBlePreset(secondDigest, "仪表二")
        assertFalse(NiuBlePresets.setAssociatedModel(prefs, firstDigest, NiuPhotoModel.WIND))
        assertNull(NiuBlePresets.associatedModel(prefs, firstDigest))

        NiuBlePresets.select(prefs, first)
        NiuBlePresets.select(prefs, second)
        NiuBlePresets.setAssociatedModel(prefs, firstDigest, NiuPhotoModel.WIND)
        NiuBlePresets.setAssociatedModel(prefs, secondDigest, NiuPhotoModel.WIND)
        assertEquals(NiuPhotoModel.WIND, NiuBlePresets.associatedModel(prefs, firstDigest))
        assertEquals(
            listOf(first, second).sortedBy { it.name },
            NiuBlePresets.associatedPresets(prefs, NiuPhotoModel.WIND),
        )
        assertEquals(emptyList<NiuBlePreset>(), NiuBlePresets.associatedPresets(prefs, NiuPhotoModel.PLAY))

        prefs.edit().putString("meta.photoModel.$firstDigest", "NOT_A_MODEL").apply()
        assertNull(NiuBlePresets.associatedModel(prefs, firstDigest))
        assertTrue(NiuBlePresets.setAssociatedModel(prefs, firstDigest, NiuPhotoModel.WIND))
        assertTrue(NiuBlePresets.setAssociatedModel(prefs, firstDigest, null))
        assertNull(NiuBlePresets.associatedModel(prefs, firstDigest))
        assertEquals(NiuPhotoModel.WIND, NiuBlePresets.associatedModel(prefs, secondDigest))

        NiuBlePresets.setAssociatedModel(prefs, firstDigest, NiuPhotoModel.PLAY)
        NiuBlePresets.forget(prefs, first)
        assertNull(NiuBlePresets.associatedModel(prefs, firstDigest))
        assertFalse(prefs.contains("meta.photoModel.$firstDigest"))
        assertEquals(NiuPhotoModel.WIND, NiuBlePresets.associatedModel(prefs, secondDigest))

        NiuBlePresets.select(prefs, NiuBlePreset(firstDigest, "仪表一"))
        assertNull(NiuBlePresets.associatedModel(prefs, firstDigest))
    }

    @Test fun modelReferenceProtocolsAreExplicitAndNeverUsedForSending() {
        for (model in listOf(
            NiuPhotoModel.PLAY, NiuPhotoModel.NLT_CITI_2025,
            NiuPhotoModel.WIND, NiuPhotoModel.FX_WIND,
            NiuPhotoModel.NX_WIND_PLUS, NiuPhotoModel.FX_WIND_PLUS,
        )) assertEquals("20", niuPhotoModelReferenceProtocol(model))
        for (model in listOf(
            NiuPhotoModel.MT_SPORT_2026, NiuPhotoModel.NXT2_CITI_2026,
            NiuPhotoModel.NXT2_SPORT_2026,
        )) assertEquals("21", niuPhotoModelReferenceProtocol(model))
        assertEquals("20/21", niuPhotoModelReferenceProtocol(NiuPhotoModel.FXT_SPORT))
        assertEquals("20/21", niuPhotoModelReferenceProtocol(NiuPhotoModel.NXT_SPORT))
    }

    @Test fun presetAndModelProtocolHintsPreferActualGattThenAssociationReference() {
        val prefs = MemoryPrefs()
        val first = NiuBlePreset(firstDigest, "仪表一")
        val second = NiuBlePreset(secondDigest, "仪表二")
        NiuBlePresets.select(prefs, first)
        NiuBlePresets.select(prefs, second)
        NiuBlePresets.select(prefs, first)

        assertEquals(NiuLoc.tr("待识别"), NiuBlePresets.displayProtocolLabel(prefs, firstDigest))
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "20"),
            NiuBlePresets.modelProtocolLabel(prefs, NiuPhotoModel.WIND),
        )

        NiuBlePresets.setAssociatedModel(prefs, firstDigest, NiuPhotoModel.WIND)
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "20") + " · " + NiuLoc.tr("待识别"),
            NiuBlePresets.displayProtocolLabel(prefs, firstDigest),
        )
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "20"),
            NiuBlePresets.modelProtocolLabel(prefs, NiuPhotoModel.WIND),
        )

        NiuBlePresets.recordProtocol(prefs, firstDigest, 21)
        assertEquals(
            NiuLoc.template("蓝牙 {1}", 21),
            NiuBlePresets.displayProtocolLabel(prefs, firstDigest),
        )
        assertEquals(
            NiuLoc.template("蓝牙 {1}", 21),
            NiuBlePresets.modelProtocolLabel(prefs, NiuPhotoModel.WIND),
        )
        // A selected device associated with another model never lends its actual protocol.
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "21"),
            NiuBlePresets.modelProtocolLabel(prefs, NiuPhotoModel.MT_SPORT_2026),
        )
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "20/21"),
            NiuBlePresets.modelProtocolLabel(prefs, NiuPhotoModel.NXT_SPORT),
        )

        NiuBlePresets.setAssociatedModel(prefs, secondDigest, NiuPhotoModel.NXT_SPORT)
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "20/21") + " · " + NiuLoc.tr("待识别"),
            NiuBlePresets.displayProtocolLabel(prefs, secondDigest),
        )
        assertEquals(
            NiuLoc.template("蓝牙 {1}", "21"),
            NiuBlePresets.modelProtocolLabel(prefs, NiuPhotoModel.MT_SPORT_2026),
        )
    }

    private class MemoryPrefs : SharedPreferences {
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
        override fun edit(): SharedPreferences.Editor = object : SharedPreferences.Editor {
            private val pending = mutableMapOf<String, Any?>()
            private val removed = mutableSetOf<String>()
            private var clearAll = false

            override fun putString(key: String?, value: String?): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }
                return this
            }
            override fun putStringSet(
                key: String?, values: MutableSet<String>?,
            ): SharedPreferences.Editor {
                key?.let { pending[it] = values; removed.remove(it) }
                return this
            }
            override fun putInt(key: String?, value: Int): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }
                return this
            }
            override fun putLong(key: String?, value: Long): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }
                return this
            }
            override fun putFloat(key: String?, value: Float): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }
                return this
            }
            override fun putBoolean(key: String?, value: Boolean): SharedPreferences.Editor {
                key?.let { pending[it] = value; removed.remove(it) }
                return this
            }
            override fun remove(key: String?): SharedPreferences.Editor {
                key?.let { removed.add(it) }
                return this
            }
            override fun clear(): SharedPreferences.Editor {
                clearAll = true
                return this
            }
            override fun commit(): Boolean {
                if (clearAll) values.clear()
                removed.forEach { values.remove(it) }
                values.putAll(pending)
                return true
            }
            override fun apply() {
                commit()
            }
        }
        override fun registerOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) = Unit
        override fun unregisterOnSharedPreferenceChangeListener(
            listener: SharedPreferences.OnSharedPreferenceChangeListener?,
        ) = Unit
    }
}
