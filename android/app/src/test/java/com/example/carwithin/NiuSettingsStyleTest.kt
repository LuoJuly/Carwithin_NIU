package com.example.carwithin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class NiuSettingsStyleTest {
    @Test fun generatedPresetPrefixIsOnlyRemovedAtTheStart() {
        assertEquals("NXT Ultra 2025", niuHomePresetLabel("一键配置 · 小牛 NXT Ultra 2025"))
        assertEquals("NX Pro", niuHomePresetLabel("Quick Setup · NIU NX Pro"))
        assertEquals("My Quick Setup · NX", niuHomePresetLabel("My Quick Setup · NX"))
        assertEquals("NIU", niuHomePresetLabel("NIU"))
    }

    @Test fun sharedSymbolsBuildOnTheSameGrid() {
        // Initializing SettingsSymbols also parses every custom vector path.
        val symbols = with(SettingsSymbols) {
            listOf(Monitor, Wifi, Sliders, Speaker, History, Battery, Heart, Book, Wave, Info,
                Radio, Antenna, Map, Speedometer, Car, Chart, Details, Dial, Bug, Folder, Grid)
        }
        assertEquals(symbols.size, symbols.map { it.name }.distinct().size)
        symbols.forEach {
            assertEquals(24f, it.viewportWidth, 0f)
            assertEquals(24f, it.viewportHeight, 0f)
            assertTrue(it.name, it.root.size > 0)
        }
        assertTrue(SettingsSymbols.Back.autoMirror)
    }
}
