package com.example.carwithin

import android.os.Build
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens

// Only the scrolling phone UI is sampled. The video surface and encoder stay independent.
@Composable
internal fun <T> NiuFloatingTabs(
    tabs: List<Triple<T, String, ImageVector>>,
    current: T,
    backdrop: LayerBackdrop?,
    modifier: Modifier,
    select: (T) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < 0.5f
    val tint = colors.surface.copy(alpha = if (dark) 0.72f else 0.78f)
    val glass = if (backdrop != null && Build.VERSION.SDK_INT >= 31) {
        Modifier.drawBackdrop(
            backdrop = backdrop,
            shape = { CircleShape },
            effects = {
                blur(7.dp.toPx())
                if (Build.VERSION.SDK_INT >= 33) lens(12.dp.toPx(), 18.dp.toPx())
            },
            onDrawSurface = { drawRect(tint) },
        )
    } else {
        Modifier.shadow(6.dp, CircleShape).background(colors.surfaceContainerHigh, CircleShape)
    }
    BoxWithConstraints(
        modifier.widthIn(max = 480.dp).fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .then(glass)
            .border(1.dp, colors.onSurface.copy(alpha = 0.10f), CircleShape)
            .padding(5.dp),
    ) {
        val width = maxWidth / tabs.size
        val position by animateDpAsState(
            targetValue = width * tabs.indexOfFirst { it.first == current }.coerceAtLeast(0),
            animationSpec = spring(dampingRatio = 0.84f, stiffness = 520f),
            label = "Tab selection",
        )
        Box(Modifier.matchParentSize()) {
            Box(Modifier.offset(x = position).width(width).fillMaxHeight()
                .background(colors.onSurface.copy(alpha = if (dark) 0.14f else 0.10f), CircleShape))
        }
        Row(Modifier.fillMaxWidth().selectableGroup(), verticalAlignment = Alignment.CenterVertically) {
            tabs.forEach { (tab, label, icon) ->
                val selected = current == tab
                val foreground = if (selected) colors.onSurface else colors.onSurfaceVariant
                Column(
                    Modifier.weight(1f).heightIn(min = 52.dp).clip(CircleShape)
                        .selectable(selected, role = Role.Tab) { select(tab) }
                        .padding(vertical = 4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
                ) {
                    Icon(icon, contentDescription = null, modifier = Modifier.size(22.dp), tint = foreground)
                    LocalizedText(label, color = foreground, style = MaterialTheme.typography.labelSmall,
                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}
