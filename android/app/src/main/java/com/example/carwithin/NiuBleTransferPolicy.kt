package com.example.carwithin

import android.content.Context
import android.content.SharedPreferences

/**
 * Per-device/per-model/per-live-protocol Bluetooth image transmission policy.
 * These preferences only choose an already-authorized image transport strategy; they never
 * grant authorization, change the GATT protocol or relax checksum/ACK validation.
 */
internal enum class NiuBleTransferMode(val title: String) {
    AUTO("自动"),
    STANDARD("标准"),
    COMPATIBLE("兼容"),
}

internal enum class NiuBleTransferStrategy(val title: String) {
    STANDARD("标准"),
    COMPATIBLE("兼容"),
}

internal data class NiuBleTransferDecision(
    val strategy: NiuBleTransferStrategy,
    val reason: String,
    val manual: Boolean,
    val confirmed: Boolean,
    val autoFallbackAvailable: Boolean,
)

internal data class NiuBleTransferConfig(
    val mode: NiuBleTransferMode = NiuBleTransferMode.AUTO,
    /** Experimental P2: standard receipt timeout may switch once to compatibility in auto mode. */
    val autoFallbackOnAckTimeout: Boolean = false,
    /** Protocol 21 standard: optional entry/exit field writes, default off. */
    val autoNavigationEntryExit: Boolean = false,
    /** Continuous projection: repeat the latest real frame while the picture is static. */
    val staticKeepAlive: Boolean = false,
    val staticKeepAliveIntervalMs: Int = 2_000,
    /** Protocol 21 compatibility: optional navigation overlay cleanup, default off. */
    val overlayCleanupEnabled: Boolean = false,
    val overlayCleanupIntervalMs: Int = 5_000,
    val compatImageLimitBytes: Int = 3_500,
    val firstImageWaitMs: Int = 1_300,
    val infoOffsetMs: Int = 150,
    val firstChunkOffsetMs: Int = 240,
    val chunkIntervalMs: Int = 16,
    val refreshIntervalMs: Int = 450,
    val receiptTimeoutMs: Int = 1_000,
    /** Only set by an explicit user action in edit Bluetooth, never by unconfirmed writes. */
    val confirmedStrategy: NiuBleTransferStrategy? = null,
) {
    fun validationMessage(): String? {
        for (field in NiuBleTransferNumericField.entries) {
            if (!field.accepts(field.read(this))) return field.errorMessage()
        }
        if (infoOffsetMs >= firstChunkOffsetMs) return "兼容信息偏移必须小于首片偏移"
        return null
    }

    fun sanitized(protocolVersion: Int): NiuBleTransferConfig {
        var result = this
        for (field in NiuBleTransferNumericField.entries) {
            val value = field.read(result)
            if (!field.accepts(value)) result = field.with(result, field.defaultFor(protocolVersion))
        }
        if (result.infoOffsetMs >= result.firstChunkOffsetMs) {
            result = result.copy(
                infoOffsetMs = NiuBleTransferNumericField.INFO_OFFSET_MS.defaultFor(protocolVersion),
                firstChunkOffsetMs = NiuBleTransferNumericField.FIRST_CHUNK_OFFSET_MS.defaultFor(protocolVersion),
            )
        }
        if (protocolVersion != 21) {
            result = result.copy(autoNavigationEntryExit = false, overlayCleanupEnabled = false)
        }
        return result
    }
}

internal fun niuBleDefaultTransferConfig(
    model: NiuPhotoModel?,
    protocolVersion: Int,
): NiuBleTransferConfig {
    val is21 = protocolVersion == 21
    val refresh = when {
        is21 -> 2_000
        else -> 450
    }
    return NiuBleTransferConfig(
        mode = NiuBleTransferMode.AUTO,
        autoFallbackOnAckTimeout = false,
        autoNavigationEntryExit = false,
        staticKeepAlive = false,
        staticKeepAliveIntervalMs = 2_000,
        overlayCleanupEnabled = false,
        overlayCleanupIntervalMs = 5_000,
        compatImageLimitBytes = 3_500,
        firstImageWaitMs = if (is21) 1_000 else 1_300,
        infoOffsetMs = if (is21) 160 else 150,
        firstChunkOffsetMs = if (is21) 260 else 240,
        chunkIntervalMs = if (is21) 18 else 16,
        refreshIntervalMs = refresh,
        receiptTimeoutMs = if (is21) 3_000 else 1_000,
        confirmedStrategy = null,
    )
}

internal enum class NiuBleTransferNumericField(
    val label: String,
    val unit: String,
    val range: IntRange,
) {
    STATIC_KEEPALIVE_INTERVAL_MS("静止保活间隔", "ms", 500..60_000),
    OVERLAY_CLEANUP_INTERVAL_MS("覆盖层清理周期", "ms", 1_000..60_000),
    COMPAT_IMAGE_LIMIT_BYTES("兼容 JPEG 上限", "字节", 1_024..9_216),
    FIRST_IMAGE_WAIT_MS("兼容首图等待", "ms", 0..10_000),
    INFO_OFFSET_MS("兼容信息偏移", "ms", 0..5_000),
    FIRST_CHUNK_OFFSET_MS("兼容首片偏移", "ms", 1..5_000),
    CHUNK_INTERVAL_MS("兼容片间隔", "ms", 1..1_000),
    REFRESH_INTERVAL_MS("刷新间隔", "ms", 100..60_000),
    RECEIPT_TIMEOUT_MS("业务回执超时", "ms", 200..10_000),
    ;

    fun accepts(value: Int): Boolean = value in range

    fun errorMessage(): String = "范围 ${range.first}–${range.last} $unit"

    fun defaultFor(protocolVersion: Int): Int {
        val defaults = niuBleDefaultTransferConfig(null, protocolVersion)
        return read(defaults)
    }

    fun read(config: NiuBleTransferConfig): Int = when (this) {
        STATIC_KEEPALIVE_INTERVAL_MS -> config.staticKeepAliveIntervalMs
        OVERLAY_CLEANUP_INTERVAL_MS -> config.overlayCleanupIntervalMs
        COMPAT_IMAGE_LIMIT_BYTES -> config.compatImageLimitBytes
        FIRST_IMAGE_WAIT_MS -> config.firstImageWaitMs
        INFO_OFFSET_MS -> config.infoOffsetMs
        FIRST_CHUNK_OFFSET_MS -> config.firstChunkOffsetMs
        CHUNK_INTERVAL_MS -> config.chunkIntervalMs
        REFRESH_INTERVAL_MS -> config.refreshIntervalMs
        RECEIPT_TIMEOUT_MS -> config.receiptTimeoutMs
    }

    fun with(config: NiuBleTransferConfig, value: Int): NiuBleTransferConfig = when (this) {
        STATIC_KEEPALIVE_INTERVAL_MS -> config.copy(staticKeepAliveIntervalMs = value)
        OVERLAY_CLEANUP_INTERVAL_MS -> config.copy(overlayCleanupIntervalMs = value)
        COMPAT_IMAGE_LIMIT_BYTES -> config.copy(compatImageLimitBytes = value)
        FIRST_IMAGE_WAIT_MS -> config.copy(firstImageWaitMs = value)
        INFO_OFFSET_MS -> config.copy(infoOffsetMs = value)
        FIRST_CHUNK_OFFSET_MS -> config.copy(firstChunkOffsetMs = value)
        CHUNK_INTERVAL_MS -> config.copy(chunkIntervalMs = value)
        REFRESH_INTERVAL_MS -> config.copy(refreshIntervalMs = value)
        RECEIPT_TIMEOUT_MS -> config.copy(receiptTimeoutMs = value)
    }
}

internal fun niuBleTransferNumericValues(config: NiuBleTransferConfig): Map<NiuBleTransferNumericField, String> =
    NiuBleTransferNumericField.entries.associateWith { it.read(config).toString() }

internal fun niuBleResolveTransferStrategy(
    config: NiuBleTransferConfig,
    model: NiuPhotoModel?,
    protocolVersion: Int,
    autoSwitchedToCompat: Boolean = false,
): NiuBleTransferDecision {
    if (protocolVersion != 20 && protocolVersion != 21) {
        return NiuBleTransferDecision(
            strategy = NiuBleTransferStrategy.STANDARD,
            reason = "协议 v$protocolVersion 不受蓝牙 20/21 投屏策略影响，沿用现有路径",
            manual = false,
            confirmed = false,
            autoFallbackAvailable = false,
        )
    }
    if (autoSwitchedToCompat) {
        return NiuBleTransferDecision(
            strategy = NiuBleTransferStrategy.COMPATIBLE,
            reason = "自动切换 · 同协议同代业务回执超时后使用兼容模式",
            manual = false,
            confirmed = false,
            autoFallbackAvailable = false,
        )
    }
    when (config.mode) {
        NiuBleTransferMode.STANDARD -> return NiuBleTransferDecision(
            strategy = NiuBleTransferStrategy.STANDARD,
            reason = "手动选择标准模式（覆盖车型默认）",
            manual = true,
            confirmed = false,
            autoFallbackAvailable = false,
        )
        NiuBleTransferMode.COMPATIBLE -> return NiuBleTransferDecision(
            strategy = NiuBleTransferStrategy.COMPATIBLE,
            reason = "手动选择兼容模式",
            manual = true,
            confirmed = false,
            autoFallbackAvailable = false,
        )
        NiuBleTransferMode.AUTO -> Unit
    }
    val fallback = config.autoFallbackOnAckTimeout && model != NiuPhotoModel.PLAY
    config.confirmedStrategy?.let { confirmed ->
        return NiuBleTransferDecision(
            strategy = confirmed,
            reason = "自动 · 采用用户确认过的可用策略：${confirmed.title}",
            manual = false,
            confirmed = true,
            autoFallbackAvailable = fallback && confirmed == NiuBleTransferStrategy.STANDARD,
        )
    }
    if (protocolVersion == 20 &&
        (model == NiuPhotoModel.PLAY || model == NiuPhotoModel.NX_WIND_PLUS || model == NiuPhotoModel.FX_WIND_PLUS)
    ) {
        return NiuBleTransferDecision(
            strategy = NiuBleTransferStrategy.COMPATIBLE,
            reason = if (model == NiuPhotoModel.PLAY) {
                "自动 · NXT Play 2024 + 实连 GATT 20 沿用兼容模式"
            } else {
                "自动 · ${model.title} + 实连 GATT 20 沿用 08 兼容参数（未验证）"
            },
            manual = false,
            confirmed = false,
            autoFallbackAvailable = false,
        )
    }
    if (protocolVersion == 21 &&
        (model == NiuPhotoModel.NXT2_CITI_2026 || model == NiuPhotoModel.NXT2_SPORT_2026)
    ) {
        return NiuBleTransferDecision(
            strategy = NiuBleTransferStrategy.STANDARD,
            reason = "自动 · NXT2 Citi/Sport 2026 + 实连 GATT 21 使用标准慢节奏",
            manual = false,
            confirmed = false,
            autoFallbackAvailable = fallback,
        )
    }
    return NiuBleTransferDecision(
        strategy = NiuBleTransferStrategy.STANDARD,
        reason = "自动 · 默认标准模式",
        manual = false,
        confirmed = false,
        autoFallbackAvailable = fallback,
    )
}

internal object NiuBleTransferConfigCodec {
    private const val FORMAT = "v1"

    fun encode(config: NiuBleTransferConfig): String = buildList {
        add(FORMAT)
        add("mode=${config.mode.name}")
        add("autoFallback=${if (config.autoFallbackOnAckTimeout) 1 else 0}")
        add("autoNav=${if (config.autoNavigationEntryExit) 1 else 0}")
        add("keepAlive=${if (config.staticKeepAlive) 1 else 0}")
        add("keepAliveInterval=${config.staticKeepAliveIntervalMs}")
        add("overlay=${if (config.overlayCleanupEnabled) 1 else 0}")
        add("overlayInterval=${config.overlayCleanupIntervalMs}")
        add("compatLimit=${config.compatImageLimitBytes}")
        add("firstWait=${config.firstImageWaitMs}")
        add("infoOffset=${config.infoOffsetMs}")
        add("firstChunk=${config.firstChunkOffsetMs}")
        add("chunkInterval=${config.chunkIntervalMs}")
        add("refresh=${config.refreshIntervalMs}")
        add("receiptTimeout=${config.receiptTimeoutMs}")
        add("confirmed=${config.confirmedStrategy?.name ?: "NONE"}")
    }.joinToString(";")

    fun decode(raw: String?, protocolVersion: Int): NiuBleTransferConfig {
        val defaults = niuBleDefaultTransferConfig(null, protocolVersion)
        if (raw.isNullOrBlank()) return defaults
        val parts = raw.split(';')
        if (parts.firstOrNull() != FORMAT) return defaults
        val values = parts.drop(1).mapNotNull { part ->
            val index = part.indexOf('=')
            if (index <= 0) null else part.substring(0, index) to part.substring(index + 1)
        }.toMap()
        fun int(key: String, fallback: Int): Int =
            values[key]?.trim()?.toIntOrNull() ?: fallback
        fun bool(key: String, fallback: Boolean): Boolean = when (values[key]) {
            "1" -> true
            "0" -> false
            else -> fallback
        }
        val mode = NiuBleTransferMode.entries.firstOrNull { it.name == values["mode"] } ?: defaults.mode
        val confirmed = values["confirmed"]?.let { rawValue ->
            if (rawValue == "NONE") null else NiuBleTransferStrategy.entries.firstOrNull { it.name == rawValue }
        }
        return NiuBleTransferConfig(
            mode = mode,
            autoFallbackOnAckTimeout = bool("autoFallback", defaults.autoFallbackOnAckTimeout),
            autoNavigationEntryExit = bool("autoNav", defaults.autoNavigationEntryExit),
            staticKeepAlive = bool("keepAlive", defaults.staticKeepAlive),
            staticKeepAliveIntervalMs = int(
                "keepAliveInterval",
                defaults.staticKeepAliveIntervalMs,
            ),
            overlayCleanupEnabled = bool("overlay", defaults.overlayCleanupEnabled),
            overlayCleanupIntervalMs = int("overlayInterval", defaults.overlayCleanupIntervalMs),
            compatImageLimitBytes = int("compatLimit", defaults.compatImageLimitBytes),
            firstImageWaitMs = int("firstWait", defaults.firstImageWaitMs),
            infoOffsetMs = int("infoOffset", defaults.infoOffsetMs),
            firstChunkOffsetMs = int("firstChunk", defaults.firstChunkOffsetMs),
            chunkIntervalMs = int("chunkInterval", defaults.chunkIntervalMs),
            refreshIntervalMs = int("refresh", defaults.refreshIntervalMs),
            receiptTimeoutMs = int("receiptTimeout", defaults.receiptTimeoutMs),
            confirmedStrategy = confirmed,
        ).sanitized(protocolVersion)
    }
}

internal object NiuBleTransferConfigStore {
    internal const val PREFERENCES = "niu_ble_presets"
    internal const val PREFIX = "meta.transferConfig."

    internal fun key(digest: String, model: NiuPhotoModel?, protocolVersion: Int): String =
        PREFIX + digest + "." + (model?.name ?: "NONE") + "." + protocolVersion

    internal fun load(
        prefs: SharedPreferences,
        digest: String,
        model: NiuPhotoModel?,
        protocolVersion: Int,
    ): NiuBleTransferConfig {
        if (digest.isBlank() || protocolVersion !in setOf(20, 21)) {
            return niuBleDefaultTransferConfig(model, protocolVersion)
        }
        val raw = runCatching { prefs.getString(key(digest, model, protocolVersion), null) }.getOrNull()
        if (raw == null) return niuBleDefaultTransferConfig(model, protocolVersion)
        return NiuBleTransferConfigCodec.decode(raw, protocolVersion)
    }

    fun load(
        context: Context,
        digest: String,
        model: NiuPhotoModel?,
        protocolVersion: Int,
    ): NiuBleTransferConfig = load(
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE),
        digest,
        model,
        protocolVersion,
    )

    internal fun save(
        prefs: SharedPreferences,
        digest: String,
        model: NiuPhotoModel?,
        protocolVersion: Int,
        config: NiuBleTransferConfig,
    ): Boolean {
        if (digest.isBlank() || protocolVersion !in setOf(20, 21)) return false
        val safe = config.sanitized(protocolVersion)
        prefs.edit()
            .putString(key(digest, model, protocolVersion), NiuBleTransferConfigCodec.encode(safe))
            .apply()
        return true
    }

    fun save(
        context: Context,
        digest: String,
        model: NiuPhotoModel?,
        protocolVersion: Int,
        config: NiuBleTransferConfig,
    ): Boolean = save(
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE),
        digest,
        model,
        protocolVersion,
        config,
    )

    internal fun clearDevice(prefs: SharedPreferences, digest: String) {
        val prefix = PREFIX + digest + "."
        val edit = prefs.edit()
        prefs.all.keys.filter { it.startsWith(prefix) }.forEach(edit::remove)
        edit.apply()
    }

    fun clearDevice(context: Context, digest: String) =
        clearDevice(context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE), digest)
}

internal fun niuBleTransferCompatibleLimit(
    settings: NiuBleSettings,
    policy: NiuBleTransferConfig?,
): Int = (policy?.compatImageLimitBytes ?: 3_500).coerceIn(
    NiuBleTransferNumericField.COMPAT_IMAGE_LIMIT_BYTES.range,
)

internal fun niuBleKeepAliveDue(
    enabled: Boolean,
    hasPreviousFrame: Boolean,
    elapsedMs: Long,
    intervalMs: Int,
): Boolean = enabled && hasPreviousFrame && elapsedMs >= intervalMs.coerceAtLeast(500).toLong()

/** Runtime tracker used by continuous projection to repeat the latest real frame while static. */
internal class NiuBleKeepAliveTracker(
    private val clockMillis: () -> Long,
) {
    private var lastSentAt = -1L

    fun reset() {
        lastSentAt = clockMillis()
    }

    fun recordSent() {
        lastSentAt = clockMillis()
    }

    fun shouldRepeat(
        enabled: Boolean,
        hasPreviousFrame: Boolean,
        frameAvailable: Boolean,
        intervalMs: Int,
    ): Boolean {
        if (!enabled || !hasPreviousFrame || !frameAvailable || lastSentAt < 0L) return false
        return clockMillis() - lastSentAt >= intervalMs.coerceIn(500, 60_000).toLong()
    }
}
