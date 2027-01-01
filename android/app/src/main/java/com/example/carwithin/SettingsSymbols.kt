package com.example.carwithin

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp

internal val IconBlue = Color(0xFF317BE6)
internal val IconIndigo = Color(0xFF584CE2)
internal val IconOrange = Color(0xFFB9500D)
internal val IconRed = Color(0xFFBA3650)
internal val IconPurple = Color(0xFF9E33B7)
internal val IconGreen = Color(0xFF357E46)
internal val IconGray = Color(0xFF686870)
internal val IconTeal = Color(0xFF238293)

@Composable
internal fun SettingIcon(icon: ImageVector, accent: Color, enabled: Boolean = true) {
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.size(29.dp).background(if (enabled) settingTileColor(accent) else colors.surfaceVariant, RoundedCornerShape(7.dp)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = if (enabled) Color.White else colors.onSurfaceVariant,
            modifier = Modifier.size(20.dp),
        )
    }
}

internal val NiuProjectionRed = Color(0xFFDF001F)

@Composable
internal fun NiuVehicleBadge(enabled: Boolean) {
    Image(
        painterResource(R.drawable.carwithin_ios_icon),
        contentDescription = null,
        modifier = Modifier.size(29.dp).clip(RoundedCornerShape(7.dp)).alpha(if (enabled) 1f else 0.65f),
    )
}

/** Original symbols on a shared 24dp grid. */
internal object SettingsSymbols {
    private fun icon(name: String, block: PathBuilder.() -> Unit): ImageVector =
        ImageVector.Builder(
            name = name,
            defaultWidth = 24.dp,
            defaultHeight = 24.dp,
            viewportWidth = 24f,
            viewportHeight = 24f,
        ).apply {
            path(
                fill = null,
                stroke = SolidColor(Color.White),
                strokeLineWidth = 1.8f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
                pathBuilder = block,
            )
        }.build()

    private fun symbol(name: String, line: String = "", solid: String = "", mirror: Boolean = false) =
        ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f, autoMirror = mirror).apply {
            if (solid.isNotEmpty()) addPath(
                pathData = PathParser().parsePathString(solid).toNodes(),
                fill = SolidColor(Color.White), pathFillType = PathFillType.EvenOdd,
            )
            if (line.isNotEmpty()) addPath(
                pathData = PathParser().parsePathString(line).toNodes(),
                stroke = SolidColor(Color.White), strokeLineWidth = 1.9f,
                strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
            )
        }.build()

    val Back = symbol("Back", "M15.5 3.5L7 12l8.5 8.5", mirror = true)

    private fun rotation(clockwise: Boolean) = icon(if (clockwise) "Clockwise" else "CounterClockwise") {
        val endX = if (clockwise) 20f else 4f
        moveTo(endX, 15f)
        arcTo(8.5f, 8.5f, 0f, true, clockwise, endX, 9f)
        moveTo(endX, 3f); lineTo(endX, 9f); lineTo(if (clockwise) 14f else 10f, 9f)
    }

    val Clockwise = rotation(true)
    val CounterClockwise = rotation(false)

    val Bluetooth = icon("Bluetooth") {
        moveTo(5f, 6f); lineTo(18f, 17f); lineTo(12f, 22f)
        lineTo(12f, 2f); lineTo(18f, 7f); lineTo(5f, 18f)
    }

    val Send = symbol("Send",
        solid = "M2 10L22 2L14 22L10.5 14.5L19 5L9.5 13.5Z",
    )

    val DownRight = symbol("DownRight",
        line = "M2.5 12a9.5 9.5 0 1 0 19.0 0a9.5 9.5 0 1 0 -19.0 0ZM8 8l8 8M10.5 16H16v-5.5",
    )

    val Right = symbol("Right",
        line = "M2.5 12a9.5 9.5 0 1 0 19.0 0a9.5 9.5 0 1 0 -19.0 0ZM7 12h10M13 8l4 4-4 4",
    )

    val UpRight = symbol("UpRight",
        line = "M2.5 12a9.5 9.5 0 1 0 19.0 0a9.5 9.5 0 1 0 -19.0 0ZM8 16l8-8M10.5 8H16v5.5",
    )

    val Battery = symbol("Battery",
        line = "M4 6.5H17Q19.5 6.5 19.5 9V15Q19.5 17.5 17 17.5H4Q1.5 17.5 1.5 15V9Q1.5 6.5 4 6.5ZM22.5 11v2",
        solid = "M4 9h12v6h-12Z",
    )

    val Power = icon("Power") {
        moveTo(7f, 5f); arcTo(8.5f, 8.5f, 0f, true, false, 17f, 5f)
        moveTo(12f, 2f); lineTo(12f, 12f)
    }

    val Map = symbol("Map",
        line = "M2.5 6L8.8 3.3l6.4 2.8 6.3-2.8V18l-6.3 2.7-6.4-2.8-6.3 2.8ZM8.8 3.6v14.3M15.2 6.1v14.3",
    )

    val Weather = icon("Weather") {
        moveTo(6f, 18f); arcTo(4f, 4f, 0f, false, true, 6f, 10f)
        arcTo(6f, 6f, 0f, false, true, 18f, 10f)
        arcTo(4f, 4f, 0f, false, true, 18f, 18f); close()
    }

    val Tire = icon("Tire") {
        moveTo(6f, 4f); curveTo(2f, 10f, 2f, 14f, 5f, 19f)
        lineTo(19f, 19f); curveTo(22f, 14f, 22f, 10f, 18f, 4f)
        moveTo(12f, 6f); lineTo(12f, 11f)
        moveTo(12f, 15f); lineTo(12f, 15.3f)
        moveTo(8f, 19f); lineTo(8f, 21f)
        moveTo(16f, 19f); lineTo(16f, 21f)
    }

    val Temperature = icon("Temperature") {
        moveTo(9f, 13f); lineTo(9f, 5f); arcTo(3f, 3f, 0f, false, true, 15f, 5f)
        lineTo(15f, 13f); arcTo(5f, 5f, 0f, true, true, 9f, 13f)
        moveTo(12f, 9f); lineTo(12f, 17f)
    }

    val Location = symbol("Location",
        solid = "M2 11L21 3L13 22Q12 23 11.6 21.4L10 14L2.6 12.4Q1 12 2 11Z",
    )

    val Width = icon("Width") {
        moveTo(4f, 12f); lineTo(20f, 12f)
        moveTo(4f, 12f); lineTo(8f, 8f)
        moveTo(4f, 12f); lineTo(8f, 16f)
        moveTo(20f, 12f); lineTo(16f, 8f)
        moveTo(20f, 12f); lineTo(16f, 16f)
    }

    val Height = icon("Height") {
        moveTo(12f, 4f); lineTo(12f, 20f)
        moveTo(12f, 4f); lineTo(8f, 8f)
        moveTo(12f, 4f); lineTo(16f, 8f)
        moveTo(12f, 20f); lineTo(8f, 16f)
        moveTo(12f, 20f); lineTo(16f, 16f)
    }

    val Photo = icon("Photo") {
        moveTo(4f, 5f); lineTo(20f, 5f); lineTo(20f, 19f); lineTo(4f, 19f); close()
        moveTo(4f, 16f); lineTo(9f, 11f); lineTo(13f, 15f); lineTo(16f, 12f); lineTo(20f, 16f)
        moveTo(15.5f, 9f); curveTo(16.3f, 9f, 17f, 9.7f, 17f, 10.5f)
        curveTo(17f, 11.3f, 16.3f, 12f, 15.5f, 12f)
        curveTo(14.7f, 12f, 14f, 11.3f, 14f, 10.5f)
        curveTo(14f, 9.7f, 14.7f, 9f, 15.5f, 9f); close()
    }

    val Sliders = icon("Sliders") {
        moveTo(4f, 6f); lineTo(20f, 6f)
        moveTo(9f, 4.5f); lineTo(9f, 7.5f)
        moveTo(4f, 12f); lineTo(20f, 12f)
        moveTo(15f, 10.5f); lineTo(15f, 13.5f)
        moveTo(4f, 18f); lineTo(20f, 18f)
        moveTo(7f, 16.5f); lineTo(7f, 19.5f)
    }

    val Stopwatch = icon("Stopwatch") {
        moveTo(12f, 7f); arcTo(6.5f, 6.5f, 0f, false, true, 12f, 20f)
        arcTo(6.5f, 6.5f, 0f, false, true, 12f, 7f)
        moveTo(12f, 7f); lineTo(12f, 4.5f)
        moveTo(10f, 3f); lineTo(14f, 3f)
        moveTo(18f, 6f); lineTo(19.5f, 4.5f)
        moveTo(12f, 13.5f); lineTo(12f, 10f)
        moveTo(12f, 13.5f); lineTo(15f, 15f)
    }

    val Layers = icon("Layers") {
        moveTo(12f, 3f); lineTo(21f, 8f); lineTo(12f, 13f); lineTo(3f, 8f); close()
        moveTo(3f, 12f); lineTo(12f, 17f); lineTo(21f, 12f)
        moveTo(3f, 16f); lineTo(12f, 21f); lineTo(21f, 16f)
    }

    val ShieldCheck = icon("ShieldCheck") {
        moveTo(12f, 3f); lineTo(19f, 6f); lineTo(19f, 12f)
        curveTo(19f, 16.5f, 16f, 19.5f, 12f, 21f)
        curveTo(8f, 19.5f, 5f, 16.5f, 5f, 12f); lineTo(5f, 6f); close()
        moveTo(9f, 12f); lineTo(11.2f, 14.2f); lineTo(15.5f, 9.8f)
    }

    val RotateCcw = icon("RotateCcw") {
        moveTo(5f, 9f)
        curveTo(6.5f, 5.5f, 11f, 4f, 14.7f, 5.5f)
        curveTo(18.5f, 7f, 20f, 11f, 18.5f, 14.7f)
        curveTo(17f, 18.5f, 13f, 20f, 9.3f, 18.5f)
        curveTo(7f, 17.7f, 5.3f, 16f, 4.5f, 13.5f)
        moveTo(4f, 5f); lineTo(5f, 9f); lineTo(9f, 8f)
    }

    val Speedometer = symbol("Speedometer",
        line = "M2.5 12a9.5 9.5 0 1 0 19.0 0a9.5 9.5 0 1 0 -19.0 0Z",
        solid = "M4.5 12a1 1 0 1 0 2 0a1 1 0 1 0 -2 0ZM17.5 12a1 1 0 1 0 2 0a1 1 0 1 0 -2 0ZM11 5.5a1 1 0 1 0 2 0a1 1 0 1 0 -2 0ZM6.4 7.4a1 1 0 1 0 2 0a1 1 0 1 0 -2 0ZM6.4 16.6a1 1 0 1 0 2 0a1 1 0 1 0 -2 0ZM15.600000000000001 16.6a1 1 0 1 0 2 0a1 1 0 1 0 -2 0ZM10.2 11.8L16.6 7Q17.6 6.2 17.1 7.4L13.1 14.2A1.9 1.9 0 1 1 10.2 11.8Z",
    )

    val SkipNext = icon("SkipNext") {
        moveTo(5f, 5f); lineTo(5f, 19f); lineTo(15f, 12f); close()
        moveTo(19f, 5f); lineTo(19f, 19f)
    }

    val Cube = icon("Cube") {
        moveTo(12f, 3f); lineTo(20.5f, 7.5f); lineTo(20.5f, 16.5f)
        lineTo(12f, 21f); lineTo(3.5f, 16.5f); lineTo(3.5f, 7.5f); close()
        moveTo(12f, 12f); lineTo(12f, 21f)
        moveTo(12f, 12f); lineTo(20.5f, 7.5f)
        moveTo(12f, 12f); lineTo(3.5f, 7.5f)
    }

    val Book = symbol("Book",
        solid = "M2 4Q7 2 11.2 5V21Q7 18 2 20ZM22 4Q17 2 12.8 5V21Q17 18 22 20Z",
    )

    val Account = symbol("Account",
        solid = "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0ZM8.5 8.6a3.5 3.5 0 1 0 7.0 0a3.5 3.5 0 1 0 -7.0 0ZM5.5 16.6C7 12.4 17 12.4 18.5 16.6A8 8 0 0 1 5.5 16.6Z",
    )

    val PhoneHotspot = icon("PhoneHotspot") {
        for (radius in listOf(4f, 7.5f, 11f)) {
            val endY = 12f + radius * 0.8660254f
            moveTo(12f - radius / 2, endY)
            arcTo(radius, radius, 0f, true, true, 12f + radius / 2, endY)
        }
        moveTo(11.25f, 12f); lineTo(12.75f, 12f)
    }
    val Wifi = icon("Wifi") {
        moveTo(3.5f, 9.5f); curveTo(7f, 6.5f, 17f, 6.5f, 20.5f, 9.5f)
        moveTo(6.5f, 13f); curveTo(9f, 11f, 15f, 11f, 17.5f, 13f)
        moveTo(9.5f, 16.5f); curveTo(11f, 15.3f, 13f, 15.3f, 14.5f, 16.5f)
        moveTo(12f, 19.3f); lineTo(12.2f, 19.3f)
    }

    val Antenna = symbol("Antenna",
        line = "M5.1 5.1a9.8 9.8 0 0 0 0 13.8M8 8a5.7 5.7 0 0 0 0 8M16 8a5.7 5.7 0 0 1 0 8M18.9 5.1a9.8 9.8 0 0 1 0 13.8",
        solid = "M9.8 12a2.2 2.2 0 1 0 4.4 0a2.2 2.2 0 1 0 -4.4 0Z",
    )

    val ShareTriangle = icon("ShareTriangle") {
        moveTo(12f, 15f); lineTo(12f, 4f)
        moveTo(8f, 8f); lineTo(12f, 4f); lineTo(16f, 8f)
        moveTo(6f, 12f); lineTo(6f, 19f); lineTo(18f, 19f); lineTo(18f, 12f)
    }

    val Cast = icon("Cast") {
        moveTo(3f, 8f); lineTo(3f, 4f); lineTo(21f, 4f); lineTo(21f, 19f); lineTo(15f, 19f)
        moveTo(3f, 11f); arcTo(8f, 8f, 0f, false, true, 11f, 19f)
        moveTo(3f, 15f); arcTo(4f, 4f, 0f, false, true, 7f, 19f)
        moveTo(3f, 19f); lineTo(3.3f, 19f)
    }

    val Monitor = symbol("Monitor",
        line = "M4 4.5H20Q22 4.5 22 6.5V15Q22 17 20 17H4Q2 17 2 15V6.5Q2 4.5 4 4.5ZM8 20h8",
        solid = "M10 17h4l1 3H9Z",
    )

    private fun volumeAction(plus: Boolean, doubleTap: Boolean) =
        icon("Volume" + (if (plus) "Up" else "Down") + (if (doubleTap) "Double" else "")) {
            if (doubleTap) {
                moveTo(12f, 3f); arcTo(9f, 9f, 0f, false, true, 12f, 21f)
                arcTo(9f, 9f, 0f, false, true, 12f, 3f)
            } else {
                moveTo(2f, 9f); lineTo(6f, 9f); lineTo(11f, 5f); lineTo(11f, 19f)
                lineTo(6f, 15f); lineTo(2f, 15f); close()
            }
            val x = if (doubleTap) 12f else 18f
            moveTo(x - 3f, 12f); lineTo(x + 3f, 12f)
            if (plus) { moveTo(x, 9f); lineTo(x, 15f) }
        }

    val VolumeUp = volumeAction(plus = true, doubleTap = false)
    val VolumeDown = volumeAction(plus = false, doubleTap = false)
    val DoublePlus = volumeAction(plus = true, doubleTap = true)
    val DoubleMinus = volumeAction(plus = false, doubleTap = true)

    val Speaker = symbol("Speaker",
        line = "M15.5 8.8a5 5 0 0 1 0 6.4M18.5 5.7a9.5 9.5 0 0 1 0 12.6",
        solid = "M2 9Q2 8 3 8H6L11 3.6Q12.5 2.6 12.5 4.4V19.6Q12.5 21.4 11 20.4L6 16H3Q2 16 2 15Z",
    )

    val Stethoscope = icon("Stethoscope") {
        moveTo(6f, 4f); lineTo(6f, 12f)
        curveTo(6f, 16f, 9f, 19f, 12f, 19f)
        curveTo(15f, 19f, 18f, 16f, 18f, 12f); lineTo(18f, 4f)
        moveTo(6f, 8f); lineTo(18f, 8f)
        moveTo(12f, 19f); lineTo(12f, 21f)
        moveTo(9f, 21f); lineTo(15f, 21f)
    }

    val Document = symbol("Document",
        solid = "M4 4Q4 2 6 2H13V9H20V20Q20 22 18 22H6Q4 22 4 20ZM14.5 2.3L19.7 7.5H14.5ZM7 12h10v1.6h-10ZM7 16h7v1.6h-7Z",
    )

    val Phone = icon("Phone") {
        moveTo(7f, 3f); lineTo(17f, 3f); lineTo(17f, 21f); lineTo(7f, 21f); close()
        moveTo(10f, 18f); lineTo(14f, 18f)
    }

    val Router = icon("Router") {
        moveTo(4f, 14f); lineTo(20f, 14f); lineTo(20f, 20f); lineTo(4f, 20f); close()
        moveTo(7f, 14f); lineTo(7f, 9f)
        moveTo(17f, 14f); lineTo(17f, 9f)
        moveTo(7f, 17f); lineTo(9f, 17f)
        moveTo(12f, 17f); lineTo(14f, 17f)
    }

    val Qr = icon("Qr") {
        moveTo(4f, 4f); lineTo(9f, 4f); lineTo(9f, 9f); lineTo(4f, 9f); close()
        moveTo(15f, 4f); lineTo(20f, 4f); lineTo(20f, 9f); lineTo(15f, 9f); close()
        moveTo(4f, 15f); lineTo(9f, 15f); lineTo(9f, 20f); lineTo(4f, 20f); close()
        moveTo(12f, 4f); lineTo(12f, 8f)
        moveTo(12f, 12f); lineTo(16f, 12f)
        moveTo(15f, 15f); lineTo(20f, 15f); lineTo(20f, 20f); lineTo(15f, 20f); close()
        moveTo(4f, 12f); lineTo(8f, 12f)
        moveTo(12f, 17f); lineTo(12f, 20f)
    }

    val Gamepad = icon("Gamepad") {
        moveTo(7f, 9f); lineTo(17f, 9f)
        curveTo(20f, 9f, 21f, 12f, 21f, 15f)
        curveTo(21f, 18f, 19f, 20f, 17f, 20f)
        curveTo(15f, 20f, 14f, 18f, 13f, 17f)
        lineTo(11f, 17f)
        curveTo(10f, 18f, 9f, 20f, 7f, 20f)
        curveTo(5f, 20f, 3f, 18f, 3f, 15f)
        curveTo(3f, 12f, 4f, 9f, 7f, 9f); close()
        moveTo(8f, 13f); lineTo(8f, 17f)
        moveTo(6f, 15f); lineTo(10f, 15f)
        moveTo(15f, 13f); lineTo(16f, 13f)
        moveTo(15f, 17f); lineTo(16f, 17f)
    }

    val SignalBars = icon("SignalBars") {
        moveTo(5f, 19f); lineTo(5f, 15f)
        moveTo(10f, 19f); lineTo(10f, 12f)
        moveTo(15f, 19f); lineTo(15f, 8f)
        moveTo(20f, 19f); lineTo(20f, 4f)
    }

    val Film = icon("Film") {
        moveTo(4f, 4f); lineTo(20f, 4f); lineTo(20f, 20f); lineTo(4f, 20f); close()
        moveTo(8f, 4f); lineTo(8f, 20f)
        moveTo(16f, 4f); lineTo(16f, 20f)
        moveTo(4f, 8f); lineTo(8f, 8f); moveTo(4f, 12f); lineTo(8f, 12f); moveTo(4f, 16f); lineTo(8f, 16f)
        moveTo(16f, 8f); lineTo(20f, 8f); moveTo(16f, 12f); lineTo(20f, 12f); moveTo(16f, 16f); lineTo(20f, 16f)
    }

    val Car = symbol("Car",
        solid = "M3 10L5 5Q5.5 3.5 8 3.5H16Q18.5 3.5 19 5L21 10Q22 11 22 13V19Q22 20.5 20.5 20.5H19Q17.5 20.5 17.5 19V18H6.5V19Q6.5 20.5 5 20.5H3.5Q2 20.5 2 19V13Q2 11 3 10ZM5.5 10L7 5.8H17L18.5 10ZM4.55 14a1.45 1.45 0 1 0 2.9 0a1.45 1.45 0 1 0 -2.9 0ZM16.55 14a1.45 1.45 0 1 0 2.9 0a1.45 1.45 0 1 0 -2.9 0Z",
    )

    val Clock = symbol("Clock",
        solid = "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0ZM11 5h2v6.5l4 2.5-1 1.8-5-3Z",
    )

    val DoubleArrow = icon("DoubleArrow") {
        moveTo(5f, 9f); curveTo(7f, 5f, 15f, 4f, 19f, 8f)
        moveTo(19f, 8f); lineTo(19f, 4f); moveTo(19f, 8f); lineTo(15f, 8f)
        moveTo(19f, 15f); curveTo(17f, 19f, 9f, 20f, 5f, 16f)
        moveTo(5f, 16f); lineTo(5f, 20f); moveTo(5f, 16f); lineTo(9f, 16f)
    }

    val Wave = symbol("Wave",
        line = "M1.5 12h5L9 4l4 16 3-12 2 4h4.5",
    )

    val Bolt = icon("Bolt") {
        moveTo(13f, 2f); lineTo(4f, 14f); lineTo(11f, 14f); lineTo(10f, 22f); lineTo(20f, 9f)
        lineTo(13f, 9f); close()
    }

    val Refresh = icon("Refresh") {
        moveTo(5f, 9f)
        curveTo(6.5f, 5.5f, 11f, 4f, 14.7f, 5.5f)
        curveTo(18.5f, 7f, 20f, 11f, 18.5f, 14.7f)
        curveTo(17f, 18.5f, 13f, 20f, 9.3f, 18.5f)
        curveTo(7f, 17.7f, 5.3f, 16f, 4.5f, 13.5f)
        moveTo(4f, 5f); lineTo(5f, 9f); lineTo(9f, 8f)
    }

    val Compass = icon("Compass") {
        moveTo(12f, 3f); arcTo(9f, 9f, 0f, false, true, 12f, 21f)
        arcTo(9f, 9f, 0f, false, true, 12f, 3f)
        moveTo(15.5f, 8.5f); lineTo(13.5f, 13.5f); lineTo(8.5f, 15.5f); lineTo(10.5f, 10.5f); close()
    }

    val Repeat = icon("Repeat") {
        moveTo(5f, 10f); lineTo(5f, 7f); lineTo(19f, 7f); lineTo(19f, 11f)
        moveTo(19f, 14f); lineTo(19f, 17f); lineTo(5f, 17f); lineTo(5f, 13f)
        moveTo(8f, 4f); lineTo(5f, 7f); lineTo(8f, 10f)
        moveTo(16f, 14f); lineTo(19f, 17f); lineTo(16f, 20f)
    }

    val Key = icon("Key") {
        moveTo(8f, 8f); arcTo(4f, 4f, 0f, false, true, 8f, 16f)
        arcTo(4f, 4f, 0f, false, true, 8f, 8f)
        moveTo(12f, 12f); lineTo(21f, 12f)
        moveTo(17f, 12f); lineTo(17f, 15f)
        moveTo(20f, 12f); lineTo(20f, 14f)
    }

    val Heart = symbol("Heart",
        solid = "M12 21C-6 10 4-2 12 6.2C20-2 30 10 12 21Z",
    )

    val Radio = symbol("Radio",
        line = "M5.4 4.2a9.3 9.3 0 0 0 0 13.2M8.3 7.1a5.2 5.2 0 0 0 0 7.4M15.7 7.1a5.2 5.2 0 0 1 0 7.4M18.6 4.2a9.3 9.3 0 0 1 0 13.2M12 11v10",
        solid = "M9.8 10.8a2.2 2.2 0 1 0 4.4 0a2.2 2.2 0 1 0 -4.4 0Z",
    )

    val History = symbol("History",
        line = "M2.5 5v5h5M3 9.5A9.3 9.3 0 1 1 4.9 18M12 6.7v5.5l3.5 2.3",
    )

    val Info = symbol("Info",
        solid = "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0ZM10.6 7.2a1.4 1.4 0 1 0 2.8 0a1.4 1.4 0 1 0 -2.8 0ZM9.7 10.2h3.5v6.1h1.6V18H9.5v-1.7H11v-4.4H9.7Z",
    )

    val Code = symbol("Code",
        line = "M7 6L1.5 12L7 18M17 6L22.5 12L17 18M14 3L10 21",
    )

    val Folder = symbol("Folder",
        line = "M2 18V6Q2 4 4 4H9L12 7H20Q22 7 22 9V18Q22 20 20 20H4Q2 20 2 18ZM2 10h20",
    )

    val Chat = symbol("Chat",
        solid = "M2 17L3.5 13C-5-1 22-1 15 12Q12 16 6 15ZM17.5 9Q25 10 21 18L22 22L18 20Q10 22 8 17Q17.5 17 17.5 9Z",
    )

    val Horizontal = symbol("Horizontal",
        line = "M2 12h20M7 7l-5 5 5 5M17 7l5 5-5 5",
    )

    val Vertical = symbol("Vertical",
        line = "M12 2v20M7 7l5-5 5 5M7 17l5 5 5-5",
    )

    val Expand = symbol("Expand",
        line = "M4 4l16 16M4 10V4h6M14 20h6v-6",
    )

    val Aspect = symbol("Aspect",
        line = "M2 5H22V19H2ZM6 12V9h4M14 15h4v-3",
    )

    val Chart = symbol("Chart",
        line = "M3 3V21H22M6 15l5-6 4 3 6-7",
    )

    val Chip = symbol("Chip",
        line = "M5 5H19V19H5ZM9 2v3M15 2v3M9 19v3M15 19v3M2 9h3M2 15h3M19 9h3M19 15h3",
        solid = "M9 9h6v6h-6Z",
    )

    val Details = symbol("Details",
        line = "M2 4H22V20H2ZM10 9h8M10 15h8",
        solid = "M4.8 9a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0 -2.4 0ZM4.8 15a1.2 1.2 0 1 0 2.4 0a1.2 1.2 0 1 0 -2.4 0Z",
    )

    val Stack = symbol("Stack",
        line = "M7 3h10M5 6h14M3 9H21V21H3Z",
    )

    val Panel = symbol("Panel",
        line = "M2 4H22V20H2Z",
        solid = "M4.5 6.5h15v4h-15Z",
    )

    val BottomPanel = symbol("BottomPanel",
        line = "M2 4H22V20H2Z",
        solid = "M4.5 13.5h15v4h-15Z",
    )

    val Grid = symbol("Grid",
        line = "M3 3H10V10H3ZM14 3H21V10H14ZM3 14H10V21H3ZM14 14H21V21H14Z",
    )

    val Drive = symbol("Drive",
        line = "M2 14L5 5H19L22 14V19H2ZM2 13h20M5 16h3M17 16h1",
    )

    val Dial = symbol("Dial",
        line = "M2.5 12a9.5 9.5 0 1 0 19.0 0a9.5 9.5 0 1 0 -19.0 0ZM5.5 12h1M17.5 12h1M12 5.5v1M7.5 7.5l1 1M12 12l4.6-4.6",
        solid = "M10 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0Z",
    )

    val SearchText = symbol("SearchText",
        line = "M2.5999999999999996 10a7.4 7.4 0 1 0 14.8 0a7.4 7.4 0 1 0 -14.8 0ZM15.5 15.5L21 21M6.5 8.5h7M6.5 11.5h4",
    )

    val WifiAlert = symbol("WifiAlert",
        line = "M2 9Q10 2 19 7M5 12q6-5 10-2M8 15q3-2 5-1M19 11v5",
        solid = "M9.299999999999999 18a1.4 1.4 0 1 0 2.8 0a1.4 1.4 0 1 0 -2.8 0ZM17.75 19.5a1.25 1.25 0 1 0 2.5 0a1.25 1.25 0 1 0 -2.5 0Z",
    )

    val Bug = symbol("Bug",
        line = "M9 6L7 3M15 6l2-3M4 8l4 3M4 14h4M4 20l4-3M20 8l-4 3M20 14h-4M20 20l-4-3",
        solid = "M9 7a3 3 0 1 0 6 0a3 3 0 1 0 -6 0ZM7 14Q7 11 12 11Q17 11 17 14V16Q17 21 12 21Q7 21 7 16Z",
    )

    val Download = symbol("Download",
        solid = "M2 7Q2 2 7 2H17Q22 2 22 7V17Q22 22 17 22H7Q2 22 2 17ZM11 5V14L8 11L6.5 12.5L12 18L17.5 12.5L16 11L13 14V5Z",
    )

    val Check = symbol("Check",
        solid = "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0ZM6 12L10.5 16.5L18.5 8.5L17 7L10.5 13.5L7.5 10.5Z",
    )

    val ShieldFilled = symbol("ShieldFilled",
        solid = "M12 1.5L21 5V11Q21 18 12 22.5Q3 18 3 11V5ZM6.5 12L10.5 16L18 8.5L16.5 7L10.5 13L8 10.5Z",
    )

    val Privacy = symbol("Privacy",
        solid = "M12 1.5L21 5V11Q21 18 12 22.5Q3 18 3 11V5ZM7.8 10.5H9V9A3 3 0 0 1 15 9V10.5H16.2V16H7.8ZM10.5 10.5H13.5V9A1.5 1.5 0 0 0 10.5 9Z",
    )

    val Email = symbol("Email",
        solid = "M3 4H21Q22 4 22 5V6L12 13L2 6V5Q2 4 3 4ZM2 8L12 15L22 8V19Q22 20 21 20H3Q2 20 2 19Z",
    )

    val Update = symbol("Update",
        solid = "M2 12a10 10 0 1 0 20 0a10 10 0 1 0 -20 0ZM12 4.5L16 8L12 11.5V9A4 4 0 1 0 16 13H18A6 6 0 1 1 12 7Z",
    )

    val VehiclePairing = symbol("VehiclePairing",
        line = "M3 17h8l5-5h3M16 17L18 6h-4M7 13h5l-2 4",
        solid = "M2 17.5a3 3 0 1 0 6 0a3 3 0 1 0 -6 0ZM15.5 17.5a3 3 0 1 0 6 0a3 3 0 1 0 -6 0Z",
    )

    val Screens = symbol("Screens",
        line = "M5 15H2V4H17V7M7 10H22V21H7Z",
    )

    val Reconnect = symbol("Reconnect",
        line = "M2.5 12a9.5 9.5 0 1 0 19.0 0a9.5 9.5 0 1 0 -19.0 0Z",
        solid = "M4.5 13L14 7L12.8 11H19.5L10 17L11.2 13Z",
    )

    val Waveform = symbol("Waveform",
        line = "M2 11v2M6 7v10M10 3v18M14 8v8M18 5v14M22 10v4",
    )

    val LogFile = symbol("LogFile",
        line = "M5 2H14L19 7V22H5ZM14 2V7H19M9 12H15M9 16H13",
    )

    val Selector = symbol("Selector", "M6 9l6-6 6 6M6 15l6 6 6-6")

    val PaperPlane = symbol("PaperPlane",
        line = "M2 10L21 3L14 22L10.5 13.5ZM10.5 13.5L21 3",
    )
}
