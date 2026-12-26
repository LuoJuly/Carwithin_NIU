package com.example.carwithin

internal object NiuLocTable063 {
    val entries: Map<String, String> = hashMapOf(
        "未启动投屏：尚未选择小牛车型" to "Projection not started: no NIU model selected",
        "未启动投屏：没有可用的仪表路由（{1}）" to "Projection not started: no dashboard route available ({1})",
        "未启动投屏：当前热点与所选仪表热点不一致" to
            "Projection not started: current hotspot does not match the selected dashboard hotspot",
        "未启动投屏：仪表网络信息不可用（接口 {1}）" to
            "Projection not started: dashboard network information unavailable (interface {1})",
        "未启动投屏：仪表网络地址不匹配（接口 {1}）" to
            "Projection not started: dashboard network address does not match (interface {1})",
        "未启动投屏：500RR 默认路由不匹配（接口 {1}）" to
            "Projection not started: 500RR default route does not match (interface {1})",
        "未启动投屏：本机接口不可用（{1} 不存在或地址不匹配）" to
            "Projection not started: local interface unavailable ({1} missing or address mismatch)",
        "未启动投屏：热点路由与当前仪表地址不一致" to
            "Projection not started: hotspot route does not match the current dashboard address",
        "未启动小牛投屏：手机热点接口不可用（{1} 未就绪或本机地址不匹配）" to
            "NIU projection not started: phone hotspot interface unavailable ({1} not ready or local address mismatch)",
        "手机热点接口已变化或已关闭，未启动仪表投屏；请确认手机热点仍开启后重试" to
            "Phone hotspot interface changed or closed; dashboard projection not started. Confirm the hotspot is still on and retry",
        "未启动小牛投屏：手机热点路由复核失败（没有确认的仪表地址或配网会话已失效）" to
            "NIU projection not started: phone hotspot route check failed (no confirmed dashboard address or provisioning session expired)",
        "未启动小牛投屏：手机热点路由重解析失败（{1}）" to
            "NIU projection not started: phone hotspot route re-resolution failed ({1})",
        "手机热点路由已重新确认（接口 {1}）" to "Phone hotspot route re-confirmed (interface {1})",
        "手机热点路由已更新（接口 {1}）" to "Phone hotspot route updated (interface {1})",
        "未启动投屏：车辆导航未就绪或未关联当前仪表" to
            "Projection not started: vehicle navigation not ready or current dashboard not linked",
        "未启动投屏：已有仪表投屏会话" to "Projection not started: a dashboard projection session already exists",
        "未启动投屏：当前没有 CarLife 画面源" to "Projection not started: no CarLife video source available",
        "未启动投屏：当前车型缺少投屏参数预设" to
            "Projection not started: no projection parameter preset for the current model",
        "未启动投屏：仪表地址与所选预设不一致" to
            "Projection not started: dashboard address does not match the selected preset",
        "未启动投屏：{1}" to "Projection not started: {1}",
        "未启动投屏：未选择仪表蓝牙设备" to "Projection not started: no dashboard Bluetooth device selected",
        "投屏配置" to "Projection Configuration",
        "编辑协议配置" to "Edit protocol configuration",
        "协议 {1}" to "Protocol {1}",
        "自动 → {1}" to "Auto → {1}",
        "按设备摘要、关联机型和协议 v{1} 分别保存；保存后下一次启动连续投屏生效。" to
            "Saved per device digest, associated model, and protocol v{1}; takes effect on the next continuous projection start.",
        "请先在「蓝牙预设」选择或保存蓝牙设备，再调整蓝牙 20/21 投屏配置。" to
            "Select or save a Bluetooth device in “Bluetooth Presets” before adjusting Bluetooth 20/21 projection settings.",
        "按当前蓝牙设备、车型和协议分别保存在本机；修改后下一次启动连续投屏或单张测试生效。" to
            "Saved on this device per current Bluetooth device, model, and protocol; changes take effect on the next continuous projection start or single-image test.",
        "按车型和蓝牙协议保存；设备未单独覆盖时使用车型默认。设备级覆盖在「蓝牙输出设置 → 投屏配置 → 蓝牙 20/21」中修改。" to
            "Saved per model and Bluetooth protocol; model defaults apply when the device has no separate override. Device overrides are edited under Bluetooth Output Settings → Projection Configuration → Bluetooth 20/21.",
        "仅在本机保存备注和关联机型；投屏方式在「蓝牙输出设置 → 投屏配置」中修改；不会改变当前车型预设、自动连接选择或车辆绑定。" to
            "Only the local note and associated model are saved here; projection settings are edited under Bluetooth Output Settings → Projection Configuration. The current model preset, auto-connect choice, and vehicle binding are unchanged.",
    )
}
