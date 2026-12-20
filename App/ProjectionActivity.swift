#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import AppIntents
import Foundation

// Share the same foreground actions between Control Center and Shortcuts.
// Neither the widget process nor a shared container owns the receiver.
@available(iOS 16.0, *)
struct StartLocalCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "启动本机 CarPlay"
    static let openAppWhenRun = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        try CarPlayControlAction.start.route()
        return .result()
    }
}

@available(iOS 16.0, *)
struct StopCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "停止 CarPlay"
    static let openAppWhenRun = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        try CarPlayControlAction.stop.route()
        return .result()
    }
}

@available(iOS 16.0, *)
enum CarPlayControlAction: String, AppEnum {
    case start, stop
    static let startKind = "com.luojuly.CarWithin.controls.startCarPlay"
    static let stopKind = "com.luojuly.CarWithin.controls.stopCarPlay"
    @MainActor static var handle: ((CarPlayControlAction) -> Void)?

    @MainActor func route() throws {
        guard let handle = Self.handle else {
            NSLog("[CarWithin] CarPlay foreground route unavailable")
            throw CocoaError(.executableNotLoadable)
        }
        handle(self)
    }

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "CarPlay"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .start: .init(title: "启动 CarPlay", image: .init(systemName: "play.circle.fill")),
        .stop: .init(title: "停止 CarPlay", image: .init(systemName: "stop.circle.fill"))
    ]
}

// Keep previously saved parameterized Shortcuts working.
@available(iOS 18.0, *)
struct CarPlayControlIntent: OpenIntent {
    static let title: LocalizedStringResource = "控制本机 CarPlay"
    static let openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @Parameter(title: "操作") var target: CarPlayControlAction

    init() {}
    init(_ action: CarPlayControlAction) { target = action }

    @MainActor
    func perform() async throws -> some IntentResult {
        try target.route()
        return .result()
    }
}

@available(iOS 16.2, *)
struct ProjectionActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var phase: Phase
        var battery: [String] = []
        var showsBattery = false
    }

    enum Phase: String, Codable, Hashable {
        case connecting, video, reconnecting, battery

        var symbol: String {
            switch self {
            case .battery: "battery.50"
            case .connecting: "wifi"
            case .video: "car.side.fill"
            case .reconnecting: "arrow.clockwise"
            }
        }
    }

    let output: String
    let startedAt: Date
}
/// The app and its extension may share one short-lived still via a signed
/// App Group. The launcher itself never requires access to shared storage.
enum ProjectionPreviewStore {
    static let kind = "CarWithinLocalProjection"
    static let launchURL = URL(string: "carwithin-niu://projection")!
    static let lifetime: TimeInterval = 300

    enum Phase: String, Codable { case connecting, video, reconnecting }
    struct Snapshot: Codable {
        let date: Date
        let phase: Phase
        let jpeg: Data?
        var expiry: Date { date.addingTimeInterval(phase == .video ? lifetime : 90) }
    }
    struct Artwork: Codable {
        let day: Data
        let night: Data?
    }
    struct Battery: Codable {
        let date: Date
        let percent: Int?
        let rangeKm: Int?
        var expiry: Date { date.addingTimeInterval(15 * 60) }
    }

    private static let container: URL? = {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        let suffix = ".ProjectionWidget"
        let base = id.hasSuffix(suffix) ? String(id.dropLast(suffix.count)) : id
        let configured = Bundle.main.object(forInfoDictionaryKey: "NiuAppGroupIdentifier") as? String
        var seen = Set<String>()
        for group in [configured ?? "", "group.\(base)", "group.\(base).projection"]
            where group.hasPrefix("group.") && seen.insert(group).inserted {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) { return url }
        }
        return nil
    }()

    static var available: Bool { container != nil }
    private static let preview = "carplay-preview.plist"
    private static let vehicle = "carplay-art.plist"
    private static let charge = "carplay-charge.plist"

    private static func load<T: Decodable>(_ name: String) -> T? {
        guard let file = container?.appendingPathComponent(name),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? PropertyListDecoder().decode(T.self, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to name: String) -> Bool {
        guard var file = container?.appendingPathComponent(name) else { return false }
        do {
            let data = try PropertyListEncoder().encode(value)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try file.setResourceValues(values)
            return true
        } catch {
            try? FileManager.default.removeItem(at: file)
            return false
        }
    }

    static func read(now: Date) -> Snapshot? {
        guard let shot: Snapshot = load(preview), shot.date <= now, now < shot.expiry else { return nil }
        return shot
    }

    static func battery(now: Date) -> Battery? {
        guard let entry: Battery = load(charge), entry.date <= now, now < entry.expiry else { return nil }
        return entry
    }

    static func artwork() -> Artwork? { load(vehicle) }
    static func saveArtwork(_ art: Artwork) -> Bool { write(art, to: vehicle) }
    static func saveBattery(_ value: Battery) -> Bool { write(value, to: charge) }

    static func save(phase: Phase, jpeg: Data? = nil) -> Bool {
        if let jpeg, jpeg.isEmpty || jpeg.count > 512 * 1024 || phase != .video { return false }
        return write(Snapshot(date: Date(), phase: phase, jpeg: jpeg), to: preview)
    }

    private static func remove(_ name: String) {
        if let file = container?.appendingPathComponent(name) { try? FileManager.default.removeItem(at: file) }
    }
    static func clear() { remove(preview) }
    static func clearVehicle() {
        remove(vehicle)
        remove(charge)
        clear()
    }
}
#endif
