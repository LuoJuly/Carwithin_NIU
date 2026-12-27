import Foundation
import CryptoKit

/// All transport state belongs to the receiver's serial queue. Neither the
/// listener nor the per-lane cipher is reused after the connection closes.
final class UltraSession {
    private enum Kind: String {
        case high = "FF4A6720-F2BE-4F56-A3E1-DB3B4E37D634"
        case normal = "3E2F3C61-AAD0-42CB-A8AA-BF22186DA62E"
        case ui = "07D9F906-8D64-4B54-A808-A20BCA2C51C2"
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

    var mapID: String { dashboard.negotiated?.cluster ?? CarPlayMediaSession.mapUUID }

    func negotiate(_ proposed: [String]) -> [String] {
        var enabled = [String]()
        if proposed.contains("vehicleStateProtocol") { enabled.append("vehicleStateProtocol") }
        if proposed.contains("uiSync"), dashboard.selection != nil { enabled.append("uiSync") }
        features = Set(enabled)
        log?(CWL("Ultra 协商结果：{1}", [enabled.isEmpty ? "—" : enabled.joined(separator: ", ")]))
        return enabled
    }

    func decorate(_ info: inout [String: Any]) {
        guard !features.isEmpty, let displays = info["displays"] as? [[String: Any]] else { return }
        if features.contains("vehicleStateProtocol") { info["vehicleStateProtocolInfo"] = vehicle.info }
        if features.contains("uiSync") { info["uiSyncInfo"] = [String: Any]() }
        let theme = dashboard.negotiated
        func panel(_ display: [String: Any], _ uid: String, stream: String?, instruments: Bool, plugin: String?) -> [String: Any] {
            var fields = display.filter { ["widthPixels", "heightPixels", "widthPhysical", "heightPhysical"].contains($0.key) }
            fields["uid"] = uid
            fields["properties"] = instruments ? ["showsInstruments"] : [String]()
            let video: [[String: Any]] = stream.map { [["uuid": $0, "originXPixels": 0, "originYPixels": 0, "zIndex": 0]] } ?? []
            fields["initialVideoStreams"] = video
            if let plugin {
                fields["displayPlugins"] = [["uid": plugin, "videoStreams": stream.map { [$0] } ?? []] as [String: Any]]
            }
            return fields
        }
        var panels = [[String: Any]]()
        for display in displays {
            guard let id = display["uuid"] as? String else { continue }
            let alt = display["type"] as? Int == 111
            panels.append(panel(display, theme == nil ? id + "-panel" : id, stream: id, instruments: alt,
                                plugin: alt && theme != nil ? id : nil))
        }
        if theme == nil, let display = displays.last {
            let id = "b7e6c5a0-3333-4000-8000-000000000003"
            panels.append(panel(display, id + "-panel", stream: nil, instruments: true, plugin: id + "-plugin"))
        }
        info["displayPanels"] = panels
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
        listener.onConnection = { [weak self, weak lane] client in
            guard let self, let lane, self.lanes[kind] === lane, lane.connection == nil else { client.stop(); return }
            lane.listener.stop()
            lane.connection = client
            self.log?(CWL("Ultra 通道 130 已连接：{1}", [kind == .ui ? "uiSync" : "vehicleStateProtocol"]))
            client.reportsTerminalState = true
            client.onClose = { [weak self, weak lane] _ in
                guard let self, let lane, self.lanes[kind] === lane else { return }
                self.close(lane.id)
                self.log?(CWL("Ultra 数据通道已断开，保留视频会话。"))
            }
            client.onBytes = { [weak self, weak lane] bytes in
                guard let self, let lane, self.lanes[kind] === lane else { return }
                let plain = try lane.cipher.receive(bytes)
                for frame in try lane.frames.receive(plain) {
                    if let receipt = frame.receipt { try lane.send(receipt) }
                    guard !frame.message.isEmpty else { continue }
                    if kind == .ui {
                        let panel = try UltraPack.decode(frame.message)
                        // Both panels can share a DataStream. Never echo the cluster's
                        // layout or its session and sequence numbers on the console.
                        if let id = panel["displayUUID"] as? String, let theme = self.dashboard.negotiated {
                            if id == theme.center {
                                for reply in try self.centerSync?.receive(panel: panel) ?? [] {
                                    try lane.send(UltraFrames.pack(reply))
                                }
                                continue
                            }
                            guard id == theme.cluster else { continue }
                        }
                        let previous = self.sync?.selected
                        let wasReady = self.sync?.ready == true
                        let replies = try self.sync?.receive(panel: panel) ?? []
                        for reply in replies { try lane.send(UltraFrames.pack(reply)) }
                        let ready = self.sync?.ready == true
                        self.dashboard.sync(self.sync?.selected, ready: ready)
                        if ready, let choice = self.sync?.selected, !wasReady || previous != choice {
                            self.log?(CWL("Ultra 布局同步完成：{1} · {2}", [choice.layout.name, choice.palette.id]))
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
