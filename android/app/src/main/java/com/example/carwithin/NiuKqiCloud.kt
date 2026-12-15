package com.example.carwithin

import org.json.JSONObject
import java.io.BufferedReader
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest

/**
 * Read-only NIU cloud calls needed to obtain a vehicle's BLE credentials.
 *
 * Ported from the MIT-licensed `BaesTheorem/niu-kqi` project (`niu_cloud.py`).
 * Login sends `md5(password)` and then reads `v5/ble/bleinfo?sn=` (bound
 * vehicles) or `v5/device/bluetooth_secret?mac=` (kick scooters). Every reply
 * is `{status, desc, data}`; `status != 0` is an error.
 *
 * Design rules kept from the reference implementation:
 *  - only the account owner's own vehicle is queried;
 *  - the plaintext password is never stored; the caller keeps it in memory only;
 *  - credential material never appears in logs, exceptions or UI strings.
 */
internal enum class NiuKqiRegion(val accountHost: String, val apiHost: String) {
    OVERSEAS("https://account-fk.niu.com/", "https://app-api-fk.niu.com/"),
    DOMESTIC("https://account.niu.com/", "https://app-api.niu.com/"),
}

internal data class NiuKqiCloudSession(
    val token: String,
    val region: NiuKqiRegion,
    val appId: String,
)

/** 账号绑定的一辆车，用于在未填 SN 时自动选择。 */
internal data class NiuKqiBoundVehicle(
    val sn: String,
    val name: String,
    val model: String,
) {
    val displayName: String get() = if (model.isBlank() || name == model) name else "$name · $model"
    val selectionLabel: String get() = "$displayName · SN …" + if (sn.length > 4) sn.takeLast(4) else "****"
}

internal object NiuKqiCloud {
    private const val USER_AGENT =
        "manager/5.12.2 (android; Pixel 8 14);lang=zh-CN;clientIdentifier=Overseas;timezone=Asia/Shanghai"
    private const val TIMEOUT_MILLIS = 15_000
    private val APP_IDS = listOf("niu_8xt1afu6", "niu_ktdrr960")

    /** Login sends `md5(password)`; callers must clear the plaintext afterwards. */
    fun passwordHash(password: String): String =
        MessageDigest.getInstance("MD5")
            .digest(password.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 0xFF) }

    fun login(
        account: String,
        password: String,
        region: NiuKqiRegion,
        appId: String? = null,
    ): Result<NiuKqiCloudSession> {
        if (account.isBlank() || password.isEmpty()) {
            return Result.failure(NiuKqiCloudError("账号或密码为空"))
        }
        val hash = passwordHash(password)
        var lastError: NiuKqiCloudError? = null
        for (candidate in (appId?.let { listOf(it) } ?: APP_IDS)) {
            try {
                val form = linkedMapOf(
                    "account" to account,
                    "password" to hash,
                    "grant_type" to "password",
                    "scope" to "base",
                    "app_id" to candidate,
                )
                val data = request(
                    method = "POST",
                    url = region.accountHost + "v3/api/oauth2/token",
                    form = form,
                )
                val token = data.optJSONObject("token")?.optString("access_token").orEmpty()
                if (token.isNotBlank()) {
                    return Result.success(NiuKqiCloudSession(token, region, candidate))
                }
                lastError = NiuKqiCloudError("登录响应缺少 token")
            } catch (error: NiuKqiCloudError) {
                lastError = error
            } catch (error: RuntimeException) {
                lastError = NiuKqiCloudError(error.message ?: "登录失败")
            }
        }
        return Result.failure(lastError ?: NiuKqiCloudError("登录失败"))
    }

    fun fetchBySerial(session: NiuKqiCloudSession, sn: String): Result<NiuKqiCredentials> {
        if (sn.isBlank()) return Result.failure(NiuKqiCloudError("车辆 SN 为空"))
        return try {
            val data = request(
                method = "GET",
                url = session.region.apiHost + "v5/ble/bleinfo?sn=" + encode(sn),
                token = session.token,
            )
            parseCredentials(data, fallbackMac = null)
        } catch (error: NiuKqiCloudError) {
            Result.failure(error)
        } catch (error: RuntimeException) {
            Result.failure(NiuKqiCloudError(error.message ?: "读取车辆凭据失败"))
        }
    }

    fun fetchByMac(session: NiuKqiCloudSession, mac: String): Result<NiuKqiCredentials> {
        if (mac.isBlank()) return Result.failure(NiuKqiCloudError("车辆 MAC 为空"))
        return try {
            val data = request(
                method = "GET",
                url = session.region.apiHost + "v5/device/bluetooth_secret?mac=" + encode(mac),
                token = session.token,
            )
            parseCredentials(data, fallbackMac = mac)
        } catch (error: NiuKqiCloudError) {
            Result.failure(error)
        } catch (error: RuntimeException) {
            Result.failure(NiuKqiCloudError(error.message ?: "读取车辆凭据失败"))
        }
    }

    /**
     * 账号绑定的车辆列表。SN 留空时用这个列表自动解析要查询的车辆。
     */
    fun fetchBoundVehicles(session: NiuKqiCloudSession): Result<List<NiuKqiBoundVehicle>> {
        return try {
            val response = request(
                method = "GET",
                url = session.region.apiHost + "v5/scooter/list",
                token = session.token,
                keepEnvelope = true,
            )
            Result.success(parseBoundVehicles(response))
        } catch (error: NiuKqiCloudError) {
            Result.failure(error)
        } catch (error: RuntimeException) {
            Result.failure(NiuKqiCloudError(error.message ?: "读取车辆列表失败"))
        }
    }

    internal fun parseBoundVehicles(response: JSONObject): List<NiuKqiBoundVehicle> {
        val items = vehicleArray(response) ?: throw NiuKqiCloudError("车辆列表格式无效")
        return (0 until items.length()).map { index ->
            val item = items.optJSONObject(index) ?: throw NiuKqiCloudError("车辆条目格式无效")
            val sn = firstString(item, "sn_id", "sn") ?: throw NiuKqiCloudError("车辆条目缺少 SN")
            val name = firstString(item, "scooter_name", "vehicleName", "nickName", "name", "vehicleNickName") ?: "车辆"
            val model = firstString(item, "sku_name", "skuName", "model", "vehicleModel", "vehicleType", "seriesName", "product_type", "productType").orEmpty()
            NiuKqiBoundVehicle(sn, name, model)
        }.distinctBy { it.sn }
    }

    private fun vehicleArray(data: JSONObject): org.json.JSONArray? {
        for (key in listOf("data", "items", "list", "vehicles", "scooters", "bindList")) {
            data.optJSONArray(key)?.let { return it }
            data.optJSONObject(key)?.let { vehicleArray(it) }?.let { return it }
        }
        return null
    }

    private fun firstString(item: JSONObject, vararg keys: String): String? {
        for (key in keys) {
            val value = (item.opt(key) as? String)?.trim() ?: continue
            if (value.isNotEmpty()) return value
        }
        return null
    }

    private fun parseCredentials(data: JSONObject, fallbackMac: String?): Result<NiuKqiCredentials> {
        val mac = data.optString("bleMac").ifBlank { fallbackMac.orEmpty() }
        val password = data.optString("blePassword")
        if (mac.isBlank()) return Result.failure(NiuKqiCloudError("车辆凭据缺少 BLE MAC"))
        if (password.isBlank()) return Result.failure(NiuKqiCloudError("车辆凭据缺少 BLE 密码"))
        val rawVersion = data.optInt("bus_protocol_type", data.optInt("protocolVersion", 0))
        val version = when (rawVersion) {
            10, 20, 21 -> rawVersion
            1 -> 10
            2 -> 20
            else -> 20
        }
        return Result.success(
            NiuKqiCredentials(
                bleMac = mac,
                blePassword = password,
                bleAes = data.optString("bleAes").ifBlank { null },
                bleSign = data.optString("bleSign").ifBlank { null },
                bleName = data.optString("bleName").ifBlank { null },
                protocolVersion = version,
            ),
        )
    }

    private fun request(
        method: String,
        url: String,
        token: String? = null,
        form: Map<String, String>? = null,
        keepEnvelope: Boolean = false,
    ): JSONObject {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = TIMEOUT_MILLIS
            readTimeout = TIMEOUT_MILLIS
            setRequestProperty("User-Agent", USER_AGENT)
            setRequestProperty("X-No-Encrypt", "1")
            setRequestProperty("Accept", "application/json")
            if (token != null) setRequestProperty("token", token)
        }
        try {
            if (form != null) {
                connection.doOutput = true
                connection.setRequestProperty(
                    "Content-Type",
                    "application/x-www-form-urlencoded; charset=UTF-8",
                )
                val body = form.entries.joinToString("&") {
                    encode(it.key) + "=" + encode(it.value)
                }
                connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader()?.use(BufferedReader::readText).orEmpty()
            val json = runCatching { JSONObject(text) }.getOrNull()
                ?: throw NiuKqiCloudError("服务器返回了非 JSON 内容（HTTP $code）")
            val status = json.optInt("status", 0)
            if (status != 0) {
                // Never echo the body: it may carry vehicle data.
                throw NiuKqiCloudError("小牛云返回 ${json.optString("desc").ifBlank { "错误" }}（status $status）")
            }
            if (code !in 200..299) throw NiuKqiCloudError("HTTP $code")
            if (keepEnvelope) return json
            return json.optJSONObject("data") ?: JSONObject()
        } catch (error: NiuKqiCloudError) {
            throw error
        } catch (error: RuntimeException) {
            throw NiuKqiCloudError(error.message ?: "网络请求失败")
        } finally {
            connection.disconnect()
        }
    }

    private fun encode(value: String): String = URLEncoder.encode(value, "UTF-8")
}

internal class NiuKqiCloudError(message: String) : RuntimeException(message)
