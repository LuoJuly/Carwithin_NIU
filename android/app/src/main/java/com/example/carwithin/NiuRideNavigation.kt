package com.example.carwithin

import android.content.Context
import android.net.Uri
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext

internal data class NiuNavigationState(
    val route: NiuRoute? = null,
    val pois: List<NiuPoi> = emptyList(),
    val planning: Boolean = false,
    val message: String? = null,
    val error: String? = null,
)

internal class NiuNavigationGeneration {
    private var generation = 0L
    @Synchronized fun next(): Long = ++generation
    @Synchronized fun isCurrent(token: Long): Boolean = token == generation
    @Synchronized fun cancel(): Long { generation++; return generation }
}

/** In-memory route store shared by the navigation controls and the independent sender. */
internal object NiuNavigationStore {
    private const val LEGACY_PREFS = "niu_navigation"
    private const val LEGACY_KEY = "amap_key"
    private val requests = NiuNavigationGeneration()
    private val _state = MutableStateFlow(NiuNavigationState())
    val state: StateFlow<NiuNavigationState> = _state.asStateFlow()
    @Volatile private var sessionKey: String = ""

    /** Session-memory only; never written to preferences, backup, or logs. */
    fun sessionKey(): String = sessionKey

    fun rememberSessionKey(key: String) {
        sessionKey = key.trim().take(128)
    }

    fun forgetSessionKey() {
        sessionKey = ""
    }

    /** Removes a key persisted by an earlier build so it is not backed up or reused. */
    fun purgeLegacyStoredKey(context: Context) {
        runCatching {
            val prefs = context.applicationContext.getSharedPreferences(LEGACY_PREFS, Context.MODE_PRIVATE)
            if (prefs.contains(LEGACY_KEY)) prefs.edit().remove(LEGACY_KEY).apply()
        }
    }

    /** Cancel any in-flight request and make its late result stale. */
    fun cancelPending() {
        requests.cancel()
        _state.update { if (it.planning) it.copy(planning = false) else it }
    }

    suspend fun search(context: Context, key: String, keywords: String, city: String?, consent: Boolean) {
        val app = context.applicationContext
        if (!consent) {
            _state.update { it.copy(error = "请先勾选同意向高德发送搜索词与位置") }
            return
        }
        if (key.isBlank()) {
            _state.update { it.copy(error = "请先填写自己申请的高德 Web 服务 Key") }
            return
        }
        if (keywords.isBlank()) {
            _state.update { it.copy(error = "请输入目的地关键词") }
            return
        }
        rememberSessionKey(key)
        val token = requests.next()
        _state.update { it.copy(planning = true, error = null, message = "正在通过 HTTPS 搜索目的地…") }
        try {
            val result = withContext(Dispatchers.IO) { NiuAmap.search(app, key, keywords, city, consent) }
            if (!requests.isCurrent(token)) return
            _state.update {
                it.copy(
                    planning = false,
                    pois = result,
                    message = if (result.isEmpty()) "未找到匹配地点" else "请选择目的地，将用当前有效 GPS 位置规划骑行路线",
                )
            }
        } catch (cancelled: CancellationException) {
            if (requests.isCurrent(token)) _state.update { it.copy(planning = false) }
            throw cancelled
        } catch (failure: Exception) {
            if (!requests.isCurrent(token)) return
            _state.update { it.copy(planning = false, error = failure.message?.takeIf { m -> m.isNotBlank() } ?: "搜索失败") }
        }
    }

    suspend fun planTo(context: Context, key: String, poi: NiuPoi, consent: Boolean) {
        val app = context.applicationContext
        if (!consent) {
            _state.update { it.copy(error = "请先勾选同意向高德发送当前位置与目的地") }
            return
        }
        if (key.isBlank()) {
            _state.update { it.copy(error = "请先填写自己申请的高德 Web 服务 Key") }
            return
        }
        val stats = NiuRideTracker.stats.value
        val origin = stats.takeIf { it.hasRecentFix }?.position
        if (origin == null) {
            _state.update { it.copy(error = "尚无可用的最近 GPS 定位（5 秒内、精度 ≤ 50 m），请先开启定位预览并等待定位有效") }
            return
        }
        rememberSessionKey(key)
        val token = requests.next()
        _state.update { it.copy(planning = true, error = null, message = "正在通过 HTTPS 规划骑行路线…") }
        try {
            val route = withContext(Dispatchers.IO) { NiuAmap.planBicycling(app, key, origin, poi.location, consent) }
            if (!requests.isCurrent(token)) return
            _state.update {
                it.copy(
                    route = route,
                    planning = false,
                    pois = emptyList(),
                    error = null,
                    message = "已规划到「${poi.name}」的骑行路线；断网后仍可沿已规划路线导航",
                )
            }
        } catch (cancelled: CancellationException) {
            if (requests.isCurrent(token)) _state.update { it.copy(planning = false) }
            throw cancelled
        } catch (failure: Exception) {
            if (!requests.isCurrent(token)) return
            _state.update { it.copy(planning = false, error = failure.message?.takeIf { m -> m.isNotBlank() } ?: "路线规划失败") }
        }
    }

    suspend fun loadGpx(context: Context, uri: Uri) {
        val app = context.applicationContext
        val token = requests.next()
        _state.update { it.copy(planning = true, error = null, message = "正在解析 GPX 路线（离线）…") }
        try {
            val route = withContext(Dispatchers.IO) {
                val stream = app.contentResolver.openInputStream(uri)
                    ?: throw IllegalArgumentException("无法打开所选 GPX 文件")
                val bytes = niuReadBoundedBytes(stream, NIU_GPX_MAX_BYTES)
                NiuGpx.parse(bytes)
            }
            if (!requests.isCurrent(token)) return
            _state.update {
                it.copy(
                    route = route,
                    planning = false,
                    pois = emptyList(),
                    error = null,
                    message = "已加载 GPX 路线：${route.points.size} 个轨迹点（仅路线模式，不生成转向提示）",
                )
            }
        } catch (cancelled: CancellationException) {
            if (requests.isCurrent(token)) _state.update { it.copy(planning = false) }
            throw cancelled
        } catch (failure: Exception) {
            if (!requests.isCurrent(token)) return
            _state.update { it.copy(planning = false, error = failure.message?.takeIf { m -> m.isNotBlank() } ?: "GPX 读取失败") }
        }
    }

    fun clearRoute() {
        requests.cancel()
        _state.update { it.copy(route = null, pois = emptyList(), planning = false, error = null, message = "已清除路线") }
    }

    fun clearPois() {
        requests.cancel()
        _state.update { it.copy(pois = emptyList(), planning = false) }
    }

    fun clearError() {
        _state.update { it.copy(error = null) }
    }
}
