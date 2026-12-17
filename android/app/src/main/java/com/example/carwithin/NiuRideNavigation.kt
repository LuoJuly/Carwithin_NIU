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
    val planningGpx: Boolean = false,
    val message: String? = null,
    val error: String? = null,
    val vehicleMode: NiuRideVehicleMode = NiuRideVehicleMode.BICYCLE,
    /** Session-memory only; never persisted, backed up or logged. */
    val motorcyclePlate: String = "",
    val motorcyclePlateConsent: Boolean = false,
)

internal fun niuNavigationStateAfterModeChange(
    current: NiuNavigationState,
    newMode: NiuRideVehicleMode,
    announce: Boolean = true,
): NiuNavigationState {
    if (current.vehicleMode == newMode) return current
    // Only an active GPX route (vehicleMode == null) survives a mode change as GPX.
    val keepGpx = current.route != null && current.route.vehicleMode == null
    val nextRoute = if (keepGpx) current.route else null
    val message = when {
        current.planningGpx -> current.message
        !announce -> current.message
        keepGpx -> "已切换为${newMode.title}路线模式；GPX 离线路线保持不变"
        else -> "已切换为${newMode.title}路线模式；已清除旧在线路线，请重新规划"
    }
    return current.copy(
        route = nextRoute,
        pois = emptyList(),
        planning = current.planningGpx,
        planningGpx = current.planningGpx,
        message = message,
        error = null,
        vehicleMode = newMode,
        motorcyclePlate = "",
        motorcyclePlateConsent = false,
    )
}

internal fun niuNavigationStateAfterCancel(current: NiuNavigationState): NiuNavigationState =
    if (!current.planning) current
    else current.copy(
        planning = false,
        planningGpx = false,
        pois = emptyList(),
        message = "已取消待处理请求",
        error = null,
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
    @Volatile private var onlinePending: Boolean = false

    /** Session-memory only; never written to preferences, backup, or logs. */
    fun sessionKey(): String = sessionKey

    fun rememberSessionKey(key: String) {
        sessionKey = key.trim().take(128)
    }

    fun forgetSessionKey() {
        sessionKey = ""
        val wasOnline = cancelOnlineForPrivacyChange()
        _state.update { state ->
            val motorRoute = state.route?.vehicleMode == NiuRideVehicleMode.MOTORCYCLE
            val hadPlate = state.motorcyclePlate.isNotEmpty() || state.motorcyclePlateConsent
            if (wasOnline || motorRoute || hadPlate) {
                state.copy(
                    route = if (motorRoute) null else state.route,
                    planning = if (wasOnline) false else state.planning,
                    error = null,
                    message = if (wasOnline || motorRoute) "已清除 Key 与待处理请求；请重新规划路线" else state.message,
                    motorcyclePlate = "",
                    motorcyclePlateConsent = false,
                )
            } else state
        }
    }

    /** Removes a key persisted by an earlier build so it is not backed up or reused. */
    fun purgeLegacyStoredKey(context: Context) {
        runCatching {
            val prefs = context.applicationContext.getSharedPreferences(LEGACY_PREFS, Context.MODE_PRIVATE)
            if (prefs.contains(LEGACY_KEY)) prefs.edit().remove(LEGACY_KEY).apply()
        }
        restoreVehicleMode(NiuRideModePrefs.selected(context))
    }

    private fun cancelOnlineForPrivacyChange(): Boolean {
        val wasOnline = onlinePending
        if (wasOnline) {
            requests.cancel()
            onlinePending = false
        }
        return wasOnline
    }

    /** Cancel any in-flight request and make its late result stale. */
    fun cancelPending() {
        onlinePending = false
        requests.cancel()
        _state.update { niuNavigationStateAfterCancel(it) }
    }

    /** Key edits or consent revocation cancel online work and discard stale search results. */
    fun cancelOnlineRequestsForInputChange() {
        val wasOnline = cancelOnlineForPrivacyChange()
        _state.update { state ->
            when {
                wasOnline -> state.copy(
                    planning = false,
                    planningGpx = false,
                    pois = emptyList(),
                    message = null,
                    error = null,
                )
                state.pois.isNotEmpty() -> state.copy(pois = emptyList())
                else -> state
            }
        }
    }

    fun restoreVehicleMode(mode: NiuRideVehicleMode) {
        if (_state.value.vehicleMode != mode) switchVehicleMode(mode, announce = false)
    }

    fun selectVehicleMode(mode: NiuRideVehicleMode) {
        if (_state.value.vehicleMode != mode) switchVehicleMode(mode, announce = true)
    }

    private fun switchVehicleMode(mode: NiuRideVehicleMode, announce: Boolean) {
        // Cancel only pending online work; an in-flight offline GPX load is allowed to finish.
        cancelOnlineForPrivacyChange()
        _state.update { niuNavigationStateAfterModeChange(it, mode, announce) }
    }

    fun updateMotorcyclePlate(raw: String) {
        if (_state.value.vehicleMode != NiuRideVehicleMode.MOTORCYCLE) {
            if (_state.value.motorcyclePlate.isNotEmpty() || _state.value.motorcyclePlateConsent) {
                _state.update { it.copy(motorcyclePlate = "", motorcyclePlateConsent = false) }
            }
            return
        }
        val next = raw.trim().take(32)
        if (_state.value.motorcyclePlate == next) return
        invalidateForPlateChange()
        // Editing or erasing a plate always clears the previous opt-in.
        _state.update { it.copy(motorcyclePlate = next, motorcyclePlateConsent = false) }
    }

    fun setMotorcyclePlateConsent(enabled: Boolean) {
        if (_state.value.vehicleMode != NiuRideVehicleMode.MOTORCYCLE) return
        if (_state.value.motorcyclePlateConsent == enabled) return
        invalidateForPlateChange()
        _state.update { it.copy(motorcyclePlateConsent = enabled) }
    }

    fun clearMotorcyclePlate() {
        val current = _state.value
        if (current.motorcyclePlate.isEmpty() && !current.motorcyclePlateConsent) return
        invalidateForPlateChange()
        _state.update { it.copy(motorcyclePlate = "", motorcyclePlateConsent = false) }
    }

    private fun invalidateForPlateChange() {
        val wasOnline = cancelOnlineForPrivacyChange()
        _state.update { state ->
            val motorRoute = state.route?.vehicleMode == NiuRideVehicleMode.MOTORCYCLE
            if (wasOnline || motorRoute) {
                state.copy(
                    route = if (motorRoute) null else state.route,
                    planning = if (wasOnline) false else state.planning,
                    planningGpx = if (wasOnline) false else state.planningGpx,
                    error = null,
                    message = "号牌信息已更改，已取消待处理请求并清除旧摩托车路线；请重新规划",
                )
            } else state
        }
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
        if (_state.value.planning) return
        rememberSessionKey(key)
        val token = requests.next()
        onlinePending = true
        _state.update { it.copy(planning = true, planningGpx = false, pois = emptyList(), error = null, message = "正在搜索目的地…") }
        try {
            val result = withContext(Dispatchers.IO) { NiuAmap.search(app, key, keywords, city, consent) }
            if (!requests.isCurrent(token)) return
            onlinePending = false
            _state.update {
                it.copy(
                    planning = false,
                    planningGpx = false,
                    pois = result,
                    message = if (result.isEmpty()) "未找到匹配地点" else "请选择目的地，将用当前有效 GPS 位置规划${it.vehicleMode.title}路线",
                )
            }
        } catch (cancelled: CancellationException) {
            if (requests.isCurrent(token)) {
                onlinePending = false
                _state.update { it.copy(planning = false, planningGpx = false, pois = emptyList(), message = null) }
            }
            throw cancelled
        } catch (failure: Exception) {
            if (!requests.isCurrent(token)) return
            onlinePending = false
            _state.update {
                it.copy(
                    planning = false,
                    planningGpx = false,
                    pois = emptyList(),
                    message = null,
                    error = failure.message?.takeIf { m -> m.isNotBlank() } ?: "搜索失败",
                )
            }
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
        val snapshot = _state.value
        if (snapshot.planning) return
        val mode = snapshot.vehicleMode
        val plate = snapshot.motorcyclePlate
        val plateConsent = snapshot.motorcyclePlateConsent
        rememberSessionKey(key)
        val token = requests.next()
        onlinePending = true
        // Clear any old route immediately so stale guidance is never shown under the new request.
        _state.update {
            it.copy(
                route = null,
                planning = true,
                planningGpx = false,
                error = null,
                message = "正在规划${mode.title}路线…",
            )
        }
        try {
            val route = withContext(Dispatchers.IO) {
                NiuAmap.planRoute(app, key, mode, origin, poi.location, consent, plate, plateConsent)
            }
            if (!requests.isCurrent(token)) return
            onlinePending = false
            _state.update {
                val success = buildString {
                    append("已规划到「${poi.name}」的${mode.title}路线；断网后仍可沿已规划路线导航")
                    route.restrictionNote?.takeIf { note -> note.isNotBlank() }?.let { note -> append("。").append(note) }
                }
                it.copy(
                    route = route,
                    planning = false,
                    planningGpx = false,
                    pois = emptyList(),
                    error = null,
                    message = success,
                )
            }
        } catch (cancelled: CancellationException) {
            if (requests.isCurrent(token)) {
                onlinePending = false
                _state.update { it.copy(planning = false, planningGpx = false, pois = emptyList(), message = null) }
            }
            throw cancelled
        } catch (failure: Exception) {
            if (!requests.isCurrent(token)) return
            onlinePending = false
            _state.update {
                it.copy(
                    planning = false,
                    planningGpx = false,
                    message = null,
                    error = failure.message?.takeIf { m -> m.isNotBlank() } ?: "路线规划失败",
                )
            }
        }
    }

    suspend fun loadGpx(context: Context, uri: Uri) {
        val app = context.applicationContext
        if (_state.value.planning) return
        onlinePending = false
        val token = requests.next()
        _state.update {
            it.copy(route = null, planning = true, planningGpx = true, error = null, message = "正在读取 GPX 路线…")
        }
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
                    planningGpx = false,
                    pois = emptyList(),
                    error = null,
                    message = "已加载 GPX 路线：${route.points.size} 个轨迹点（仅路线模式，无转向提示）",
                )
            }
        } catch (cancelled: CancellationException) {
            if (requests.isCurrent(token)) {
                _state.update { it.copy(planning = false, planningGpx = false, message = null) }
            }
            throw cancelled
        } catch (failure: Exception) {
            if (!requests.isCurrent(token)) return
            _state.update {
                it.copy(
                    planning = false,
                    planningGpx = false,
                    message = null,
                    error = failure.message?.takeIf { m -> m.isNotBlank() } ?: "GPX 读取失败",
                )
            }
        }
    }

    fun clearRoute() {
        requests.cancel()
        onlinePending = false
        _state.update {
            it.copy(
                route = null,
                pois = emptyList(),
                planning = false,
                planningGpx = false,
                error = null,
                message = "已清除路线",
                motorcyclePlate = "",
                motorcyclePlateConsent = false,
            )
        }
    }

    fun clearPois() {
        requests.cancel()
        onlinePending = false
        _state.update { it.copy(pois = emptyList(), planning = false, planningGpx = false) }
    }

    fun clearError() {
        _state.update { it.copy(error = null) }
    }
}
