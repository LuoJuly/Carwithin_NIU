package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Test

class NiuPresetDisplayOrderTest {
    private val year = Regex("""20[0-9]{2}""")

    @Test fun bluetoothPresetsAreNewestFirstWithoutChangingStoredOrder() {
        val expected = NiuPhotoModel.entries.sortedByDescending { year.find(it.title)!!.value.toInt() }
        assertEquals(expected, NiuPhotoModel.byModelYear)
        assertEquals(NiuPhotoModel.WIND, NiuPhotoModel.entries.first())
        assertEquals(NiuPhotoModel.PLAY, NiuPhotoModel.byModelYear.last())
    }

    @Test fun wifiOrderUsesDisplayedModelYearAndKeepsLegacyPresetsLast() {
        val models = niuQuickSetupWifiModels.sortedByDescending { it.niuModelYear }
        val expected = niuQuickSetupWifiModels.sortedByDescending { year.find(it.title)?.value?.toInt() ?: 0 }
        assertEquals(expected, models)
        assertEquals(2024, InstrumentModel.NIU_NX_HYPER.niuModelYear)
        assertEquals(2024, InstrumentModel.NIU_NXT_HYPER.niuModelYear)
    }
}
