package com.example.carwithin

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

internal val SettingsCardShape = RoundedCornerShape(22.dp)
internal val IconPink = Color(0xFFFF2D55)

// Keep higher contrast accents for text. The saturated variants are only for icon tiles.
@Composable
internal fun settingTileColor(accent: Color): Color {
    val dark = isSystemInDarkTheme()
    return when (accent) {
        IconBlue -> if (dark) Color(0xFF0A84FF) else Color(0xFF007AFF)
        IconIndigo -> if (dark) Color(0xFF5E5CE6) else Color(0xFF5856D6)
        IconOrange -> if (dark) Color(0xFFFF9F0A) else Color(0xFFFF9500)
        IconRed -> if (dark) Color(0xFFFF453A) else Color(0xFFFF3B30)
        IconPink -> if (dark) Color(0xFFFF375F) else IconPink
        IconPurple -> if (dark) Color(0xFFBF5AF2) else Color(0xFFAF52DE)
        IconGreen -> if (dark) Color(0xFF30D158) else Color(0xFF34C759)
        IconGray -> Color(0xFF8E8E93)
        IconTeal -> if (dark) Color(0xFF00C7D6) else Color(0xFF00A9B5)
        else -> accent
    }
}

@Composable
internal fun selectedSegmentColor() = if (isSystemInDarkTheme()) Color(0xFF636366) else Color.White

@Composable
internal fun NiuSwitch(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, enabled: Boolean = true) {
    Switch(
        checked = checked,
        onCheckedChange = onCheckedChange,
        enabled = enabled,
        thumbContent = {},
        colors = SwitchDefaults.colors(
            checkedThumbColor = Color.White,
            checkedTrackColor = settingTileColor(IconGreen),
            uncheckedThumbColor = Color.White,
            uncheckedTrackColor = if (isSystemInDarkTheme()) Color(0xFF58585D) else Color(0xFFE5E5EA),
            uncheckedBorderColor = Color.Transparent,
            disabledUncheckedBorderColor = Color.Transparent,
        ),
    )
}
