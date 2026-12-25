import Foundation
import Network
import Darwin

struct CarPlayPhonePoke {
    let deviceID: String
    let sourceVersion: String
    let localAddresses: Set<String>
}

/// Observes the phone's CarPlay control service. Discovery is diagnostic until a
/// service can be matched to the intended phone; never triggers unrelated peers.
final class CarPlayControlBrowser {
    private var browser: NWBrowser?
    private var poker: CarPlayControlPoker?
    var onLog: ((String) -> Void)?
    func start(poke: CarPlayPhonePoke? = nil) {
        stop()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_carplay-ctrl._tcp", domain: nil), using: .tcp)
        self.browser = browser
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed(let error) = state {
                self?.onLog?(CWL("CarPlay 控制服务发现失败：{1}", [String(describing: error.localizedDescription)]))
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.onLog?(CWL("发现 {1} 个 CarPlay 控制服务", [String(describing: results.count)]))
            for result in results { self?.onLog?(CWL("CarPlay 控制端点：{1}", [String(describing: result.endpoint)])) }
        }
        browser.start(queue: .main)
        if let poke {
            let poker = CarPlayControlPoker(poke: poke, onLog: { [weak self] message in self?.onLog?(message) })
            self.poker = poker
            poker.start()
        }
    }
    func stop() {
        browser?.cancel(); browser = nil
        poker?.stop(); poker = nil
    }
}

extension ReceiverConfiguration {
    var carPlayPhonePoke: CarPlayPhonePoke? {
        guard carPlayNetworkExperiment == .phonePoke else { return nil }
        return CarPlayPhonePoke(deviceID: deviceID,
                                sourceVersion: Self.airPlaySourceVersion,
                                localAddresses: Self.localAddressStrings())
    }
}

/// Resolves the iPhone's `_carplay-ctrl._tcp` service on this device's own addresses
/// and sends the JSON-free CarPlay control poke `GET /ctrl-int/1/connect`.
private final class CarPlayControlPoker: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let poke: CarPlayPhonePoke
    private let onLog: (String) -> Void
    private let maxAttempts = 7
    private let retryInterval: TimeInterval = 1.5
    private let timeout: TimeInterval = 3
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var attemptedTargets = Set<String>()
    private var connections: [NWConnection] = []
    private var stopped = true

    init(poke: CarPlayPhonePoke, onLog: @escaping (String) -> Void) {
        self.poke = poke
        self.onLog = onLog
        super.init()
    }

    func start() {
        if Thread.isMainThread { begin() }
        else { DispatchQueue.main.async { [weak self] in self?.begin() } }
    }

    func stop() {
        if Thread.isMainThread { cancel() }
        else { DispatchQueue.main.async { [weak self] in self?.cancel() } }
    }

    private func begin() {
        cancel()
        stopped = false
        let browser = NetServiceBrowser()
        browser.delegate = self
        self.browser = browser
        log(CWL("CarPlay Phone poke 开始查找 _carplay-ctrl._tcp"))
        browser.searchForServices(ofType: "_carplay-ctrl._tcp.", inDomain: "local.")
    }

    private func cancel() {
        stopped = true
        browser?.delegate = nil; browser?.stop(); browser = nil
        for service in services { service.delegate = nil; service.stop() }
        services.removeAll()
        for connection in connections {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        connections.removeAll()
        attemptedTargets.removeAll()
    }

    private func log(_ message: String) {
        if Thread.isMainThread { onLog(message) }
        else { DispatchQueue.main.async { [weak self] in self?.onLog(message) } }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser, !stopped else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 4)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        let removed = services.filter { $0.name == service.name && $0.type == service.type && $0.domain == service.domain }
        removed.forEach { $0.delegate = nil; $0.stop() }
        services.removeAll { candidate in removed.contains { $0 === candidate } }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser, !stopped else { return }
        log(CWL("CarPlay Phone poke 服务浏览失败：{1}", [String(describing: errorDict)]))
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard !stopped else { return }
        let addresses = resolvedAddresses(sender)
        guard let host = addresses.first(where: { !$0.contains(":") && poke.localAddresses.contains($0) }) ??
                addresses.first(where: { poke.localAddresses.contains($0) }) else {
            log(CWL("CarPlay Phone poke 跳过非本机服务：{1}", [sender.name]))
            return
        }
        guard sender.port > 0, sender.port <= 65535 else { return }
        let target = "\(host):\(sender.port)"
        guard attemptedTargets.insert(target).inserted else { return }
        let masked = NiuLocalAddressDiagnostic.maskedIPv4(host)
        log(CWL("CarPlay Phone poke 发现本机服务 · {1}:{2}", [masked, String(sender.port)]))
        attemptPoke(host: host, port: Int(sender.port), attempt: 1)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard !stopped else { return }
        log(CWL("CarPlay Phone poke 服务解析失败：{1}", [sender.name]))
    }

    private func resolvedAddresses(_ service: NetService) -> [String] {
        var values: [String] = []
        for data in service.addresses ?? [] {
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int32 in
                guard let base = raw.baseAddress else { return -1 }
                return getnameinfo(base.assumingMemoryBound(to: sockaddr.self),
                                   socklen_t(data.count), &host, socklen_t(host.count),
                                   nil, 0, NI_NUMERICHOST)
            }
            guard status == 0 else { continue }
            var value = String(cString: host)
            if let zone = value.firstIndex(of: "%") { value = String(value[..<zone]) }
            if !value.isEmpty { values.append(value) }
        }
        return values
    }

    private func requestData(host: String, port: Int) -> Data? {
        let hostHeader = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        let deviceID = poke.deviceID.replacingOccurrences(of: ":", with: "")
        guard !deviceID.isEmpty else { return nil }
        let request = "GET /ctrl-int/1/connect HTTP/1.1\r\n" +
            "Host: \(hostHeader)\r\n" +
            "User-Agent: AirPlay/\(poke.sourceVersion)\r\n" +
            "AirPlay-Receiver-Device-ID: \(deviceID)\r\n" +
            "Connection: close\r\n\r\n"
        return Data(request.utf8)
    }

    private func attemptPoke(host: String, port: Int, attempt: Int) {
        guard !stopped, attempt <= maxAttempts else { return }
        guard let rawPort = UInt16(exactly: port), let nwPort = NWEndpoint.Port(rawValue: rawPort),
              let request = requestData(host: host, port: port) else { return }
        let masked = NiuLocalAddressDiagnostic.maskedIPv4(host)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        connections.append(connection)
        var finished = false

        func finish(_ status: Int?, _ error: String?) {
            guard !finished else { return }
            finished = true
            connection.stateUpdateHandler = nil
            connection.cancel()
            self.connections.removeAll { $0 === connection }
            guard !self.stopped else { return }
            if let status, (200..<300).contains(status) {
                self.log(CWL("CarPlay Phone poke 成功 · {1}:{2} · HTTP {3}", [masked, String(port), String(status)]))
                return
            }
            let reason = error ?? "HTTP \(status ?? 0)"
            self.log(CWL("CarPlay Phone poke 失败 · {1}:{2} · 第 {3}/7 次 · {4}",
                         [masked, String(port), String(attempt), reason]))
            guard attempt < maxAttempts else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + self.retryInterval) { [weak self] in
                self?.attemptPoke(host: host, port: port, attempt: attempt + 1)
            }
        }

        connection.stateUpdateHandler = { [weak connection] state in
            guard let connection, !finished else { return }
            switch state {
            case .ready:
                connection.send(content: request, completion: .contentProcessed { error in
                    guard !finished else { return }
                    if let error { finish(nil, String(describing: error)); return }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, error in
                        guard !finished else { return }
                        if let error { finish(nil, String(describing: error)); return }
                        guard let data, let text = String(data: data, encoding: .utf8),
                              let status = CarPlayControlPoker.httpStatusLine(text) else {
                            finish(nil, "invalid response")
                            return
                        }
                        finish(status, nil)
                    }
                })
            case .failed(let error), .waiting(let error):
                finish(nil, String(describing: error))
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak connection] in
            guard connection != nil, !finished else { return }
            finish(nil, "timeout")
        }
    }

    private static func httpStatusLine(_ response: String) -> Int? {
        guard let line = response.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).first else { return nil }
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/") else { return nil }
        return Int(parts[1])
    }
}

/// Explicitly choose a TDS Car Kit
/// receiver, then use the source iPhone's accessory transport to request that display.
final class TDSCarKitReceiverBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    struct Target: Equatable {
        let name: String
        let address: String
        let port: UInt16
        let deviceID: String
    }
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var resolved: [ObjectIdentifier: Target] = [:]
    var onTargets: (([Target]) -> Void)?
    var onLog: ((String) -> Void)?
    func start() {
        stop()
        let browser = NetServiceBrowser(); self.browser = browser; browser.delegate = self
        browser.searchForServices(ofType: ReceiverConfiguration.discoveryType, inDomain: "local.")
    }
    func stop() {
        browser?.delegate = nil; browser?.stop(); browser = nil
        services.forEach { $0.delegate = nil; $0.stop() }; services = []; resolved = [:]
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        services.append(service); service.delegate = self; service.resolve(withTimeout: 8)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        let removed = services.filter { $0.name == service.name && $0.type == service.type && $0.domain == service.domain }
        removed.forEach { resolved.removeValue(forKey: ObjectIdentifier($0)); $0.delegate = nil; $0.stop() }
        services.removeAll { candidate in removed.contains { $0 === candidate } }; publish()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        onLog?(CWL("接收端发现失败：{1}", [String(describing: errorDict)]))
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services.contains(where: { $0 === sender }), let txtData = sender.txtRecordData() else { return }
        let txt = NetService.dictionary(fromTXTRecord: txtData)
        guard txt["app"] == Data("TDSCarKit".utf8),
              let deviceID = txt["deviceid"].flatMap({ String(data: $0, encoding: .utf8) }),
              deviceID.range(of: "^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$", options: .regularExpression) != nil,
              deviceID.caseInsensitiveCompare(ReceiverConfiguration.persistentDeviceID()) != .orderedSame,
              let port = UInt16(exactly: sender.port), port > 0 else { return }
        for data in sender.addresses ?? [] {
            var address = sockaddr_in()
            guard data.count >= MemoryLayout<sockaddr_in>.size else { continue }
            _ = withUnsafeMutableBytes(of: &address) { data.copyBytes(to: $0, count: MemoryLayout<sockaddr_in>.size) }
            guard address.sin_family == sa_family_t(AF_INET) else { continue }
            let numeric = UInt32(bigEndian: address.sin_addr.s_addr)
            guard numeric >> 24 != 0, numeric >> 24 != 127, numeric >> 24 < 224 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &address.sin_addr, &buffer, socklen_t(buffer.count)) != nil else { continue }
            let target = Target(name: sender.name, address: String(cString: buffer), port: port, deviceID: deviceID)
            resolved[ObjectIdentifier(sender)] = target
            onLog?(CWL("发现接收端 {1}，地址 {2}:{3}", [String(describing: target.name), String(describing: target.address), String(describing: target.port)]))
            publish(); return
        }
    }
    private func publish() {
        var unique: [String: Target] = [:]
        resolved.values.forEach { unique[$0.deviceID.uppercased()] = $0 }
        onTargets?(unique.values.sorted { $0.name < $1.name })
    }
}
