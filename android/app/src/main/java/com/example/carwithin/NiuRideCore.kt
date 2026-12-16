package com.example.carwithin

import org.json.JSONArray
import org.json.JSONObject
import java.io.InputStream
import java.io.StringReader
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.util.Locale
import javax.xml.parsers.DocumentBuilderFactory
import org.xml.sax.InputSource

internal data class NiuGeoPoint(val latitude: Double, val longitude: Double) {
    val isValid: Boolean get() = latitude.isFinite() && longitude.isFinite() &&
        latitude in -90.0..90.0 && longitude in -180.0..180.0
}

internal const val NIU_EARTH_RADIUS_M = 6_371_008.8
internal const val NIU_FIX_MAX_AGE_MS = 5_000L
internal const val NIU_FIX_MAX_ACCURACY_M = 50f
internal const val NIU_MAX_IMPLIED_SPEED_MPS = 40.0
internal const val NIU_OFF_ROUTE_METERS = 40.0

internal fun niuDistanceMeters(a: NiuGeoPoint, b: NiuGeoPoint): Double {
    val lat1 = Math.toRadians(a.latitude)
    val lat2 = Math.toRadians(b.latitude)
    val dLat = lat2 - lat1
    val dLon = Math.toRadians(b.longitude - a.longitude)
    val h = kotlin.math.sin(dLat / 2) * kotlin.math.sin(dLat / 2) +
        kotlin.math.cos(lat1) * kotlin.math.cos(lat2) *
        kotlin.math.sin(dLon / 2) * kotlin.math.sin(dLon / 2)
    return 2 * NIU_EARTH_RADIUS_M * kotlin.math.asin(kotlin.math.sqrt(h.coerceIn(0.0, 1.0)))
}

internal fun niuBearingDegrees(a: NiuGeoPoint, b: NiuGeoPoint): Double {
    val lat1 = Math.toRadians(a.latitude)
    val lat2 = Math.toRadians(b.latitude)
    val dLon = Math.toRadians(b.longitude - a.longitude)
    val y = kotlin.math.sin(dLon) * kotlin.math.cos(lat2)
    val x = kotlin.math.cos(lat1) * kotlin.math.sin(lat2) -
        kotlin.math.sin(lat1) * kotlin.math.cos(lat2) * kotlin.math.cos(dLon)
    return (Math.toDegrees(kotlin.math.atan2(y, x)) + 360.0) % 360.0
}

/** Raw LocationManager observation. All values come from a real location update. */
internal data class NiuRawFix(
    val latitude: Double,
    val longitude: Double,
    val accuracyMeters: Float,
    val elapsedRealtimeMs: Long,
    val speedMps: Double?,
    val bearingDeg: Double?,
    val hasSpeed: Boolean,
)

internal data class NiuRideStats(
    val speedKmh: Double? = null,
    val tripMeters: Double = 0.0,
    val elapsedMs: Long = 0L,
    val accuracyMeters: Float? = null,
    val hasRecentFix: Boolean = false,
    val fixAgeMs: Long? = null,
    val position: NiuGeoPoint? = null,
    val pointsTracked: Int = 0,
)

internal fun niuFixIsValid(
    fix: NiuRawFix,
    nowElapsedMs: Long,
    maxAgeMs: Long = NIU_FIX_MAX_AGE_MS,
    maxAccuracyMeters: Float = NIU_FIX_MAX_ACCURACY_M,
): Boolean {
    if (!fix.latitude.isFinite() || !fix.longitude.isFinite()) return false
    if (fix.latitude !in -90.0..90.0 || fix.longitude !in -180.0..180.0) return false
    if (!fix.accuracyMeters.isFinite() || fix.accuracyMeters <= 0f || fix.accuracyMeters > maxAccuracyMeters) return false
    val age = nowElapsedMs - fix.elapsedRealtimeMs
    return age in 0..maxAgeMs
}

/** Accumulates only valid recent fixes; no mock data or fabricated values. */
internal class NiuRideAccumulator {
    private var last: NiuRawFix? = null
    private var startedAtMs = 0L
    private var started = false
    private var distanceMeters = 0.0
    private var derivedSpeedKmh: Double? = null
    private var tracked = 0

    fun reset() {
        last = null
        started = false
        startedAtMs = 0L
        distanceMeters = 0.0
        derivedSpeedKmh = null
        tracked = 0
    }

    fun offer(raw: NiuRawFix, nowElapsedMs: Long): NiuRideStats {
        if (!niuFixIsValid(raw, nowElapsedMs)) return snapshot(nowElapsedMs)
        val previous = last
        if (previous != null) {
            val dt = (raw.elapsedRealtimeMs - previous.elapsedRealtimeMs) / 1000.0
            if (dt in 0.05..15.0) {
                val d = niuDistanceMeters(
                    NiuGeoPoint(previous.latitude, previous.longitude),
                    NiuGeoPoint(raw.latitude, raw.longitude),
                )
                val implied = d / dt
                if (implied <= NIU_MAX_IMPLIED_SPEED_MPS && d.isFinite()) {
                    distanceMeters += d
                    if (implied * 3.6 <= 120.0) derivedSpeedKmh = implied * 3.6
                }
            }
        }
        if (!started) {
            started = true
            startedAtMs = raw.elapsedRealtimeMs
        }
        last = raw
        tracked++
        return snapshot(nowElapsedMs)
    }

    fun snapshot(nowElapsedMs: Long): NiuRideStats {
        val fix = last
        val age = fix?.let { nowElapsedMs - it.elapsedRealtimeMs }
        val recent = fix != null && age != null && age in 0..NIU_FIX_MAX_AGE_MS
        val speed = if (recent && fix != null) {
            if (fix.hasSpeed && fix.speedMps != null && fix.speedMps.isFinite() && fix.speedMps >= 0.0) {
                (fix.speedMps * 3.6).takeIf { it <= 120.0 }
            } else derivedSpeedKmh
        } else null
        return NiuRideStats(
            speedKmh = speed,
            tripMeters = if (started) distanceMeters else 0.0,
            elapsedMs = if (started) (nowElapsedMs - startedAtMs).coerceAtLeast(0L) else 0L,
            accuracyMeters = if (recent) fix?.accuracyMeters else null,
            hasRecentFix = recent,
            fixAgeMs = if (fix != null && age != null && age >= 0) age else null,
            position = if (recent && fix != null) NiuGeoPoint(fix.latitude, fix.longitude) else null,
            pointsTracked = tracked,
        )
    }
}

internal data class NiuRouteStep(
    val instruction: String,
    val startDistanceMeters: Double,
    val endDistanceMeters: Double,
)

internal class NiuRoute(
    val points: List<NiuGeoPoint>,
    val steps: List<NiuRouteStep> = emptyList(),
    val label: String,
    val mapLabel: String,
    val attribution: String,
) {
    val cumulativeMeters: DoubleArray = DoubleArray(points.size).also { values ->
        for (i in 1 until points.size) {
            values[i] = values[i - 1] + niuDistanceMeters(points[i - 1], points[i])
        }
    }
    val totalMeters: Double get() = cumulativeMeters.lastOrNull() ?: 0.0
    val hasTurnInstructions: Boolean get() = steps.any { it.instruction.isNotBlank() }
}

internal data class NiuRouteFollow(
    val matchedPoint: NiuGeoPoint,
    val progressMeters: Double,
    val totalMeters: Double,
    val remainingMeters: Double,
    val offRoute: Boolean,
    val distanceFromRouteMeters: Double,
    val progressFraction: Float,
    val nextInstruction: String?,
    val nextStepRemainingMeters: Double?,
)

internal fun niuFollowRoute(
    route: NiuRoute?,
    position: NiuGeoPoint?,
    offRouteThresholdMeters: Double = NIU_OFF_ROUTE_METERS,
): NiuRouteFollow? {
    if (route == null || position == null || route.points.size < 2) return null
    var bestDistance = Double.MAX_VALUE
    var bestPoint = route.points.first()
    var bestProgress = 0.0
    for (i in 0 until route.points.size - 1) {
        val a = route.points[i]
        val b = route.points[i + 1]
        val latRad = Math.toRadians((a.latitude + b.latitude) / 2.0)
        val mPerDegLat = 111_132.0
        val mPerDegLon = 111_320.0 * kotlin.math.cos(latRad)
        val bx = (b.longitude - a.longitude) * mPerDegLon
        val by = (b.latitude - a.latitude) * mPerDegLat
        val px = (position.longitude - a.longitude) * mPerDegLon
        val py = (position.latitude - a.latitude) * mPerDegLat
        val len2 = bx * bx + by * by
        val t = if (len2 <= 1e-9) 0.0 else ((px * bx + py * by) / len2).coerceIn(0.0, 1.0)
        val dx = px - bx * t
        val dy = py - by * t
        val distance = kotlin.math.sqrt(dx * dx + dy * dy)
        if (distance < bestDistance) {
            bestDistance = distance
            bestPoint = NiuGeoPoint(
                a.latitude + (b.latitude - a.latitude) * t,
                a.longitude + (b.longitude - a.longitude) * t,
            )
            val segment = route.cumulativeMeters[i + 1] - route.cumulativeMeters[i]
            bestProgress = route.cumulativeMeters[i] + segment * t
        }
    }
    val total = route.totalMeters
    val progress = bestProgress.coerceIn(0.0, total)
    val remaining = (total - progress).coerceAtLeast(0.0)
    val nextStep = route.steps.firstOrNull { it.instruction.isNotBlank() && it.endDistanceMeters > progress + 0.5 }
    return NiuRouteFollow(
        matchedPoint = bestPoint,
        progressMeters = progress,
        totalMeters = total,
        remainingMeters = remaining,
        offRoute = bestDistance > offRouteThresholdMeters,
        distanceFromRouteMeters = bestDistance,
        progressFraction = if (total > 0.0) (progress / total).toFloat().coerceIn(0f, 1f) else 0f,
        nextInstruction = nextStep?.instruction,
        nextStepRemainingMeters = nextStep?.let { (it.endDistanceMeters - progress).coerceAtLeast(0.0) },
    )
}

/** Aspect-preserving centered FIT rect in output pixels [left, top, right, bottom]. */
internal fun niuFitRect(sourceWidth: Int, sourceHeight: Int, outputWidth: Int, outputHeight: Int): FloatArray {
    require(sourceWidth > 0 && sourceHeight > 0) { "源尺寸无效" }
    val outW = outputWidth.coerceAtLeast(1).toDouble()
    val outH = outputHeight.coerceAtLeast(1).toDouble()
    val scale = kotlin.math.min(outW / sourceWidth, outH / sourceHeight)
    val drawnW = sourceWidth * scale
    val drawnH = sourceHeight * scale
    val left = (outW - drawnW) / 2.0
    val top = (outH - drawnH) / 2.0
    return floatArrayOf(left.toFloat(), top.toFloat(), (left + drawnW).toFloat(), (top + drawnH).toFloat())
}

// ------------------------------- GPX ---------------------------------

internal const val NIU_GPX_MAX_BYTES = 2 * 1024 * 1024
internal const val NIU_GPX_MAX_POINTS = 20_000

internal object NiuGpx {
    private val XML_DECLARATION_ENCODING = Regex(
        "^\\s*<\\?xml[^>]*encoding\\s*=\\s*[\"']([^\"']+)[\"']",
        RegexOption.IGNORE_CASE,
    )

    private fun decodeStrict(bytes: ByteArray, offset: Int, charset: Charset): String {
        val decoder = charset.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        return try {
            decoder.decode(ByteBuffer.wrap(bytes, offset, bytes.size - offset)).toString()
        } catch (_: Exception) {
            throw IllegalArgumentException("GPX 文本编码无效或不受支持")
        }
    }

    /** Decodes UTF-8/UTF-16 with BOM/declaration checks and returns characters, never raw bytes. */
    internal fun decodeXml(bytes: ByteArray): String {
        require(bytes.size <= NIU_GPX_MAX_BYTES) { "GPX 文件超过 2 MiB 上限" }
        require(bytes.isNotEmpty()) { "GPX 文件为空" }
        val detected: String
        val text: String
        when {
            bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte() -> {
                detected = "UTF-8"
                text = decodeStrict(bytes, 3, Charsets.UTF_8)
            }
            bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte() -> {
                detected = "UTF-16LE"
                text = decodeStrict(bytes, 2, Charset.forName("UTF-16LE"))
            }
            bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte() -> {
                detected = "UTF-16BE"
                text = decodeStrict(bytes, 2, Charset.forName("UTF-16BE"))
            }
            bytes.size >= 4 && bytes[0] == 0x3C.toByte() && bytes[1] == 0x00.toByte() &&
                bytes[2] == 0x3F.toByte() && bytes[3] == 0x00.toByte() -> {
                detected = "UTF-16LE"
                text = decodeStrict(bytes, 0, Charset.forName("UTF-16LE"))
            }
            bytes.size >= 4 && bytes[0] == 0x00.toByte() && bytes[1] == 0x3C.toByte() &&
                bytes[2] == 0x00.toByte() && bytes[3] == 0x3F.toByte() -> {
                detected = "UTF-16BE"
                text = decodeStrict(bytes, 0, Charset.forName("UTF-16BE"))
            }
            else -> {
                detected = "UTF-8"
                text = decodeStrict(bytes, 0, Charsets.UTF_8)
            }
        }
        val markup = text.removePrefix("\uFEFF")
        val declared = XML_DECLARATION_ENCODING.find(markup)?.groupValues?.get(1)?.trim()?.lowercase(Locale.ROOT)
        if (declared != null) {
            val supported = setOf("utf-8", "utf8", "utf-16", "utf-16le", "utf-16be")
            require(declared in supported) { "GPX 仅支持 UTF-8 或 UTF-16 编码" }
            val consistent = when (detected) {
                "UTF-8" -> declared == "utf-8" || declared == "utf8"
                "UTF-16LE" -> declared == "utf-16" || declared == "utf-16le"
                "UTF-16BE" -> declared == "utf-16" || declared == "utf-16be"
                else -> false
            }
            require(consistent) { "GPX 编码声明与内容不一致" }
        }
        return markup
    }

    fun parse(bytes: ByteArray): NiuRoute {
        val markup = decodeXml(bytes)
        require(!markup.contains("<!DOCTYPE", ignoreCase = true) && !markup.contains("<!ENTITY", ignoreCase = true)) {
            "GPX 不允许 DOCTYPE 或实体声明"
        }
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = false
            // Avoid isXIncludeAware/setXIncludeAware: Android throw UnsupportedOperationException on some versions.
            runCatching { isExpandEntityReferences = false }
            runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
            runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
            runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
            runCatching { setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false) }
        }
        val doc = factory.newDocumentBuilder().parse(InputSource(StringReader(markup)))
        val nodes = doc.getElementsByTagName("*")
        val points = ArrayList<NiuGeoPoint>()
        for (i in 0 until nodes.length) {
            val element = nodes.item(i) as? org.w3c.dom.Element ?: continue
            val local = element.tagName.substringAfter(':')
            if (local != "trkpt" && local != "rtept") continue
            val lat = element.getAttribute("lat").trim().toDoubleOrNull() ?: continue
            val lon = element.getAttribute("lon").trim().toDoubleOrNull() ?: continue
            val point = NiuGeoPoint(lat, lon)
            if (!point.isValid) continue
            if (points.lastOrNull() == point) continue
            if (points.size >= NIU_GPX_MAX_POINTS) throw IllegalArgumentException("GPX 轨迹点超过 $NIU_GPX_MAX_POINTS 上限")
            points.add(point)
        }
        require(points.size >= 2) { "GPX 未包含至少两个有效轨迹点" }
        return NiuRoute(
            points = points,
            steps = emptyList(),
            label = "GPX 离线路线（仅路线）",
            mapLabel = "路线模式（无底图）",
            attribution = "轨迹来源：用户选择的 GPX 文件 · 不推断转向提示",
        )
    }
}

// ---------------------------- GCJ-02 / WGS-84 ------------------------

private const val GCJ_A = 6378245.0
private const val GCJ_EE = 0.00669342162296594323

private fun niuOutOfChina(p: NiuGeoPoint): Boolean =
    p.longitude < 72.004 || p.longitude > 137.8347 || p.latitude < 0.8293 || p.latitude > 55.8271

private fun gcjTransformLat(x: Double, y: Double): Double {
    var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * kotlin.math.sqrt(kotlin.math.abs(x))
    ret += (20.0 * kotlin.math.sin(6.0 * x * Math.PI) + 20.0 * kotlin.math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0
    ret += (20.0 * kotlin.math.sin(y * Math.PI) + 40.0 * kotlin.math.sin(y / 3.0 * Math.PI)) * 2.0 / 3.0
    ret += (160.0 * kotlin.math.sin(y / 12.0 * Math.PI) + 320.0 * kotlin.math.sin(y * Math.PI / 30.0)) * 2.0 / 3.0
    return ret
}

private fun gcjTransformLon(x: Double, y: Double): Double {
    var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * kotlin.math.sqrt(kotlin.math.abs(x))
    ret += (20.0 * kotlin.math.sin(6.0 * x * Math.PI) + 20.0 * kotlin.math.sin(2.0 * x * Math.PI)) * 2.0 / 3.0
    ret += (20.0 * kotlin.math.sin(x * Math.PI) + 40.0 * kotlin.math.sin(x / 3.0 * Math.PI)) * 2.0 / 3.0
    ret += (150.0 * kotlin.math.sin(x / 12.0 * Math.PI) + 300.0 * kotlin.math.sin(x / 30.0 * Math.PI)) * 2.0 / 3.0
    return ret
}

internal fun niuWgs84ToGcj02(p: NiuGeoPoint): NiuGeoPoint {
    if (niuOutOfChina(p)) return p
    val dLat0 = gcjTransformLat(p.longitude - 105.0, p.latitude - 35.0)
    val dLon0 = gcjTransformLon(p.longitude - 105.0, p.latitude - 35.0)
    val radLat = p.latitude / 180.0 * Math.PI
    var magic = kotlin.math.sin(radLat)
    magic = 1.0 - GCJ_EE * magic * magic
    val sqrtMagic = kotlin.math.sqrt(magic)
    val dLat = (dLat0 * 180.0) / ((GCJ_A * (1.0 - GCJ_EE)) / (magic * sqrtMagic) * Math.PI)
    val dLon = (dLon0 * 180.0) / (GCJ_A / sqrtMagic * kotlin.math.cos(radLat) * Math.PI)
    return NiuGeoPoint(p.latitude + dLat, p.longitude + dLon)
}

internal fun niuGcj02ToWgs84(p: NiuGeoPoint): NiuGeoPoint {
    if (niuOutOfChina(p)) return p
    var guess = p
    repeat(6) {
        val forward = niuWgs84ToGcj02(guess)
        guess = NiuGeoPoint(
            guess.latitude + (p.latitude - forward.latitude),
            guess.longitude + (p.longitude - forward.longitude),
        )
    }
    return guess
}

// ------------------------------- AMap --------------------------------

internal data class NiuPoi(
    val id: String,
    val name: String,
    val address: String,
    val location: NiuGeoPoint,
)

internal class NiuAmapException(message: String) : Exception(message)

internal object NiuAmap {
    const val HOST = "restapi.amap.com"
    const val ATTRIBUTION = "路线示意（无底图） · 路线数据来源：高德地图 Web 服务"
    private const val MAX_RESPONSE_BYTES = 1_048_576

    private fun enc(value: String): String = URLEncoder.encode(value, "UTF-8")

    fun poiSearchUrl(keywords: String, city: String?, key: String): String {
        require(key.trim().isNotEmpty()) { "请填写高德 Web 服务 Key" }
        require(keywords.trim().isNotEmpty()) { "请输入目的地关键词" }
        val params = buildString {
            append("key=").append(enc(key.trim()))
            append("&keywords=").append(enc(keywords.trim()))
            if (!city.isNullOrBlank()) append("&city=").append(enc(city.trim()))
            append("&offset=10&page=1&extensions=base")
        }
        return "https://$HOST/v3/place/text?$params"
    }

    fun bicyclingUrl(key: String, originWgs84: NiuGeoPoint, destinationWgs84: NiuGeoPoint): String {
        require(key.trim().isNotEmpty()) { "请填写高德 Web 服务 Key" }
        require(originWgs84.isValid && destinationWgs84.isValid) { "坐标无效" }
        val origin = niuWgs84ToGcj02(originWgs84)
        val destination = niuWgs84ToGcj02(destinationWgs84)
        val originText = String.format(Locale.US, "%.6f,%.6f", origin.longitude, origin.latitude)
        val destText = String.format(Locale.US, "%.6f,%.6f", destination.longitude, destination.latitude)
        val params = buildString {
            append("key=").append(enc(key.trim()))
            append("&origin=").append(enc(originText))
            append("&destination=").append(enc(destText))
            append("&show_fields=polyline,cost,navi")
            append("&strategy=0")
        }
        return "https://$HOST/v5/direction/bicycling?$params"
    }

    private fun openConnection(context: android.content.Context, urlText: String): HttpURLConnection {
        val url = URL(urlText)
        if (url.protocol != "https" || !url.host.equals(HOST, ignoreCase = true) || (url.port != -1 && url.port != 443)) {
            throw NiuAmapException("拒绝向非高德地址发送请求")
        }
        val cm = context.getSystemService(android.net.ConnectivityManager::class.java)
            ?: throw NiuAmapException("系统网络服务不可用")
        val network = cm.activeNetwork ?: throw NiuAmapException("当前没有可用互联网连接；仪表 Wi‑Fi 通常无外网，请先切回联网网络完成规划")
        val caps = cm.getNetworkCapabilities(network)
        if (caps == null || !caps.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET) ||
            !caps.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
            throw NiuAmapException("当前网络未通过互联网校验（仪表 Wi‑Fi 通常无外网）；请先切回联网网络完成规划")
        }
        val connection = network.openConnection(url) as? HttpURLConnection
            ?: throw NiuAmapException("无法建立 HTTPS 连接")
        connection.instanceFollowRedirects = false
        connection.connectTimeout = 8_000
        connection.readTimeout = 8_000
        connection.requestMethod = "GET"
        connection.setRequestProperty("Accept", "application/json")
        return connection
    }

    private fun getJson(context: android.content.Context, url: String): String {
        val connection = try {
            openConnection(context, url)
        } catch (error: NiuAmapException) {
            throw error
        } catch (_: Exception) {
            throw NiuAmapException("无法准备高德 HTTPS 请求，请检查网络设置")
        }
        try {
            val code = try {
                connection.responseCode
            } catch (_: Exception) {
                throw NiuAmapException("高德服务连接失败或超时，请检查互联网连接")
            }
            if (code in 300..399) throw NiuAmapException("高德服务返回重定向，已拒绝以保护 Key")
            val stream = try {
                if (code in 200..299) connection.inputStream else connection.errorStream
            } catch (_: Exception) {
                throw NiuAmapException("读取高德服务响应失败")
            }
            if (code !in 200..299) throw NiuAmapException("高德服务请求失败（HTTP $code）")
            return readBounded(stream ?: throw NiuAmapException("高德服务无响应"), MAX_RESPONSE_BYTES)
        } catch (error: NiuAmapException) {
            throw error
        } catch (_: Exception) {
            throw NiuAmapException("高德请求失败，请稍后重试")
        } finally {
            connection.disconnect()
        }
    }

    fun search(context: android.content.Context, key: String, keywords: String, city: String?, consent: Boolean): List<NiuPoi> {
        if (!consent) throw NiuAmapException("未同意向高德发送搜索词与位置")
        val json = getJson(context, poiSearchUrl(keywords, city, key))
        return parsePoiSearch(json)
    }

    fun planBicycling(
        context: android.content.Context,
        key: String,
        origin: NiuGeoPoint,
        destination: NiuGeoPoint,
        consent: Boolean,
    ): NiuRoute {
        if (!consent) throw NiuAmapException("未同意向高德发送当前位置与目的地")
        val json = getJson(context, bicyclingUrl(key, origin, destination))
        return parseBicycling(json)
    }

    fun readBounded(stream: InputStream, maxBytes: Int): String {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8_192)
        var total = 0
        stream.use { input ->
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                total += read
                if (total > maxBytes) throw NiuAmapException("响应过大，已停止读取")
                out.write(buffer, 0, read)
            }
        }
        return out.toString("UTF-8")
    }

    fun parsePoiSearch(json: String): List<NiuPoi> {
        val root = JSONObject(json)
        if (root.optString("status") != "1") {
            val info = root.optString("info").takeIf { it.isNotBlank() } ?: "状态异常"
            throw NiuAmapException("高德搜索失败：$info")
        }
        val array = root.optJSONArray("pois") ?: return emptyList()
        val result = ArrayList<NiuPoi>()
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val location = parseLonLat(item.optString("location")) ?: continue
            result.add(NiuPoi(
                id = item.optString("id"),
                name = item.optString("name").ifBlank { "未命名地点" },
                address = item.optString("address").takeIf { it != "[]" }.orEmpty(),
                location = location,
            ))
        }
        return result
    }

    private fun parseLonLat(text: String): NiuGeoPoint? {
        val parts = text.split(',')
        if (parts.size != 2) return null
        val lon = parts[0].trim().toDoubleOrNull() ?: return null
        val lat = parts[1].trim().toDoubleOrNull() ?: return null
        val gcj = NiuGeoPoint(lat, lon)
        if (!gcj.isValid) return null
        return niuGcj02ToWgs84(gcj)
    }

    private fun polylinePoints(value: Any?): List<NiuGeoPoint> {
        val texts = ArrayList<String>()
        when (value) {
            is String -> texts.add(value)
            is JSONArray -> for (i in 0 until value.length()) {
                val item = value.opt(i)
                if (item is String) texts.add(item)
                else if (item is JSONArray && item.length() >= 2) {
                    val lon = item.optDouble(0, Double.NaN)
                    val lat = item.optDouble(1, Double.NaN)
                    if (lon.isFinite() && lat.isFinite()) texts.add("$lon,$lat")
                }
            }
        }
        val points = ArrayList<NiuGeoPoint>()
        for (text in texts) {
            for (segment in text.split(';')) {
                val point = parseLonLat(segment) ?: continue
                if (points.lastOrNull() != point) points.add(point)
            }
        }
        return points
    }

    fun parseBicycling(json: String): NiuRoute {
        val root = JSONObject(json)
        if (root.optString("status") != "1") {
            val info = root.optString("info").takeIf { it.isNotBlank() } ?: "状态异常"
            throw NiuAmapException("高德骑行规划失败：$info")
        }
        val routeObj = root.optJSONObject("route") ?: throw NiuAmapException("高德响应缺少 route")
        val paths = routeObj.optJSONArray("paths") ?: throw NiuAmapException("高德响应缺少 paths")
        val path = paths.optJSONObject(0) ?: throw NiuAmapException("未找到可用骑行路线")
        val stepsJson = path.optJSONArray("steps") ?: JSONArray()
        val points = ArrayList<NiuGeoPoint>()
        val steps = ArrayList<NiuRouteStep>()
        var distanceAlong = 0.0
        for (i in 0 until stepsJson.length()) {
            val step = stepsJson.optJSONObject(i) ?: continue
            val stepPoints = polylinePoints(step.opt("polyline"))
            if (stepPoints.isEmpty()) continue
            val startDistance = if (points.isEmpty()) 0.0 else distanceAlong
            for (p in stepPoints) {
                if (points.lastOrNull() != p) {
                    points.lastOrNull()?.let { distanceAlong += niuDistanceMeters(it, p) }
                    points.add(p)
                }
            }
            val instruction = step.optString("instruction").trim().ifBlank {
                step.optJSONObject("navi")?.optString("assistant_action")?.trim().orEmpty()
                    .ifBlank { step.optJSONObject("navi")?.optString("action")?.trim().orEmpty() }
            }
            if (instruction.isNotBlank()) {
                steps.add(NiuRouteStep(instruction, startDistance, distanceAlong))
            }
        }
        if (points.size < 2) throw NiuAmapException("高德未返回可用的骑行路线几何")
        return NiuRoute(
            points = points,
            steps = steps,
            label = "高德骑行路线",
            mapLabel = "路线示意（无底图）",
            attribution = ATTRIBUTION,
        )
    }
}

internal fun niuReadBoundedBytes(input: InputStream, maxBytes: Int): ByteArray {
    val out = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(8_192)
    var total = 0
    input.use { stream ->
        while (true) {
            val read = stream.read(buffer)
            if (read < 0) break
            total += read
            if (total > maxBytes) throw IllegalArgumentException("文件超过 $maxBytes 字节上限")
            out.write(buffer, 0, read)
        }
    }
    return out.toByteArray()
}
