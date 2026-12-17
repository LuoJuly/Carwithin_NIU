import Foundation

struct WiFiPreset: Codable, Equatable {
    let ssid: String
    var channel: UInt8
    var isOpen: Bool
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
        guard !values.isEmpty else { return nil }
        let selected = UserDefaults.standard.string(forKey: selectedKey)
        if selected == "" { return nil }
        return values.first { $0.ssid == selected } ?? values.first
    }

    /// `selectAfterSave: false` 只更新/新增预设，不切换普通 Wi-Fi 的全局选择，
    /// 也不改写旧 `wifiSSID`/`wifiChannel` 全局键；首次新增预设时保留“未选择”状态。
    static func upsert(ssid: String, channel: UInt8, isOpen: Bool, selectAfterSave: Bool = true) {
        let previousSelected = UserDefaults.standard.string(forKey: selectedKey)
        var values = presets()
        let previousFirst = values.first?.ssid
        if let index = values.firstIndex(where: { $0.ssid == ssid }) {
            values[index].channel = channel; values[index].isOpen = isOpen
        } else {
            values.append(WiFiPreset(ssid: ssid, channel: channel, isOpen: isOpen))
        }
        persist(values)
        if selectAfterSave {
            UserDefaults.standard.set(ssid, forKey: "wifiSSID")
            UserDefaults.standard.set(Int(channel), forKey: "wifiChannel")
            UserDefaults.standard.set(ssid, forKey: selectedKey)
            return
        }
        // 保持普通 Wi-Fi 原有选择不变；若原先没有预设（或选中项已失效），
        // 保留原先实际生效的选择，首次没有预设时用空串哨兵阻止回退到刚新增的 P2P 预设。
        if let previousSelected, !previousSelected.isEmpty,
           values.contains(where: { $0.ssid == previousSelected }) {
            UserDefaults.standard.set(previousSelected, forKey: selectedKey)
        } else if let previousFirst, values.contains(where: { $0.ssid == previousFirst }) {
            UserDefaults.standard.set(previousFirst, forKey: selectedKey)
        } else {
            UserDefaults.standard.set("", forKey: selectedKey)
        }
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
            UserDefaults.standard.set(values.first?.ssid, forKey: selectedKey)
        }
    }

    private static func persist(_ values: [WiFiPreset]) {
        if let data = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(data, forKey: presetsKey)
        }
    }
}
