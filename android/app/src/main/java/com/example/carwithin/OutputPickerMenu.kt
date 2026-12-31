package com.example.carwithin

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.example.carwithin.LocalizedText as Text

internal class OutputPickerItem(
    val label: String,
    val selected: Boolean,
    val icon: ImageVector = SettingsSymbols.Cube,
    val aliases: List<String> = emptyList(),
    val rawLabel: Boolean = false,
    val onSelect: () -> Unit,
)

internal class OutputPickerBrand(
    val name: String,
    val selected: Boolean,
    val items: List<OutputPickerItem>,
)

@Composable
private fun PickerChoice(item: OutputPickerItem, matchingModels: String? = null) {
    Setting(item.icon, if (item.selected) IconGreen else IconBlue, item.label,
        subtitle = matchingModels,
        rawLabel = item.rawLabel, chevron = false, onClick = item.onSelect,
        trailing = {
            if (item.selected) Icon(Icons.Outlined.Check, NiuLoc.tr("当前值"), tint = MaterialTheme.colorScheme.primary)
        })
}

/** A single searchable page keeps the selected brand and its models in the same scroll context. */
@Composable
internal fun OutputPickerMenu(
    browser: OutputPickerItem,
    brands: List<OutputPickerBrand>,
    external: List<OutputPickerItem>,
    onDismiss: () -> Unit,
) {
    var query by rememberSaveable { mutableStateOf("") }
    var expanded by rememberSaveable { mutableStateOf(brands.firstOrNull { it.selected }?.name) }
    val needle = settingsSearchKey(query)
    val matches = brands.mapNotNull { brand ->
        val rows = brand.items.filter { matchesPickerSearch(needle, it.label, it.aliases + brand.name) }
        if (rows.isEmpty()) null else brand to rows
    }
    val other = matches.filter { it.first.name != "小牛" }
    val local = external.filter { matchesPickerSearch(needle, it.label, listOf("已导入", "外部车型预设")) }
    val showBrowser = matchesPickerSearch(needle, browser.label, listOf("浏览器"))
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    LaunchedEffect(needle) { listState.scrollToItem(0) }
    NiuSettingsScreen(onDismissRequest = onDismiss, title = { Text("品牌与投屏方式") }, grouped = false,
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                OutlinedTextField(value = query, onValueChange = { query = it }, singleLine = true,
                    modifier = Modifier.fillMaxWidth(), placeholder = { Text("搜索品牌或型号") },
                    trailingIcon = { if (query.isNotEmpty()) TextButton(onClick = { query = "" }) { Text("清除") } })
                LazyColumn(state = listState, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    matches.firstOrNull { it.first.name == "小牛" }?.let { (_, rows) ->
                        item {
                            Group("小牛") {
                                rows.forEachIndexed { index, row ->
                                    if (index > 0) Rule()
                                    val models = if (needle.isBlank() || matchesPickerSearch(needle, row.label)) null
                                        else row.aliases.filter { matchesPickerSearch(needle, it) }
                                            .joinToString(" · ") { NiuLoc.tr(it) }.ifEmpty { null }
                                    PickerChoice(row, models)
                                }
                            }
                            Text("选择投屏方式后，在车型预设中选车。", style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    if (other.isNotEmpty()) item {
                        Group("其他品牌") {
                            other.forEachIndexed { index, (brand, rows) ->
                                if (index > 0) Rule()
                                val open = needle.isNotBlank() || expanded == brand.name
                                Setting(SettingsSymbols.Car, IconIndigo, brand.name,
                                    detail = brand.items.firstOrNull { it.selected }?.label,
                                    onClick = if (needle.isNotBlank()) null else {
                                        { expanded = if (open) null else brand.name }
                                    },
                                    trailing = {
                                        if (needle.isBlank()) Icon(
                                            if (open) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown,
                                            NiuLoc.tr(if (open) "收起" else "展开"),
                                        )
                                    })
                                if (open) rows.forEach { row -> Rule(); PickerChoice(row) }
                            }
                        }
                    }
                    if (showBrowser) item { Group("浏览器") { PickerChoice(browser) } }
                    if (local.isNotEmpty()) item {
                        Group("已导入") {
                            local.forEachIndexed { index, row ->
                                if (index > 0) Rule()
                                if (row.rawLabel) PickerChoice(row)
                                else Setting(row.icon, IconBlue, row.label, onClick = row.onSelect)
                            }
                        }
                    }
                    if (matches.isEmpty() && !showBrowser && local.isEmpty()) {
                        item { Text("没有匹配的品牌或车型。") }
                    }
                }
            }
        })
}
