package com.example.carwithin

import android.content.SharedPreferences
import org.json.JSONObject

/**
 * 实测参数快照：只保存发送参数，按车型（Wi-Fi 另外按连接方式）隔离。
 * 绝不包含 IP、SSID、密码、设备标识或凭据；版本/车型/字段边界任一不符即拒绝。
 */
internal data class NiuWifiProfileSnapshot(
    val width: Int,
    val height: Int,
    val fps: Int,
    val autoBitrate: Boolean,
    val fixedMbps: Int,
    val quality: NiuQuality,
    val gopSeconds: Int,
    val fragmentedWrite: Boolean,
    val fragmentDelayMs: Int,
    val autoRefreshMs: Int,
    val refreshAfterMotion: Boolean,
    val checksum: Boolean,
    val spsLevel: Int,
    val packetFormat: NiuPacketFormat,
    val strictNavigation: Boolean,
    val heartbeatEnabled: Boolean,
    val heartbeatIntervalSeconds: Int,
    val heartbeatTimeoutSeconds: Int,
    val replyLogging: Boolean,
    val sourceFrameRate: NiuSourceFrameRate,
    val aspectCompensation: NiuAspectCompensation = NiuAspectCompensation.NONE,
    /** Independent Android NIO idle compatibility option; legacy snapshots decode as off. */
    val idleHeartbeatEnabled: Boolean = false,
    /** NX direct startup strategy; legacy snapshots decode as compatible. */
    val nxStartupStrategy: NiuNxStartupStrategy = NiuNxStartupStrategy.COMPATIBLE,
)

internal object NiuProfileSnapshotCodec {
    private const val VERSION = 1
    private const val PREFS = "niu_measured_profiles"

    fun prefs(context: android.content.Context): SharedPreferences =
        context.getSharedPreferences(PREFS, android.content.Context.MODE_PRIVATE)

    fun keyWifi(model: InstrumentModel, mode: NiuConnectionMode): String =
        "wifi_v${VERSION}_${model.name}_${mode.name}"

    fun snapshot(settings: NiuSettings) = NiuWifiProfileSnapshot(
        width = settings.width,
        height = settings.height,
        fps = settings.fps,
        autoBitrate = settings.autoBitrate,
        fixedMbps = settings.fixedMbps,
        quality = settings.quality,
        gopSeconds = settings.gopSeconds,
        fragmentedWrite = settings.fragmentedWrite,
        fragmentDelayMs = settings.fragmentDelayMs,
        autoRefreshMs = settings.autoRefreshMs,
        refreshAfterMotion = settings.refreshAfterMotion,
        checksum = settings.checksum,
        spsLevel = settings.spsLevel,
        packetFormat = settings.packetFormat,
        strictNavigation = settings.strictNavigation,
        heartbeatEnabled = settings.heartbeatEnabled,
        heartbeatIntervalSeconds = settings.heartbeatIntervalSeconds,
        heartbeatTimeoutSeconds = settings.heartbeatTimeoutSeconds,
        replyLogging = settings.replyLogging,
        sourceFrameRate = settings.sourceFrameRate,
        aspectCompensation = settings.aspectCompensation,
        idleHeartbeatEnabled = settings.idleHeartbeatEnabled,
        nxStartupStrategy = settings.nxStartupStrategy,
    )

    fun encodeWifi(snapshot: NiuWifiProfileSnapshot, model: InstrumentModel, mode: NiuConnectionMode): String? {
        if (!validWifi(snapshot)) return null
        return JSONObject().apply {
            put("v", VERSION)
            put("kind", "wifi")
            put("model", model.name)
            put("mode", mode.name)
            put("w", snapshot.width)
            put("h", snapshot.height)
            put("fps", snapshot.fps)
            put("auto", snapshot.autoBitrate)
            put("mbps", snapshot.fixedMbps)
            put("quality", snapshot.quality.name)
            put("gop", snapshot.gopSeconds)
            put("frag", snapshot.fragmentedWrite)
            put("delay", snapshot.fragmentDelayMs)
            put("refresh", snapshot.autoRefreshMs)
            put("motion", snapshot.refreshAfterMotion)
            put("checksum", snapshot.checksum)
            put("level", snapshot.spsLevel)
            put("format", snapshot.packetFormat.name)
            put("strict", snapshot.strictNavigation)
            put("beat", snapshot.heartbeatEnabled)
            put("beatInt", snapshot.heartbeatIntervalSeconds)
            put("beatTimeout", snapshot.heartbeatTimeoutSeconds)
            put("idleBeat", snapshot.idleHeartbeatEnabled)
            put("replyLog", snapshot.replyLogging)
            put("source", snapshot.sourceFrameRate.name)
            put("aspect", snapshot.aspectCompensation.enabled)
            put("aspectH", snapshot.aspectCompensation.horizontalPercent)
            put("aspectV", snapshot.aspectCompensation.verticalPercent)
            put("nxStartup", snapshot.nxStartupStrategy.name)
        }.toString()
    }

    fun decodeWifi(
        raw: String?,
        model: InstrumentModel,
        mode: NiuConnectionMode,
    ): NiuWifiProfileSnapshot? {
        if (raw.isNullOrBlank()) return null
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        if (int(json, "v") != VERSION || string(json, "kind") != "wifi") return null
        if (string(json, "model") != model.name || string(json, "mode") != mode.name) return null
        val width = int(json, "w") ?: return null
        val height = int(json, "h") ?: return null
        val aspectDefaults = NiuAspectCompensation.defaultFor(model, width, height)
        val aspectEnabled = if (json.has("aspect")) {
            bool(json, "aspect") ?: return null
        } else aspectDefaults.enabled
        val aspectHorizontal = if (json.has("aspectH")) {
            int(json, "aspectH") ?: return null
        } else aspectDefaults.horizontalPercent
        val aspectVertical = if (json.has("aspectV")) {
            int(json, "aspectV") ?: return null
        } else aspectDefaults.verticalPercent
        val snapshot = NiuWifiProfileSnapshot(
            width = width,
            height = height,
            fps = int(json, "fps") ?: return null,
            autoBitrate = bool(json, "auto") ?: return null,
            fixedMbps = int(json, "mbps") ?: return null,
            quality = enumValue<NiuQuality>(string(json, "quality")) ?: return null,
            gopSeconds = int(json, "gop") ?: return null,
            fragmentedWrite = bool(json, "frag") ?: return null,
            fragmentDelayMs = int(json, "delay") ?: return null,
            autoRefreshMs = int(json, "refresh") ?: return null,
            refreshAfterMotion = bool(json, "motion") ?: return null,
            checksum = bool(json, "checksum") ?: return null,
            spsLevel = int(json, "level") ?: return null,
            packetFormat = enumValue<NiuPacketFormat>(string(json, "format")) ?: return null,
            strictNavigation = bool(json, "strict") ?: return null,
            heartbeatEnabled = bool(json, "beat") ?: return null,
            heartbeatIntervalSeconds = int(json, "beatInt") ?: return null,
            heartbeatTimeoutSeconds = int(json, "beatTimeout") ?: return null,
            replyLogging = bool(json, "replyLog") ?: return null,
            sourceFrameRate = enumValue<NiuSourceFrameRate>(string(json, "source")) ?: return null,
            aspectCompensation = NiuAspectCompensation(
                enabled = aspectEnabled,
                horizontalPercent = aspectHorizontal,
                verticalPercent = aspectVertical,
            ),
            idleHeartbeatEnabled = if (json.has("idleBeat")) bool(json, "idleBeat") ?: return null else false,
            nxStartupStrategy = if (json.has("nxStartup")) {
                enumValue<NiuNxStartupStrategy>(string(json, "nxStartup")) ?: return null
            } else NiuNxStartupStrategy.COMPATIBLE,
        )
        return snapshot.takeIf(::validWifi)
    }

    fun validWifi(s: NiuWifiProfileSnapshot): Boolean {
        if (!NiuResolutionRules.valid(s.width, s.height)) return false
        return s.fps in niuFrameRateOptions &&
            s.fixedMbps in niuFixedBitrateMbps &&
            s.gopSeconds in niuGopSeconds &&
            s.fragmentDelayMs in niuFragmentDelays &&
            s.autoRefreshMs in niuAutoRefreshOptions &&
            s.spsLevel in niuSpsLevels &&
            s.heartbeatIntervalSeconds in niuHeartbeatIntervals &&
            s.heartbeatTimeoutSeconds in niuHeartbeatTimeouts &&
            s.aspectCompensation.horizontalPercent in NIU_ASPECT_MIN_PERCENT..NIU_ASPECT_MAX_PERCENT &&
            s.aspectCompensation.verticalPercent in NIU_ASPECT_MIN_PERCENT..NIU_ASPECT_MAX_PERCENT
    }

    /** 恢复视频发送参数，保留当前网络、连接方式、车型身份与滚轮设置。 */
    fun applyWifi(snapshot: NiuWifiProfileSnapshot, base: NiuSettings): NiuSettings? {
        if (!validWifi(snapshot)) return null
        return base.copy(
            width = snapshot.width,
            height = snapshot.height,
            preset = if (base.width == snapshot.width && base.height == snapshot.height) base.preset else NiuPresetKind.CUSTOM,
            fps = snapshot.fps,
            autoBitrate = snapshot.autoBitrate,
            fixedMbps = snapshot.fixedMbps,
            quality = snapshot.quality,
            gopSeconds = snapshot.gopSeconds,
            fragmentedWrite = snapshot.fragmentedWrite,
            fragmentDelayMs = snapshot.fragmentDelayMs,
            autoRefreshMs = snapshot.autoRefreshMs,
            refreshAfterMotion = snapshot.refreshAfterMotion,
            checksum = snapshot.checksum,
            spsLevel = snapshot.spsLevel,
            packetFormat = snapshot.packetFormat,
            strictNavigation = snapshot.strictNavigation,
            heartbeatEnabled = snapshot.heartbeatEnabled,
            heartbeatIntervalSeconds = snapshot.heartbeatIntervalSeconds,
            heartbeatTimeoutSeconds = snapshot.heartbeatTimeoutSeconds,
            replyLogging = snapshot.replyLogging,
            sourceFrameRate = snapshot.sourceFrameRate,
            aspectCompensation = snapshot.aspectCompensation,
            idleHeartbeatEnabled = snapshot.idleHeartbeatEnabled,
            nxStartupStrategy = if (base.nxPro2026) snapshot.nxStartupStrategy else base.nxStartupStrategy,
        )
    }


    fun saveWifi(prefs: SharedPreferences, model: InstrumentModel, mode: NiuConnectionMode, snapshot: NiuWifiProfileSnapshot): Boolean {
        val raw = encodeWifi(snapshot, model, mode) ?: return false
        prefs.edit().putString(keyWifi(model, mode), raw).apply()
        return true
    }

    fun loadWifi(prefs: SharedPreferences, model: InstrumentModel, mode: NiuConnectionMode): NiuWifiProfileSnapshot? =
        decodeWifi(prefs.getString(keyWifi(model, mode), null), model, mode)

    fun clearWifi(prefs: SharedPreferences, model: InstrumentModel, mode: NiuConnectionMode) {
        prefs.edit().remove(keyWifi(model, mode)).apply()
    }


    fun keyPhoto(model: NiuPhotoModel): String = "photo_v${VERSION}_${model.name}"

    fun encodePhoto(options: NiuPhotoOptions): String? {
        if (NiuPhotoField.entries.any { field -> options.values[field]?.let { it !in field.range } == true }) return null
        val values = JSONObject()
        for (field in NiuPhotoField.entries) values.put(field.name, options[field])
        return JSONObject().apply {
            put("v", VERSION)
            put("kind", "photo")
            put("model", options.model.name)
            put("fields", values)
            put("skipSame", options.skipSame)
            put("adaptive", options.adaptive)
            put("adaptiveTransfer", options.adaptiveTransfer)
            put("autoReconnect", options.autoReconnect)
        }.toString()
    }

    fun decodePhoto(raw: String?, model: NiuPhotoModel): NiuPhotoOptions? {
        if (raw.isNullOrBlank()) return null
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        if (int(json, "v") != VERSION || string(json, "kind") != "photo") return null
        if (string(json, "model") != model.name) return null
        val fields = json.opt("fields") as? JSONObject ?: return null
        if (fields.length() != NiuPhotoField.entries.size) return null
        val values = mutableMapOf<NiuPhotoField, Int>()
        for (field in NiuPhotoField.entries) {
            if (!fields.has(field.name)) return null
            val value = strictInt(fields.opt(field.name)) ?: return null
            if (value !in field.range) return null
            values[field] = value
        }
        // Legacy snapshots written before the adaptive/reconnect switches existed stay readable
        // with those optional switches off; a present but wrong-typed value still fails closed.
        return NiuPhotoOptions(
            model = model,
            values = values,
            skipSame = bool(json, "skipSame") ?: return null,
            adaptive = optionalBool(json, "adaptive", false) ?: return null,
            adaptiveTransfer = optionalBool(json, "adaptiveTransfer", false) ?: return null,
            autoReconnect = optionalBool(json, "autoReconnect", false) ?: return null,
        )
    }

    private fun optionalBool(json: JSONObject, key: String, fallback: Boolean): Boolean? =
        if (!json.has(key)) fallback else json.opt(key) as? Boolean

    fun savePhoto(prefs: SharedPreferences, model: NiuPhotoModel, options: NiuPhotoOptions): Boolean {
        val raw = encodePhoto(options.copy(model = model)) ?: return false
        prefs.edit().putString(keyPhoto(model), raw).apply()
        return true
    }

    fun loadPhoto(prefs: SharedPreferences, model: NiuPhotoModel): NiuPhotoOptions? =
        decodePhoto(prefs.getString(keyPhoto(model), null), model)

    fun clearPhoto(prefs: SharedPreferences, model: NiuPhotoModel) {
        prefs.edit().remove(keyPhoto(model)).apply()
    }

    private fun int(json: JSONObject, key: String): Int? {
        if (!json.has(key)) return null
        return strictInt(json.opt(key))
    }

    private fun strictInt(value: Any?): Int? = when (value) {
        is Int -> value
        is Long -> if (value in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong()) value.toInt() else null
        else -> null
    }

    private fun bool(json: JSONObject, key: String): Boolean? {
        if (!json.has(key)) return null
        return json.opt(key) as? Boolean
    }

    private fun string(json: JSONObject, key: String): String? {
        if (!json.has(key)) return null
        return json.opt(key) as? String
    }

    private inline fun <reified T : Enum<T>> enumValue(raw: String?): T? =
        enumValues<T>().firstOrNull { it.name == raw }
}
