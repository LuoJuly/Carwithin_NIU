package com.example.carwithin

/** One-time first-launch notice; persisted only after the user explicitly confirms it. */
internal const val NIU_FIRST_LAUNCH_NOTICE_KEY = "first_launch_notice_v1_5_44"

internal object NiuFirstLaunchNotice {
    const val TITLE = "使用前必读"
    const val CONFIRM = "知道了"

    val MESSAGE: String = listOf(
        "1. 连接：小牛投屏通过本机 Wi-Fi 连接仪表，NX Hyper / U3 Pro 默认使用仪表 Wi-Fi 热点兼容模式。连接方式、车型和发送参数在停止投屏时修改，下次启动生效；请先在停车状态核对连接、画面和系统授权，实际出画取决于手机编码器与仪表固件。",
        "2. 定位为可选：后台定位保活默认关闭，只有在设置中主动开启并授权后，投屏会话期间才会使用低精度定位和现有前台服务通知保活，不保存、不上传坐标，停止投屏、关闭开关或权限被撤销时立即释放；独立地图/骑行仪表需要定位时才会单独请求，拒绝不影响普通投屏。",
        "3. 静止刷新与白圈：呼吸光影/水波光影、暗场/黑场静止刷新及呼吸光圈（白圈）均默认关闭。白圈仅在开启静止刷新并选择呼吸/水波时显示为缓慢移动的柔光；暗场/黑场只发送一帧后恢复并请求关键帧。静止动效只作用于实际编码输出并保留 BMS 合成；主动延迟开启期间暂停自动刷新与静止动效。",
        "4. U3 Pro 尺寸：默认仍为 480×192，可按实际 4.3 寸仪表尝试新增可选 568×320；480×192 与手填自定义尺寸继续保留，不改 NX / FX 等车型默认值。",
        "5. 骑行中请勿操作手机，注意安全。",
    ).joinToString("\n\n")

    fun shouldShow(
        alreadyConfirmed: Boolean,
        resumed: Boolean,
        windowFocused: Boolean,
        serviceReady: Boolean,
        permissionFlowActive: Boolean,
        otherDialogOpen: Boolean,
    ): Boolean = !alreadyConfirmed && resumed && windowFocused && serviceReady &&
        !permissionFlowActive && !otherDialogOpen
}
