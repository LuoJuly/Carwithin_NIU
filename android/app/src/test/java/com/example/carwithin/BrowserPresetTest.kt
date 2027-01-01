package com.example.carwithin

import java.net.Inet4Address
import java.net.InetAddress
import java.net.URL
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class BrowserPresetTest {
    private val baidu = LocalCarLifeHost.BAIDU_CARLIFE
    private val live = ProjectionState(carLifeRunning = true, pictureReady = true,
        diagnostics = ProjectionDiagnostics(baidu), requestedBrowserSize = 1280 to 720,
        width = 1280, height = 720, browserUrl = "local")

    @Test fun automaticModeKeepsOldPreferencesAndHostLimits() {
        assertEquals(BrowserPreset.AUTO, BrowserPreset.load(null))
        assertEquals(BrowserPreset.AUTO, BrowserPreset.load("unknown"))
        assertEquals(1280 to 720, ProjectionState().browserPlan(baidu))
        assertEquals(1440 to 800, live.copy(savedBrowserSize = 1440 to 800).browserPlan(baidu))
        val big = live.copy(browserViewport = 2560 to 1440)
        assertEquals(1920 to 1080, big.browserPlan(baidu))
        assertEquals(2560 to 1440, big.browserPlan(LocalCarLifeHost.VIVO_JOVI))
    }

    @Test fun fixedRequestWinsOverWindowReportsAndAutoIsRecoverable() {
        val fixed = live.copy(browserPreset = BrowserPreset.HD, savedBrowserSize = 1440 to 800, browserViewport = 1920 to 1080)
        assertEquals(1280 to 720, fixed.browserPlan(baidu))
        assertEquals(1920 to 1080, fixed.browserPlan(baidu, BrowserPreset.AUTO))
        assertEquals(848 to 480, fixed.browserPlan(baidu, BrowserPreset.SD))
        assertEquals(2560 to 1440, fixed.browserPlan(baidu, BrowserPreset.QHD))
        BrowserPreset.entries.forEach { assertEquals(it, BrowserPreset.load(it.name)) }
    }

    @Test fun manualReconnectRequiresLiveBrowserAndNewTarget() {
        val next = 1920 to 1080
        assertTrue(live.canSwitchBrowserNow(next))
        assertFalse(live.canSwitchBrowserNow(1280 to 720))
        assertFalse(live.copy(requestedBrowserSize = next).canSwitchBrowserNow(next))
        assertFalse(live.copy(pictureReady = false).canSwitchBrowserNow(next))
        assertFalse(live.copy(model = InstrumentModel.NIU_OS_FIVE).canSwitchBrowserNow(next))
        assertFalse(live.copy(diagnostics = ProjectionDiagnostics(LocalCarLifeHost.HONOR)).canSwitchBrowserNow(next))
    }

    @Test fun receiverAndLocalPictureHaveIndependentStates() {
        assertEquals("等待浏览器接入", live.receiverStatus)
        assertEquals("正在发送视频", live.copy(browserVideo = "H.264").receiverStatus)
        val bike = live.copy(model = InstrumentModel.NIU_OS_FIVE)
        assertEquals("仪表未连接", bike.receiverStatus)
        assertEquals("仪表网络已连接", bike.copy(connected = true).receiverStatus)
        assertEquals("已提交仪表画面", bike.copy(connected = true, outputRunning = true,
            diagnostics = bike.diagnostics.copy(submitted = true)).receiverStatus)
    }

    @Test fun fallbackIgnoresTheRejectedViewportAndKeepsTheLastWorkingSize() {
        val fallback = live.copy(browserViewport = 2560 to 1440, browserFallback = true, savedBrowserSize = 1280 to 720)
        assertEquals(1280 to 720, fallback.browserPlan(LocalCarLifeHost.VIVO_JOVI))
        assertFalse(fallback.copy(model = InstrumentModel.NIU_BLE).canSwitchBrowserNow(1920 to 1080))
    }

    @Test fun honorSplashTakesPrecedenceOverVideoSubmission() {
        val bike = live.copy(model = InstrumentModel.NIU_OS_FIVE, connected = true, outputRunning = true,
            diagnostics = ProjectionDiagnostics(host = LocalCarLifeHost.HONOR, submitted = true))
        assertEquals("荣耀车联停在启动页", bike.copy(honorStalled = true).receiverStatus)
        assertEquals("等待荣耀车联重新确认", bike.copy(honorRetrying = true).receiverStatus)
        assertEquals("已提交仪表画面", bike.receiverStatus)
    }

    @Test fun loadingThePageAloneDoesNotReportVideo() {
        val sent = LinkedBlockingQueue<String>()
        val addr = InetAddress.getByName("127.0.0.1") as Inet4Address
        LanPreviewServer(addr, { 1L to byteArrayOf(1, 2, 3) }, { _, _, _ -> }, { _, _, _ -> }, port = 0,
            onVideoSent = { sent.add(it) }).use { server ->
            val root = URL(server.url)
            val route = Regex("""<base href="([^"]+)">""").find(root.readText())!!.groupValues[1]
            assertTrue(sent.isEmpty())
            URL(URL(root, route), "video").openStream().use {
                assertEquals("MJPEG", sent.poll(2, TimeUnit.SECONDS))
            }
        }
    }
}
