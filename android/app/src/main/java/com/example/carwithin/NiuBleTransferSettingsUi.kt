package com.example.carwithin

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import android.content.Context
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.example.carwithin.LocalizedText as Text

internal const val NIU_COMPAT_LIMIT_DEFAULT = 3_500

private val niuCompatLimitQuick = listOf(3_500, 4_096, 6_144, 9_216)

@Composable
internal fun NiuBleTransferPolicyModeEditor(
    digest: String,
    model: NiuPhotoModel?,
    protocol: Int,
    config: NiuBleTransferConfig,
    liveProtocol: Int?,
    connected: Boolean,
    onConfigChange: (NiuBleTransferConfig) -> Unit,
    onOpenAdvanced: () -> Unit,
) {
    val liveConfig = if (connected && liveProtocol != null && liveProtocol != protocol) {
        NiuBleTransferConfigStore.load(
            androidx.compose.ui.platform.LocalContext.current,
            digest,
            model,
            liveProtocol,
        )
    } else config
    val displayProtocol = if (connected && liveProtocol != null) liveProtocol else protocol
    val displayConfig = if (displayProtocol == protocol) config else liveConfig
    val displayDecision = niuBleResolveTransferStrategy(displayConfig, model, displayProtocol)

    Spacer(Modifier.height(8.dp))
    Text("投屏方式", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
    if (model == null) {
        Text(
            "请先关联机型，再按设备、机型和实连协议保存投屏方式。",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        return
    }
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        NiuBleTransferMode.entries.forEach { candidate ->
            FilterChip(
                selected = config.mode == candidate,
                onClick = { onConfigChange(config.copy(mode = candidate)) },
                label = { Text(candidate.title) },
                leadingIcon = {
                    Icon(niuBleModelModeIcon(candidate), null, Modifier.size(16.dp))
                },
            )
        }
    }
    val connectionScope = if (connected) {
        NiuLoc.tr("当前实连")
    } else {
        NiuLoc.tr("未连接实车，按当前/上次协议预览，实连以 GATT 为准")
    }
    Text(
        NiuLoc.template(
            "实际策略：{1} · 协议 v{2}（{3}）",
            NiuLoc.tr(displayDecision.strategy.title),
            displayProtocol,
            connectionScope,
        ),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    Text(
        "自动按车型与版本表优先；手动选择标准或兼容会覆盖自动表。",
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    OutlinedButtonRow(onClick = onOpenAdvanced, label = "高级设置")
}

@Composable
private fun OutlinedButtonRow(onClick: () -> Unit, label: String) {
    TextButton(onClick = onClick) { Text(label) }
}

internal enum class BleTransferFocus { ALL, TIMING, RECEIPT }

/** A null focus denotes the model editor, which exposes all compatibility options. */
internal class NiuBleTransferForm(
    private val draft: NiuBleTransferConfig,
    private val protocol: Int,
    deviceFocus: BleTransferFocus? = null,
) {
    val showTiming = deviceFocus != BleTransferFocus.RECEIPT
    val showReceipt = deviceFocus != BleTransferFocus.TIMING
    val showCompatibility = showTiming && (deviceFocus == null || draft.mode != NiuBleTransferMode.STANDARD)
    val showKeepAliveInterval = showTiming && draft.staticKeepAlive
    val showCleanup = showTiming && protocol == 21 && (deviceFocus == null || draft.autoNavigationEntry)
    val showCleanupInterval = showCleanup && draft.overlayCleanupEnabled

    private fun visible(field: NiuBleTransferNumericField): Boolean = when (field) {
        NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS -> showKeepAliveInterval
        NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS -> showCleanupInterval
        NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS -> showReceipt
        NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES,
        NiuBleTransferNumericField.FIRST_IMAGE_WAIT_MS,
        NiuBleTransferNumericField.INFO_OFFSET_MS,
        NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS,
        NiuBleTransferNumericField.CHUNK_INTERVAL_MS,
        NiuBleTransferNumericField.REFRESH_INTERVAL_MS -> showCompatibility
    }

    data class Validation(
        val config: NiuBleTransferConfig?,
        val errors: Map<NiuBleTransferNumericField, String>,
        val message: String?,
    )

    fun validate(values: Map<NiuBleTransferNumericField, String>): Validation {
        val errors = linkedMapOf<NiuBleTransferNumericField, String>()
        var message: String? = null
        val original = draft.sanitized(protocol)
        var result = original
        for (field in NiuBleTransferNumericField.entries) {
            val parsed = (values[field] ?: continue).trim().toIntOrNull()
            // Valid edits survive toggling a section off. Invalid hidden text never replaces its saved value.
            if (parsed != null && field.accepts(parsed)) {
                result = field.with(result, parsed)
            } else if (visible(field)) {
                errors[field] = if (parsed == null) "请输入整数" else field.errorMessage()
            }
        }
        if (errors.isEmpty() && result.infoOffsetMs >= result.firstChunkOffsetMs) {
            if (showCompatibility) {
                message = "兼容信息偏移必须小于首片偏移"
                errors[NiuBleTransferNumericField.INFO_OFFSET_MS] = message
                errors[NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS] = message
            } else {
                result = result.copy(infoOffsetMs = original.infoOffsetMs, firstChunkOffsetMs = original.firstChunkOffsetMs)
            }
        }
        return Validation(result.takeIf { errors.isEmpty() }, errors, message)
    }
}

@Composable
internal fun NiuBleAdvancedTransferDialog(
    digest: String,
    model: NiuPhotoModel?,
    protocol: Int,
    initial: NiuBleTransferConfig,
    liveProtocol: Int?,
    connected: Boolean,
    hasDeviceOverride: Boolean = false,
    focus: BleTransferFocus = BleTransferFocus.ALL,
    onDismiss: () -> Unit,
    onClearOverride: (() -> Unit)? = null,
    onSave: (NiuBleTransferConfig) -> Unit,
) {
    val context = LocalContext.current
    val prefs = remember(context) {
        context.getSharedPreferences(NiuBleTransferConfigStore.PREFERENCES, Context.MODE_PRIVATE)
    }
    var draft by remember(initial, protocol, model) { mutableStateOf(initial.sanitized(protocol)) }
    var values by remember(initial, protocol, model) {
        mutableStateOf(niuBleTransferNumericValues(initial.sanitized(protocol)))
    }
    var errors by remember { mutableStateOf(emptyMap<NiuBleTransferNumericField, String>()) }
    var generalError by remember { mutableStateOf<String?>(null) }

    fun updateField(field: NiuBleTransferNumericField, value: String) {
        if (value.length <= 6 && value.all { it.isDigit() }) {
            values = values + (field to value)
            errors = errors - field
            generalError = null
        }
    }

    fun setNumeric(field: NiuBleTransferNumericField, value: Int) {
        values = values + (field to value.toString())
        errors = errors - field
        generalError = null
    }

    val form = NiuBleTransferForm(draft, protocol, focus)

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(when (focus) {
            BleTransferFocus.ALL -> NiuLoc.template("高级设置 · 蓝牙 {1}", protocol)
            BleTransferFocus.TIMING -> NiuLoc.tr("时序与保活")
            BleTransferFocus.RECEIPT -> NiuLoc.tr("回执与超时")
        }) },
        text = {
            Column(
                Modifier.heightIn(max = 560.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    "按设备摘要、关联机型和协议 v$protocol 分别保存；保存后下一次启动连续投屏生效。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (form.showTiming) {
                    if (draft.mode == NiuBleTransferMode.AUTO) {
                        NiuBleSwitchRow(
                            title = "失败时自动同版本切换（默认开启）",
                            subtitle = "仅连续投屏自动模式生效；失败时最多同协议切换一次。",
                            details = "仅连续投屏自动模式生效：标准优先遇真实业务回执超时切换一次兼容；兼容优先遇可靠系统写入失败或仪表明确拒绝切换一次标准。兼容不等待业务回执，不把未收到回执当作失败；单张测试、取消、断连、权限、格式错误、车辆/设备/协议变化不切换。",
                            checked = draft.autoFallbackOnAckTimeout,
                            enabled = true,
                            icon = SettingsSymbols.Refresh,
                            onChange = { draft = draft.copy(autoFallbackOnAckTimeout = it) },
                        )
                    }

                    Text("静止画面保活", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    NiuBleSwitchRow(
                        title = "静止画面保活",
                        subtitle = "画面静止时按间隔重复最近有效帧。",
                        details = "连续投屏画面静止时重复实际最近有效帧，不绕过失去画面、授权或会话失效限制。",
                        checked = draft.staticKeepAlive,
                        icon = SettingsSymbols.ShieldCheck,
                        onChange = { draft = draft.copy(staticKeepAlive = it) },
                    )
                    if (form.showKeepAliveInterval) {
                        NiuBleTransferNumberField(
                            NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS,
                            values,
                            errors,
                            ::updateField,
                            icon = SettingsSymbols.Stopwatch,
                        )
                    }

                    if (protocol == 21) {
                        Text("协议 21 图片导航", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                        NiuBleSwitchRow(
                            title = "自动进入图片导航",
                            subtitle = "开始投屏时自动进入图片导航。",
                            details = "首次传图前按车辆总线发送一次入场请求；未知总线或写入成功后 1500 ms 未收到仪表回执时回退手动提示，仪表拒绝则停止；仅在实连蓝牙 21 生效。",
                            checked = draft.autoNavigationEntry,
                            icon = SettingsSymbols.DownRight,
                            onChange = { draft = draft.copy(autoNavigationEntry = it) },
                        )
                        NiuBleSwitchRow(
                            title = "自动结束普通导航",
                            subtitle = "停止投屏时结束普通导航。",
                            details = "仅在正常手动停止且满足退出条件时发送一次普通导航结束字段（13）；若同时开启自动退出图片导航，须先收到仪表对 13 的成功回执后才发送 14；任一步被拒、超时、取消或授权失效均停止，不发送后续字段。",
                            checked = draft.autoNavigationEnd,
                            icon = SettingsSymbols.Right,
                            onChange = { draft = draft.copy(autoNavigationEnd = it) },
                        )
                        NiuBleSwitchRow(
                            title = "自动退出图片导航",
                            subtitle = "停止投屏时退出图片导航。",
                            details = "仅在正常手动停止且连接、授权和本会话仍有效时发送一次退出；自动进入和自动退出同时开启时需本次已确认自动进入，仅开启自动退出时需本会话至少一张照片已获完整确认回执且总线已知；断开、失败或取消不写入。",
                            checked = draft.autoNavigationExit,
                            icon = SettingsSymbols.UpRight,
                            onChange = { draft = draft.copy(autoNavigationExit = it) },
                        )
                        if (form.showCleanup) {
                            NiuBleSwitchRow(
                                title = "导航覆盖层清理",
                                subtitle = "仅在自动进入图片导航已确认后，定期清理导航覆盖层。",
                                details = "仅在本次自动进入已获仪表确认后启用；首次 900 ms 后按周期在图片批次之间发送，复用 Play 清理字段并以 21 普通导航字段格式发送，不伪造回执。",
                                checked = draft.overlayCleanupEnabled,
                                icon = SettingsSymbols.Layers,
                                onChange = { draft = draft.copy(overlayCleanupEnabled = it) },
                            )
                            if (form.showCleanupInterval) {
                                NiuBleTransferNumberField(
                                    NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS,
                                    values,
                                    errors,
                                    ::updateField,
                                    icon = SettingsSymbols.Clock,
                                )
                            }
                        }
                    }

                    if (form.showCompatibility) {
                        Text("兼容时序与上限", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                        NiuConciseNote(
                            summary = if (protocol == 21) {
                                "协议 21 默认参数已适配仪表；载荷不超过 494 字节并按 MTU 缩小。"
                            } else {
                                "协议 20 默认参数已适配仪表；起始间隔按片数调整。"
                            },
                            details = if (protocol == 21) {
                                "协议 21 默认：首图等待 1000 ms、信息偏移 160 ms、首片偏移 260 ms、片间隔 18 ms、刷新间隔 2000 ms；已有更慢刷新设置不会提速；载荷不超过 494 字节并按 MTU 缩小。"
                            } else {
                                "协议 20 默认：首图等待 1300 ms、信息偏移 150 ms、首片偏移 240 ms、片间隔 16 ms、刷新间隔 450 ms（已有更慢刷新设置不会提速）；按片数使用 450/550/650 ms 起始间隔。"
                            },
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Text("兼容 JPEG 上限快捷值", style = MaterialTheme.typography.bodySmall)
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            niuCompatLimitQuick.forEach { limit ->
                                FilterChip(
                                    selected = values[NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES] == limit.toString(),
                                    onClick = {
                                        setNumeric(NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES, limit)
                                    },
                                    label = { Text(limit.toString()) },
                                    leadingIcon = {
                                        Icon(SettingsSymbols.Photo, null, Modifier.size(16.dp))
                                    },
                                )
                            }
                        }
                        listOf(
                            NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES,
                            NiuBleTransferNumericField.FIRST_IMAGE_WAIT_MS,
                            NiuBleTransferNumericField.INFO_OFFSET_MS,
                            NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS,
                            NiuBleTransferNumericField.CHUNK_INTERVAL_MS,
                            NiuBleTransferNumericField.REFRESH_INTERVAL_MS,
                        ).forEach { field ->
                            NiuBleTransferNumberField(field, values, errors, ::updateField,
                                icon = niuBleModelFieldIcon(field))
                        }
                    }
                }
                if (form.showReceipt) {
                    Text("业务回执", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    NiuBleTransferNumberField(
                        NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS,
                        values,
                        errors,
                        ::updateField,
                        icon = SettingsSymbols.Clock,
                    )
                    NiuConciseNote(
                        summary = "自动回退或手动兼容时按兼容上限生成图片；未确认只如实显示。",
                        details = "自动回退或手动兼容时按兼容上限生成图片；已发送未确认只如实显示，不记录为已确认。",
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                generalError?.let {
                    Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                }
            }
        },
        dismissButton = {
            Row {
                if (focus == BleTransferFocus.ALL) {
                    TextButton(onClick = {
                        val defaults = NiuBleTransferConfigStore.loadModelOrDefault(prefs, model, protocol)
                            .sanitized(protocol)
                        draft = defaults
                        values = niuBleTransferNumericValues(defaults)
                        errors = emptyMap()
                        generalError = null
                    }) { Text("恢复车型默认") }
                    if (hasDeviceOverride && onClearOverride != null) {
                        TextButton(onClick = onClearOverride) { Text("清除设备覆盖") }
                    }
                }
                TextButton(onClick = onDismiss) { Text("取消") }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val validation = form.validate(values)
                errors = validation.errors
                generalError = validation.message
                val parsed = validation.config
                if (parsed != null) onSave(parsed)
            }) { Text("保存") }
        },
    )
}

@Composable
internal fun NiuBleDeviceTransferDialog(
    digest: String,
    model: NiuPhotoModel,
    initialProtocol: Int,
    liveProtocol: Int? = null,
    connected: Boolean = false,
    focus: BleTransferFocus = BleTransferFocus.ALL,
    onDismiss: () -> Unit,
    onSaved: () -> Unit,
) {
    val context = LocalContext.current
    val prefs = remember(context) {
        context.getSharedPreferences(NiuBleTransferConfigStore.PREFERENCES, Context.MODE_PRIVATE)
    }
    val protocol = if (initialProtocol in setOf(20, 21)) initialProtocol else 20
    var config by remember(digest, model, protocol) {
        mutableStateOf(NiuBleTransferConfigStore.load(prefs, digest, model, protocol))
    }
    var revision by remember { mutableStateOf(0) }
    var advanced by remember(focus) { mutableStateOf(focus != BleTransferFocus.ALL) }
    val hasOverride = remember(digest, model, protocol, revision) {
        NiuBleTransferConfigStore.deviceOverride(prefs, digest, model, protocol) != null
    }
    if (advanced) {
        NiuBleAdvancedTransferDialog(
            digest = digest,
            model = model,
            protocol = protocol,
            initial = config,
            liveProtocol = liveProtocol,
            connected = connected,
            hasDeviceOverride = hasOverride,
            focus = focus,
            onDismiss = { if (focus == BleTransferFocus.ALL) advanced = false else onDismiss() },
            onClearOverride = {
                NiuBleTransferConfigStore.clearDeviceOverride(prefs, digest, model, protocol)
                config = NiuBleTransferConfigStore.load(prefs, digest, model, protocol)
                revision++
                advanced = false
                onSaved()
            },
            onSave = { saved ->
                config = saved
                if (saveNiuBleDeviceTransferConfig(context, digest, model, protocol, saved)) {
                    revision++
                    onSaved()
                    if (focus == BleTransferFocus.ALL) advanced = false else onDismiss()
                }
            },
        )
        return
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("编辑协议配置") },
        text = {
            Column(
                Modifier.heightIn(max = 560.dp).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    NiuLoc.template(
                        "按设备摘要、关联机型和协议 v{1} 分别保存；保存后下一次启动连续投屏生效。",
                        protocol,
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                NiuBleTransferPolicyModeEditor(
                    digest = digest,
                    model = model,
                    protocol = protocol,
                    config = config,
                    liveProtocol = liveProtocol,
                    connected = connected,
                    onConfigChange = { config = it },
                    onOpenAdvanced = { advanced = true },
                )
            }
        },
        dismissButton = {
            Row {
                if (hasOverride) {
                    TextButton(onClick = {
                        NiuBleTransferConfigStore.clearDeviceOverride(prefs, digest, model, protocol)
                        config = NiuBleTransferConfigStore.load(prefs, digest, model, protocol)
                        revision++
                        onSaved()
                    }) { Text("清除设备覆盖") }
                }
                TextButton(onClick = onDismiss) { Text("取消") }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val safe = config.sanitized(protocol)
                if (safe.validationMessage() == null &&
                    saveNiuBleDeviceTransferConfig(context, digest, model, protocol, safe)) {
                    onSaved()
                    onDismiss()
                }
            }) { Text("保存") }
        },
    )
}

@Composable
private fun NiuBleSwitchRow(
    title: String,
    subtitle: String,
    checked: Boolean,
    enabled: Boolean = true,
    icon: ImageVector? = null,
    details: String? = null,
    onChange: (Boolean) -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        SettingIcon(icon ?: SettingsSymbols.Sliders, IconBlue, enabled)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            NiuConciseNote(
                summary = subtitle,
                details = details,
                maxLines = 2,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Switch(checked = checked, enabled = enabled, onCheckedChange = null)
    }
}

@Composable
private fun NiuBleTransferNumberField(
    field: NiuBleTransferNumericField,
    values: Map<NiuBleTransferNumericField, String>,
    errors: Map<NiuBleTransferNumericField, String>,
    onChange: (NiuBleTransferNumericField, String) -> Unit,
    icon: ImageVector? = null,
) {
    OutlinedTextField(
        value = values[field].orEmpty(),
        onValueChange = { onChange(field, it) },
        modifier = Modifier.fillMaxWidth(),
        singleLine = true,
        label = { Text(field.label) },
        leadingIcon = { SettingIcon(icon ?: niuBleModelFieldIcon(field), IconBlue) },
        suffix = { if (field.unit.isNotBlank()) Text(field.unit) },
        isError = errors[field] != null,
        supportingText = { Text(errors[field] ?: field.errorMessage()) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
    )
}

private fun niuBleModelFieldIcon(field: NiuBleTransferNumericField): ImageVector = when (field) {
    NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS -> SettingsSymbols.Stopwatch
    NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS -> SettingsSymbols.Clock
    NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES -> SettingsSymbols.Photo
    NiuBleTransferNumericField.FIRST_IMAGE_WAIT_MS -> SettingsSymbols.Clock
    NiuBleTransferNumericField.INFO_OFFSET_MS -> SettingsSymbols.DoubleArrow
    NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS -> SettingsSymbols.SkipNext
    NiuBleTransferNumericField.CHUNK_INTERVAL_MS -> SettingsSymbols.Repeat
    NiuBleTransferNumericField.REFRESH_INTERVAL_MS -> SettingsSymbols.Refresh
    NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS -> SettingsSymbols.Stopwatch
}

private fun niuBleModelModeIcon(mode: NiuBleTransferMode): ImageVector = when (mode) {
    NiuBleTransferMode.AUTO -> SettingsSymbols.DoubleArrow
    NiuBleTransferMode.STANDARD -> SettingsSymbols.ShieldCheck
    NiuBleTransferMode.COMPATIBLE -> SettingsSymbols.Repeat
}

/** Keep editable text (including incomplete numbers) separate from committed values per protocol. */
internal class NiuBleModelDraft(initial: NiuBleTransferConfig) {
    private var saved by mutableStateOf(initial)
    val config = mutableStateOf(initial)
    val numbers = mutableStateOf(niuBleTransferNumericValues(initial))
    val modified: Boolean get() = saved != config.value || niuBleTransferNumericValues(saved) != numbers.value

    fun restore(next: NiuBleTransferConfig, committed: Boolean = false) {
        config.value = next
        numbers.value = niuBleTransferNumericValues(next)
        if (committed) saved = next
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun NiuBleModelAdvancedDialog(
    model: NiuPhotoModel,
    protocols: List<Int>,
    initialProtocol: Int,
    onDismiss: () -> Unit,
    onSave: (Int, NiuBleTransferConfig) -> Boolean,
) {
    val context = LocalContext.current
    val prefs = remember(context) {
        context.getSharedPreferences(NiuBleTransferConfigStore.PREFERENCES, Context.MODE_PRIVATE)
    }
    val available = protocols.filter { it in setOf(20, 21) }.ifEmpty { listOf(20, 21) }
    var protocol by remember(model, initialProtocol) {
        mutableStateOf(initialProtocol.takeIf { it in available } ?: available.first())
    }
    val drafts = remember(model, available) {
        available.associateWith { version ->
            NiuBleModelDraft(NiuBleTransferConfigStore.loadModelOrDefault(prefs, model, version).sanitized(version))
        }
    }
    val current = drafts.getValue(protocol)
    var draft by current.config
    var values by current.numbers
    var errors by remember(protocol) { mutableStateOf(emptyMap<NiuBleTransferNumericField, String>()) }
    var generalError by remember(protocol) { mutableStateOf<String?>(null) }
    var confirmDiscard by remember { mutableStateOf(false) }
    fun requestClose() {
        if (drafts.values.any { it.modified }) confirmDiscard = true else onDismiss()
    }

    fun updateField(field: NiuBleTransferNumericField, value: String) {
        if (value.length <= 6 && value.all { it.isDigit() }) {
            values = values + (field to value)
            errors = errors - field
            generalError = null
        }
    }

    fun setNumeric(field: NiuBleTransferNumericField, value: Int) {
        values = values + (field to value.toString())
        errors = errors - field
        generalError = null
    }

    val form = NiuBleTransferForm(draft, protocol)
    NiuSettingsScreen(
        onDismissRequest = ::requestClose,
        title = { Text(NiuLoc.template("车型默认参数 · 蓝牙 {1}", protocol)) },
        text = {
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                NiuConciseNote(
                    summary = NiuLoc.tr(model.title) + " · " + NiuLoc.tr("按车型和协议保存，设备单独设置优先。"),
                    details = "按车型和蓝牙协议保存；设备未单独覆盖时使用车型默认。设备级覆盖在「蓝牙图片设置 → 投屏策略 → 此仪表专用参数」中修改。",
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                if (available.size > 1) {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        available.forEach { candidate ->
                            FilterChip(
                                selected = protocol == candidate,
                                onClick = { protocol = candidate },
                                label = { Text(NiuLoc.template(if (drafts.getValue(candidate).modified) "蓝牙 {1} · 未保存" else "蓝牙 {1}", candidate)) },
                                leadingIcon = { Icon(SettingsSymbols.Antenna, null, Modifier.size(16.dp)) },
                            )
                        }
                    }
                } else {
                    Text(
                        NiuLoc.template("蓝牙 {1}", protocol),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }

                Text("投屏方式", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    NiuBleTransferMode.entries.forEach { candidate ->
                        FilterChip(
                            selected = draft.mode == candidate,
                            onClick = {
                                draft = draft.copy(mode = candidate)
                                generalError = null
                            },
                            label = { Text(NiuLoc.tr(candidate.title)) },
                            leadingIcon = {
                                Icon(niuBleModelModeIcon(candidate), null, Modifier.size(16.dp))
                            },
                        )
                    }
                }
                Text(
                    "自动按车型与版本表优先；手动选择标准或兼容会覆盖自动表。",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )

                if (draft.mode == NiuBleTransferMode.AUTO) {
                    NiuBleSwitchRow(
                        title = "自动失败同版本切换",
                        subtitle = "仅连续投屏自动模式生效；每次启动最多同协议切换一次。",
                        checked = draft.autoFallbackOnAckTimeout,
                        icon = SettingsSymbols.Refresh,
                        onChange = { draft = draft.copy(autoFallbackOnAckTimeout = it) },
                    )
                }

                Text("时序与保活", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                NiuBleSwitchRow(
                    title = "静止画面保活",
                    subtitle = "画面静止时按间隔重复实际最近有效帧。",
                    checked = draft.staticKeepAlive,
                    icon = SettingsSymbols.ShieldCheck,
                    onChange = { draft = draft.copy(staticKeepAlive = it) },
                )
                if (form.showKeepAliveInterval) {
                    NiuBleTransferNumberField(
                        NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS,
                        values, errors, ::updateField,
                        icon = niuBleModelFieldIcon(NiuBleTransferNumericField.STATIC_KEEPALIVE_INTERVAL_MS),
                    )
                }
                if (protocol == 21) {
                    NiuBleSwitchRow(
                        title = "自动进入图片导航",
                        subtitle = "开始投屏时自动进入图片导航。",
                        details = "首次传图前按车辆总线发送一次入场请求；未知总线或写入成功后 1500 ms 未收到仪表回执时回退手动提示，仪表拒绝则停止；仅在实连蓝牙 21 生效。",
                        checked = draft.autoNavigationEntry,
                        icon = SettingsSymbols.DownRight,
                        onChange = { draft = draft.copy(autoNavigationEntry = it) },
                    )
                    NiuBleSwitchRow(
                        title = "自动结束普通导航",
                        subtitle = "停止投屏时结束普通导航。",
                        details = "仅在正常手动停止且满足退出条件时发送一次普通导航结束字段（13）；若同时开启自动退出图片导航，须先收到仪表对 13 的成功回执后才发送 14；任一步被拒、超时、取消或授权失效均停止，不发送后续字段。",
                        checked = draft.autoNavigationEnd,
                        icon = SettingsSymbols.Right,
                        onChange = { draft = draft.copy(autoNavigationEnd = it) },
                    )
                    NiuBleSwitchRow(
                        title = "自动退出图片导航",
                        subtitle = "停止投屏时退出图片导航。",
                        details = "仅在正常手动停止且连接、授权和本会话仍有效时发送一次退出；自动进入和自动退出同时开启时需本次已确认自动进入，仅开启自动退出时需本会话至少一张照片已获完整确认回执且总线已知；断开、失败或取消不写入。",
                        checked = draft.autoNavigationExit,
                        icon = SettingsSymbols.UpRight,
                        onChange = { draft = draft.copy(autoNavigationExit = it) },
                    )
                    NiuBleSwitchRow(
                        title = "导航覆盖层清理",
                        subtitle = "仅在自动进入图片导航已确认后，定期清理导航覆盖层。",
                        details = "仅在本次自动进入已获仪表确认后启用；首次 900 ms 后按周期在图片批次之间发送，复用 Play 清理字段并以 21 普通导航字段格式发送，不伪造回执。",
                        checked = draft.overlayCleanupEnabled,
                        icon = SettingsSymbols.Layers,
                        onChange = { draft = draft.copy(overlayCleanupEnabled = it) },
                    )
                    if (form.showCleanupInterval) {
                        NiuBleTransferNumberField(
                            NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS,
                            values, errors, ::updateField,
                            icon = niuBleModelFieldIcon(NiuBleTransferNumericField.OVERLAY_CLEANUP_INTERVAL_MS),
                        )
                    }
                }

                Text("兼容模式参数", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                NiuConciseNote(
                    summary = if (protocol == 21) {
                        "协议 21 默认参数已适配仪表；载荷不超过 494 字节并按 MTU 缩小。"
                    } else {
                        "协议 20 默认参数已适配仪表；起始间隔按片数调整。"
                    },
                    details = if (protocol == 21) {
                        "协议 21 默认：首图等待 1000 ms、信息偏移 160 ms、首片偏移 260 ms、片间隔 18 ms、刷新间隔 2000 ms；载荷不超过 494 字节并按 MTU 缩小。"
                    } else {
                        "协议 20 默认：首图等待 1300 ms、信息偏移 150 ms、首片偏移 240 ms、片间隔 16 ms、刷新间隔 450 ms；按片数使用 450/550/650 ms 起始间隔。"
                    },
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                Text("兼容 JPEG 上限快捷值", style = MaterialTheme.typography.bodySmall)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    niuCompatLimitQuick.forEach { limit ->
                        FilterChip(
                            selected = values[NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES] == limit.toString(),
                            onClick = {
                                setNumeric(NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES, limit)
                            },
                            label = { Text(limit.toString()) },
                            leadingIcon = { Icon(SettingsSymbols.Photo, null, Modifier.size(16.dp)) },
                        )
                    }
                }
                listOf(
                    NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES,
                    NiuBleTransferNumericField.FIRST_IMAGE_WAIT_MS,
                    NiuBleTransferNumericField.INFO_OFFSET_MS,
                    NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS,
                    NiuBleTransferNumericField.CHUNK_INTERVAL_MS,
                    NiuBleTransferNumericField.REFRESH_INTERVAL_MS,
                ).forEach { field ->
                    NiuBleTransferNumberField(field, values, errors, ::updateField,
                        icon = niuBleModelFieldIcon(field))
                }
                Text("回执与超时", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                NiuBleTransferNumberField(
                    NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS,
                    values, errors, ::updateField,
                    icon = niuBleModelFieldIcon(NiuBleTransferNumericField.RECEIPT_TIMEOUT_MS),
                )
                TextButton(onClick = {
                    current.restore(niuBleDefaultTransferConfig(model, protocol).sanitized(protocol))
                    errors = emptyMap()
                    generalError = null
                }) { Text("恢复当前车型默认") }
            }
            if (confirmDiscard) AlertDialog(
                onDismissRequest = { confirmDiscard = false },
                title = { Text("放弃未保存的协议参数？") },
                text = { Text("退出后，当前车型各协议尚未保存的修改都会丢失。") },
                confirmButton = { TextButton(onClick = onDismiss) { Text("放弃修改") } },
                dismissButton = { TextButton(onClick = { confirmDiscard = false }) { Text("继续编辑") } },
            )
        },
        confirmButton = {
            generalError?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
            androidx.compose.material3.Button(modifier = Modifier.fillMaxWidth(), onClick = {
                val validation = form.validate(values)
                errors = validation.errors
                generalError = validation.message
                val parsed = validation.config
                if (parsed == null) {
                    if (generalError == null) generalError = "请检查标红的参数。"
                } else if (onSave(protocol, parsed)) {
                    current.restore(parsed, committed = true)
                    val remaining = drafts.entries.firstOrNull { it.value.modified }
                    if (remaining == null) onDismiss() else protocol = remaining.key
                } else generalError = "保存失败，请重试。"
            }) { Text(NiuLoc.template("保存蓝牙 {1} 参数", protocol)) }
        },
    )
}
