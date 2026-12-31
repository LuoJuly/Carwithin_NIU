package com.example.carwithin

import com.example.carwithin.LocalizedText as Text
import androidx.compose.material3.Text as RawText

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp

internal data class OutputDisplayArea(val left: Int = 0, val right: Int = 0, val top: Int = 0, val bottom: Int = 0) {
    fun encode() = "$left,$right,$top,$bottom"

    fun bounded(width: Int, height: Int): OutputDisplayArea {
        val left = left.coerceIn(0, width - MIN_SIZE)
        val top = top.coerceIn(0, height - MIN_SIZE)
        return OutputDisplayArea(left, right.coerceIn(0, width - MIN_SIZE - left),
            top, bottom.coerceIn(0, height - MIN_SIZE - top))
    }

    companion object {
        const val MIN_SIZE = 64
        fun decode(value: String?): OutputDisplayArea {
            val margins = value?.split(",")?.mapNotNull(String::toIntOrNull)
            return if (margins?.size == 4) OutputDisplayArea(margins[0], margins[1], margins[2], margins[3])
            else OutputDisplayArea()
        }
    }
}

internal fun defaultOutputDisplayArea(model: InstrumentModel): OutputDisplayArea = when (model) {
    InstrumentModel.ZEEHO_AE5I -> OutputDisplayArea(top = 58, bottom = 58)
    InstrumentModel.ZONTES_175V_2026 -> OutputDisplayArea(bottom = 32)
    // The 600×800 TFT window starts 112 px down. Leave 16 px above its lower edge.
    InstrumentModel.KOVE_800X_TRAVEL_2024 -> OutputDisplayArea(top = 112, bottom = 128)
    InstrumentModel.KOVE_800X_HARD -> OutputDisplayArea(bottom = 30)
    else -> OutputDisplayArea()
}

// Optional inset based on the 1024×608 SR250GT photo in #410. Never hide vehicle warnings.
internal val sr250GtInset = OutputDisplayArea(left = 144, bottom = 216)

/** Render in output pixels. Clip as well as translate because drawColor and maps can fill the canvas. */
internal inline fun OutputDisplayArea.drawInside(
    canvas: android.graphics.Canvas, width: Int, height: Int, draw: (Int, Int) -> Unit,
) {
    val w = width - left - right
    val h = height - top - bottom
    val checkpoint = canvas.save()
    try {
        canvas.translate(left.toFloat(), top.toFloat())
        canvas.clipRect(0, 0, w, h)
        draw(w, h)
    } finally {
        canvas.restoreToCount(checkpoint)
    }
}

internal const val NIU_DEFAULT_TOP_MARGIN = 48
internal const val NIU_DEFAULT_MIN_SIDE = 320

/**
 * NX Wind Pro (32 px) and NX Hyper (48 px) top inset is applied only when the 320 px
 * minimum-side rule still fits. U3 Pro keeps its 480×192 frame full so source scaling
 * to the minimum short side never loses content. NX Pro reserves its bottom strip.
 */
internal fun niuDefaultDisplayArea(model: InstrumentModel, width: Int, height: Int): OutputDisplayArea {
    val inset = when (model) {
        InstrumentModel.NIU_NX_PRO_2025 -> return OutputDisplayArea(
            bottom = (height - NIU_DEFAULT_MIN_SIDE).coerceIn(0, 16),
        ).bounded(width, height)
        InstrumentModel.NIU_OS_FIVE -> 32
        InstrumentModel.NIU_NX_HYPER -> NIU_DEFAULT_TOP_MARGIN
        else -> return defaultOutputDisplayArea(model).bounded(width, height)
    }
    val top = if (height >= NIU_DEFAULT_MIN_SIDE + inset) inset else 0
    return OutputDisplayArea(top = top).bounded(width, height)
}

/** NX Hyper / U3 Pro margins are model-scoped; U3 keeps its legacy 480×192 key. */
internal fun niuDisplayAreaKey(model: InstrumentModel, settings: NiuSettings): String {
    if (model == InstrumentModel.NIU_NX_HYPER || model == InstrumentModel.NIU_U3_2026) {
        if (model == InstrumentModel.NIU_U3_2026 && settings.width == 480 && settings.height == 192) {
            return "output_area_${model.name}"
        }
        return "output_area_${model.name}_${settings.width}x${settings.height}"
    }
    val profile = model.profile
    return if (profile != null && settings.width == profile.width() && settings.height == profile.height())
        "output_area_${model.name}"
    else "output_area_niu_${settings.width}x${settings.height}"
}

@Composable
internal fun OutputDisplayAreaDialog(
    model: InstrumentModel,
    initial: OutputDisplayArea,
    imported: VehicleProfile? = null,
    dismiss: () -> Unit,
    apply: (OutputDisplayArea) -> Unit,
    profile: StreamProfile = imported?.profile ?: requireNotNull(model.profile),
    summary: String? = null,
) {
    val width = profile.width()
    val height = profile.height()
    var area by remember(model, initial, profile) { mutableStateOf(initial) }
    NiuSettingsScreen(
        onDismissRequest = dismiss,
        title = { RawText(NiuLoc.tr("显示区域 · ") + (imported?.name ?: NiuLoc.tr(model.title))) },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (summary != null) {
                    RawText(summary, style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                VisibleAreaPreview(width, height, area)
                Text("更改边距后，下次启动投屏时生效。", style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (model == InstrumentModel.VOGE_SR250GT) {
                    Text("如原车指示灯与导航重叠，可缩小导航区域。原车告警仍会显示。", style = MaterialTheme.typography.bodySmall)
                    TextButton(onClick = { area = sr250GtInset.bounded(width, height) }) {
                        Text("避让左侧和底部指示灯")
                    }
                }
                MarginControl("左边距", area.left, width - area.right - OutputDisplayArea.MIN_SIZE) { area = area.copy(left = it) }
                MarginControl("右边距", area.right, width - area.left - OutputDisplayArea.MIN_SIZE) { area = area.copy(right = it) }
                MarginControl("上边距", area.top, height - area.bottom - OutputDisplayArea.MIN_SIZE) { area = area.copy(top = it) }
                MarginControl("下边距", area.bottom, height - area.top - OutputDisplayArea.MIN_SIZE) { area = area.copy(bottom = it) }
                Row(Modifier.fillMaxWidth()) {
                    TextButton(modifier = Modifier.weight(1f), onClick = {
                        area = niuDefaultDisplayArea(model, width, height)
                    }) { Text("恢复车型默认") }
                    TextButton(modifier = Modifier.weight(1f), onClick = { area = OutputDisplayArea() }) { Text("四边归零") }
                }
            }
        },
        confirmButton = { TextButton(onClick = { apply(area) }) { Text("应用") } },
    )
}

/** Draw the retained part of the source frame. The margins are in source pixels. */
@Composable
internal fun VisibleAreaPreview(width: Int, height: Int, area: OutputDisplayArea) {
    val color = MaterialTheme.colorScheme.primary
    val background = MaterialTheme.colorScheme.surfaceVariant
    val visibleWidth = width - area.left - area.right
    val visibleHeight = height - area.top - area.bottom
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        RawText("↑ ${area.top} px", style = MaterialTheme.typography.labelMedium)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            RawText("← ${area.left}", style = MaterialTheme.typography.labelMedium)
            BoxWithConstraints(Modifier.weight(1f).padding(horizontal = 6.dp), contentAlignment = Alignment.Center) {
                val ratio = width.toFloat() / height.coerceAtLeast(1)
                val frameWidth = minOf(maxWidth, 160.dp * ratio)
                Canvas(Modifier.size(frameWidth, frameWidth / ratio)) {
                    val x = size.width / width
                    val y = size.height / height
                    val start = Offset(area.left * x, area.top * y)
                    val visible = Size(visibleWidth * x, visibleHeight * y)
                    drawRect(background)
                    drawRect(color.copy(alpha = 0.18f), start, visible)
                    drawRect(color, start, visible, style = Stroke(1.5.dp.toPx()))
                }
            }
            RawText("${area.right} →", style = MaterialTheme.typography.labelMedium)
        }
        RawText("↓ ${area.bottom} px", style = MaterialTheme.typography.labelMedium)
        Text(NiuLoc.template("可见区域 {1}×{2} px", visibleWidth, visibleHeight),
            style = MaterialTheme.typography.bodyMedium, color = color)
    }
}

@Composable
private fun MarginControl(label: String, value: Int, maximum: Int, set: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        RawText(NiuLoc.tr(label) + "  $value px", Modifier.weight(1f))
        TextButton(enabled = value > 0, onClick = { set((value - 8).coerceAtLeast(0)) }) { RawText("−${if (value > 0) minOf(8, value) else 8} px") }
        TextButton(enabled = value < maximum, onClick = { set((value + 8).coerceAtMost(maximum)) }) { RawText("+${if (value < maximum) minOf(8, maximum - value) else 8} px") }
    }
}
