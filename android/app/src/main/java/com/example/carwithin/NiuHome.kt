package com.example.carwithin

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
internal fun NiuHomeHeader(status: String, ready: Boolean, connecting: Boolean, details: (() -> Unit)?) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(R.drawable.carwithin_ios_icon), null, Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)))
        Spacer(Modifier.width(9.dp))
        Text("CarWithin", fontWeight = FontWeight.Bold, fontSize = 23.sp, letterSpacing = (-0.7).sp)
        Spacer(Modifier.weight(1f))
        val action = if (details == null) Modifier else Modifier.clip(RoundedCornerShape(20.dp))
            .clickable(role = Role.Button, onClickLabel = NiuLoc.tr("连接详情"), onClick = details)
            .heightIn(min = 48.dp).padding(start = 8.dp)
        Row(action, verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(8.dp).background(when {
                connecting -> Color(0xFFFFA229)
                ready -> Color(0xFF25BD78)
                else -> MaterialTheme.colorScheme.outline
            }, CircleShape))
            Spacer(Modifier.width(7.dp))
            Text(NiuLoc.tr(status), color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.widthIn(max = 142.dp), style = MaterialTheme.typography.bodySmall,
                maxLines = 2, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            if (details != null) Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, NiuLoc.tr("连接详情"),
                Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

internal fun niuHomePresetLabel(label: String): String {
    val name = NiuLoc.tr(label)
    val short = name.removePrefix("一键配置 · ").removePrefix("Quick Setup · ")
        .removePrefix("小牛 ").removePrefix("NIU ")
    return short.ifBlank { name }
}

internal fun niuHomeVehicleLabel(label: String?): Pair<String, String>? {
    val clean = label?.substringBefore(" · SN ")?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    val title = clean.substringBefore(" · ").trim()
    val detail = clean.substringAfter(" · ", "").removePrefix(title).trim()
    return title to detail
}

@Composable
internal fun NiuVehicleBanner(preset: String, connection: String, ble: Boolean,
                              enabled: Boolean, onClick: () -> Unit) {
    val context = LocalContext.current.applicationContext
    val dark = MaterialTheme.colorScheme.background.luminance() < .45f
    val revision by VehicleWidgetData.artworkRevision.collectAsState()
    val cloudRevision by NiuDashCloud.revision.collectAsState()
    val generation = remember(cloudRevision) { NiuDashCloud.currentGeneration }
    val vehicle = remember(revision, generation) {
        if (NiuDashCloud.hasVehicleSession) niuHomeVehicleLabel(NiuKqiCredentialVault.current()?.vehicleLabel) else null
    }
    LaunchedEffect(context) {
        withContext(Dispatchers.IO) {
            NiuKqiCredentialVault.install(context)
            NiuKqiCredentialVault.switchingLogin()?.let { VehicleWidgetData.refresh(it.first, it.second) }
        }
    }
    val artwork = key(generation, revision) {
        produceState<android.graphics.Bitmap?>(null) {
            val bmp = VehicleWidgetData.homeArtwork(context, generation)
            if (generation == NiuDashCloud.currentGeneration) value = bmp
        }.value
    }
    val cover = if (artwork == null) ImageBitmap.imageResource(R.drawable.niu_home_cover) else null
    val ink = if (dark) Color.White else Color(0xFF152A40)
    val gradient = if (dark) listOf(Color(0xFF202D40), Color(0xFF101923))
        else listOf(Color(0xFFE1ECF7), Color(0xFFB9CFE3))
    val background = if (dark) Color.White.copy(alpha = .11f) else Color.White.copy(alpha = .55f)
    val brand = NiuLoc.tr("小牛")
    val presetName = niuHomePresetLabel(preset)
    val title = vehicle?.first ?: presetName.ifEmpty { brand }
    val heading = if (title == brand || title.startsWith("小牛") || title.startsWith("NIU ", ignoreCase = true)) title else "$brand $title"
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(gradient))
        .drawWithCache {
            val light = if (dark) Color(0xFF4F657D) else Color(0xFFF6FBFF)
            val highlight = Brush.radialGradient(listOf(light, light.copy(alpha = 0f)),
                center = Offset(size.width * .80f, size.height * .30f), radius = size.width * .57f)
            // Keep the mountain, road and rider. The wordmark is already in the header.
            val fade = Brush.horizontalGradient(0f to gradient[0], .36f to gradient[0],
                .73f to gradient[0].copy(alpha = 0f))
            onDrawBehind {
                if (cover == null) drawRect(highlight) else {
                    val left = (cover.width * .56f).toInt()
                    val width = cover.width - left
                    val h = maxOf(size.height, size.width * .65f * cover.height / width)
                    val w = h * width / cover.height
                    drawImage(cover, srcOffset = IntOffset(left, 0), srcSize = IntSize(width, cover.height),
                        dstOffset = IntOffset((size.width - w).toInt(), ((size.height - h) / 2).toInt()),
                        dstSize = IntSize(w.toInt(), h.toInt()))
                    drawRect(fade)
                }
            }
        }
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .heightIn(min = 174.dp).padding(start = 20.dp, end = 12.dp, top = 18.dp, bottom = 16.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(heading, fontSize = 22.sp, fontWeight = FontWeight.Bold, color = ink)
            if (!vehicle?.second.isNullOrBlank()) Text(vehicle!!.second, color = ink.copy(alpha = .78f),
                style = MaterialTheme.typography.bodySmall)
            Spacer(Modifier.height(20.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (vehicle == null || presetName.isEmpty()) NiuLoc.tr("车型预设") else presetName,
                    color = ink, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f, false))
                if (enabled) Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = ink, modifier = Modifier.size(16.dp))
                else Spacer(Modifier.width(16.dp))
            }
            Spacer(Modifier.height(7.dp))
            if (connection.isNotEmpty()) Row(Modifier.background(background, CircleShape).padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Icon(if (ble) SettingsSymbols.Bluetooth else SettingsSymbols.Wifi, null, Modifier.size(16.dp), tint = ink)
                Text(NiuLoc.tr(connection), color = ink, style = MaterialTheme.typography.labelMedium)
            }
        }
        val picture = Modifier.weight(1.03f).height(130.dp)
        if (artwork != null) Image(artwork.asImageBitmap(), null, picture)
        else Spacer(picture)
    }
}

@Composable
internal fun NiuCastButton(label: String, active: Boolean, enabled: Boolean, connecting: Boolean = false, onClick: () -> Unit) {
    val surface = if (active || !enabled) Modifier else Modifier
        .shadow(7.dp, CircleShape, ambientColor = NiuProjectionRed, spotColor = NiuProjectionRed)
        .background(Brush.linearGradient(listOf(Color(0xFFFB0935), Color(0xFFE00023), Color(0xFFD30020))), CircleShape)
    Button(onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).then(surface),
        shape = CircleShape, colors = ButtonDefaults.buttonColors(
            containerColor = if (active) MaterialTheme.colorScheme.surfaceVariant else Color.Transparent,
            contentColor = if (active) MaterialTheme.colorScheme.onSurface else Color.White)) {
        if (connecting) CircularProgressIndicator(Modifier.size(18.dp), color = LocalContentColor.current, strokeWidth = 2.dp)
        else if (active) Box(Modifier.size(14.dp).background(NiuProjectionRed, RoundedCornerShape(3.dp)))
        else Icon(Icons.Filled.PlayArrow, null)
        Spacer(Modifier.width(9.dp))
        Text(NiuLoc.tr(label), fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
    }
}

@Composable
internal fun NiuHomeSources(control: NiuIndependentControl, locked: Boolean) {
    val colors = MaterialTheme.colorScheme
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val measurer = androidx.compose.ui.text.rememberTextMeasurer()
        val labelStyle = MaterialTheme.typography.labelLarge.copy(fontSize = 13.sp, letterSpacing = 0.sp)
        val labels = control.modes.associateWith { mode ->
            if (mode == NiuWifiSourceMode.DASHBOARD) NiuLoc.pick("仪表", "Dash")
            else NiuLoc.tr(niuSourceShortLabel(mode))
        }
        fun weight(mode: NiuWifiSourceMode) = if (mode == NiuWifiSourceMode.CARLIFE) 1.3f else 1f
        val total = control.modes.fold(0f) { sum, mode -> sum + weight(mode) }
        val available = constraints.maxWidth - with(androidx.compose.ui.platform.LocalDensity.current) { 8.dp.roundToPx() }
        val iconSpace = with(androidx.compose.ui.platform.LocalDensity.current) { 24.dp.roundToPx() }
        val showIcons = labels.all { (mode, label) ->
            val width = measurer.measure(label, labelStyle.copy(fontWeight = FontWeight.Bold)).size.width
            width + iconSpace <= available * weight(mode) / total
        }
        Row(Modifier.fillMaxWidth().background(colors.surfaceVariant, RoundedCornerShape(16.dp)).padding(4.dp)) {
            control.modes.forEach { mode ->
                val chosen = mode == control.selected
                val ink = when {
                    chosen -> colors.onSurface
                    locked -> colors.onSurfaceVariant.copy(alpha = .6f)
                    else -> colors.onSurfaceVariant
                }
                Row(Modifier.weight(weight(mode))
                    .clip(RoundedCornerShape(12.dp)).background(if (chosen) selectedSegmentColor() else Color.Transparent)
                    .semantics { selected = chosen }
                    .clickable(enabled = !locked, role = Role.Tab) { control.selectMode(mode) }
                    .heightIn(min = 42.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.Center) {
                    if (showIcons) {
                        val symbol = when (mode) {
                            NiuWifiSourceMode.CARLIFE -> SettingsSymbols.Car
                            NiuWifiSourceMode.NAVIGATION -> SettingsSymbols.Map
                            NiuWifiSourceMode.DASHBOARD -> SettingsSymbols.Speedometer
                            NiuWifiSourceMode.SCREEN -> SettingsSymbols.Phone
                        }
                        Icon(symbol, null, Modifier.size(16.dp), tint = ink)
                        Spacer(Modifier.width(4.dp))
                    }
                    Text(labels.getValue(mode), color = ink, style = labelStyle,
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontWeight = if (chosen) FontWeight.Bold else FontWeight.Medium)
                }
            }
        }
    }
}
