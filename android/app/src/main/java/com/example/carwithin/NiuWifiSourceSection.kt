package com.example.carwithin

import android.Manifest
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.view.View
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color as ComposeColor
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlin.math.abs

internal fun niuHasLocationPermission(context: Context): Boolean =
    context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED ||
        context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == android.content.pm.PackageManager.PERMISSION_GRANTED

internal fun niuCopyToClipboard(context: Context, label: String, text: String) {
    runCatching {
        val clipboard = context.getSystemService(android.content.ClipboardManager::class.java) ?: return
        clipboard.setPrimaryClip(android.content.ClipData.newPlainText(label, text))
    }
}

internal fun niuSigningCertificateSha1(context: Context): String? = runCatching {
    val packageManager = context.packageManager
    val signatures: Array<android.content.pm.Signature> = if (android.os.Build.VERSION.SDK_INT >= 28) {
        val info = if (android.os.Build.VERSION.SDK_INT >= 33) {
            packageManager.getPackageInfo(
                context.packageName,
                android.content.pm.PackageManager.PackageInfoFlags.of(
                    android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES.toLong()
                ),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(context.packageName, android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES)
        }
        val signing = info.signingInfo
        if (signing == null) emptyArray()
        else if (signing.hasMultipleSigners()) signing.apkContentsSigners
        else signing.signingCertificateHistory ?: emptyArray()
    } else {
        @Suppress("DEPRECATION")
        packageManager.getPackageInfo(
            context.packageName,
            android.content.pm.PackageManager.GET_SIGNATURES,
        ).signatures ?: emptyArray()
    }
    val cert = signatures.firstOrNull() ?: return@runCatching null
    val digest = java.security.MessageDigest.getInstance("SHA-1").digest(cert.toByteArray())
    digest.joinToString(":") { String.format(java.util.Locale.ROOT, "%02X", it.toInt() and 0xFF) }
}.getOrNull()

/**
 * Compact live preview sized to the selected output aspect ratio. It renders the exact same
 * renderer used by the independent projection session and never starts capture or transport.
 */
@Composable
internal fun NiuSourcePreview(
    service: ProjectionService,
    state: ProjectionState,
    mode: NiuWifiSourceMode,
    modifier: Modifier = Modifier,
) {
    val stats by NiuRideTracker.stats.collectAsState()
    val gpsStatus by NiuRideTracker.status.collectAsState()
    val heading by NiuRideTracker.heading.collectAsState()
    val nav by NiuNavigationStore.state.collectAsState()
    val configuration = LocalConfiguration.current
    val context = LocalContext.current
    val darkTheme = (configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
    val settings = remember(state.model) { service.niuSettings(state.model) }
    val ratio = (settings.width.toFloat() / settings.height.coerceAtLeast(1)).coerceIn(1f, 3f)
    AndroidView(
        modifier = modifier.fillMaxWidth().aspectRatio(ratio).clip(RoundedCornerShape(16.dp)),
        factory = { ctx -> NiuPreviewView(ctx) },
        update = { view ->
            view.mode = mode
            view.stats = stats
            view.heading = heading
            view.gpsStatus = if (!niuHasLocationPermission(context)) {
                "需要位置权限：允许定位后自动预览"
            } else gpsStatus
            view.route = nav.route
            view.routeAlternatives = nav.alternatives
            view.weather = nav.weather
            view.basemap = nav.basemap
            view.vehicleMode = nav.vehicleMode
            view.navigationActive = nav.navigationActive
            view.etaAverageSpeedKmh = nav.navigationAverageSpeedKmh
            view.darkTheme = darkTheme
            view.invalidate()
        },
    )
    val routes = if (nav.alternatives.isNotEmpty()) nav.alternatives else listOfNotNull(nav.route)
    if (mode == NiuWifiSourceMode.NAVIGATION && !nav.navigationActive && nav.route != null && routes.isNotEmpty()) {
        val durationValues = routes.map { niuEffectiveDurationSeconds(it) }
        val minDuration = durationValues.filterNotNull().minOrNull()
        val fastestIndex = if (routes.size > 1 && minDuration != null && durationValues.count { it == minDuration } == 1) {
            durationValues.indexOf(minDuration)
        } else -1
        val minDistance = routes.minOfOrNull { it.totalMeters }
        val shortestIndex = if (routes.size > 1 && minDistance != null &&
            routes.count { abs(it.totalMeters - minDistance) < 0.5 } == 1
        ) routes.indexOfFirst { abs(it.totalMeters - minDistance) < 0.5 } else -1
        val nowMs = System.currentTimeMillis()
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            routes.forEachIndexed { index, option ->
                val selected = index == nav.selectedRouteIndex
                val duration = niuEffectiveDurationSeconds(option)
                val arrival = duration?.let { niuEtaClock(nowMs, it) }
                val via = option.viaRoad ?: option.steps.firstOrNull()?.let { step ->
                    "${option.steps.size} 段 · ${step.instruction}"
                } ?: option.label
                Surface(
                    modifier = Modifier.width(190.dp).clickable(enabled = !nav.planning) {
                        NiuNavigationStore.selectRouteVariant(index)
                    },
                    shape = RoundedCornerShape(14.dp),
                    color = if (selected) ComposeColor(0xFFE3F1FF) else MaterialTheme.colorScheme.surface,
                    border = BorderStroke(
                        if (selected) 2.dp else 1.dp,
                        if (selected) ComposeColor(0xFF1F6FFF) else MaterialTheme.colorScheme.outlineVariant,
                    ),
                    tonalElevation = 0.dp,
                ) {
                    Column(modifier = Modifier.padding(10.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("路线 ${index + 1}", style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Bold)
                            if (index == fastestIndex) {
                                Text(" · 最快", style = MaterialTheme.typography.bodySmall, color = ComposeColor(0xFF0D9488))
                            }
                            if (index == shortestIndex) {
                                Text(" · 最短", style = MaterialTheme.typography.bodySmall, color = ComposeColor(0xFF1769E0))
                            }
                        }
                        Text(
                            duration?.let { niuFormatMinutes(it) } ?: "--",
                            style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Bold,
                        )
                        Text(
                            niuFormatDistance(option.totalMeters) + (arrival?.let { " · 预计 $it" } ?: ""),
                            style = MaterialTheme.typography.bodySmall,
                        )
                        Text(
                            via,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
    if (mode == NiuWifiSourceMode.NAVIGATION) {
        Text(
            "仅使用真实定位（最近 5 秒内、精度 ≤ ${NIU_FIX_MAX_ACCURACY_M.toInt()} m）；无有效定位时显示 --。",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

private class NiuPreviewView(context: Context) : View(context) {
    var mode: NiuWifiSourceMode = NiuWifiSourceMode.DASHBOARD
    var stats: NiuRideStats = NiuRideStats()
    var heading: Double? = null
    var gpsStatus: String = "尚未开启定位"
    var route: NiuRoute? = null
    var routeAlternatives: List<NiuRoute> = emptyList()
    var weather: NiuWeather? = null
    var basemap: NiuBasemapTile? = null
    var vehicleMode: NiuRideVehicleMode = NiuRideVehicleMode.BICYCLE
    var navigationActive: Boolean = false
    var etaAverageSpeedKmh: Double? = null
    var darkTheme: Boolean = true

    override fun onDraw(target: Canvas) {
        val width = width.coerceAtLeast(1)
        val height = height.coerceAtLeast(1)
        target.drawColor(Color.BLACK)
        if (mode == NiuWifiSourceMode.NAVIGATION) {
            NiuNavRenderer.render(
                target, width, height, route, stats, heading, gpsStatus, vehicleMode,
                navigationActive, darkTheme, routeAlternatives = routeAlternatives, weather = weather,
                basemap = basemap, etaAverageSpeedKmh = etaAverageSpeedKmh,
            )
        } else {
            NiuDashboardRenderer.render(target, width, height, stats, gpsStatus)
        }
    }
}
