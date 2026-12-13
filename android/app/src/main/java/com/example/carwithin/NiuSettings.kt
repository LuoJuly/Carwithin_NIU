package com.example.carwithin

import android.content.SharedPreferences
import org.json.JSONObject
import java.net.Inet4Address
import java.net.InetAddress
import kotlin.math.roundToLong

/*
 * NIU Wi-Fi dashboard settings.
 *
 * The wire protocol (NiuProtocol/NiuConnection/MirrorSession) lives in the core tree.
 * This file only describes what the user can choose, how it is validated, persisted and
 * converted into an effective StreamProfile + NiuStreamOptions. Keeping it free of Android
 * UI classes lets the JVM tests check sizes, bitrate maths, presets and stored values.
 *
 * All sending controls are independent: changing the size does not silently rewrite the
 * frame rate, bitrate, checksum, SPS level, keyframe interval or display area.
 */

internal enum class NiuPresetKind {
    STANDARD,
    CUSTOM,
}

/**
 * Wire framing is independent of the dashboard size. COUNTDOWN is the Android official
 * layout (5A A5 + u24 length + descending fragment counter + checksum). TIMESTAMP is the
 * experimental layout with timestamps and byte offsets and no checksum field.
 */
internal enum class NiuPacketFormat(val title: String) {
    COUNTDOWN("倒计数（标准）"),
    TIMESTAMP("时间戳＋字节偏移"),
}

internal val niuPacketFormats = NiuPacketFormat.entries

internal enum class NiuQuality(val title: String, val bitsPerPixel: Double) {
    SAVER("省流", 0.10),
    STANDARD("标准", 0.16),
    SHARP("清晰", 0.24),
    ULTRA("超清", 0.32),
    EXTREME("极清", 0.40),
}

internal val niuFrameRates = listOf(10, 13, 15, 20, 30, 40, 50, 60)
internal val niuFragmentDelays = listOf(0, 1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 25, 30, 40, 50, 75, 100)
internal val niuAutoRefreshOptions =
    listOf(0, 200, 300, 500, 750, 1000, 1500, 2000, 3000, 5000, 8000, 10000, 15000, 20000, 30000, 60000, 120000, 300000)
internal val niuFixedBitrateMbps = (1..6).toList()
internal val niuGopSeconds = listOf(1, 2)

/** 0 means "leave the encoder SPS untouched"; the other values are level_idc values. */
internal val niuSpsLevels = listOf(0, 22, 30, 31, 32, 40, 42)

internal val niuQuickSizes = listOf(720 to 432, 640 to 384)
internal val niuExperimentalSizes = listOf(480 to 272, 360 to 360, 320 to 240)

internal const val NIU_MIN_SIDE = 240
internal const val NIU_MAX_SIDE = 1920
internal const val NIU_MAX_AREA = 1920 * 1080
internal const val NIU_MIN_BITRATE = 400_000
internal const val NIU_MAX_BITRATE = 6_000_000

internal object NiuResolutionRules {
    /** Returns null when the size is allowed; otherwise a short Chinese reason. */
    fun validationMessage(width: Int, height: Int): String? {
        if (width <= 0 || height <= 0) return "宽度和高度必须为正整数。"
        if (width % 2 != 0 || height % 2 != 0) return "宽度和高度需为偶数。"
        // 480×192 is the Android official small-dashboard size; its CarLife source is 800×320.
        if (width == 480 && height == 192) return null
        if (width !in NIU_MIN_SIDE..NIU_MAX_SIDE || height !in NIU_MIN_SIDE..NIU_MAX_SIDE) {
            return "宽度和高度需在 240–1920 之间（480×192 除外）。"
        }
        if (width.toLong() * height > NIU_MAX_AREA) return "画面面积不能超过 1920×1080。"
        if (maxOf(width, height) > minOf(width, height) * 3) return "长宽比不能超过 3:1。"
        return null
    }

    fun valid(width: Int, height: Int) = validationMessage(width, height) == null
}

internal fun niuAutoRefreshLabel(milliseconds: Int): String {
    if (milliseconds <= 0) return "关闭"
    return if (milliseconds % 1000 == 0) "${milliseconds / 1000} 秒"
    else "${milliseconds / 1000.0} 秒"
}

internal fun niuFragmentDelayLabel(milliseconds: Int) =
    if (milliseconds <= 0) "0 ms（最快）" else "$milliseconds ms"

internal fun niuSpsLevelLabel(level: Int): String = when (level) {
    0 -> "自动（保留 SPS）"
    22 -> "2.2"
    30 -> "3.0"
    31 -> "3.1"
    32 -> "3.2"
    40 -> "4.0"
    42 -> "4.2"
    else -> "自动（保留 SPS）"
}

internal data class NiuSettings(
    val width: Int = 800,
    val height: Int = 480,
    val preset: NiuPresetKind = NiuPresetKind.STANDARD,
    val fps: Int = 60,
    val autoBitrate: Boolean = false,
    val fixedMbps: Int = 6,
    val quality: NiuQuality = NiuQuality.EXTREME,
    val gopSeconds: Int = 1,
    val fragmentedWrite: Boolean = true,
    val fragmentDelayMs: Int = 1,
    val autoRefreshMs: Int = 3000,
    val refreshAfterMotion: Boolean = true,
    val checksum: Boolean = true,
    val spsLevel: Int = 0,
    val packetFormat: NiuPacketFormat = NiuPacketFormat.COUNTDOWN,
    val ipOverride: String = "",
) {
    val effectiveBitrate: Int
        get() {
            if (!autoBitrate) return fixedMbps.coerceIn(1, 6) * 1_000_000
            val bits = width.toLong() * height * fps * quality.bitsPerPixel
            return bits.roundToLong().coerceIn(NIU_MIN_BITRATE.toLong(), NIU_MAX_BITRATE.toLong()).toInt()
        }

    fun presetTitle(model: InstrumentModel): String = when (preset) {
        NiuPresetKind.STANDARD -> "标准预设"
        NiuPresetKind.CUSTOM -> "自定义尺寸"
    }

    fun shortSummary(model: InstrumentModel): String {
        val bitrate = if (autoBitrate) "自动 ${effectiveBitrate / 1000} kbps" else "$fixedMbps Mbps"
        return "${presetTitle(model)} · ${width}×${height} · $packetFormatLabel · H.264 $fps FPS · $bitrate"
    }

    fun detailSummary(model: InstrumentModel, sourceFps: Int): String {
        val transport = if (packetFormat == NiuPacketFormat.TIMESTAMP) "时间戳 TCP" else "TCP"
        val checksumLabel = if (packetFormat == NiuPacketFormat.TIMESTAMP) "无校验字段"
        else if (checksum) "CRC16" else "00 00"
        return "${shortSummary(model)} · 源 $sourceFps FPS · $transport 11119 · $checksumLabel · 4096 字节分片"
    }

    val packetFormatLabel: String
        get() = if (packetFormat == NiuPacketFormat.TIMESTAMP) "时间戳＋字节偏移" else "倒计数（标准）"

    fun sizeProblem(): String? = NiuResolutionRules.validationMessage(width, height)

    /** Validates user-edited values. Storage-safe fallbacks are applied by [sanitizedFor]. */
    fun validationMessage(model: InstrumentModel): String? {
        sizeProblem()?.let { return it }
        if (fps !in niuFrameRates) return "帧率不在可选范围内。"
        if (!autoBitrate && fixedMbps !in niuFixedBitrateMbps) return "固定码率需在 1–6 Mbps 之间。"
        if (gopSeconds !in niuGopSeconds) return "关键帧间隔需为 1 或 2 秒。"
        if (spsLevel !in niuSpsLevels) return "H.264 等级不在可选范围内。"
        if (fragmentDelayMs !in niuFragmentDelays) return "逐片发送间隔不在可选范围内。"
        if (autoRefreshMs !in niuAutoRefreshOptions) return "自动刷新间隔不在可选范围内。"
        if (ipOverride.isNotBlank() && NiuIpv4.parse(ipOverride) == null) return "仪表 IP 地址格式无效。"
        return null
    }

    /** Applies safe fallbacks so a stale/corrupt preference can never break a session. */
    fun sanitizedFor(model: InstrumentModel): NiuSettings {
        val modelProfile = model.profile
        val modelWidth = modelProfile?.width() ?: 800
        val modelHeight = modelProfile?.height() ?: 480
        var next = this

        next = when (next.preset) {
            NiuPresetKind.STANDARD -> next.copy(width = modelWidth, height = modelHeight)
            NiuPresetKind.CUSTOM -> {
                if (NiuResolutionRules.valid(next.width, next.height)) next
                else next.copy(preset = NiuPresetKind.STANDARD, width = modelWidth, height = modelHeight)
            }
        }

        return next.copy(
            fps = next.fps.takeIf { it in niuFrameRates } ?: 60,
            fixedMbps = next.fixedMbps.takeIf { it in niuFixedBitrateMbps } ?: 6,
            gopSeconds = next.gopSeconds.takeIf { it in niuGopSeconds } ?: 1,
            spsLevel = next.spsLevel.takeIf { it in niuSpsLevels } ?: 0,
            fragmentDelayMs = next.fragmentDelayMs.takeIf { it in niuFragmentDelays } ?: 1,
            autoRefreshMs = next.autoRefreshMs.takeIf { it in niuAutoRefreshOptions } ?: 3000,
            ipOverride = next.ipOverride.trim().let {
                if (it.isEmpty() || NiuIpv4.parse(it) != null) it else ""
            },
        )
    }

    fun toStreamProfile(model: InstrumentModel): StreamProfile {
        val transport = if (packetFormat == NiuPacketFormat.TIMESTAMP) StreamProfile.Transport.NIU_NX2025_TCP
        else StreamProfile.Transport.NIU_TCP
        return StreamProfile(
            width, height, fps, effectiveBitrate, 0,
            StreamProfile.Scale.FIT, StreamProfile.Codec.H264, 80, transport,
        )
    }

    /** Positional record construction: core owns the NiuStreamOptions Java record. */
    fun toStreamOptions(): NiuStreamOptions = NiuStreamOptions(
        checksum,
        fragmentedWrite,
        fragmentDelayMs,
        autoRefreshMs,
        refreshAfterMotion,
        gopSeconds,
        spsLevel,
    )

    companion object {
        fun defaultFor(model: InstrumentModel): NiuSettings {
            val profile = requireNotNull(model.profile) { "小牛设置需要仪表预设" }
            return NiuSettings(
                width = profile.width(),
                height = profile.height(),
                preset = NiuPresetKind.STANDARD,
                fps = 60,
                autoBitrate = false,
                fixedMbps = 6,
                quality = NiuQuality.EXTREME,
                gopSeconds = 1,
                fragmentedWrite = true,
                fragmentDelayMs = 1,
                autoRefreshMs = 3000,
                refreshAfterMotion = true,
                checksum = true,
                spsLevel = 0,
                packetFormat = NiuPacketFormat.COUNTDOWN,
            )
        }

        fun standardFor(model: InstrumentModel, current: NiuSettings): NiuSettings =
            defaultFor(model).copy(ipOverride = current.ipOverride)

        fun customFor(model: InstrumentModel, width: Int, height: Int, current: NiuSettings): NiuSettings =
            current.copy(
                width = width,
                height = height,
                preset = NiuPresetKind.CUSTOM,
            ).sanitizedFor(model)
    }
}

internal object NiuSettingsCodec {
    private const val VERSION = 1

    fun encode(settings: NiuSettings): String = JSONObject().apply {
        put("v", VERSION)
        put("preset", settings.preset.name)
        put("w", settings.width)
        put("h", settings.height)
        put("fps", settings.fps)
        put("auto", settings.autoBitrate)
        put("mbps", settings.fixedMbps)
        put("quality", settings.quality.name)
        put("gop", settings.gopSeconds)
        put("frag", settings.fragmentedWrite)
        put("delay", settings.fragmentDelayMs)
        put("refresh", settings.autoRefreshMs)
        put("motion", settings.refreshAfterMotion)
        put("checksum", settings.checksum)
        put("level", settings.spsLevel)
        put("format", settings.packetFormat.name)
        put("ip", settings.ipOverride)
    }.toString()

    fun decode(raw: String?, fallback: NiuSettings, model: InstrumentModel): NiuSettings {
        if (raw.isNullOrBlank()) return fallback.sanitizedFor(model)
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return fallback.sanitizedFor(model)
        // Migration only: settings written by the removed 2025 experimental preset.
        val storedPreset = json.optString("preset")
        val preset = when (storedPreset) {
            "NX2025" -> NiuPresetKind.CUSTOM
            else -> enumValue(storedPreset, fallback.preset)
        }
        val candidate = fallback.copy(
            preset = preset,
            width = json.optInt("w", fallback.width),
            height = json.optInt("h", fallback.height),
            fps = json.optInt("fps", fallback.fps),
            autoBitrate = json.optBoolean("auto", fallback.autoBitrate),
            fixedMbps = json.optInt("mbps", fallback.fixedMbps),
            quality = enumValue(json.optString("quality"), fallback.quality),
            gopSeconds = json.optInt("gop", fallback.gopSeconds),
            fragmentedWrite = json.optBoolean("frag", fallback.fragmentedWrite),
            fragmentDelayMs = json.optInt("delay", fallback.fragmentDelayMs),
            autoRefreshMs = json.optInt("refresh", fallback.autoRefreshMs),
            refreshAfterMotion = json.optBoolean("motion", fallback.refreshAfterMotion),
            checksum = json.optBoolean("checksum", fallback.checksum),
            spsLevel = json.optInt("level", fallback.spsLevel),
            packetFormat = enumValue(json.optString("format"), fallback.packetFormat),
            ipOverride = json.optString("ip", fallback.ipOverride),
        )
        return candidate.sanitizedFor(model)
    }

    private inline fun <reified T : Enum<T>> enumValue(raw: String, fallback: T): T =
        enumValues<T>().firstOrNull { it.name == raw } ?: fallback
}

internal object NiuSettingsStore {
    private const val PREFIX = "niu_settings_v1_"

    fun key(model: InstrumentModel) = PREFIX + model.name

    fun load(preferences: SharedPreferences, model: InstrumentModel): NiuSettings {
        val fallback = NiuSettings.defaultFor(model)
        return NiuSettingsCodec.decode(preferences.getString(key(model), null), fallback, model)
    }

    fun save(preferences: SharedPreferences, model: InstrumentModel, settings: NiuSettings) {
        preferences.edit().putString(key(model), NiuSettingsCodec.encode(settings.sanitizedFor(model))).apply()
    }

    /** Seeds migrated defaults only when the user has no saved NIU settings for the model. */
    fun seedIfAbsent(preferences: SharedPreferences, model: InstrumentModel, settings: NiuSettings): Boolean {
        if (preferences.contains(key(model))) return false
        save(preferences, model, settings)
        return true
    }
}

/** Migration only: initial 15 FPS / 1 Mbps / timestamp values, never applied over new choices. */
internal fun niuMigrationSettings(model: InstrumentModel): NiuSettings =
    NiuSettings.defaultFor(model).copy(
        width = 800,
        height = 480,
        preset = NiuPresetKind.STANDARD,
        fps = 15,
        autoBitrate = false,
        fixedMbps = 1,
        gopSeconds = 1,
        packetFormat = NiuPacketFormat.TIMESTAMP,
        checksum = true,
    )

/** Strict IPv4 literal parsing. Never performs DNS resolution. */
internal data class NiuIpv4(val value: Int) {
    override fun toString(): String = listOf(24, 16, 8, 0)
        .joinToString(".") { shift -> ((value ushr shift) and 0xff).toString() }

    fun toInet4Address(): Inet4Address = InetAddress.getByAddress(
        byteArrayOf(
            ((value ushr 24) and 0xff).toByte(),
            ((value ushr 16) and 0xff).toByte(),
            ((value ushr 8) and 0xff).toByte(),
            (value and 0xff).toByte(),
        ),
    ) as Inet4Address

    companion object {
        fun parse(text: String): NiuIpv4? {
            val parts = text.trim().split('.')
            if (parts.size != 4) return null
            var value = 0
            for (part in parts) {
                if (part.isEmpty() || part.length > 3 || part.any { it !in '0'..'9' }) return null
                val octet = part.toIntOrNull() ?: return null
                if (octet !in 0..255) return null
                value = (value shl 8) or octet
            }
            return NiuIpv4(value)
        }

        fun of(address: Inet4Address): NiuIpv4 {
            val bytes = address.address
            return NiuIpv4(
                ((bytes[0].toInt() and 0xff) shl 24) or
                    ((bytes[1].toInt() and 0xff) shl 16) or
                    ((bytes[2].toInt() and 0xff) shl 8) or
                    (bytes[3].toInt() and 0xff),
            )
        }
    }
}

private fun niuMask(prefixLength: Int): Int = when {
    prefixLength <= 0 -> 0
    prefixLength >= 32 -> -1
    else -> -1 shl (32 - prefixLength)
}

private fun isLoopback(value: Int) = (value ushr 24) == 127
private fun isLinkLocal(value: Int) = (value ushr 16) == 0xa9fe // 169.254.0.0/16
private fun isMulticast(value: Int) = value ushr 28 == 0xe // 224.0.0.0/4

/**
 * Validates a local Wi-Fi unicast address and an instrument target.
 * Returns null when the target is usable, otherwise a Chinese user-facing reason.
 */
internal fun niuAddressProblem(local: NiuIpv4, remote: NiuIpv4, prefixLength: Int = 24): String? {
    val prefix = prefixLength.takeIf { it in 1..32 } ?: 24
    if (local.value == 0 || isLoopback(local.value) || isLinkLocal(local.value) || isMulticast(local.value)) {
        return "本机 Wi-Fi 地址不是可用的 IPv4 单播地址。"
    }
    if (remote.value == 0) return "仪表 IP 不能为 0.0.0.0。"
    if (isLoopback(remote.value)) return "仪表 IP 不能是本机回环地址。"
    if (isLinkLocal(remote.value)) return "仪表 IP 不能是链路本地地址。"
    if (isMulticast(remote.value)) return "仪表 IP 不能是组播地址。"
    if (remote.value == -1) return "仪表 IP 不能是广播地址。"
    if (remote.value == local.value) return "仪表 IP 不能与本机地址相同。"
    val mask = niuMask(prefix)
    val broadcast = local.value or mask.inv()
    if (remote.value == broadcast) return "仪表 IP 不能是网段广播地址。"
    if ((local.value and mask) != (remote.value and mask)) {
        return "仪表 IP ${remote} 与本机 ${local} 不在同一网段（/$prefix）。"
    }
    return null
}
