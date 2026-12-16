package com.example.carwithin

/**
 * FX Pro 黑屏恢复的有界状态机：仅用户点击推进，每次会话最多一次补关键帧
 * （带 SPS/PPS）和一次深度重连，随后彻底停止；不自动续传，不把写入当显示。
 */
/** 明确返回拒绝/占用才提示停止其它投屏并停止重试；未知回包、心跳缺失或 TCP 成功都不算。 */
internal object NiuOccupancyMessages {
    @JvmStatic
    fun refusalMessage(status: Int): String =
        "小牛仪表拒绝导航启动，状态 $status，已停止自动重试；若提示通道占用，请先停止其它投屏或蓝牙连接后手动重试"
}

internal enum class NiuRecoveryAction { KEYFRAME, DEEP_RECONNECT, REJECTED }

internal data class NiuRecoveryResult(val action: NiuRecoveryAction, val message: String)

internal class NiuBlackScreenRecoveryState(
    private val minimumSpacingMs: Long = 2000L,
) {
    private var stage = 0
    private var lastActionAt: Long? = null

    fun reset() {
        stage = 0
        lastActionAt = null
    }

    fun request(nowMs: Long, running: Boolean, isFxPro: Boolean): NiuRecoveryResult {
        if (!isFxPro) return NiuRecoveryResult(NiuRecoveryAction.REJECTED, "黑屏恢复仅用于小牛 FX Pro 2025。")
        if (!running) return NiuRecoveryResult(NiuRecoveryAction.REJECTED, "投屏未运行，无法执行黑屏恢复。")
        val last = lastActionAt
        if (last != null && nowMs - last in 0 until minimumSpacingMs) {
            return NiuRecoveryResult(NiuRecoveryAction.REJECTED, "恢复进行中，请稍候再试。")
        }
        return when (stage) {
            0 -> {
                stage = 1
                lastActionAt = nowMs
                NiuRecoveryResult(
                    NiuRecoveryAction.KEYFRAME,
                    "黑屏恢复 1/2：补发关键帧与 SPS/PPS；已写入不代表实车已显示",
                )
            }
            1 -> {
                stage = 2
                lastActionAt = nowMs
                NiuRecoveryResult(
                    NiuRecoveryAction.DEEP_RECONNECT,
                    "黑屏恢复 2/2：有界深度重连仪表，不自动续传",
                )
            }
            else -> NiuRecoveryResult(
                NiuRecoveryAction.REJECTED,
                "本次会话已完成有界恢复，仍黑屏请停止投屏后重新开始。",
            )
        }
    }
}
