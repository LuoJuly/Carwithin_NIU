import Foundation

struct WiFiPreset: Codable, Equatable {
    let ssid: String
    var channel: UInt8
    var isOpen: Bool
    var createdAsHotspot: Bool? = nil // Missing in pre-existing records.
}

enum WiFiPresetStore {
    private static let presetsKey = "wifiPresets.v1"
    private static let selectedKey = "selectedWiFiPreset"

    static func presets() -> [WiFiPreset] {
        var values: [WiFiPreset] = []
        if let data = UserDefaults.standard.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([WiFiPreset].self, from: data) {
            values = decoded
        }
        if UserDefaults.standard.data(forKey: presetsKey) == nil, let legacy = UserDefaults.standard.string(forKey: "wifiSSID"), !legacy.isEmpty {
            let channel = UInt8(UserDefaults.standard.object(forKey: "wifiChannel") as? Int ?? 36)
            values = [WiFiPreset(ssid: legacy, channel: channel, isOpen: false)]
            persist(values)
            UserDefaults.standard.set(legacy, forKey: selectedKey)
        }
        return values.sorted { $0.ssid.localizedStandardCompare($1.ssid) == .orderedAscending }
    }

    static func selected() -> WiFiPreset? {
        let values = presets()
        guard !values.isEmpty,
              let selected = UserDefaults.standard.string(forKey: selectedKey),
              !selected.isEmpty else { return nil }
        return values.first { $0.ssid == selected }
    }

    static func contains(_ ssid: String) -> Bool {
        presets().contains { $0.ssid == ssid }
    }

    @discardableResult
    static func rename(_ old: String, to new: String, channel: UInt8, isOpen: Bool) -> Bool {
        let values = presets()
        guard values.contains(where: { $0.ssid == old }),
              old == new || !values.contains(where: { $0.ssid == new }) else { return false }
        let updated = values.map { preset -> WiFiPreset in
            guard preset.ssid == old else { return preset }
            return WiFiPreset(ssid: new, channel: channel, isOpen: isOpen, createdAsHotspot: preset.createdAsHotspot)
        }
        persist(updated)
        let defaults = UserDefaults.standard
        if defaults.string(forKey: selectedKey) == old {
            defaults.set(new.isEmpty ? "" : new, forKey: selectedKey)
        }
        if defaults.string(forKey: "wifiSSID") == old {
            defaults.set(new, forKey: "wifiSSID")
            defaults.set(Int(channel), forKey: "wifiChannel")
        }
        for mode in NiuWifiLinkMode.allCases where NiuWiFiJoin.name(mode) == old {
            NiuWiFiJoin.bind(new, to: mode, localModel: NiuWiFiJoin.localModel(for: mode))
        }
        return true
    }

    /// 当前真实 SSID 的精确匹配（逐字节，区分大小写）；只查本应用已有预设。
    static func preset(matchingSSID ssid: String) -> WiFiPreset? {
        presets().first { $0.ssid.utf8.elementsEqual(ssid.utf8) }
    }

    /// 全局“自动匹配当前 Wi-Fi”开关（与旧按车 P2P 绑定开关分离），默认关闭。
    static var autoMatchCurrentWiFi: Bool {
        get { NiuGlobalWiFiAutoMatch.isEnabled() }
        set { NiuGlobalWiFiAutoMatch.setEnabled(newValue) }
    }

    /// `selectAfterSave: false` 只更新/新增预设，不切换普通 Wi-Fi 的全局选择，
    /// 也不改写旧 `wifiSSID`/`wifiChannel` 全局键；首次新增预设时保留“未选择”状态。
    static func upsert(ssid: String, channel: UInt8, isOpen: Bool, selectAfterSave: Bool = true, createdAsHotspot: Bool = false) {
        var values = presets()
        if let index = values.firstIndex(where: { $0.ssid == ssid }) {
            values[index].channel = channel; values[index].isOpen = isOpen
        } else {
            values.append(WiFiPreset(ssid: ssid, channel: channel, isOpen: isOpen, createdAsHotspot: createdAsHotspot ? true : nil))
        }
        persist(values)
        if selectAfterSave {
            UserDefaults.standard.set(ssid, forKey: "wifiSSID")
            UserDefaults.standard.set(Int(channel), forKey: "wifiChannel")
            UserDefaults.standard.set(ssid, forKey: selectedKey)
            return
        }
        // 已保存清单独立于全局选择。未选择时保持未选择。
    }

    static func select(_ ssid: String) {
        guard presets().contains(where: { $0.ssid == ssid }) else { return }
        UserDefaults.standard.set(ssid, forKey: selectedKey)
    }

    static func remove(_ ssid: String) {
        NiuWiFiJoin.forget(ssid)
        let values = presets().filter { $0.ssid != ssid }
        persist(values)
        if UserDefaults.standard.string(forKey: "wifiSSID") == ssid {
            UserDefaults.standard.removeObject(forKey: "wifiSSID")
            UserDefaults.standard.removeObject(forKey: "wifiChannel")
        }
        if UserDefaults.standard.string(forKey: selectedKey) == ssid {
            // Never silently fall back to another saved network after deletion.
            UserDefaults.standard.set("", forKey: selectedKey)
        }
    }

    private static func persist(_ values: [WiFiPreset]) {
        if let data = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(data, forKey: presetsKey)
        }
    }
}
