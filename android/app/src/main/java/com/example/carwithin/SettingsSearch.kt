package com.example.carwithin

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier

/** Search targets use the untranslated row ID, never a translated label or device name. */
internal val LocalSettingsTarget = compositionLocalOf<String?> { null }

@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun Modifier.settingsTarget(id: String): Modifier {
    if (LocalSettingsTarget.current != id) return this
    val requester = remember(id) { BringIntoViewRequester() }
    var highlighted by remember(id) { mutableStateOf(true) }
    LaunchedEffect(id) {
        withFrameNanos { }
        requester.bringIntoView()
        kotlinx.coroutines.delay(1600)
        highlighted = false
    }
    val target = bringIntoViewRequester(requester)
    return if (highlighted) target.background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)) else target
}

internal fun matchesPickerSearch(needle: String, label: String, aliases: List<String> = emptyList()) =
    needle.isEmpty() || matchesSettingsSearch(needle, label, aliases)

internal fun settingsSearchKey(text: String): String =
    text.lowercase().filter { it.isLetterOrDigit() }

// Match the existing destination and its aliases, never a saved device name or credential.
internal fun matchesSettingsSearch(needle: String, title: String, aliases: List<String>): Boolean {
    fun matches(text: String) =
        settingsSearchKey(text).contains(needle) || settingsSearchKey(NiuLoc.tr(text)).contains(needle)
    return needle.isNotEmpty() && (matches(title) || aliases.any(::matches))
}
