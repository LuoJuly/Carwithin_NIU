package com.example.carwithin

internal fun settingsSearchKey(text: String): String =
    text.lowercase().filter { it.isLetterOrDigit() }

// Match the existing destination and its aliases, never a saved device name or credential.
internal fun matchesSettingsSearch(needle: String, title: String, aliases: List<String>): Boolean {
    fun matches(text: String) =
        settingsSearchKey(text).contains(needle) || settingsSearchKey(NiuLoc.tr(text)).contains(needle)
    return needle.isNotEmpty() && (matches(title) || aliases.any(::matches))
}
