package com.example.carwithin

import android.media.AudioDeviceInfo

/** Only fixed labels and counters belong here. Device identifiers and raw errors stay out of the clipboard. */
internal data class ProjectionDiagnostics(
    val host: LocalCarLifeHost? = null,
    val path: String? = null,
    val test: Boolean = false,
    val sourceSize: String? = null,
    val negotiated: Boolean = false,
    val submitted: Boolean = false,
    val replied: Boolean = false,
    val failure: String? = null,
    val pxcSummary: String? = null,
    val bluetoothMedia: BluetoothMedia = BluetoothMedia.UNSEEN,
    val media: String = NiuLoc.tr("未收到数据"),
    val navigation: String = NiuLoc.tr("未收到数据"),
) {
    fun begin(route: String, pattern: Boolean) = copy(
        path = route, test = pattern, negotiated = false, submitted = false, replied = false, failure = null, pxcSummary = null
    )

    fun stage(state: ProjectionState): String = when {
        state.honorStalled -> NiuLoc.tr("荣耀车联停在启动页")
        state.honorRetrying -> NiuLoc.tr("等待荣耀车联重新确认")
        !state.model.isInstrument -> NiuLoc.tr("本机 / 浏览器")
        path == null && state.connecting -> NiuLoc.tr("正在建立仪表连接")
        path == null && !state.connected && state.peers.isNotEmpty() -> NiuLoc.tr("已发现附近设备，等待选择并连接仪表")
        path == null && !state.connected -> NiuLoc.tr("等待发现并选择仪表")
        path == null -> NiuLoc.tr("已连接仪表网络，等待启动投屏")
        submitted -> NiuLoc.tr("已向仪表输出提交画面，实车显示待确认")
        !negotiated && (state.imported?.profile ?: state.model.profile)?.easyConn() == true -> NiuLoc.tr("等待仪表握手")
        !test && sourceSize == null -> NiuLoc.tr("等待 CarLife 视频首帧")
        else -> NiuLoc.tr("等待提交仪表首帧")
    }

    fun summary(state: ProjectionState, system: String): String = buildString {
        val version = "CarWithin " + BuildConfig.VERSION_NAME + "（" + BuildConfig.VERSION_CODE + "）"
        appendLine(NiuLoc.pick(
            "$version · $system",
            "CarWithin " + BuildConfig.VERSION_NAME + " (" + BuildConfig.VERSION_CODE + ") · $system",
        ))
        appendLine(NiuLoc.tr(state.model.title) + " · " + NiuLoc.tr(host?.title ?: "未指定车联组件"))
        if (state.model.isInstrument) {
            val network = path?.let(NiuLoc::tr) ?: NiuLoc.tr(if (state.connected) "已接入" else "尚未接入")
            appendLine(NiuLoc.template("网络 · {1}", network))
            val status = when {
                failure != null -> NiuLoc.template("中断（{1}）", failure)
                path != null && !state.outputRunning -> NiuLoc.tr("已结束")
                else -> NiuLoc.tr("当前")
            }
            appendLine(status + " · " + stage(state))
            appendLine(NiuLoc.template(
                "仪表握手 · {1}　仪表反馈 · {2}",
                NiuLoc.tr(if (negotiated) "已完成" else "未记录"),
                NiuLoc.tr(if (replied) "已收到" else "未记录"),
            ))
        }
            if (state.model.is703rr && pxcSummary != null) appendLine(pxcSummary)
        appendLine(if (test) NiuLoc.tr("来源 · 动态测试图")
        else NiuLoc.template("CarLife 首帧 · {1}", sourceSize ?: NiuLoc.tr("未收到")))
        if (!test) {
            if (bluetoothMedia != BluetoothMedia.UNSEEN) {
                appendLine(NiuLoc.template("蓝牙媒体通道 · {1}", NiuLoc.tr(bluetoothMedia.label)))
            }
            appendLine(NiuLoc.template("媒体 · {1}", media))
            append(NiuLoc.template("导航 · {1}", navigation))
        }
    }.trimEnd()
}

internal fun outputProblem(message: String) = when {
    "超时" in message || "Timeout" in message -> NiuLoc.tr("等待超时")
    "关闭" in message || "EOFException" in message -> NiuLoc.tr("连接关闭")
    "配套帧" in message || "拉帧" in message -> NiuLoc.tr("仪表请求格式异常")
    "解码" in message || "转码" in message -> NiuLoc.tr("视频处理失败")
    else -> NiuLoc.tr("会话结束，详见连接日志")
}

internal fun audioDestination(type: Int): String = when (type) {
    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, AudioDeviceInfo.TYPE_BUILTIN_SPEAKER_SAFE -> NiuLoc.tr("手机扬声器")
    AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> NiuLoc.tr("手机听筒")
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
    AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER -> NiuLoc.tr("蓝牙设备")
    AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
    AudioDeviceInfo.TYPE_USB_HEADSET -> NiuLoc.tr("有线耳机")
    else -> NiuLoc.template("其他设备（类型 {1}）", type)
}

// AudioManager exposes available outputs. Only AudioTrack can confirm actual playback.
internal enum class BluetoothMedia(val label: String) {
    UNSEEN("未检测到"), AVAILABLE("可用"), LOST("已断开"), RESTORED("已恢复");

    fun observe(available: Boolean): BluetoothMedia = when {
        available && (this == LOST || this == RESTORED) -> RESTORED
        available -> AVAILABLE
        this == UNSEEN -> UNSEEN
        else -> LOST
    }
}

// Jovi accepts a call-only connection. This is not evidence of a working music route.
internal fun isJoviBluetoothOutput(type: Int) =
    type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO || isBluetoothMedia(type)

internal fun isBluetoothMedia(type: Int) = when (type) {
    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER -> true
    else -> false
}
