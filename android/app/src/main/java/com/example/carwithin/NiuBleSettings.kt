package com.example.carwithin

import android.content.Context

/**
 * Independent, persisted NIU Bluetooth settings. Connection changes apply to the next
 * scan/connect; image and transport values only affect the offline preview.
 */
internal data class NiuBleSettings(
    val scanSeconds: Int = 12,
    val connectTimeoutSeconds: Int = 12,
    val discoveryTimeoutSeconds: Int = 8,
    val maxDevices: Int = 40,
    val imageWidth: Int = 345,
    val imageHeight: Int = 255,
    val firstQuality: Int = 50,
    val subsequentQuality: Int = 70,
    val minImageBytes: Int = 2048,
    val slowIntervalMs: Int = 2000,
    val fastIntervalMs: Int = 3000,
    val busyTimeoutMs: Int = 4000,
    val protocolVersion: Int = 0,
    val mtu: Int = 100,
    val payloadLimit: Int = 0,
    val ackGroupSize: Int = 30,
) {
    fun validationMessage(): String? =
        NiuBleField.entries.firstNotNullOfOrNull { field ->
            val value = field.read(this)
            if (field.accepts(value)) null else field.errorMessage()
        }

    /** Per-field fallback; no valid stored value can break a scan or the preview. */
    fun sanitized(): NiuBleSettings {
        var result = this
        for (field in NiuBleField.entries) {
            val value = field.read(result)
            if (!field.accepts(value)) result = field.with(result, field.defaultValue)
        }
        return result
    }

    fun effectiveProtocolVersion(detectedVersion: Int?): Int =
        if (protocolVersion != 0) protocolVersion
        else detectedVersion ?: NiuBleExampleProtocolVersion

    /** Manual payload limit is never rewritten; effective budget is the smaller value. */
    fun effectivePayloadBudget(detectedVersion: Int?): Int {
        val calculated = niuBlePayloadBudget(mtu, effectiveProtocolVersion(detectedVersion))
        return if (payloadLimit > 0) minOf(payloadLimit, calculated) else calculated
    }

    fun imageSummary(
        jpeg: ByteArray,
        quality: Int,
        detectedVersion: Int?,
        localProfileVersion: Int? = null,
    ): NiuBleImageSummary = niuBleImageSummary(
        jpeg = jpeg,
        quality = quality,
        mtu = mtu,
        protocolVersion = niuBlePreviewVersion(this, detectedVersion, localProfileVersion).version,
        width = imageWidth,
        height = imageHeight,
        minBytes = minImageBytes,
        manualPayloadLimit = payloadLimit,
        ackGroupSize = ackGroupSize,
    )

    fun intervalMillis(speedKmh: Double?): Long =
        niuBleImageIntervalMillis(speedKmh, slowIntervalMs.toLong(), fastIntervalMs.toLong())
}

/**
 * One editable numeric option. [range] and [allowed] are mutually exclusive; the
 * protocol version uses the explicit auto/10/20/21 set.
 */
internal enum class NiuBleField(
    val label: String,
    val unit: String,
    val range: IntRange?,
    val allowed: Set<Int>?,
    val defaultValue: Int,
) {
    SCAN_SECONDS("扫描时长", "秒", 3..60, null, 12),
    CONNECT_TIMEOUT_SECONDS("连接超时", "秒", 3..60, null, 12),
    DISCOVERY_TIMEOUT_SECONDS("服务发现超时", "秒", 3..60, null, 8),
    MAX_DEVICES("最多显示设备", "台", 5..100, null, 40),
    IMAGE_WIDTH("导航图片宽度", "px", 64..1024, null, 345),
    IMAGE_HEIGHT("导航图片高度", "px", 64..1024, null, 255),
    FIRST_QUALITY("首帧 JPEG 质量", "", 1..100, null, 50),
    SUBSEQUENT_QUALITY("后续 JPEG 质量", "", 1..100, null, 70),
    MIN_IMAGE_BYTES("最小图片长度", "字节", 0..65535, null, 2048),
    SLOW_INTERVAL_MS("低速刷新间隔", "ms", 100..60000, null, 2000),
    FAST_INTERVAL_MS("高速刷新间隔", "ms", 100..60000, null, 3000),
    BUSY_TIMEOUT_MS("忙碌超时", "ms", 100..60000, null, 4000),
    PROTOCOL_VERSION("协议版本", "", null, setOf(0, 10, 20, 21), 0),
    MTU("MTU", "字节", 23..517, null, 100),
    PAYLOAD_LIMIT("分片有效载荷上限", "字节", 0..506, null, 0),
    ACK_GROUP_SIZE("每组确认片数", "片", 1..255, null, 30),
    ;

    val key: String get() = name.lowercase()

    fun accepts(value: Int): Boolean =
        if (allowed != null) allowed.contains(value) else range!!.contains(value)

    fun errorMessage(): String =
        if (allowed != null) "可选：0（自动）、10、20、21"
        else "范围 ${range!!.first}–${range!!.last}${if (unit.isBlank()) "" else " $unit"}"

    fun read(settings: NiuBleSettings): Int = when (this) {
        SCAN_SECONDS -> settings.scanSeconds
        CONNECT_TIMEOUT_SECONDS -> settings.connectTimeoutSeconds
        DISCOVERY_TIMEOUT_SECONDS -> settings.discoveryTimeoutSeconds
        MAX_DEVICES -> settings.maxDevices
        IMAGE_WIDTH -> settings.imageWidth
        IMAGE_HEIGHT -> settings.imageHeight
        FIRST_QUALITY -> settings.firstQuality
        SUBSEQUENT_QUALITY -> settings.subsequentQuality
        MIN_IMAGE_BYTES -> settings.minImageBytes
        SLOW_INTERVAL_MS -> settings.slowIntervalMs
        FAST_INTERVAL_MS -> settings.fastIntervalMs
        BUSY_TIMEOUT_MS -> settings.busyTimeoutMs
        PROTOCOL_VERSION -> settings.protocolVersion
        MTU -> settings.mtu
        PAYLOAD_LIMIT -> settings.payloadLimit
        ACK_GROUP_SIZE -> settings.ackGroupSize
    }

    fun with(settings: NiuBleSettings, value: Int): NiuBleSettings = when (this) {
        SCAN_SECONDS -> settings.copy(scanSeconds = value)
        CONNECT_TIMEOUT_SECONDS -> settings.copy(connectTimeoutSeconds = value)
        DISCOVERY_TIMEOUT_SECONDS -> settings.copy(discoveryTimeoutSeconds = value)
        MAX_DEVICES -> settings.copy(maxDevices = value)
        IMAGE_WIDTH -> settings.copy(imageWidth = value)
        IMAGE_HEIGHT -> settings.copy(imageHeight = value)
        FIRST_QUALITY -> settings.copy(firstQuality = value)
        SUBSEQUENT_QUALITY -> settings.copy(subsequentQuality = value)
        MIN_IMAGE_BYTES -> settings.copy(minImageBytes = value)
        SLOW_INTERVAL_MS -> settings.copy(slowIntervalMs = value)
        FAST_INTERVAL_MS -> settings.copy(fastIntervalMs = value)
        BUSY_TIMEOUT_MS -> settings.copy(busyTimeoutMs = value)
        PROTOCOL_VERSION -> settings.copy(protocolVersion = value)
        MTU -> settings.copy(mtu = value)
        PAYLOAD_LIMIT -> settings.copy(payloadLimit = value)
        ACK_GROUP_SIZE -> settings.copy(ackGroupSize = value)
    }
}

internal data class NiuBleParseResult(
    val settings: NiuBleSettings?,
    val errors: Map<NiuBleField, String>,
)

internal fun niuBleFieldValues(settings: NiuBleSettings): Map<NiuBleField, String> =
    NiuBleField.entries.associateWith { it.read(settings).toString() }

internal fun niuBleParseSettings(values: Map<NiuBleField, String>): NiuBleParseResult {
    var settings = NiuBleSettings()
    val errors = linkedMapOf<NiuBleField, String>()
    for (field in NiuBleField.entries) {
        val raw = values[field] ?: field.defaultValue.toString()
        val parsed = raw.trim().toIntOrNull()
        when {
            parsed == null -> errors[field] = "请输入整数"
            !field.accepts(parsed) -> errors[field] = field.errorMessage()
            else -> settings = field.with(settings, parsed)
        }
    }
    return NiuBleParseResult(if (errors.isEmpty()) settings else null, errors)
}

internal object NiuBleSettingsCodec {
    fun encode(settings: NiuBleSettings): Map<String, Int> =
        NiuBleField.entries.associate { it.key to it.read(settings) }

    fun decode(values: Map<String, Int?>): NiuBleSettings {
        var settings = NiuBleSettings()
        for (field in NiuBleField.entries) {
            val stored = values[field.key]
            val value = stored?.takeIf(field::accepts) ?: field.defaultValue
            settings = field.with(settings, value)
        }
        return settings
    }
}

internal object NiuBleSettingsStore {
    private const val PREFERENCES = "niu_ble_settings"

    fun load(context: Context): NiuBleSettings {
        val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        val values = NiuBleField.entries.associate { field ->
            field.key to runCatching {
                if (preferences.contains(field.key)) {
                    preferences.getInt(field.key, field.defaultValue)
                } else {
                    null
                }
            }.getOrNull()
        }
        return NiuBleSettingsCodec.decode(values)
    }

    fun save(context: Context, settings: NiuBleSettings) {
        val preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
        val safe = settings.sanitized()
        val editor = preferences.edit()
        for (field in NiuBleField.entries) editor.putInt(field.key, field.read(safe))
        editor.apply()
    }
}
