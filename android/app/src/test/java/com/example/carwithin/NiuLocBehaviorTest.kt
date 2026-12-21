package com.example.carwithin

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

class NiuLocBehaviorTest {
    private lateinit var previousLocale: Locale

    @Before
    fun setUp() {
        previousLocale = Locale.getDefault()
        Locale.setDefault(Locale.US)
    }

    @After
    fun tearDown() {
        Locale.setDefault(previousLocale)
    }

    @Test
    fun englishExactAndUnknownText() {
        assertEquals("Cancel", NiuLoc.tr("取消"))
        assertEquals("用户自定内容 {2}", NiuLoc.tr("用户自定内容 {2}"))
        assertEquals("MyDevice 123", NiuLoc.tr("MyDevice 123"))
        assertEquals("用户自定内容 {2}", NiuLoc.tr("用户自定内容 {2}"))
    }

    @Test
    fun placeholderValuesAreExpandedOnceWithoutReplacementOrderBugs() {
        assertEquals(
            "Output 800×480 · {2} FPS",
            NiuLoc.tr("输出 800×480 · {2} FPS"),
        )
        assertEquals(
            "Output {2}×{3} · {4} FPS",
            NiuLoc.tr("输出 {2}×{3} · {4} FPS"),
        )
        assertEquals(
            "Frame 10 · 20 ms · locally generated",
            NiuLoc.tr("帧 10 · 20 ms · 本地生成"),
        )
    }

    @Test
    fun capturesAreNeverRecursivelyTranslated() {
        assertEquals(
            "Current mode: 取消 · route: 网络",
            NiuLoc.tr("当前模式：取消 · 路线：网络"),
        )
        assertEquals("Status: 取消", NiuLoc.tr("状态：取消"))
        assertEquals(
            "Current mode: 用户车辆 · route: 用户路线",
            NiuLoc.template("当前模式：{1} · 路线：{2}", "用户车辆", "用户路线"),
        )
    }

    @Test
    fun ambiguousOrMeaninglessTemplatesDoNotRewriteArbitraryText() {
        assertEquals("123 条", NiuLoc.tr("123 条"))
        assertEquals("取消（设置）", NiuLoc.tr("取消（设置）"))
        assertEquals("123号", NiuLoc.tr("123号"))
    }

    @Test
    fun explicitTemplateFormattingWorksForNumbersAndStrings() {
        assertEquals(
            "Output 800×480 · 30 FPS",
            NiuLoc.template("输出 {1}×{2} · {3} FPS", 800, 480, 30),
        )
        assertEquals("Version 1.2.3 (42)", NiuLoc.template("版本 {1}（{2}）", "1.2.3", 42))
    }

    @Test
    fun chineseLocaleKeepsSourceTextAndTemplates() {
        Locale.setDefault(Locale.SIMPLIFIED_CHINESE)
        assertEquals("取消", NiuLoc.tr("取消"))
        assertEquals("用户自定内容 {2}", NiuLoc.tr("用户自定内容 {2}"))
        assertEquals("输出 800×480 · 30 FPS", NiuLoc.template("输出 {1}×{2} · {3} FPS", 800, 480, 30))
        assertEquals("取消", NiuLoc.pick("取消", "Cancel"))
    }

    @Test
    fun regionalEnglishAndOtherLocales() {
        Locale.setDefault(Locale.UK)
        assertEquals("Cancel", NiuLoc.tr("取消"))
        Locale.setDefault(Locale.JAPAN)
        assertEquals("取消", NiuLoc.tr("取消"))
    }

    @Test
    fun manyDynamicStatusChangesAndLongTextStayFast() {
        val start = System.nanoTime()
        for (i in 0 until 3000) {
            val text = "私有动态状态$i 未匹配 {2}"
            assertEquals(text, NiuLoc.tr(text))
        }
        val long = "未知文本".repeat(20_000)
        assertEquals(long, NiuLoc.tr(long))
        val elapsedMs = (System.nanoTime() - start) / 1_000_000L
        assertTrue("localization took ${elapsedMs}ms", elapsedMs < 3000L)
    }
}
