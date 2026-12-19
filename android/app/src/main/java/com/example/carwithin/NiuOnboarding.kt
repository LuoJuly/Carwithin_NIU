package com.example.carwithin

import androidx.compose.runtime.Composable

internal const val niuUsageNotes = "请停车操作。按年款和屏幕尺寸选择车型，改装车以实际安装的仪表为准。"
internal const val niuDashboardGuide = "打开仪表热点，在系统 Wi-Fi 中加入该网络。回到「Wi-Fi 预设」选择同名网络，无需登录小牛账号或连接蓝牙。U3 Pro 默认画面为 480×192。"

internal fun niuGuideRequiresBle(ble: Boolean, mode: NiuConnectionMode?) =
    ble || mode == NiuConnectionMode.PHONE_HOTSPOT

@Composable
internal fun NiuUsageGuide(
    model: String, ble: Boolean, firstUse: Boolean, mode: NiuConnectionMode?, dashboardAP: Boolean, editable: Boolean,
    openModels: () -> Unit, openAccount: () -> Unit, openBle: () -> Unit, openWifi: () -> Unit,
) {
    val hotspot = mode == NiuConnectionMode.PHONE_HOTSPOT
    val bluetooth = dashboardAP || niuGuideRequiresBle(ble, mode)
    val connection = when {
        firstUse -> ""
        ble -> " · 蓝牙投屏"
        dashboardAP -> " · 兼容 Wi-Fi"
        mode == NiuConnectionMode.DASHBOARD_WIFI -> " · 仪表 Wi-Fi"
        mode == null -> ""
        else -> " · " + mode.title
    }
    Group("1. 确认车型") {
        Setting(SettingsSymbols.Cube, IconBlue, "车型预设", model, enabled = editable,
            subtitle = niuUsageNotes, onClick = openModels)
    }
    val showPairing = firstUse || bluetooth
    Group("2. 连接仪表" + connection) {
        if (showPairing) {
            NiuPairingGuide(editable, openAccount, openBle)
            Rule()
        }
        when {
            firstUse -> Setting(SettingsSymbols.Wifi, IconTeal, "按车型选择连接方式",
                subtitle = "仪表 Wi-Fi 和 Wi-Fi 直连可跳过账号和蓝牙步骤。兼容 Wi-Fi 和手机 Wi-Fi 需要蓝牙配网。选好车型后，回这里查看对应步骤。")
            ble -> Setting(SettingsSymbols.ShieldCheck, IconTeal, "启动时自动授权",
                subtitle = "回首页开始投屏，App 会连接并授权所选仪表。蓝牙传图无需开启手机热点。")
            dashboardAP -> Setting(SettingsSymbols.Wifi, IconTeal, "开启仪表热点", enabled = editable,
                subtitle = "在「Wi-Fi 预设」选择「兼容 Wi-Fi」，通过蓝牙开启仪表热点。确认手机已加入仪表 Wi-Fi 后，回首页启动投屏。",
                onClick = openWifi)
            hotspot -> {
                Setting(SettingsSymbols.PhoneHotspot, IconTeal, "设置${NiuConnectionMode.PHONE_HOTSPOT.title}", enabled = editable,
                    subtitle = "在「Wi-Fi 预设」选择应用临时热点或系统热点。使用系统热点时，先开启热点并核对名称和密码。开始投屏时会通过蓝牙自动配网。",
                    onClick = openWifi)
                Rule()
                Setting(SettingsSymbols.Wifi, IconTeal, "使用另一部手机的热点",
                    subtitle = "让手机先加入外部热点，再选对应的 Wi-Fi 预设，让仪表加入同一网络。")
            }
            mode == NiuConnectionMode.WIFI_DIRECT_P2P -> Setting(SettingsSymbols.Wifi, IconTeal,
                "使用 Wi-Fi 直连", enabled = editable, subtitle = "打开手机 Wi-Fi，在「Wi-Fi 预设」选择 Wi-Fi 直连，允许附近设备权限，搜索并选择自己的仪表。", onClick = openWifi)
            mode == NiuConnectionMode.CONFIGURED_NETWORK -> Setting(SettingsSymbols.Router, IconTeal,
                "使用已配置网络", enabled = editable, subtitle = "让手机和仪表加入同一网络，在「Wi-Fi 预设」核对仪表 IP。", onClick = openWifi)
            else -> Setting(SettingsSymbols.Wifi, IconBlue, "加入仪表 Wi-Fi", enabled = editable,
                subtitle = niuDashboardGuide, onClick = openWifi)
        }
    }
    Group("3. 回首页选择画面") {
        Setting(SettingsSymbols.Car, IconBlue, "本机 CarLife",
            subtitle = "在「小牛独立投屏来源」选 CarLife，启动本机 CarLife，按系统提示完成授权。")
        Rule()
        if (ble) {
            Setting(SettingsSymbols.Layers, IconGreen, "独立地图",
                subtitle = "选「地图」，打开设置预览路线，再点「开始投屏」。无需启动 CarLife。")
        } else {
            Setting(SettingsSymbols.Layers, IconGreen, "地图与仪表",
                subtitle = "选「地图」或「仪表」，打开设置预览画面，再点「开始投屏」。这两种来源无需启动 CarLife。")
            Rule()
            Setting(SettingsSymbols.Monitor, IconPurple, "手机画面",
                subtitle = "选「投屏」，开始投屏后按系统提示选择要共享的 App 或整个屏幕，并允许录制。")
        }
    }
    if (!showPairing) {
        Group("账号与蓝牙（可选）") { NiuPairingGuide(editable, openAccount, openBle) }
    }
    Group("常见问题") {
        Setting(SettingsSymbols.Antenna, IconOrange, "找不到仪表",
            subtitle = if (bluetooth || firstUse) "核对账号里的车辆和蓝牙预设，允许附近设备访问。断开其他手机与仪表的连接，再重新扫描。"
                else "确认仪表已开启投屏，检查 Wi-Fi 连接和附近设备权限，再重新连接。")
        Rule()
        Setting(SettingsSymbols.RotateCcw, IconOrange, "已连接但没有画面",
            subtitle = "先点「刷新画面」。若地图能显示，只有 CarLife 卡住，请重新启动本机 CarLife 并检查系统授权。")
        Rule()
        Setting(SettingsSymbols.Document, IconGray, "导出日志",
            subtitle = "在「设置 → 诊断与实验」打开调试模式。重现问题后，进入「日志」点「导出完整日志」。")
    }
}

@Composable
private fun NiuPairingGuide(editable: Boolean, openAccount: () -> Unit, openBle: () -> Unit) {
    Setting(SettingsSymbols.Account, IconIndigo, "登录小牛账号", enabled = editable,
        subtitle = "选择账号区域，输入账号和密码，点「登录并获取车辆」。有多辆车时，选中本次投屏的车辆。",
        onClick = openAccount)
    Rule()
    Setting(SettingsSymbols.Antenna, IconBlue, "连接蓝牙", enabled = editable,
        subtitle = "打开仪表和手机蓝牙，在「蓝牙预设」点「扫描附近仪表」。选中自己的仪表，点「保存并自动连接」。",
        onClick = openBle)
}
