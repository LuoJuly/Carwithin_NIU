package com.example.carwithin.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Shapes
import androidx.compose.ui.unit.dp
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

private val Light = lightColorScheme(
    primary = Color(0xFF0069DE),
    onPrimary = Color.White,
    secondary = Color(0xFF0069DE),
    secondaryContainer = Color(0xFFE4EFFF),
    onSecondaryContainer = Color(0xFF143C66),
    outline = Color(0xFF85858A),
    error = Color(0xFFC82720),
    errorContainer = Color(0xFFFFECEB),
    onErrorContainer = Color(0xFF871C16),
    tertiary = Color(0xFF238293),
    primaryContainer = Color(0xFFE6F0FC),
    onPrimaryContainer = Color(0xFF134577),
    background = Color(0xFFF2F2F7),
    surface = Color.White,
    surfaceContainer = Color(0xFFF2F2F7),
    surfaceContainerHigh = Color(0xFFFFFFFF),
    surfaceVariant = Color(0xFFE5E5EA),
    onSurface = Color(0xFF151517),
    onSurfaceVariant = Color(0xFF636366),
    outlineVariant = Color(0xFFD1D1D6),
)

private val Dark = darkColorScheme(
    primary = Color(0xFF409CFF),
    onPrimary = Color(0xFF001B36),
    secondary = Color(0xFF409CFF),
    secondaryContainer = Color(0xFF173451),
    onSecondaryContainer = Color(0xFFD3E8FF),
    outline = Color(0xFF8E8E93),
    error = Color(0xFFFF6961),
    errorContainer = Color(0xFF441C1C),
    onErrorContainer = Color(0xFFFFDAD6),
    tertiary = Color(0xFF79D4DD),
    primaryContainer = Color(0xFF163453),
    onPrimaryContainer = Color(0xFFD3E8FF),
    background = Color(0xFF000000),
    surface = Color(0xFF1C1C1E),
    surfaceContainer = Color(0xFF1C1C1E),
    surfaceContainerHigh = Color(0xFF2C2C2E),
    surfaceVariant = Color(0xFF2C2C2E),
    onSurface = Color(0xFFFFFFFF),
    onSurfaceVariant = Color(0xFFAEAEB2),
    outlineVariant = Color(0xFF38383A),
)

@Composable
fun CarWithinTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = if (isSystemInDarkTheme()) Dark else Light,
        typography = Typography,
        shapes = Shapes(extraSmall = RoundedCornerShape(12.dp), small = RoundedCornerShape(14.dp),
            medium = RoundedCornerShape(18.dp), large = RoundedCornerShape(22.dp)),
        content = content,
    )
}
