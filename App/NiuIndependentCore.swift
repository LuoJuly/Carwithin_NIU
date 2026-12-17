import CoreGraphics
import CoreVideo
import CryptoKit
import Darwin
import Foundation

// MARK: - 来源选择（CarPlay 默认 + 三个本机独立来源）

/// 小牛 Wi-Fi / 蓝牙投屏共用的画面来源。`.carPlay` 保持原有行为不变。
enum NiuProjectionSourceMode: String, CaseIterable, Sendable {
    case carPlay
    case phoneScreen
    case liveMap
    case rideDashboard

    var title: String {
        switch self {
        case .carPlay: return "CarPlay 默认"
        case .phoneScreen: return "手机整屏"
        case .liveMap: return "独立地图"
        case .rideDashboard: return "骑行仪表"
        }
    }

    var shortTitle: String {
        switch self {
        case .carPlay: return "CarPlay"
        case .phoneScreen: return "整屏"
        case .liveMap: return "地图"
        case .rideDashboard: return "仪表"
        }
    }

    var detail: String {
        switch self {
        case .carPlay:
            return "沿用现有 CarPlay 画面与连接流程。"
        case .phoneScreen:
            return "通过 ReplayKit 系统直播把本机屏幕（含其他 App）送到小牛仪表；需在系统选择器中手动开始。"
        case .liveMap:
            return "使用真实定位、地图快照和可选骑行路线；仅显示路线与简单步骤，不是逐向语音导航。"
        case .rideDashboard:
            return "仅显示真实 GPS 速度、时长、里程与定位状态，不虚构电量、续航或速度。"
        }
    }

    var symbolName: String {
        switch self {
        case .carPlay: return "car.fill"
        case .phoneScreen: return "rectangle.inset.filled.and.person.filled"
        case .liveMap: return "map.fill"
        case .rideDashboard: return "speedometer"
        }
    }

    var isIndependent: Bool { self != .carPlay }
}

enum NiuIndependentSettings {
    static let sourceModeKey = "niu.projection.sourceMode.v1"
    static let appGroupID = "group.com.luojuly.SameDeviceCarPlayPoC"
    static let appGroupInfoKey = "NiuAppGroupIdentifier"
    static let broadcastExtensionSuffix = ".NiuBroadcastExtension"

    static func appGroupIdentifier(bundle: Bundle = .main) -> String {
        (bundle.object(forInfoDictionaryKey: appGroupInfoKey) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? appGroupID
    }

    static func sourceMode(defaults: UserDefaults = .standard) -> NiuProjectionSourceMode {
        guard let raw = defaults.string(forKey: sourceModeKey),
              let mode = NiuProjectionSourceMode(rawValue: raw) else { return .carPlay }
        return mode
    }

    static func setSourceMode(_ mode: NiuProjectionSourceMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: sourceModeKey)
    }

    static func broadcastExtensionBundleIdentifier(mainBundle: Bundle = .main) -> String {
        (mainBundle.bundleIdentifier ?? "local.tds.carkit") + broadcastExtensionSuffix
    }

    /// 侧载重签名可能改写 App 与扩展的 Bundle ID，甚至剥离内嵌扩展；以实际内嵌扩展 Info.plist 为准。
    static func availableBroadcastExtensionIdentifier(mainBundle: Bundle = .main) -> String? {
        guard let plugins = mainBundle.builtInPlugInsURL,
              let entries = try? FileManager.default.contentsOfDirectory(at: plugins,
                  includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for url in entries where url.pathExtension == "appex" {
            let plistURL = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let plist = object as? [String: Any],
                  let extensionInfo = plist["NSExtension"] as? [String: Any],
                  let point = extensionInfo["NSExtensionPointIdentifier"] as? String,
                  point == "com.apple.broadcast-services-upload",
                  let identifier = plist["CFBundleIdentifier"] as? String,
                  !identifier.isEmpty else { continue }
            return identifier
        }
        return nil
    }

    /// 手机整屏在启动前、面板与详情页共用的签名/安装诊断；地图和仪表不受此限制影响。
    static func phoneScreenSigningProblem(mainBundle: Bundle = .main) -> String? {
        if availableBroadcastExtensionIdentifier(mainBundle: mainBundle) == nil {
            return "当前安装包未包含 ReplayKit 屏幕直播扩展（可能被侧载工具剥离）；手机整屏不可用。独立地图与骑行仪表不受影响。"
        }
        let group = appGroupIdentifier(bundle: mainBundle)
        if NiuBroadcastSharedStore.sharedDefaults(groupID: group) == nil {
            return "手机整屏需要主 App 与直播扩展共享 App Group 容器授权；当前签名未开启或不可用。独立地图与骑行仪表不受影响。"
        }
        return nil
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - 独立投屏预览比例（纯几何）

enum NiuPreviewGeometry {
    static func aspectRatio(width: CGFloat, height: CGFloat) -> CGFloat? {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let ratio = width / height
        guard ratio.isFinite, ratio > 0 else { return nil }
        return ratio
    }

    static func aspectRatio(for size: CGSize) -> CGFloat? {
        aspectRatio(width: size.width, height: size.height)
    }

    static func height(forWidth width: CGFloat, aspectRatio ratio: CGFloat) -> CGFloat? {
        guard width.isFinite, width >= 0, ratio.isFinite, ratio > 0 else { return nil }
        return width / ratio
    }
}

// MARK: - 实时骑行数据（纯逻辑，无持久化）

struct NiuLocationFix: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var timestamp: TimeInterval
    var speedMetersPerSecond: Double?
    var horizontalAccuracy: Double?

    init(latitude: Double, longitude: Double, timestamp: TimeInterval,
         speedMetersPerSecond: Double? = nil, horizontalAccuracy: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.speedMetersPerSecond = speedMetersPerSecond
        self.horizontalAccuracy = horizontalAccuracy
    }
}

struct NiuRideSnapshot: Equatable, Sendable {
    let speedKmh: Double?
    let elapsed: TimeInterval
    let distanceMeters: Double
    let accuracyMeters: Double?
    let hasFix: Bool
    let signalLost: Bool
    let lastFixAge: TimeInterval?

    var displaySpeed: String {
        guard let speedKmh, speedKmh.isFinite, speedKmh >= 0 else { return "--" }
        return String(format: "%.0f", speedKmh)
    }

    var displayElapsed: String {
        let total = max(0, Int(elapsed.rounded(.down)))
        let minutes = total / 60
        let seconds = total % 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    var displayDistanceKm: String {
        guard distanceMeters.isFinite, distanceMeters >= 0 else { return "0.00" }
        return String(format: "%.2f", distanceMeters / 1000)
    }

    var displayAccuracy: String {
        guard let accuracyMeters, accuracyMeters.isFinite, accuracyMeters >= 0 else { return "—" }
        return String(format: "±%.0f m", accuracyMeters)
    }
}

/// 只使用真实 CoreLocation 样本；超时无更新明确标记信号丢失，不保留历史到磁盘。
final class NiuRideTracker {
    static let maximumAccuracyMeters = 100.0
    static let distanceAccuracyLimitMeters = 50.0
    static let maximumSpeedMetersPerSecond = 83.0
    static let signalTimeout: TimeInterval = 8.0
    static let staleSpeedTimeout: TimeInterval = 3.0

    private var startedAt: TimeInterval?
    private var lastAccepted: NiuLocationFix?
    private var distanceMeters = 0.0
    private var lastSpeedMetersPerSecond: Double?
    private var validFixCount = 0

    func start(at now: TimeInterval = Date().timeIntervalSince1970) {
        startedAt = now
        lastAccepted = nil
        distanceMeters = 0
        lastSpeedMetersPerSecond = nil
        validFixCount = 0
    }

    func reset() {
        startedAt = nil
        lastAccepted = nil
        distanceMeters = 0
        lastSpeedMetersPerSecond = nil
        validFixCount = 0
    }

    @discardableResult
    func update(_ fix: NiuLocationFix) -> NiuRideSnapshot {
        let now = max(fix.timestamp, startedAt ?? fix.timestamp)
        guard startedAt != nil else { return snapshot(at: now) }
        guard isFiniteCoordinate(fix.latitude, fix.longitude) else { return snapshot(at: now) }
        if let accuracy = fix.horizontalAccuracy,
           (!accuracy.isFinite || accuracy < 0 || accuracy > Self.maximumAccuracyMeters) {
            return snapshot(at: now)
        }
        if let previous = lastAccepted, fix.timestamp <= previous.timestamp { return snapshot(at: now) }
        if fix.timestamp - (startedAt ?? fix.timestamp) < -1 { return snapshot(at: now) }

        let previous = lastAccepted
        var movedMeters: Double?
        if let previous, let accuracy = fix.horizontalAccuracy, accuracy <= Self.distanceAccuracyLimitMeters {
            let dt = fix.timestamp - previous.timestamp
            if dt >= 0.2, dt <= 12 {
                let meters = Self.distanceMeters(from: previous, to: fix)
                if meters.isFinite, meters >= 0, meters <= Self.maximumSpeedMetersPerSecond * dt * 1.5 {
                    distanceMeters += meters
                    movedMeters = meters
                }
            }
        }

        let rawSpeed = fix.speedMetersPerSecond
        let validRawSpeed = rawSpeed.flatMap { value -> Double? in
            guard value.isFinite, value >= 0, value <= Self.maximumSpeedMetersPerSecond else { return nil }
            return value
        }
        let derivedSpeed: Double? = {
            guard validRawSpeed == nil, let movedMeters, let previous else { return nil }
            let dt = fix.timestamp - previous.timestamp
            guard dt >= 0.2, dt <= 12 else { return nil }
            let value = movedMeters / dt
            return value.isFinite && value >= 0 && value <= Self.maximumSpeedMetersPerSecond ? value : nil
        }()

        lastAccepted = fix
        lastSpeedMetersPerSecond = validRawSpeed ?? derivedSpeed
        validFixCount += 1
        return snapshot(at: fix.timestamp)
    }

    func snapshot(at now: TimeInterval = Date().timeIntervalSince1970) -> NiuRideSnapshot {
        guard let startedAt else {
            return NiuRideSnapshot(speedKmh: nil, elapsed: 0, distanceMeters: 0, accuracyMeters: nil,
                                   hasFix: false, signalLost: false, lastFixAge: nil)
        }
        let elapsed = max(0, now - startedAt)
        guard let lastAccepted else {
            return NiuRideSnapshot(speedKmh: nil, elapsed: elapsed, distanceMeters: distanceMeters,
                                   accuracyMeters: nil, hasFix: false, signalLost: false, lastFixAge: nil)
        }
        let age = max(0, now - lastAccepted.timestamp)
        let signalLost = age > Self.signalTimeout
        let speedFresh = age <= Self.staleSpeedTimeout
        let speedKmh = speedFresh ? lastSpeedMetersPerSecond.map { $0 * 3.6 } : nil
        return NiuRideSnapshot(speedKmh: speedKmh,
                               elapsed: elapsed,
                               distanceMeters: distanceMeters,
                               accuracyMeters: signalLost ? nil : lastAccepted.horizontalAccuracy,
                               hasFix: validFixCount > 0,
                               signalLost: signalLost,
                               lastFixAge: age)
    }

    private func isFiniteCoordinate(_ latitude: Double, _ longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }

    private static func distanceMeters(from a: NiuLocationFix, to b: NiuLocationFix) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let sinLat = sin(dLat / 2)
        let sinLon = sin(dLon / 2)
        let h = sinLat * sinLat + cos(lat1) * cos(lat2) * sinLon * sinLon
        return 2 * earthRadius * atan2(sqrt(max(0, h)), sqrt(max(0, 1 - h)))
    }
}

// MARK: - 地图范围（真实坐标，无默认地点）

struct NiuGeoPoint: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

struct NiuFittedMapRegion: Equatable, Sendable {
    let center: NiuGeoPoint
    let latitudeDelta: Double
    let longitudeDelta: Double
}

enum NiuMapBounds {
    /// 至少包含当前点与终点/路线；单点时显示真实位置附近的小范围，而不是虚构地址。
    static func fitted(points: [NiuGeoPoint], aspectRatio: Double, padding: Double = 1.35) -> NiuFittedMapRegion? {
        let valid = points.filter {
            $0.latitude.isFinite && $0.longitude.isFinite &&
                abs($0.latitude) <= 90 && abs($0.longitude) <= 180
        }
        guard !valid.isEmpty else { return nil }
        let minLat = valid.map(\.latitude).min()!
        let maxLat = valid.map(\.latitude).max()!
        let minLon = valid.map(\.longitude).min()!
        let maxLon = valid.map(\.longitude).max()!
        let center = NiuGeoPoint(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let safeAspect = max(0.25, min(4, aspectRatio.isFinite ? aspectRatio : 1.5))
        let midLatRad = center.latitude * .pi / 180
        let lonScale = max(0.2, cos(midLatRad))
        var latDelta = max(0.006, (maxLat - minLat) * padding)
        var lonDelta = max(0.006 / lonScale, (maxLon - minLon) * padding)
        // 保证经纬范围匹配仪表目标宽高比（经度按纬度余弦折算）。
        let currentAspect = (lonDelta * lonScale) / latDelta
        if currentAspect < safeAspect {
            lonDelta = latDelta * safeAspect / lonScale
        } else if currentAspect > safeAspect {
            latDelta = lonDelta * lonScale / safeAspect
        }
        return NiuFittedMapRegion(center: center, latitudeDelta: latDelta, longitudeDelta: lonDelta)
    }
}

// MARK: - ReplayKit 帧传输：仅本机回环 + App Group 密钥认证

enum NiuScreenIPCError: Error, Equatable {
    case invalidPacket
    case invalidSecret
    case oversizedFrame
    case sessionMismatch
    case unavailable
}

struct NiuScreenFrameHeader: Equatable, Sendable {
    let sessionID: UUID
    let sequence: UInt32
    let timestampMilliseconds: UInt64
    let width: UInt32
    let height: UInt32
}

struct NiuDecodedScreenFrame: Equatable {
    let header: NiuScreenFrameHeader
    let jpegData: Data
}

enum NiuScreenIPC {
    static let magic: [UInt8] = [0x4E, 0x53, 0x46, 0x32] // NSF2（AES-GCM 封装）
    static let plaintextMagic: [UInt8] = [0x4E, 0x53, 0x49, 0x32] // NSI2
    static let prefixLength = 4
    static let maximumSealedBytes = 1_400_000
    static let maximumPayloadBytes = 1_200_000

    /// 外层为 4 字节长度 + AES-GCM 密文（nonce 12 + 密文 + tag 16），不含明文 JPEG。
    static func encode(jpegData: Data, header: NiuScreenFrameHeader, secret: Data) throws -> Data {
        guard jpegData.count > 0, jpegData.count <= maximumPayloadBytes else {
            throw NiuScreenIPCError.oversizedFrame
        }
        guard secret.count >= 16 else { throw NiuScreenIPCError.invalidSecret }
        var plaintext = Data(capacity: 44 + jpegData.count)
        plaintext.append(contentsOf: plaintextMagic)
        plaintext.append(contentsOf: withUnsafeBytes(of: header.sessionID.uuid) { Array($0) })
        appendUInt32(header.sequence, to: &plaintext)
        appendUInt64(header.timestampMilliseconds, to: &plaintext)
        appendUInt32(header.width, to: &plaintext)
        appendUInt32(header.height, to: &plaintext)
        appendUInt32(UInt32(jpegData.count), to: &plaintext)
        plaintext.append(jpegData)
        let key = SymmetricKey(data: secret)
        // 不显式传 nonce，由 CryptoKit 为每次封装生成随机 96-bit nonce。
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined, combined.count <= maximumSealedBytes else {
            throw NiuScreenIPCError.oversizedFrame
        }
        var wire = Data(capacity: prefixLength + combined.count)
        appendUInt32(UInt32(combined.count), to: &wire)
        wire.append(combined)
        return wire
    }

    static func decode(_ packet: Data, secret: Data, expectedSession: UUID? = nil) throws -> NiuDecodedScreenFrame {
        guard secret.count >= 16 else { throw NiuScreenIPCError.invalidSecret }
        guard packet.count >= prefixLength + 12 + 16 else { throw NiuScreenIPCError.invalidPacket }
        let bytes = [UInt8](packet)
        let sealedLength = Int(readUInt32(bytes, 0))
        guard sealedLength > 0, sealedLength <= maximumSealedBytes,
              prefixLength + sealedLength == packet.count else { throw NiuScreenIPCError.invalidPacket }
        let combined = Data(bytes[prefixLength..<(prefixLength + sealedLength)])
        let key = SymmetricKey(data: secret)
        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            plaintext = try AES.GCM.open(box, using: key)
        } catch {
            throw NiuScreenIPCError.invalidPacket
        }
        guard plaintext.count >= 44 else { throw NiuScreenIPCError.invalidPacket }
        let inner = [UInt8](plaintext)
        guard Array(inner[0..<4]) == plaintextMagic else { throw NiuScreenIPCError.invalidPacket }
        let sessionBytes = Array(inner[4..<20])
        let sessionID = UUID(uuid: (sessionBytes[0], sessionBytes[1], sessionBytes[2], sessionBytes[3],
                                    sessionBytes[4], sessionBytes[5], sessionBytes[6], sessionBytes[7],
                                    sessionBytes[8], sessionBytes[9], sessionBytes[10], sessionBytes[11],
                                    sessionBytes[12], sessionBytes[13], sessionBytes[14], sessionBytes[15]))
        if let expectedSession, expectedSession != sessionID {
            throw NiuScreenIPCError.sessionMismatch
        }
        let sequence = readUInt32(inner, 20)
        let timestamp = readUInt64(inner, 24)
        let width = readUInt32(inner, 32)
        let height = readUInt32(inner, 36)
        let payloadLength = Int(readUInt32(inner, 40))
        guard payloadLength > 0, payloadLength <= maximumPayloadBytes,
              inner.count == 44 + payloadLength else { throw NiuScreenIPCError.invalidPacket }
        let payload = Data(inner[44..<inner.count])
        return NiuDecodedScreenFrame(
            header: NiuScreenFrameHeader(sessionID: sessionID, sequence: sequence,
                                         timestampMilliseconds: timestamp,
                                         width: width, height: height),
            jpegData: payload
        )
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8(value & 0xff))
    }

    private static func appendUInt64(_ value: UInt64, to data: inout Data) {
        for shift in stride(from: 56, through: 0, by: -8) {
            data.append(UInt8((value >> UInt64(shift)) & 0xff))
        }
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) |
            (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private static func readUInt64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 { value = (value << 8) | UInt64(bytes[offset + index]) }
        return value
    }
}

// MARK: - 共享配置（App Group）与回环服务

struct NiuBroadcastWifiConfiguration: Codable, Equatable, Sendable {
    var targetAddress: String
    var localAddress: String
    var linkModeRaw: Int
    var width: Int
    var height: Int
    var bitrate: Int
    var frameRate: Int
    var useTimestampCountdown: Bool
    var strictStart: Bool
    var fragmentDelayMilliseconds: Int
    /// 0 = 标准倒计数，1 = 时间戳＋字节偏移，2 = 时间戳＋倒计数；缺省按 useTimestampCountdown 兼容旧存档。
    var fragmentFormat: Int? = nil
    /// 仅标准倒计数使用；false 时写 00 00 兼容校验。
    var useChecksum: Bool? = nil
    /// 仅小牛 FX Pro 2025 实验开启时传入 true：避免重复前置已有的 SPS/PPS；
    /// 缺省 false 保持屏幕共享扩展原有编码/前置行为不变。
    var mergeKeyframeParameterSets: Bool? = nil
}

struct NiuBroadcastStatus: Codable, Equatable, Sendable {
    var state: String
    var message: String
    var updatedAt: TimeInterval
    var frames: Int

    var isFailure: Bool { state == "error" || state == "stopped" || state == "paused" }
}

enum NiuBroadcastSharedStore {
    static let sessionKey = "niu.broadcast.session.v1"
    static let secretKey = "niu.broadcast.secret.v1"
    static let configKey = "niu.broadcast.wifiConfig.v1"
    static let portKey = "niu.broadcast.loopbackPort.v1"
    static let statusKey = "niu.broadcast.status.v1"
    static let preferredExtensionKey = "niu.broadcast.extensionID.v1"

    static func sharedDefaults(groupID: String = NiuIndependentSettings.appGroupIdentifier()) -> UserDefaults? {
        // suiteName 本身不验证授权，必须确认 App Group 容器真实可用。
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) != nil else { return nil }
        return UserDefaults(suiteName: groupID)
    }

    static func ensureSharedDefaults() -> UserDefaults? {
        guard let defaults = sharedDefaults() else { return nil }
        if defaults.data(forKey: secretKey)?.count ?? 0 < 32 {
            let key = SymmetricKey(size: .bits256)
            let bytes = key.withUnsafeBytes { Data($0) }
            defaults.set(bytes, forKey: secretKey)
        }
        if defaults.string(forKey: sessionKey).flatMap(UUID.init(uuidString:)) == nil {
            let session = UUID()
            defaults.set(session.uuidString, forKey: sessionKey)
        }
        return defaults
    }

    static let stopRequestKey = "niu.broadcast.stopRequest.v1"

    static func rotateSession(defaults: UserDefaults) -> UUID {
        let session = UUID()
        // 每次直播会话都轮换 256 位密钥，旧扩展/旧会话不能解封或续用新会话。
        let key = SymmetricKey(size: .bits256)
        let bytes = key.withUnsafeBytes { Data($0) }
        defaults.set(bytes, forKey: secretKey)
        defaults.set(session.uuidString, forKey: sessionKey)
        defaults.removeObject(forKey: portKey)
        defaults.removeObject(forKey: statusKey)
        defaults.removeObject(forKey: stopRequestKey)
        defaults.removeObject(forKey: configKey)
        return session
    }

    /// 主 App 显式停止独立整屏时通知仍在运行的直播扩展自行结束，不保留旧共享配置。
    static func requestStop(defaults: UserDefaults) {
        if let raw = defaults.string(forKey: sessionKey), let session = UUID(uuidString: raw) {
            defaults.set(session.uuidString, forKey: stopRequestKey)
        }
        defaults.removeObject(forKey: portKey)
        defaults.removeObject(forKey: configKey)
    }

    static func isStopRequested(sessionID: UUID, defaults: UserDefaults) -> Bool {
        guard let raw = defaults.string(forKey: stopRequestKey), let requested = UUID(uuidString: raw) else {
            return false
        }
        return requested == sessionID
    }

    static func currentSession(defaults: UserDefaults) -> (session: UUID, secret: Data)? {
        guard let raw = defaults.string(forKey: sessionKey), let session = UUID(uuidString: raw),
              let secret = defaults.data(forKey: secretKey), secret.count >= 16 else { return nil }
        return (session, secret)
    }

    static func save(configuration: NiuBroadcastWifiConfiguration, defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: configKey)
        }
    }

    static func loadConfiguration(defaults: UserDefaults) -> NiuBroadcastWifiConfiguration? {
        guard let data = defaults.data(forKey: configKey) else { return nil }
        return try? JSONDecoder().decode(NiuBroadcastWifiConfiguration.self, from: data)
    }

    static func save(status: NiuBroadcastStatus, defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(status) {
            defaults.set(data, forKey: statusKey)
        }
    }

    static func loadStatus(defaults: UserDefaults) -> NiuBroadcastStatus? {
        guard let data = defaults.data(forKey: statusKey) else { return nil }
        return try? JSONDecoder().decode(NiuBroadcastStatus.self, from: data)
    }

    static func save(port: UInt16, defaults: UserDefaults) {
        defaults.set(Int(port), forKey: portKey)
    }

    static func loadPort(defaults: UserDefaults) -> UInt16? {
        let value = defaults.integer(forKey: portKey)
        guard (1...65535).contains(value) else { return nil }
        return UInt16(value)
    }
}

/// 只监听 127.0.0.1 的临时端口；任何回环客户端只会收到带 App Group 密钥 HMAC 签名的帧。
/// 不写磁盘、不监听对外接口；停止/结束直播时关闭并清除端口。
final class NiuScreenLoopbackServer: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "CarWithin.niu.screen.loopback", qos: .utility)
    private let secret: Data
    private let sessionID: UUID
    private var listenFD: Int32 = -1
    private var port: UInt16 = 0
    private var running = false
    private var sequence: UInt32 = 0
    private var latestJpeg: Data?
    private var latestWidth = 0
    private var latestHeight = 0
    private var latestTimestampMilliseconds: UInt64 = 0

    init(secret: Data, sessionID: UUID) {
        self.secret = secret
        self.sessionID = sessionID
    }

    deinit { stop() }

    func start() throws -> UInt16 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NiuScreenIPCError.unavailable }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            throw NiuScreenIPCError.unavailable
        }
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard nameResult == 0 else {
            Darwin.close(fd)
            throw NiuScreenIPCError.unavailable
        }
        let boundPort = UInt16(bigEndian: bound.sin_port)
        lock.lock()
        listenFD = fd
        port = boundPort
        running = true
        lock.unlock()
        queue.async { [weak self] in self?.acceptLoop() }
        return boundPort
    }

    func update(jpegData: Data, width: Int, height: Int, timestampMilliseconds: UInt64) {
        lock.lock()
        latestJpeg = jpegData
        latestWidth = width
        latestHeight = height
        latestTimestampMilliseconds = timestampMilliseconds
        lock.unlock()
    }

    func clearFrame() {
        lock.lock()
        latestJpeg = nil
        lock.unlock()
    }

    func stop() {
        lock.lock()
        running = false
        let fd = listenFD
        listenFD = -1
        port = 0
        latestJpeg = nil
        lock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let alive = running
            let fd = listenFD
            lock.unlock()
            guard alive, fd >= 0 else { break }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let polled = poll(&descriptor, 1, 200)
            guard polled > 0, (descriptor.revents & Int16(POLLIN)) != 0 else { continue }
            var client = Darwin.accept(fd, nil, nil)
            guard client >= 0 else { continue }
            sendLatest(to: &client)
            Darwin.close(client)
            client = -1
        }
    }

    private func sendLatest(to client: inout Int32) {
        var timeout = timeval(tv_sec: 0, tv_usec: 400_000)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        lock.lock()
        guard running, let jpeg = latestJpeg else {
            lock.unlock()
            return
        }
        sequence &+= 1
        let header = NiuScreenFrameHeader(
            sessionID: sessionID, sequence: sequence,
            timestampMilliseconds: latestTimestampMilliseconds,
            width: UInt32(max(0, latestWidth)), height: UInt32(max(0, latestHeight))
        )
        lock.unlock()
        guard let packet = try? NiuScreenIPC.encode(jpegData: jpeg, header: header, secret: secret) else { return }
        packet.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < packet.count {
                let result = Darwin.send(client, base.advanced(by: sent), packet.count - sent, 0)
                if result <= 0 { break }
                sent += result
            }
        }
    }
}

final class NiuScreenLoopbackClient: @unchecked Sendable {
    private let secret: Data
    private let sessionID: UUID

    init(secret: Data, sessionID: UUID) {
        self.secret = secret
        self.sessionID = sessionID
    }

    func fetch(port: UInt16, timeoutMilliseconds: Int32 = 400) -> NiuDecodedScreenFrame? {
        guard port > 0, secret.count >= 16 else { return nil }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var timeout = timeval(tv_sec: 0, tv_usec: timeoutMilliseconds * 1000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { return nil }
        // 先收外层长度前缀，再按密文长度精确读取，避免无界内存/阻塞；数据本身为 AES-GCM 密文。
        guard let prefix = Self.readExactly(fd: fd, count: NiuScreenIPC.prefixLength) else { return nil }
        let bytes = [UInt8](prefix)
        let sealedLength = (Int(bytes[0]) << 24) | (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])
        guard sealedLength > 0, sealedLength <= NiuScreenIPC.maximumSealedBytes,
              let body = Self.readExactly(fd: fd, count: sealedLength) else { return nil }
        var packet = prefix
        packet.append(body)
        return try? NiuScreenIPC.decode(packet, secret: secret, expectedSession: sessionID)
    }

    private static func readExactly(fd: Int32, count: Int) -> Data? {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        var received = 0
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            while received < count {
                let result = Darwin.recv(fd, base.advanced(by: received), count - received, 0)
                if result <= 0 { return false }
                received += result
            }
            return true
        }
        return ok ? data : nil
    }
}
