import Foundation
import CryptoKit

/// All transport state belongs to the receiver's serial queue. Neither the
/// listener nor the per-lane cipher is reused after the connection closes.
final class UltraSession {
    private enum Kind: String {
        case iap = "E9459FD0-BCAD-4C45-820F-1E72447EF2F2"
        case high = "FF4A6720-F2BE-4F56-A3E1-DB3B4E37D634"
        case normal = "3E2F3C61-AAD0-42CB-A8AA-BF22186DA62E"
        case ui = "07D9F906-8D64-4B54-A808-A20BCA2C51C2"

        var feature: String {
            switch self {
            case .iap: return "iAPChannel"
            case .ui: return "uiSync"
            case .high, .normal: return "vehicleStateProtocol"
            }
        }

        var label: String {
            switch self {
            case .ui, .iap: return feature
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
        var stage = "TCP"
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
    private var clusterSyncGeneration = 0
    private var watchdogTimer: DispatchSourceTimer?
    private var watchdogRenewals: [String: Int] = [:]
    private var nativeUI: UltraNativeUI?
    private var nativeRun = 0
    private var nativeCenterOwned = false
    private var nativeClusterOwned = false
    private var nativeCenterSnapshot: UltraWireObserver.Snapshot?
    private var nativeClusterSnapshot: UltraWireObserver.Snapshot?
    private var clusterTraceCount = 0
    private var ignoredUIFrames = 0
    private var centerSync: UltraSync?
    private var features = Set<String>()
    private var lanes = [Kind: Lane]()
    private var seeds = Set<UInt64>()
    private var timer: DispatchSourceTimer?
    private var loggedVehicle = false
    private var iap = UltraIAPLink()
    private var iapReady = false
    private var iapOpened = false
    private var iapFailed = false
    private var iapMessages = 0
    var sendIAP: ((Data) -> Bool)?
    var onGuidance: ((IAP2Message) -> Void)?
    var log: ((String) -> Void)?

    init(queue: DispatchQueue, peer: String, secret: SymmetricKey, dashboard: UltraDashboard) {
        self.queue = queue
        self.peer = peer
        self.secret = secret
        self.dashboard = dashboard
        vehicle = UltraVehicle(labels: [CWL("电量"), CWL("续航里程"), CWL("前轮胎压"), CWL("后轮胎压")],
                               sample: dashboard.readings, speedScale: dashboard.speedScale)
    }

    var managesPanels: Bool { features.contains("uiSync") }
    var onUIConnected: (() -> Void)?
    private(set) var uiRequested = false

    func negotiate(_ proposed: [String], canDecodeHEVC: Bool) -> [String] {
        if dashboard.attempt == .local {
            log?(CWL("本地仪表使用普通 CarPlay 视频，不请求原厂 uiSync。"))
            return []
        }
        let enabled = UltraProfile.enabled(proposed, installed: dashboard.selection != nil,
                                           canDecodeHEVC: canDecodeHEVC, attempt: dashboard.attempt)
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
        let panels = UltraProfile.panels(displays, center: theme.center, cluster: theme.cluster,
                                         attempt: dashboard.attempt, mainBar: dashboard.mainBar)
        guard panels.count == 2 else { return }
        info["modes"] = UltraProfile.modes(info["modes"] as? [String: Any] ?? [:],
                                           attempt: dashboard.attempt, mainBar: dashboard.mainBar)
        if dashboard.mainBar == .sidebar {
            log?(CWL("Ultra 已请求传统侧栏，110 使用普通主屏，111 保留原厂仪表同步。栏位由 iOS 决定。"))
        }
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
        log?(CWL("Ultra 屏幕声明：{1}，110 → {2}，111 → {3}，已声明 hevcInfo 和 uiSyncInfo。",
                 [dashboard.mainBar == .sidebar ? "110 CarPlay / 111 DPManaged" : "DPManaged", theme.center, theme.cluster]))
    }

    func logClusterStartup() {
        guard managesPanels else { return }
        guard let lane = lanes[.ui] else {
            log?(CWL("Ultra 已协商 uiSync，但尚未收到 130 通道请求，无法发送仪表地图布局。"))
            return
        }
        guard lane.connection != nil else {
            log?(CWL("Ultra 已收到 130 通道请求，仍在等待连接。"))
            return
        }
        if !dashboard.clusterLayoutSynchronized {
            log?(CWL("Ultra 130 已连接，仪表布局尚未同步。主屏同步不能代替仪表同步。"))
        }
    }

    var uiStatus: String {
        guard managesPanels else { return "off" }
        guard let lane = lanes[.ui] else { return "no-SETUP" }
        guard lane.connection != nil else { return "no-TCP" }
        let center: String
        if dashboard.mainBar == .sidebar {
            center = "standard"
        } else if nativeCenterOwned {
            center = flag(nativeCenterSnapshot?.ready == true)
        } else {
            center = flag(centerSync?.ready == true)
        }
        let cluster: String
        if nativeClusterOwned {
            cluster = flag(nativeClusterSnapshot?.ready == true)
        } else {
            cluster = flag(sync?.ready == true)
        }
        return "center=" + center + ",cluster=" + cluster
    }

    // Request the independent link only after RECORD and the event socket
    // are both ready. Never feed accessory data to the vehicle or UI decoders.
    func startIAP() {
        guard features.contains("iAPChannel") else { return }
        iapReady = true
        guard !iapOpened, !iapFailed,
              let packet = try? iap.opening(), let sendIAP else { return }
        iapOpened = sendIAP(packet)
        log?(CWL("Ultra iAPChannel：已发送链路探测和 SYN {1}。", [flag(iapOpened)]))
    }

    func receiveIAP(_ data: Data) {
        guard features.contains("iAPChannel"), !iapFailed, !data.isEmpty else { return }
        do {
            let linked = iap.linked
            let result = try iap.receive(data)
            for reply in result.replies {
                guard sendIAP?(reply) == true else { throw ProtocolError.malformed("iAPChannel ACK") }
            }
            if iap.linked && !linked {
                log?(CWL("Ultra iAPChannel：iAP2 链路协商完成。"))
            }
            for message in result.messages {
                iapMessages += 1
                if iapMessages <= 6 {
                    log?(CWL("Ultra iAPChannel 收到控制消息 {1}。", [String(format: "0x%04X", message.id)]))
                }
                if message.id == 0x5201 || message.id == 0x5202 { onGuidance?(message) }
            }
        } catch {
            if let lane = lanes[.iap] { close(lane.id) }
            iapFailed = true
            log?(CWL("Ultra iAPChannel 链路异常，暂停此通道，保留视频和布局同步。"))
        }
    }

    func logIAPStatus() {
        guard features.contains("iAPChannel") else { return }
        log?(CWL("Ultra iAPChannel：130 请求 {1}，TCP {2}，链路 {3}，控制消息 {4}。",
                 [flag(lanes[.iap] != nil), flag(lanes[.iap]?.connection != nil),
                  flag(iap.linked && !iapFailed), String(iapMessages)]))
    }

    var usesConsole: Bool {
        dashboard.mainBar == .factory && dashboard.attempt == .managed &&
            managesPanels && dashboard.negotiated?.consoleProfile != nil
    }
    var onConsoleRetry: ((Bool) -> Void)?
    private var centerFrames = 0
    private var lastSample: UltraCenterSample?
    private var centerLogs = 0
    private var confirmedLogged = false
    private var retryCount = 0
    private var probeID = 0

    // VT delivers on its own callback thread. Keep only the timestamp and
    // aggregate luma, and route all protocol work to the owning media queue.
    func decodedCenter(_ seconds: Double?, sample: UltraCenterSample?) {
        queue.async { [weak self] in
            guard let self else { return }
            if self.nativeUI != nil && self.nativeCenterOwned {
                self.centerFrames += 1
                return
            }
            guard self.centerSync?.console != nil else { return }
            self.centerFrames += 1
            self.centerSync?.consoleFrame(seconds)
            if let sample {
                let changed = self.lastSample?.blank != sample.blank
                self.lastSample = sample
                if changed {
                    self.reportConsole(sample.blank ? "flat" : "content", pts: seconds != nil)
                }
            }
            self.checkConfirmation()
        }
    }

    private func checkConfirmation() {
        guard let console = centerSync?.console else { return }
        if console.confirmed && !confirmedLogged { reportConsole("confirmed") }
        confirmedLogged = console.confirmed
    }

    private func reportConsole(_ event: String, pts: Bool? = nil) {
        guard let console = centerSync?.console else { return }
        let sample = lastSample.map { "\($0.minimum)–\($0.maximum)" } ?? "—"
        let time = pts.map { " pts=" + flag($0) } ?? ""
        let detail = console.status + " frames=\(centerFrames) Y=\(sample)" + time
        guard centerLogs < 32 || event == "confirmed" || event == "retry" else { return }
        centerLogs += 1
        log?(CWL("Ultra 主屏 110 诊断（{1}） {2}", [event, detail]))
    }

    private func armConsole(_ lane: Lane) {
        guard centerSync?.console != nil else { return }
        probeID &+= 1
        let run = probeID
        centerLogs = 0
        retryCount = 0
        confirmedLogged = false
        reportConsole("REQUEST_LAYOUT+ALLOW_LAYOUT_CHANGE")
        // A static placeholder may be the only frame the phone ever sends.
        // Recheck on a timer independent of packet arrivals, without restarting
        // either stream, releasing resources, or resetting the cluster.
        for delay in [1, 3, 6, 10] {
            queue.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self, weak lane] in
                guard let self, let lane, self.lanes[.ui] === lane, self.probeID == run,
                      !self.nativeCenterOwned, self.centerSync?.ready == true,
                      let console = self.centerSync?.console,
                      let display = self.dashboard.negotiated?.center else { return }
                let blank = self.lastSample?.blank == true || self.centerFrames == 0
                let retry = delay >= 3 && delay < 10 && self.retryCount < 2 &&
                    (blank || (!console.confirmed && self.retryCount == 0))
                do {
                    if delay == 1 || retry {
                        let packets = try self.centerSync?.refreshConsole(display: display, layout: retry) ?? []
                        for packet in packets { try lane.send(UltraFrames.pack(packet)) }
                    }
                    if retry {
                        self.retryCount += 1
                        self.onConsoleRetry?(blank && self.dashboard.view != .cluster && delay >= 6)
                    }
                    self.reportConsole(retry ? "retry" : "check")
                } catch {
                    self.reportConsole("send-failed")
                }
            }
        }
    }

    private func logWatchdogRenewal(display: String, session: Int) {
        let count = (watchdogRenewals[display] ?? 0) + 1
        watchdogRenewals[display] = count
        guard count <= 4 else { return }
        log?(CWL("Ultra 130 布局握手超时，已换用新会话 {1}（{2}）。", [String(session), display]))
    }

    private func ensureWatchdogTimer(_ lane: Lane) {
        guard watchdogTimer == nil, !managedSidebar else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250),
                       leeway: .milliseconds(50))
        timer.setEventHandler { [weak self, weak lane] in
            guard let self, let lane, self.lanes[.ui] === lane else { return }
            self.checkWatchdogs(lane)
        }
        watchdogTimer = timer
        timer.resume()
    }

    private func checkWatchdogs(_ lane: Lane) {
        guard !managedSidebar, let theme = dashboard.negotiated else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if !nativeClusterOwned, let current = sync {
            var state = current
            do {
                let packet = try state.watchdog(display: theme.cluster, now: now)
                sync = state
                if let packet {
                    try lane.send(UltraFrames.pack(packet))
                    logWatchdogRenewal(display: theme.cluster, session: state.sessionNumber)
                }
            } catch {
                sync = state
                log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
            }
        }
        if dashboard.mainBar == .factory, !nativeCenterOwned, let current = centerSync {
            var state = current
            do {
                let packet = try state.watchdog(display: theme.center, now: now)
                centerSync = state
                if let packet {
                    try lane.send(UltraFrames.pack(packet))
                    logWatchdogRenewal(display: theme.center, session: state.sessionNumber)
                }
            } catch {
                centerSync = state
                log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
            }
        }
    }

    private var managedSidebar: Bool {
        dashboard.attempt == .managed && dashboard.mainBar == .sidebar
    }

    private func createCenterSync(theme: UltraTheme, selection: UltraSelection,
                                  initialSession: Int = 0) -> UltraSync {
        var center = selection
        center.dark = dashboard.consoleDark
        if usesConsole, let profile = theme.consoleProfile {
            return UltraSync(console: profile, selection: center,
                             initialSession: initialSession)
        }
        return UltraSync(layouts: [], selection: center, drivesCluster: false,
                         initialSession: initialSession)
    }

    private func beginUI(_ lane: Lane, attempt: Int) {
        if managedSidebar {
            beginSidebarUI(lane, attempt: attempt)
        } else {
            beginFactoryUI(lane, attempt: attempt)
        }
    }

    // Managed sidebar preserves HEAD's original retry cadence: attempts at
    // 0, 1, 3 and 6 seconds, then delayed replay of the pending handshake.
    private func beginSidebarUI(_ lane: Lane, attempt: Int) {
        guard lanes[.ui] === lane, let theme = dashboard.negotiated else { return }
        if sync?.ready == true && (dashboard.mainBar == .sidebar || centerSync?.ready == true) { return }
        guard attempt <= 4 else {
            log?(CWL("Ultra 130 布局握手超时：{1}，继续等待手机响应。", [uiStatus]))
            if let current = sync, let packet = current.pendingClusterHandshake {
                let session = current.sessionNumber
                for seconds in [10, 40] {
                    queue.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self, weak lane] in
                        guard let self, let lane, self.lanes[.ui] === lane,
                              self.dashboard.view != .main,
                              self.sync?.sessionNumber == session,
                              self.sync?.pendingClusterHandshake == packet else { return }
                        do {
                            try lane.send(UltraFrames.pack(packet))
                            self.log?(CWL("Ultra 130 仪表仍未同步，按原会话序号 {1} 补发握手。",
                                          [String(session)]))
                        } catch {
                            self.log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
                        }
                    }
                }
            }
            if sync?.ready != true && clusterTraceCount == 0 {
                log?(CWL("Ultra 130 仪表未应答，未发送地图请求。主题 {1}，版本 {2}，忽略帧数 {3}。",
                         [theme.identifier, String(theme.version), String(ignoredUIFrames)]))
            }
            return
        }
        do {
            if let reset = try sync?.bootstrapCluster(display: theme.cluster, attempt: attempt) {
                try lane.send(UltraFrames.pack(reset))
            }
            if let state = sync, !state.ready {
                log?(CWL("Ultra 130 仪表等待确认，序号 {1}，布局 {2}，尚未发送地图布局请求。",
                         [String(state.sessionNumber), state.selected.layout.name]))
            }
            if sync?.awaitingPeerConfirmation == true {
                log?(CWL("Ultra 130 重发仪表 RESET_COMPLETE，等待手机确认。"))
            } else {
                log?(CWL("Ultra 130 已发送 RESET，第 {1} 次，{2}。", [String(attempt), uiStatus]))
            }
            queue.asyncAfter(deadline: .now() + .seconds(attempt)) { [weak self, weak lane] in
                guard let lane else { return }
                self?.beginSidebarUI(lane, attempt: attempt + 1)
            }
        } catch {
            log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
            close(lane.id)
        }
    }

    private func beginFactoryUI(_ lane: Lane, attempt: Int) {
        guard lanes[.ui] === lane, let theme = dashboard.negotiated, nativeUI == nil,
              !managedSidebar, attempt == 1 else { return }
        if sync?.ready == true && centerSync?.ready == true { return }
        let now = ProcessInfo.processInfo.systemUptime
        do {
            if let reset = try sync?.bootstrapCluster(display: theme.cluster, attempt: 1, at: now) {
                try lane.send(UltraFrames.pack(reset))
            }
            if let state = sync, !state.ready {
                log?(CWL("Ultra 130 仪表等待确认，序号 {1}，布局 {2}，尚未发送地图布局请求。",
                         [String(state.sessionNumber), state.selected.layout.name]))
                log?(CWL("Ultra 130 已发送 RESET，第 {1} 次，{2}。", ["1", uiStatus]))
            }
            // Start the instrument panel first. Allow a phone-initiated center
            // RESET before proactively starting the independent center session.
            if dashboard.mainBar == .factory, centerSync?.sessionNumber == 0 {
                let display = theme.center
                queue.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self, weak lane] in
                    guard let self, let lane, self.lanes[.ui] === lane, self.nativeUI == nil,
                          !self.managedSidebar, self.centerSync?.sessionNumber == 0 else { return }
                    do {
                        if var state = self.centerSync {
                            let reset = try state.begin(display: display,
                                                        at: ProcessInfo.processInfo.systemUptime)
                            self.centerSync = state
                            try lane.send(UltraFrames.pack(reset))
                        }
                    } catch { self.reportConsole("reset-failed") }
                }
            }
            ensureWatchdogTimer(lane)
        } catch {
            log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
        }
    }

    private func configureSwiftUI(_ lane: Lane, theme: UltraTheme, selection: UltraSelection) {
        sync = UltraSync(layouts: theme.layouts, selection: selection,
                         acceptPeerReset: managedSidebar,
                         requiresDark: theme.requiresDarkCluster)
        clusterSyncGeneration &+= 1
        if dashboard.mainBar == .sidebar {
            centerSync = nil
        } else {
            centerSync = createCenterSync(theme: theme, selection: selection)
        }
        if managedSidebar {
            beginSidebarUI(lane, attempt: 1)
        } else {
            beginFactoryUI(lane, attempt: 1)
        }
    }

    private func startSwiftFallback(_ lane: Lane, display: String,
                                    afterNativeSession: Int = 0) {
        guard lanes[.ui] === lane, let theme = dashboard.negotiated,
              let selection = dashboard.selection else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let snapshotSession: Int
        if display == theme.center {
            snapshotSession = nativeCenterSnapshot?.session ?? 0
        } else {
            snapshotSession = nativeClusterSnapshot?.session ?? 0
        }
        let initialSession = max(afterNativeSession, snapshotSession)
        do {
            if display == theme.cluster {
                sync = UltraSync(layouts: theme.layouts, selection: selection,
                                 acceptPeerReset: managedSidebar,
                                 requiresDark: theme.requiresDarkCluster,
                                 initialSession: initialSession)
                clusterSyncGeneration &+= 1
                dashboard.sync(nil, ready: false)
                if managedSidebar {
                    beginSidebarUI(lane, attempt: 1)
                } else if let reset = try sync?.begin(display: display, at: now) {
                    try lane.send(UltraFrames.pack(reset))
                }
            } else if display == theme.center, dashboard.mainBar == .factory {
                centerSync = createCenterSync(theme: theme, selection: selection,
                                              initialSession: initialSession)
                if let reset = try centerSync?.begin(display: display, at: now) {
                    try lane.send(UltraFrames.pack(reset))
                }
            }
            if !managedSidebar { ensureWatchdogTimer(lane) }
        } catch {
            log?(CWL("Ultra 130 布局握手发送失败，保留视频会话。"))
        }
    }

    private func nativeOwns(_ display: String, theme: UltraTheme) -> Bool {
        if display == theme.center { return nativeCenterOwned }
        if display == theme.cluster { return nativeClusterOwned }
        return false
    }

    private func startNativeUI(_ lane: Lane, theme: UltraTheme, selection: UltraSelection,
                               profile: UltraConsoleProfile) {
        nativeRun &+= 1
        let run = nativeRun
        var center = selection
        center.dark = dashboard.consoleDark
        let worker = UltraNativeUI(theme: theme, clusterClock: selection, clusterDisplay: theme.cluster,
                                   centerSelection: center, centerDisplay: theme.center,
                                   centerProfile: profile, speedScale: dashboard.speedScale)
        nativeUI = worker
        nativeCenterOwned = true
        nativeClusterOwned = true
        nativeCenterSnapshot = nil
        nativeClusterSnapshot = nil
        sync = nil
        centerSync = nil
        clusterSyncGeneration &+= 1
        worker.onOutgoing = { [weak self, weak lane, weak worker] display, data, generation in
            guard let self, let lane, let worker else { return }
            self.queue.async { [weak self, weak lane] in
                defer { worker.sendFinished() }
                guard let self, let lane, self.lanes[.ui] === lane, self.nativeRun == run,
                      self.nativeUI === worker,
                      self.nativeOwns(display, theme: theme),
                      worker.isCurrent(display: display, generation: generation) else { return }
                do {
                    let envelope = try UltraPack.encode(["displayUUID": display, "data": data] as [String: Any])
                    try lane.send(UltraFrames.pack(envelope))
                } catch {
                    self.log?(CWL("Ultra 130 原厂脚本布局消息发送失败，保留视频会话。"))
                }
            }
        }
        worker.onUpdate = { [weak self, weak lane] display, snapshot, faulted in
            guard let self, let lane else { return }
            self.queue.async { [weak self, weak lane] in
                guard let self, let lane, self.lanes[.ui] === lane, self.nativeRun == run,
                      self.nativeUI != nil,
                      self.nativeOwns(display, theme: theme) else { return }
                self.handleNativeUpdate(display: display, snapshot: snapshot, faulted: faulted,
                                        theme: theme)
            }
        }
        worker.onFailure = { [weak self, weak lane] display, reason, lastSession in
            guard let self, let lane else { return }
            self.queue.async { [weak self, weak lane] in
                guard let self, let lane, self.lanes[.ui] === lane, self.nativeRun == run,
                      self.nativeUI != nil,
                      self.nativeOwns(display, theme: theme) else { return }
                self.handleNativeFailure(display: display, reason: reason, lane: lane,
                                         afterNativeSession: lastSession)
            }
        }
        worker.start()
        log?(CWL("Ultra 130 原厂脚本同步已启用：{1}、{2}。", [theme.center, theme.cluster]))
    }

    private func handleNativeUpdate(display: String, snapshot: UltraWireObserver.Snapshot,
                                    faulted: Bool, theme: UltraTheme) {
        let isCenter = display == theme.center
        if isCenter {
            guard nativeCenterOwned else { return }
        } else if display == theme.cluster {
            guard nativeClusterOwned else { return }
        } else {
            return
        }
        let previous: UltraWireObserver.Snapshot?
        if isCenter {
            previous = nativeCenterSnapshot
            nativeCenterSnapshot = snapshot
        } else {
            previous = nativeClusterSnapshot
            nativeClusterSnapshot = snapshot
            dashboard.sync(snapshot.selected, ready: snapshot.ready && !faulted)
        }
        guard !faulted else { return }
        let wasReady = previous?.ready == true
        if snapshot.ready != wasReady {
            log?(CWL("Ultra 130 屏幕同步：{1}，{2}。", [display, uiStatus]))
        }
        if isCenter {
            if snapshot.ready, snapshot.layoutConfirmed, previous?.layoutConfirmed != true {
                log?(CWL("Ultra 130 主屏原厂脚本已确认布局 {1} · {2}。",
                         [snapshot.selected.layout.name, snapshot.selected.palette.id]))
            }
        } else {
            if snapshot.layoutRequests > (previous?.layoutRequests ?? 0) {
                let choice = snapshot.selected
                log?(CWL("Ultra 130 已发送布局请求（命令 5），布局 {1}，配色 {2}，深色 {3}，组件数 {4}，DCA_Map 区域 {5}。",
                         [choice.layout.name, choice.palette.id, flag(choice.dark),
                          String(choice.layout.remoteComponents.count),
                          flag(choice.layout.zones?["DCA_Map"] != nil)]))
            }
            if snapshot.ready, snapshot.layoutConfirmed,
               (!wasReady || previous?.selected != snapshot.selected ||
                previous?.layoutConfirmed != snapshot.layoutConfirmed) {
                let choice = snapshot.selected
                log?(CWL("Ultra 130 仪表握手就绪，当前布局 {1} · {2}。地图视频请查看 111 采样。",
                         [choice.layout.name, choice.palette.id]))
            }
            if !(previous?.mapConfirmed ?? false), snapshot.mapConfirmed {
                log?(CWL("Ultra 130 手机已确认仪表地图组件，等待 111 视频。"))
            }
        }
    }

    private func handleNativeFailure(display: String, reason: String, lane: Lane,
                                     afterNativeSession: Int) {
        guard let theme = dashboard.negotiated else { return }
        if display == theme.center {
            guard nativeCenterOwned else { return }
            nativeCenterOwned = false
            log?(CWL("Ultra 130 主屏原厂脚本不可用（{1}），本屏改用 Swift 回退。", [reason]))
        } else if display == theme.cluster {
            guard nativeClusterOwned else { return }
            nativeClusterOwned = false
            log?(CWL("Ultra 130 仪表原厂脚本不可用（{1}），保留主屏会话并回退本屏。", [reason]))
        } else {
            return
        }
        startSwiftFallback(lane, display: display, afterNativeSession: afterNativeSession)
        if !nativeCenterOwned && !nativeClusterOwned {
            let worker = nativeUI
            nativeUI = nil
            nativeRun &+= 1
            worker?.stop()
        }
    }

    private func receiveClusterSwift(_ panel: UltraPack.Map, lane: Lane, theme: UltraTheme) throws {
        let id = theme.cluster
        let wasReady = sync?.ready == true
        let previous = sync?.selected
        let previousRequest = sync?.mapRequestID
        let mapWasConfirmed = sync?.mapConfirmed == true
        let ignoredBefore = sync?.ignoredPeerResets ?? 0
        let waitingBefore = sync?.awaitingPeerConfirmation == true
        let replies = try sync?.receive(panel: panel, at: ProcessInfo.processInfo.systemUptime) ?? []
        if managedSidebar {
            if !waitingBefore, sync?.awaitingPeerConfirmation == true {
                log?(CWL("Ultra 130 已响应手机发起的仪表 RESET，保留手机会话序号。"))
            }
        } else {
            if !waitingBefore, sync?.awaitingPeerConfirmation == true {
                log?(CWL("Ultra 130 收到手机发起的仪表 RESET，已启用新会话 {1}。",
                         [String(sync?.sessionNumber ?? 0)]))
            }
            if (sync?.ignoredPeerResets ?? 0) > ignoredBefore {
                log?(CWL("Ultra 130 忽略同时到达的仪表 RESET，继续等待手机会话 {1}。",
                         [String(sync?.sessionNumber ?? 0)]))
            }
        }
        for reply in replies { try lane.send(UltraFrames.pack(reply)) }
        let ready = sync?.ready == true
        if ready != wasReady {
            log?(CWL("Ultra 130 屏幕同步：{1}，{2}。", [id, uiStatus]))
        }
        if let trace = sync?.clusterTrace, clusterTraceCount < 24 {
            clusterTraceCount += 1
            log?(CWL("Ultra 130 仪表接收 {1}，应答 {2}，同步 {3}。",
                     [trace, String(replies.count), flag(ready)]))
        }
        if ready, let state = sync, state.mapRequestID != previousRequest {
            let request = state.mapRequestID
            let generation = clusterSyncGeneration
            let choice = state.selected
            let layout = choice.layout
            queue.asyncAfter(deadline: .now() + .seconds(2)) { [weak self, weak lane] in
                guard let self, let lane, self.lanes[.ui] === lane, !self.nativeClusterOwned,
                      self.clusterSyncGeneration == generation,
                      let packet = self.sync?.retryMapIfNeeded(request) else { return }
                do {
                    try lane.send(UltraFrames.pack(packet))
                    self.log?(CWL("Ultra 130 地图请求未收到确认，已按原序号重发一次。"))
                } catch {
                    self.log?(CWL("Ultra 130 地图请求重发失败，保留视频会话。"))
                }
            }
            log?(CWL("Ultra 130 已发送布局请求（命令 5），布局 {1}，配色 {2}，深色 {3}，组件数 {4}，DCA_Map 区域 {5}。",
                     [layout.name, choice.palette.id, flag(choice.dark), String(layout.remoteComponents.count),
                      flag(layout.zones?["DCA_Map"] != nil)]))
        }
        dashboard.sync(sync?.selected, ready: ready)
        if ready, let choice = sync?.selected, !wasReady || previous != choice {
            log?(CWL("Ultra 130 仪表握手就绪，当前布局 {1} · {2}。地图视频请查看 111 采样。",
                     [choice.layout.name, choice.palette.id]))
        }
        if !mapWasConfirmed, sync?.mapConfirmed == true {
            log?(CWL("Ultra 130 手机已确认仪表地图组件，等待 111 视频。"))
        }
    }

    private func receiveCenterSwift(_ panel: UltraPack.Map, lane: Lane, theme: UltraTheme) {
        let id = theme.center
        let wasReady = centerSync?.ready == true
        let replies: [Data]
        do {
            replies = try centerSync?.receive(panel: panel, at: ProcessInfo.processInfo.systemUptime) ?? []
        } catch {
            reportConsole("invalid-message")
            return
        }
        do {
            for reply in replies { try lane.send(UltraFrames.pack(reply)) }
        } catch {
            reportConsole("send-failed")
            return
        }
        let ready = centerSync?.ready == true
        if ready != wasReady {
            log?(CWL("Ultra 130 屏幕同步：{1}，{2}。", [id, uiStatus]))
        }
        if ready && !wasReady { armConsole(lane) }
        if !ready && wasReady { probeID &+= 1 }
        if let code = centerSync?.lastConsoleCommand, code != 2 && code != 9 {
            reportConsole("RX " + String(code))
        }
        checkConfirmation()
    }

    private func receiveUI(_ frame: UltraFrames.Frame, lane: Lane) throws {
        guard let theme = dashboard.negotiated else { return }
        guard frame.isUICommand else {
            ignoredUIFrames += 1
            if ignoredUIFrames <= 2 {
                log?(CWL("Ultra 130 忽略非标准布局帧，comm={1}，sync={2}，长度 {3}。",
                         [flag(frame.isCommunication), flag(frame.receipt != nil), String(frame.message.count)]))
            }
            return
        }
        let panel = try UltraPack.decode(frame.message)
        guard let id = panel["displayUUID"] as? String, id == theme.center || id == theme.cluster else {
            log?(CWL("Ultra 130 忽略未知的物理屏幕。"))
            return
        }
        let center = id == theme.center
        // Standard main video has no Wallpaper session. In particular an
        // unsolicited center RESET must not start a competing factory layout.
        if center && dashboard.mainBar == .sidebar { return }
        if let worker = nativeUI, (center ? nativeCenterOwned : nativeClusterOwned) {
            guard let body = panel["data"] as? Data, !body.isEmpty, body.count <= 512 * 1024,
                  body.starts(with: "bplist00".utf8) else {
                ignoredUIFrames += 1
                if ignoredUIFrames <= 2 {
                    log?(CWL("Ultra 130 忽略原厂脚本的空或无效布局载荷。"))
                }
                return
            }
            let normalized = UltraIncomingPlist.normalize(body) ?? body
            worker.receive(display: id, data: normalized)
            return
        }
        var routed = panel
        if let body = panel["data"] as? Data, let normalized = UltraIncomingPlist.normalize(body) {
            routed["data"] = normalized
        }
        if center {
            receiveCenterSwift(routed, lane: lane, theme: theme)
        } else {
            do {
                try receiveClusterSwift(routed, lane: lane, theme: theme)
            } catch {
                // Keep the healthy center session and video lane alive. Only
                // this display restarts its independent Swift session.
                log?(CWL("Ultra 130 仪表布局消息处理失败，已隔离并重建本屏同步。"))
                startSwiftFallback(lane, display: theme.cluster,
                                   afterNativeSession: sync?.sessionNumber ?? 0)
            }
        }
    }

    func open(_ request: [String: Any], verified: CarPlayMediaSession.VerifiedMediaStreams?) throws -> [String: Any]? {
        guard let uuid = request["clientTypeUUID"] as? String, let kind = Kind(rawValue: uuid.uppercased()),
              features.contains(kind.feature), lanes[kind] == nil, seeds.count < 64 else { return nil }
        guard let seed = UltraFrames.streamID(request["seed"]), !seeds.contains(seed) else { return nil }
        try verified?.checkScreenID(seed)
        let listener = try MediaTCPListener(queue: queue, peerAddress: peer)
        verified?.rememberScreenID(seed)
        seeds.insert(seed)
        // LIVI reserves streamID 1 for iAP even if another service opens first.
        let id = UltraProfile.streamID(isIAP: kind == .iap, reserved: features.contains("iAPChannel"),
                                       ordinal: seeds.count)
        let lane = Lane(id: id, listener: listener, secret: secret, seed: String(seed))
        lanes[kind] = lane
        if kind == .iap && iapFailed {
            iap = UltraIAPLink()
            iapFailed = false
            iapOpened = false
        }
        if kind == .ui { uiRequested = true }
        log?(CWL("Ultra 已接受 130 请求：{1}", [kind.label]))
        listener.onConnection = { [weak self, weak lane] client in
            guard let self, let lane, self.lanes[kind] === lane, lane.connection == nil else { client.stop(); return }
            lane.listener.stop()
            lane.connection = client
            self.log?(CWL("Ultra 通道 130 已连接：{1}", [kind.label]))
            client.reportsTerminalState = true
            client.onClose = { [weak self, weak lane] end in
                guard let self, let lane, self.lanes[kind] === lane else { return }
                self.close(lane.id)
                let reason: String
                switch end {
                case .eof: reason = "EOF"
                case .ioError(let code): reason = "IO " + String(code)
                case .rejectedInput: reason = "rejectedInput"
                }
                self.log?(CWL("Ultra 130 断开：{1}，原因 {2}，阶段 {3}。", [kind.label, reason, lane.stage]))
            }
            client.onBytes = { [weak self, weak lane] bytes in
                guard let self, let lane, self.lanes[kind] === lane else { return }
                lane.stage = "transport"
                let plain = try lane.cipher.receive(bytes)
                lane.stage = "framing"
                for frame in try lane.frames.receive(plain) {
                    lane.stage = "ack"
                    if let receipt = frame.receipt { try lane.send(receipt) }
                    guard !frame.message.isEmpty else { continue }
                    if kind == .iap {
                        lane.stage = "iAPChannel"
                        if frame.isCommunication { self.receiveIAP(frame.message) }
                        guard self.lanes[kind] === lane else { return }
                        continue
                    }
                    lane.stage = kind == .ui ? "uiSync" : "vehicle"
                    if kind == .ui {
                        do { try self.receiveUI(frame, lane: lane) }
                        catch {
                            self.log?(CWL("Ultra 130 布局消息处理失败，已停止本次布局同步。"))
                            throw error
                        }
                    } else if let reply = try self.vehicle.receive(frame.message) {
                        lane.stage = "reply"
                        try lane.send(UltraFrames.pack(reply))
                        if !self.loggedVehicle {
                            self.loggedVehicle = true
                            self.log?(CWL("Ultra 已响应车辆状态请求（只读）。"))
                        }
                    }
                }
            }
            if kind == .ui, let selection = self.dashboard.selection, let theme = self.dashboard.negotiated {
                if UltraNativeScriptPolicy.enabled(attempt: self.dashboard.attempt,
                                                   mainBar: self.dashboard.mainBar, theme: theme),
                   let console = theme.consoleProfile {
                    self.startNativeUI(lane, theme: theme, selection: selection, profile: console)
                } else {
                    self.configureSwiftUI(lane, theme: theme, selection: selection)
                }
            } else if kind == .normal || kind == .high { self.startNotifications() }
            client.start()
            if kind == .iap && self.iapReady { self.startIAP() }
            if kind == .ui { self.onUIConnected?() }
        }
        return ["type": 130, "streamID": lane.id, "dataPort": listener.port]
    }

    private func startNotifications() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(500))
        source.setEventHandler { [weak self] in
            guard let self, let lane = self.lanes[.normal]?.connection != nil ? self.lanes[.normal] : self.lanes[.high],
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
        if kind == .iap {
            iap = UltraIAPLink()
            iapOpened = false
            iapFailed = false
            iapMessages = 0
        }
        if kind == .ui {
            probeID &+= 1
            centerFrames = 0
            lastSample = nil
            sync = nil
            centerSync = nil
            clusterSyncGeneration &+= 1
            watchdogTimer?.cancel(); watchdogTimer = nil
            watchdogRenewals.removeAll()
            let worker = nativeUI
            nativeUI = nil
            nativeRun &+= 1
            nativeCenterOwned = false
            nativeClusterOwned = false
            nativeCenterSnapshot = nil
            nativeClusterSnapshot = nil
            worker?.stop()
            clusterTraceCount = 0
            ignoredUIFrames = 0
            dashboard.sync(nil, ready: false)
        }
        if lanes[.high] == nil && lanes[.normal] == nil {
            timer?.cancel(); timer = nil
            vehicle.resetSubscriptions()
        }
    }

    func stop() {
        iapReady = false
        for lane in Array(lanes.values) { close(lane.id) }
    }
}

/// Serialized owner of the two signed Luau UI VMs. Network callbacks only
/// enqueue bounded inputs and outgoing sends; VM work stays on this queue.
private final class UltraNativeUI: @unchecked Sendable {
    private let queue = DispatchQueue(label: "CarWithin.ultra.native-ui", qos: .userInitiated)
    private let theme: UltraTheme
    private let clusterDisplay: String
    private let centerDisplay: String
    private let clusterSelection: UltraSelection
    private let centerSelection: UltraSelection
    private let centerProfile: UltraConsoleProfile
    private let speedScale: UltraSpeedScale
    private var session: UltraScriptSession?
    private var timer: DispatchSourceTimer?
    private var observers: [String: UltraWireObserver] = [:]
    private var published: [String: UltraWireObserver.Snapshot] = [:]
    private var publishedFault: [String: Bool] = [:]
    private var active = Set<String>()
    private var failedReported = Set<String>()
    private var incoming: [(display: String, data: Data)] = []
    private var incomingBytes = 0
    private var pendingOut = 0
    private var stopped = false
    private var startedAt = 0.0
    private var lastClock = -Double.infinity
    private var lock = NSLock()
    private var generations: [String: UInt64] = [:]
    private var alive = true
    private let maxIncoming = 64
    private let maxIncomingBytes = 2 * 1024 * 1024
    private let maxPendingOut = 48
    private let maxOutPerTick = 8
    var onOutgoing: ((String, Data, UInt64) -> Void)?
    var onUpdate: ((String, UltraWireObserver.Snapshot, Bool) -> Void)?
    var onFailure: ((String, String, Int) -> Void)?

    init(theme: UltraTheme, clusterClock: UltraSelection, clusterDisplay: String,
         centerSelection: UltraSelection, centerDisplay: String,
         centerProfile: UltraConsoleProfile, speedScale: UltraSpeedScale) {
        self.theme = theme
        self.clusterSelection = clusterClock
        self.clusterDisplay = clusterDisplay
        self.centerSelection = centerSelection
        self.centerDisplay = centerDisplay
        self.centerProfile = centerProfile
        self.speedScale = speedScale
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.isAlive() else { return }
            self.begin()
        }
    }

    func stop() {
        lock.lock()
        alive = false
        lock.unlock()
        // Keep the worker alive until teardown runs on its owning queue.
        queue.async { self.shutdown() }
    }

    func receive(display: String, data: Data) {
        queue.async { [weak self] in
            guard let self, !self.stopped, self.observers[display] != nil else { return }
            guard data.count > 0, data.count <= 512 * 1024 else { return }
            guard self.incoming.count < self.maxIncoming,
                  self.incomingBytes <= self.maxIncomingBytes - data.count else { return }
            self.incoming.append((display, data))
            self.incomingBytes += data.count
        }
    }

    func sendFinished() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.pendingOut > 0 { self.pendingOut -= 1 }
        }
    }

    private func isAlive() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return alive
    }

    func isCurrent(display: String, generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return alive && generations[display] == generation
    }

    private func failureCategory(_ text: String) -> String {
        if text.contains("budget") || text.contains("timed out") { return "timeout" }
        if text.contains("missing resource") { return "resource" }
        if text.contains("allocation") || text.contains("memory") { return "memory" }
        if text.contains("archive") || text.contains("ZIP") { return "archive" }
        return "script"
    }

    private func begin() {
        guard !stopped, isAlive() else { return }
        do {
            let session = try theme.openScriptUI()
            self.session = session
            let centerLayouts = [UltraLayout(
                id: centerProfile.id, name: centerProfile.name, active: [:],
                palettes: centerProfile.palettes.map {
                    UltraLayout.Palette(id: $0, light: "", dark: "")
                })]
            observers[centerDisplay] = UltraWireObserver(
                display: centerDisplay, drivesCluster: false, layouts: centerLayouts,
                selection: centerSelection, requiresDark: centerProfile.requiresDark,
                automaticDark: centerSelection.dark)
            observers[clusterDisplay] = UltraWireObserver(
                display: clusterDisplay, drivesCluster: true, layouts: theme.layouts,
                selection: clusterSelection, requiresDark: theme.requiresDarkCluster,
                automaticDark: clusterSelection.dark)
            _ = session.setConnected(true)
            let centerStarted = session.start(display: centerDisplay, layout: centerProfile.id,
                                              palette: centerProfile.palette,
                                              dark: centerSelection.dark, speedScale: speedScale)
            let clusterStarted = session.start(display: clusterDisplay,
                                               layout: clusterSelection.layout.id,
                                               palette: clusterSelection.palette.id,
                                               dark: clusterSelection.dark, speedScale: speedScale)
            if centerStarted {
                active.insert(centerDisplay)
            } else {
                reportFailure(centerDisplay, reason: failureCategory(session.error(centerDisplay)))
            }
            if clusterStarted {
                active.insert(clusterDisplay)
            } else {
                reportFailure(clusterDisplay, reason: failureCategory(session.error(clusterDisplay)))
            }
            if active.isEmpty {
                flushUpdates(force: true)
                shutdown()
                return
            }
            updateGenerations(session)
            flushUpdates(force: true)
            startedAt = ProcessInfo.processInfo.systemUptime
            lastClock = 0
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(4))
            timer.setEventHandler { [weak self] in self?.step() }
            self.timer = timer
            timer.resume()
        } catch {
            reportFailure(centerDisplay, reason: "archive")
            reportFailure(clusterDisplay, reason: "archive")
            flushUpdates(force: true)
            shutdown()
        }
    }

    private func reportFailure(_ display: String, reason: String) {
        guard !failedReported.contains(display) else { return }
        failedReported.insert(display)
        active.remove(display)
        onFailure?(display, reason, observers[display]?.state.session ?? 0)
    }

    private func updateGenerations(_ session: UltraScriptSession) {
        var map: [String: UInt64] = [:]
        map[centerDisplay] = session.messageGeneration(centerDisplay)
        map[clusterDisplay] = session.messageGeneration(clusterDisplay)
        lock.lock()
        if alive { generations = map }
        lock.unlock()
    }

    private func flushUpdates(force: Bool) {
        for display in [centerDisplay, clusterDisplay] {
            guard let observer = observers[display] else { continue }
            let snapshot = observer.state
            let faulted = failedReported.contains(display)
            if !force && published[display] == snapshot && publishedFault[display] == faulted {
                continue
            }
            published[display] = snapshot
            publishedFault[display] = faulted
            onUpdate?(display, snapshot, faulted)
        }
    }

    private func checkFaults(_ session: UltraScriptSession) {
        for display in Array(active) {
            if session.faulted(display) {
                reportFailure(display, reason: failureCategory(session.error(display)))
            }
        }
    }

    private func step() {
        guard !stopped, let session else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = max(0, now - startedAt)
        if seconds < lastClock { return }
        lastClock = seconds
        // Deliver received phone commands before any script timer resumes.
        var processed = 0
        while processed < 32, let item = incoming.first {
            if failedReported.contains(item.display) || session.faulted(item.display) {
                if !failedReported.contains(item.display) {
                    reportFailure(item.display, reason: failureCategory(session.error(item.display)))
                }
                incoming.removeFirst()
                incomingBytes -= item.data.count
                continue
            }
            if session.receive(item.data, display: item.display) {
                incoming.removeFirst()
                incomingBytes -= item.data.count
                processed += 1
                if var observer = observers[item.display] {
                    observer.observeIncoming(item.data)
                    observers[item.display] = observer
                }
            } else if session.faulted(item.display) {
                reportFailure(item.display, reason: failureCategory(session.error(item.display)))
                incoming.removeFirst()
                incomingBytes -= item.data.count
            } else {
                break
            }
        }
        let healthy = session.tick(seconds)
        if healthy < 0 {
            // A backwards clock cannot happen with monotonic uptime; skip this
            // turn instead of faulting both display VMs.
            return
        }
        checkFaults(session)
        if active.isEmpty {
            flushUpdates(force: true)
            shutdown()
            return
        }
        updateGenerations(session)
        var taken = 0
        while taken < maxOutPerTick, pendingOut < maxPendingOut,
              let outgoing = session.takeOutgoing() {
            if failedReported.contains(outgoing.display) ||
                session.faulted(outgoing.display) ||
                session.messageGeneration(outgoing.display) != outgoing.generation {
                continue
            }
            if var observer = observers[outgoing.display] {
                observer.observeOutgoing(outgoing.data)
                observers[outgoing.display] = observer
            }
            pendingOut += 1
            onOutgoing?(outgoing.display, outgoing.data, outgoing.generation)
            taken += 1
        }
        updateGenerations(session)
        flushUpdates(force: false)
    }

    private func shutdown() {
        guard !stopped else { return }
        stopped = true
        timer?.cancel()
        timer = nil
        lock.lock()
        alive = false
        lock.unlock()
        if let session {
            _ = session.setConnected(false)
            self.session = nil
        }
        incoming.removeAll()
        incomingBytes = 0
        observers.removeAll()
        published.removeAll()
        publishedFault.removeAll()
        active.removeAll()
        onOutgoing = nil
        onUpdate = nil
        onFailure = nil
    }
}
