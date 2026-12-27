import Foundation
import CryptoKit

/// All transport state belongs to the receiver's serial queue. Neither the
/// listener nor the per-lane cipher is reused after the connection closes.
final class UltraSession {
    private enum Kind: String {
        case high = "FF4A6720-F2BE-4F56-A3E1-DB3B4E37D634"
        case normal = "3E2F3C61-AAD0-42CB-A8AA-BF22186DA62E"
        case ui = "07D9F906-8D64-4B54-A808-A20BCA2C51C2"

        var label: String {
            switch self {
            case .ui: return "uiSync"
            case .normal: return "vehicleStateProtocol/normal"
            case .high: return "vehicleStateProtocol/high"
            }
        }
    }

    private final class Lane {
        let id: Int
        let listener: MediaTCPListener
        let cipher: ControlCipher
        var connection: MediaTCPConnection?
        var frames = UltraFrames()
        init(id: Int, listener: MediaTCPListener, secret: SymmetricKey, seed: String) {
            self.id = id
            self.listener = listener
            let salt = "DataStream-Salt" + seed
            cipher = ControlCipher(
                readKey: PairVerify.derive(secret, salt: salt, info: "DataStream-Output-Encryption-Key"),
                writeKey: PairVerify.derive(secret, salt: salt, info: "DataStream-Input-Encryption-Key"))
        }
        func send(_ data: Data) throws {
            guard let connection else { return }
            try connection.send(cipher.encrypt(data))
        }
        func stop() {
            listener.stop()
            connection?.stop()
            connection = nil
        }
    }

    private let queue: DispatchQueue
    private let peer: String
    private let secret: SymmetricKey
    private let dashboard: UltraDashboard
    private let vehicle: UltraVehicle
    private var sync: UltraSync?
    private var centerSync: UltraSync?
    private var features = Set<String>()
    private var lanes = [Kind: Lane]()
    private var seeds = Set<String>()
    private var timer: DispatchSourceTimer?
    private var loggedVehicle = false
    var log: ((String) -> Void)?

    init(queue: DispatchQueue, peer: String, secret: SymmetricKey, dashboard: UltraDashboard) {
        self.queue = queue
        self.peer = peer
        self.secret = secret
        self.dashboard = dashboard
        vehicle = UltraVehicle(labels: [CWL("电量"), CWL("续航里程"), CWL("前轮胎压"), CWL("后轮胎压")],
                               sample: dashboard.readings)
    }

    var managesPanels: Bool { features.contains("uiSync") }
    var onUIConnected: (() -> Void)?

    func negotiate(_ proposed: [String], canDecodeHEVC: Bool) -> [String] {
        let enabled = UltraProfile.enabled(proposed, installed: dashboard.selection != nil, canDecodeHEVC: canDecodeHEVC)
        features = Set(enabled)
        log?(CWL("Ultra 协商结果：{1}", [enabled.isEmpty ? "—" : enabled.joined(separator: ", ")]))
        if !managesPanels {
            log?(CWL("Ultra 使用兼容视频：主题可用 {1}，手机支持 uiSync {2}、HEVC {3}。",
                     [flag(dashboard.selection != nil), flag(proposed.contains("uiSync")), flag(proposed.contains("hevc"))]))
        }
        return enabled
    }

    private func flag(_ value: Bool) -> String { value ? "1" : "0" }

    func decorate(_ info: inout [String: Any]) {
        if features.contains("vehicleStateProtocol") { info["vehicleStateProtocolInfo"] = vehicle.info }
        guard managesPanels, let theme = dashboard.negotiated,
              var displays = info["displays"] as? [[String: Any]],
              let alt = displays.firstIndex(where: { $0["type"] as? Int == 111 }) else { return }
        let panels = UltraProfile.panels(displays, center: theme.center, cluster: theme.cluster)
        guard panels.count == 2 else { return }
        displays[alt]["primaryInputDevice"] = 3
        displays[alt]["features"] = 10
        // DPManaged controls the initial cluster scene. A standard map URL
        // here would ask the phone to start a different UI on that stream.
        displays[alt].removeValue(forKey: "initialURL")
        info["displays"] = displays
        info["hidDevices"] = (info["hidDevices"] as? [[String: Any]] ?? []) + [CarPlayInfo.clusterNavigationDevice()]
        info["uiSyncInfo"] = [String: Any]()
        info["hevcInfo"] = [String: Any]()
        info["displayPanels"] = panels
        log?(CWL("Ultra 原厂 Luau 数据模块：{1}/3，速度字形：{2}。", [String(theme.modules ?? 0), flag(theme.digits != nil)]))
        log?(CWL("Ultra 屏幕声明：DPManaged，110 → {1}，111 → {2}，已声明 hevcInfo 和 uiSyncInfo。",
                 [theme.center, theme.cluster]))
    }

    var uiStatus: String {
        guard managesPanels else { return "off" }
        guard let lane = lanes[.ui] else { return "no-SETUP" }
        guard lane.connection != nil else { return "no-TCP" }
        return "center=" + flag(centerSync?.ready == true) + ",cluster=" + flag(sync?.ready == true)
    }

    private func beginUI(_ lane: Lane, attempt: Int) {
        guard lanes[.ui] === lane, let theme = dashboard.negotiated else { return }
        if sync?.ready == true && centerSync?.ready == true { return }
        guard attempt <= 3 else {
            log?(CWL("Ultra 130 布局握手超时：{1}，继续等待手机响应。", [uiStatus]))
            return
        }
        do {
            if centerSync?.ready != true, let reset = try centerSync?.begin(display: theme.center) {
                try lane.send(UltraFrames.pack(reset))
            }
            if sync?.ready != true, let reset = try sync?.begin(display: theme.cluster) {
                try lane.send(UltraFrames.pack(reset))
            }
            log?(CWL("Ultra 130 已发送 RESET，第 {1} 次，{2}。", [String(attempt), uiStatus]))
            queue.asyncAfter(deadline: .now() + .seconds(attempt)) { [weak self, weak lane] in
                guard let lane else { return }
                self?.beginUI(lane, attempt: attempt + 1)
            }
        } catch {
            log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
            close(lane.id)
        }
    }

    private func receiveUI(_ frame: UltraFrames.Frame, lane: Lane) throws {
        guard frame.isUICommand, let theme = dashboard.negotiated else { return }
        let panel = try UltraPack.decode(frame.message)
        guard let id = panel["displayUUID"] as? String, id == theme.center || id == theme.cluster else {
            log?(CWL("Ultra 130 忽略未知的物理屏幕。"))
            return
        }
        let center = id == theme.center
        let wasReady = center ? centerSync?.ready == true : sync?.ready == true
        let previous = sync?.selected
        let replies = try (center ? centerSync?.receive(panel: panel) : sync?.receive(panel: panel)) ?? []
        for reply in replies { try lane.send(UltraFrames.pack(reply)) }
        let ready = center ? centerSync?.ready == true : sync?.ready == true
        if ready != wasReady {
            log?(CWL("Ultra 130 屏幕同步：{1}，{2}。", [id, uiStatus]))
        }
        if !center {
            dashboard.sync(sync?.selected, ready: ready)
            if ready, let choice = sync?.selected, !wasReady || previous != choice {
                log?(CWL("Ultra 布局同步完成：{1} · {2}", [choice.layout.name, choice.palette.id]))
            }
        }
    }

    func open(_ request: [String: Any]) throws -> [String: Any]? {
        guard let uuid = request["clientTypeUUID"] as? String, let kind = Kind(rawValue: uuid.uppercased()),
              features.contains(kind == .ui ? "uiSync" : "vehicleStateProtocol"),
              lanes[kind] == nil, seeds.count < 64 else { return nil }
        let seed = (request["seed"] as? NSNumber)?.stringValue ?? (request["seed"] as? String ?? "")
        guard (UInt64(seed).map { String($0) } ?? Int64(seed).map { String($0) }) == seed,
              !seeds.contains(seed) else { return nil }
        let listener = try MediaTCPListener(queue: queue, peerAddress: peer)
        seeds.insert(seed)
        let lane = Lane(id: seeds.count, listener: listener, secret: secret, seed: seed)
        lanes[kind] = lane
        log?(CWL("Ultra 已接受 130 请求：{1}", [kind.label]))
        listener.onConnection = { [weak self, weak lane] client in
            guard let self, let lane, self.lanes[kind] === lane, lane.connection == nil else { client.stop(); return }
            lane.listener.stop()
            lane.connection = client
            self.log?(CWL("Ultra 通道 130 已连接：{1}", [kind.label]))
            client.reportsTerminalState = true
            client.onClose = { [weak self, weak lane] _ in
                guard let self, let lane, self.lanes[kind] === lane else { return }
                self.close(lane.id)
                self.log?(CWL("Ultra 130 已断开：{1}，保留视频会话。", [kind.label]))
            }
            client.onBytes = { [weak self, weak lane] bytes in
                guard let self, let lane, self.lanes[kind] === lane else { return }
                let plain = try lane.cipher.receive(bytes)
                for frame in try lane.frames.receive(plain) {
                    if let receipt = frame.receipt { try lane.send(receipt) }
                    guard !frame.message.isEmpty else { continue }
                    if kind == .ui {
                        do { try self.receiveUI(frame, lane: lane) }
                        catch {
                            self.log?(CWL("Ultra 130 布局消息处理失败，已停止本次布局同步。"))
                            throw error
                        }
                    } else if let reply = try self.vehicle.receive(frame.message) {
                        try lane.send(UltraFrames.pack(reply))
                        if !self.loggedVehicle {
                            self.loggedVehicle = true
                            self.log?(CWL("Ultra 已响应车辆状态请求（只读）。"))
                        }
                    }
                }
            }
            if kind == .ui, let selection = self.dashboard.selection, let theme = self.dashboard.negotiated {
                self.sync = UltraSync(layouts: theme.layouts, selection: selection)
                self.centerSync = UltraSync(layouts: [], selection: selection, drivesCluster: false)
            } else if kind != .ui { self.startNotifications() }
            client.start()
            if kind == .ui {
                self.beginUI(lane, attempt: 1)
                self.onUIConnected?()
            }
        }
        return ["type": 130, "streamID": lane.id, "dataPort": listener.port]
    }

    private func startNotifications() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(500))
        source.setEventHandler { [weak self] in
            guard let self, let lane = self.lanes[.high]?.connection != nil ? self.lanes[.high] : self.lanes[.normal],
                  lane.connection != nil else { return }
            do {
                if let update = try self.vehicle.update(self.dashboard.readings) {
                    try lane.send(UltraFrames.pack(update))
                }
            } catch { self.close(lane.id) }
        }
        timer = source
        source.resume()
    }

    func close(_ id: Int) {
        guard let kind = lanes.first(where: { $0.value.id == id })?.key else { return }
        lanes.removeValue(forKey: kind)?.stop()
        if kind == .ui { sync = nil; centerSync = nil; dashboard.sync(nil, ready: false) }
        if lanes[.high] == nil && lanes[.normal] == nil { timer?.cancel(); timer = nil }
    }

    func stop() {
        for lane in Array(lanes.values) { close(lane.id) }
    }
}
