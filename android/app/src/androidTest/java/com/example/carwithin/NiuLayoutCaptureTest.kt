package com.example.carwithin

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import org.junit.Test

/** Device-only visual inspection. No live vehicle, GPS, or external map requests. */
class NiuLayoutCaptureTest {
    @Test fun captureNavigationAndDashboard() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.filesDir, "layouts").apply { mkdirs() }
        val point = NiuGeoPoint(30.543, 114.342)
        val stats = NiuRideStats(25.4, 12460.0, 1873000L, 5f, true, 200L, point, 180)
        val route = NiuRoute(
            listOf(NiuGeoPoint(30.541, 114.342), point, NiuGeoPoint(30.544, 114.342),
                NiuGeoPoint(30.544, 114.346), NiuGeoPoint(30.59, 114.356), NiuGeoPoint(30.61, 114.36)),
            listOf(NiuRouteStep("沿东湖路直行", 0.0, 334.0), NiuRouteStep("右转进入沿湖大道", 334.0, 718.0)),
            "武汉站", "骑行路线", "离线测试", NiuRideVehicleMode.ELECTRIC_BICYCLE, 1200,
        )
        val weather = NiuWeather("武昌区", "小雨", "12", "16", "8")
        val values = NiuDashValues(86, 108, 24.6, 12.3, 4.5, 21.0, true)
        for ((w,h) in (niuOfficialSizes + (800 to 260)).distinct()) {
            for (night in listOf(false, true)) {
                for (kind in listOf("nav", "bms", "cloud")) {
                    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                    val canvas = Canvas(bmp)
                    if (kind == "nav") {
                        NiuNavRenderer.render(canvas, w, h, route, stats, 0.0, "定位正常",
                            NiuRideVehicleMode.ELECTRIC_BICYCLE, true, night, weather = weather,
                            etaAverageSpeedKmh = 24.2, navigationEtaAnchor =
                                niuPlannedNavigationEtaAnchor(route, System.currentTimeMillis()))
                    } else {
                        val cloud = kind == "cloud"
                        NiuDashRenderer.render(canvas, w, h, stats,
                            NiuDashOptions(cloudSoc = cloud, cloudRange = cloud),
                            if (cloud) NiuDashValues(86, 108) else values,
                            weather, night, outputHeightHint = h.toFloat())
                    }
                    val theme = if (night) "night" else "day"
                    File(dir, "$w-x-$h-$kind-$theme.png").outputStream().use {
                        check(bmp.compress(Bitmap.CompressFormat.PNG, 100, it))
                    }
                    bmp.recycle()
                }
            }
        }
    }
}
