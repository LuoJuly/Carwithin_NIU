import Foundation
import CoreFoundation

/// Normalized coordinates are relative to the composed picture, with the origin at the top left.
enum UltraView: String, CaseIterable, Sendable {
    case main, cluster, pair, separate

    static let preference = "ultraPresentation"
    static let defaultView: Self = .separate
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? defaultView
    }

    func resolved(main: Bool, cluster: Bool) -> Self? {
        // Separate never routes the interactive phone screen to an external sink.
        if self == .separate { return cluster ? .separate : nil }
        guard main else { return cluster && self != .main ? .cluster : nil }
        return cluster ? self : .main
    }

    func touchTarget(local: Bool) -> Self {
        self == .separate ? (local ? .main : .cluster) : self
    }

    // Main is aspect-fit in an 8:3 slot in either composite. Separate phone
    // preview receives the raw buffer and skips this extra inset.
    func mainPoint(x: Double, y: Double, browser: Bool, aspect: Double) -> (Double, Double)? {
        guard let u = mainX(x, browserCanvas: browser), let v = mainY(y), aspect > 0 else { return nil }
        let ratio = aspect / (1920.0 / 720)
        let px = (u - 0.5) / min(1, ratio) + 0.5
        let py = (v - 0.5) * max(1, ratio) + 0.5
        guard (0...1).contains(px), (0...1).contains(py) else { return nil }
        return (px, py)
    }

    // Keep the browser's 1920 x 720 stream stable across live changes. A stacked
    // pair is 4:3, occupying the center half of that canvas.
    func mainX(_ x: Double, browserCanvas: Bool) -> Double? {
        guard (0...1).contains(x), self != .cluster, self != .separate else { return nil }
        guard self == .pair && browserCanvas else { return x }
        return (0.25...0.75).contains(x) ? (x - 0.25) * 2 : nil
    }

    func mainY(_ y: Double) -> Double? {
        guard (0...1).contains(y) else { return nil }
        switch self {
        case .main: return y
        case .cluster, .separate: return nil
        case .pair: return y >= 0.5 ? 2 * y - 1 : nil
        }
    }
}

/// Session preference for the main display only. The phone chooses the actual
/// dock location. The instrument stream always keeps its original contract.
enum UltraMainBar: String, Sendable {
    case factory, sidebar

    static let preference = "ultraMainBar"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? .factory
    }
}

/// Mirroring the interactive display to an instrument is opt-in, including in separate mode.
enum UltraMapSource: String, Sendable {
    case factory, main, smart
    static let preference = "ultraMapSource"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? .factory
    }
}

enum UltraMapQuality: String, CaseIterable, Sendable {
    case smooth = "2×", hd = "3×", high = "4×", maximum = "4.5×"
    static let preference = "ultraMapQuality"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? .hd
    }
    var factor: CGFloat {
        switch self {
        case .smooth: return 2
        case .hd: return 3
        case .high: return 4
        case .maximum: return 4.5
        }
    }

    // Only standard CarPlay can change the primary geometry. The cluster canvas
    // and the two native DPManaged displays retain their original dimensions.
    func request(layout: UltraLayout, output: CGSize) -> CGSize {
        let zone = layout.localMapsMedia?.mapBox ?? layout.mapRect
        let scale = min(output.width / 1920, output.height / 720)
        let ratio = zone.width / zone.height + 2.0 / 15.0
        let height = min(1080, 1920 / ratio, max(320, ceil(zone.height * scale * factor / 8) * 8))
        return CGSize(width: (height * ratio / 8).rounded() * 8, height: (height / 8).rounded() * 8)
    }
}

/// Called on the compositor queue. A black first keyframe is common even on
/// healthy starts. Require sustained failure and a stable return before switching.
struct UltraMapSwitch {
    private var changedAt: TimeInterval?
    private(set) var usingMain = false
    mutating func observe(usable: Bool?, now: TimeInterval) {
        guard let usable, usable == usingMain else { changedAt = nil; return }
        let start = changedAt ?? now
        changedAt = start
        guard now - start >= (usingMain ? 1 : 2) else { return }
        usingMain.toggle()
        changedAt = nil
    }
}

/// Detect a continuous toolbar boundary with intermittent icons. Samples use
/// top-left video coordinates. Only a confirmed edge is converted to Core Image.
struct UltraMainDock {
    enum Edge { case left, right, bottom }
    struct Match: Equatable {
        let edge: Edge
        let pixels: Int
        func crop(_ frame: CGRect) -> CGRect {
            let cut = CGFloat(pixels)
            guard cut > 0, cut < min(frame.width, frame.height) else { return frame }
            switch edge {
            case .left: return frame.divided(atDistance: cut, from: .minXEdge).remainder
            case .right: return frame.divided(atDistance: cut, from: .maxXEdge).remainder
            case .bottom: return frame.divided(atDistance: cut, from: .minYEdge).remainder
            }
        }
    }
    private var last: Match?
    private(set) var confirmed: Match?
    private var resolution = CGSize.zero
    mutating func sample(width: Int, height: Int, pixel: (Int, Int) -> UInt32) {
        let size = CGSize(width: width, height: height)
        if resolution != size { self = Self(); resolution = size }
        let short = min(width, height)
        guard short >= 64 else { return }
        let step = max(1, short / 240)
        func difference(_ a: UInt32, _ b: UInt32) -> Int {
            let r = abs(Int(a >> 16 & 255) - Int(b >> 16 & 255))
            let g = abs(Int(a >> 8 & 255) - Int(b >> 8 & 255))
            return r + g + abs(Int(a & 255) - Int(b & 255))
        }
        var best = 0, second = 0
        var candidate: Match?
        for edge in [Edge.left, .right, .bottom] {
            let length = edge == .bottom ? width : height
            func color(_ depth: Int, _ along: Int) -> UInt32 {
                switch edge {
                case .left: return pixel(depth, along)
                case .right: return pixel(width - 1 - depth, along)
                case .bottom: return pixel(along, height - 1 - depth)
                }
            }
            var score = 0, cut = 0
            for depth in stride(from: max(4, short / 25), through: short * 28 / 100, by: step) {
                var edges = 0, background = 0, icons = 0, strength = 0
                for i in 1...48 {
                    let t = length * i / 49
                    let outer = color(step, t), inner = color(depth - 2 * step, t)
                    let contrast = difference(inner, color(depth + step, t))
                    if contrast >= 64 && difference(color(depth - 3 * step, t), inner) < contrast / 2 {
                        edges += 1
                        strength += min(360, contrast) + min(360, difference(color(depth - step, t), color(depth, t)))
                    }
                    if difference(outer, inner) < 90 { background += 1 }
                    if difference(outer, color(depth / 2, t)) > 100 { icons += 1 }
                }
                if edges >= 33 && background >= 27 && (4...40).contains(icons) && strength > score {
                    score = strength
                    cut = depth
                }
            }
            if score > best {
                second = best
                best = score
                candidate = Match(edge: edge, pixels: cut)
            } else { second = max(second, score) }
        }
        if best * 4 <= second * 5 { candidate = nil }
        if let candidate, let last, candidate.edge == last.edge, abs(candidate.pixels - last.pixels) <= step * 2 {
            confirmed = candidate
        } else { confirmed = nil }
        last = candidate
    }
}

/// Scoped to a single manual start. Never replace the saved CarPlay preference.
enum UltraAttempt: String, Sendable {
    case managed, local

    static let preference = "ultraStartupProfile"

    /// Native CarPlay Ultra supports iPhone 12 (iPhone13,1...4) and newer.
    static func supportsNativeDevice(_ modelIdentifier: String) -> Bool {
        let prefix = "iPhone"
        guard modelIdentifier.hasPrefix(prefix) else { return false }
        let parts = modelIdentifier.dropFirst(prefix.count)
            .split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let major = identifierNumber(parts[0]),
              let minor = identifierNumber(parts[1]) else { return false }
        if major == 13 { return (1...4).contains(minor) }
        return major >= 14
    }

    private static func identifierNumber(_ value: Substring) -> Int? {
        guard !value.isEmpty, value.first != "0",
              value.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int(value)
    }

    /// The app supplies the `#available(iOS 18.5, *)` result so this policy stays pure.
    static func supportsNative(modelIdentifier: String, operatingSystemSupportsUltra: Bool) -> Bool {
        operatingSystemSupportsUltra && supportsNativeDevice(modelIdentifier)
    }

    /// Unsupported devices always use local composition without overwriting the saved preference.
    static func effective(stored: UltraAttempt, nativeSupported: Bool) -> UltraAttempt {
        nativeSupported ? stored : .local
    }

    static func effective(raw: String?, nativeSupported: Bool) -> UltraAttempt {
        effective(stored: raw.flatMap(Self.init(rawValue:)) ?? .managed,
                  nativeSupported: nativeSupported)
    }

    static func load(_ defaults: UserDefaults = .standard) -> Self {
        guard let raw = defaults.string(forKey: preference) else { return .managed }
        if let current = Self(rawValue: raw) { return current }
        // Normalize a retired choice before the settings picker reads it.
        defaults.set(Self.managed.rawValue, forKey: preference)
        return .managed
    }

    static func effectiveLoad(_ defaults: UserDefaults = .standard, nativeSupported: Bool) -> Self {
        effective(stored: load(defaults), nativeSupported: nativeSupported)
    }

    var next: Self? {
        switch self {
        case .managed: return .local
        case .local: return nil
        }
    }

    // Local composition can use a live main frame in the instrument map area
    // while the phone has no secondary video. Never report a synthetic first frame.
    func resolvedView(_ requested: UltraView, main: Bool, cluster: Bool, hasLayout: Bool) -> UltraView? {
        let localPanel = self == .local && hasLayout && main
        return requested.resolved(main: main, cluster: cluster || localPanel)
    }

    // Both attempts share the verified Luau scene once a compatible archive is
    // available. Managed keeps its existing selection path so archive failures
    // can still surface through the scene fallback while waiting for sync.
    func sceneSelection(_ requested: UltraView, managed: UltraSelection?, local: UltraSelection?,
                        hasArchive: Bool) -> UltraSelection? {
        guard requested != .main else { return nil }
        switch self {
        case .managed: return managed
        case .local: return hasArchive ? local : nil
        }
    }

    // 2 is the accessory. Return only its own permanent screen, never
    // borrowed UI, audio, or a resource already handed to the controller.
    static func releaseScreen(_ resource: [String: Any]) -> [String: Any]? {
        guard resource["resourceID"] as? Int == 1, resource["entity"] as? Int == 2,
              resource["permanentEntity"] as? Int == 2 else { return nil }
        return ["type": "changeModes", "params": ["resources": [["resourceID": 1, "transferType": 2]]]]
    }

    static func stalled(mapBytes: Int, emptyRecords: Int, mainStarted: Bool, uiRequested: Bool,
                        presented: Bool) -> Bool {
        // Only the observed idle 111 stream. Partial headers, configuration
        // payloads and any progress on 110 or uiSync must prevent a restart.
        emptyRecords >= 2 && mapBytes == emptyRecords * 128 && !mainStarted && !uiRequested && !presented
    }
}

/// Physical panel names belong to the installed theme. Video streams and HID
/// use stable receiver UUIDs even when a theme has the same display names.
enum UltraProfile {
    static func enabled(_ offer: [String], installed: Bool, canDecodeHEVC: Bool,
                        attempt: UltraAttempt = .managed) -> [String] {
        guard attempt != .local else { return [] }
        var result = [String]()
        let native = installed && canDecodeHEVC && offer.contains("uiSync") && offer.contains("hevc")
        if native { result += ["uiSync", "hevc"] }
        if !installed && offer.contains("vehicleStateProtocol") {
            result.append("vehicleStateProtocol")
        }
        return result
    }

    static func streamID(isIAP: Bool, reserved: Bool, ordinal: Int) -> Int {
        isIAP ? 1 : ordinal + (reserved ? 1 : 0)
    }

    static func modes(_ original: [String: Any], attempt: UltraAttempt,
                      mainBar: UltraMainBar = .factory) -> [String: Any] {
        // A standard main screen needs the normal screen and audio resources.
        if mainBar == .sidebar { return original }
        switch attempt {
        case .managed:
            return ["resources": [[String: Int]](), "appStates": [[String: Int]]()]
        case .local: return original
        }
    }

    static func panels(_ displays: [[String: Any]], center: String, cluster: String,
                       attempt: UltraAttempt = .managed, mainBar: UltraMainBar = .factory) -> [[String: Any]] {
        guard attempt != .local else { return [] }
        guard !center.isEmpty, !cluster.isEmpty, center != cluster else { return [] }
        var result = [[String: Any]]()
        var ids = Set<UUID>()
        for type in [110, 111] {
            guard let display = displays.first(where: { $0["type"] as? Int == type }),
                  let id = display["uuid"] as? String, let uuid = UUID(uuidString: id),
                  ids.insert(uuid).inserted else { return [] }
            var panel = display.filter { ["widthPixels", "heightPixels", "widthPhysical", "heightPhysical"].contains($0.key) }
            panel["uid"] = type == 110 ? center : cluster
            let mainProperties: [String] = mainBar == .factory ? ["DPManaged"] : []
            panel["properties"] = type == 111 ? ["DPManaged", "showsInstruments"] : mainProperties
            let stream: [String: Any] = ["uuid": id, "originXPixels": 0, "originYPixels": 0, "zIndex": 0]
            panel["initialVideoStreams"] = [stream]
            result.append(panel)
        }
        return result
    }
}

struct UltraLayout: Codable, Equatable, Sendable {
    struct Palette: Codable, Equatable, Sendable {
        let id: String
        let light: String
        let dark: String
        var fills: [String: String]? = nil
    }
    let id: String
    let name: String
    let active: [String: String]
    let palettes: [Palette]
    // Optional for themes cached before zone geometry was retained.
    var zones: [String: CGRect]? = nil

    static func zone(_ frame: [[Double]]) -> CGRect? {
        guard frame.count == 2, frame[0].count == 2, frame[1].count == 2 else { return nil }
        let x = frame[0][0], y = frame[0][1], w = frame[1][0], h = frame[1][1]
        guard x >= 0, y >= 0, w > 0, h > 0, x + w <= 1920, y + h <= 720 else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // Imports saved before the remote/local split retained all component IDs.
    // The five verified packages share these nine DCA_Map zone IDs.
    private static let legacyMapZones: Set<String> = [
        "0B64D0E5-D130-5269-A668-DBF46FEBB017",
        "1839387C-CF95-5D87-B686-7E8501ECE674",
        "1C412727-9AB4-5CAF-BD97-A216D01A1E8D",
        "3CCC25DD-EC03-58C7-AAB2-2CFAA8FC2994",
        "9A37CE0F-197C-5087-8734-466801532847",
        "BC653D68-76F1-5FC2-B2D5-2F1B78E72C90",
        "D6E7BC4C-744C-5944-BA96-8F578A31ED6D",
        "DB170A70-866D-5F17-BAC4-3804C5DCB470",
        "F0786093-7DEF-5F93-A171-2839E58C7EB4"
    ]
    var remoteComponents: [String: String] {
        if active.count <= 1 { return active }
        return active.filter { Self.legacyMapZones.contains($0.key) }
    }

    var mapRect: CGRect {
        if let map = zones?["DCA_Map"] { return map }
        if name.hasPrefix("Single") { return CGRect(x: 1290, y: 30, width: 600, height: 600) }
        return name == "MapsMedia" ? CGRect(x: 0, y: 0, width: 1920, height: 720)
            : CGRect(x: 660, y: 120, width: 600, height: 480)
    }
    struct LocalMapsMedia: Equatable, Sendable {
        /// CoreImage coordinates: y = 0 is the bottom of the 1920 × 720 canvas.
        let mapBox: CGRect
        let strip: CGRect
        /// Opaque neutral charcoal (#242528) sampled from native DPManaged.
        let stripColor: UInt32
        /// Subdued non-black fill for aspect-fit gaps inside the map box.
        let paddingColor: UInt32
        /// Negotiated secondary display size for the local map stream.
        let secondarySize: CGSize
    }

    // CarDDP 986 bounded map zones (600×480 carousel, 600×600 single) use
    // 56 pt corners. Full-screen MapsMedia and unknown shapes stay square.
    var mapCornerRadius: CGFloat {
        guard name != "MapsMedia" else { return 0 }
        let zone = mapRect
        return zone.width == 600 && (zone.height == 480 || zone.height == 600) ? 56 : 0
    }

    // Local composition only. Native DPManaged keeps the package's own
    // MapsMedia treatment; the full mapRect is unchanged for that path.
    var localMapsMedia: LocalMapsMedia? {
        guard name == "MapsMedia" else { return nil }
        return LocalMapsMedia(mapBox: CGRect(x: 0, y: 204, width: 1920, height: 516),
                              strip: CGRect(x: 0, y: 0, width: 1920, height: 204),
                              stripColor: 0x242528,
                              paddingColor: 0x2A2E32,
                              secondarySize: CGSize(width: 1920, height: 512))
    }

    // Only the locally composed secondary stream can negotiate its own
    // aspect ratio. The main video and the final canvas stay 1920 × 720.
    var localMapSize: CGSize? {
        if let media = localMapsMedia { return media.secondarySize }
        let zone = mapRect
        guard zone.width == 600 else { return nil }
        if zone.height == 480 { return CGSize(width: 800, height: 640) }
        if zone.height == 600 { return CGSize(width: 800, height: 800) }
        return nil
    }

    func localMapCrop(_ frame: CGRect, mode: CarPlayClusterMode) -> CGRect {
        // MapsMedia fits the whole stream into its upper box, including when
        // the sender reuses the 1920 × 720 main canvas.
        guard localMapsMedia == nil,
              localMapSize != nil, mode == .map || mode == .custom, frame.height > 0 else { return frame }
        let width = frame.height * mapRect.width / mapRect.height
        guard width < frame.width else { return frame }
        return CGRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: frame.height)
    }

    // Only replace the right instrument in the known two-dial layouts.
    // A Single layout uses that same space for navigation.
    var rightInstrument: CGRect? {
        guard ["Cobranded", "DigiRing", "DigiBand", "DigiBandTicks", "Modular"].contains(name) else { return nil }
        let box = dial(left: false)
        guard box.width >= 500, box.height >= 500, !box.intersects(mapRect) else { return nil }
        return box
    }

    // CarDDP panel-local coordinates shared by the five factory packages.
    // Use the drive-mode row on round dials so the center readout stays free.
    var weatherSlot: CGRect? {
        let right = dial(left: false)
        let slot: CGRect
        switch name {
        case "Cobranded", "DigiRing", "DigiBand", "DigiBandTicks":
            slot = CGRect(x: 205, y: name == "Cobranded" ? 372.5 : 380.5, width: 190, height: 43)
        case "Modular":
            slot = CGRect(x: 32, y: 221.1953125, width: 72, height: 72)
        case "MapsMedia":
            slot = CGRect(x: 32, y: 468, width: 72, height: 106)
        default: return nil
        }
        let frame = slot.offsetBy(dx: right.minX, dy: right.minY)
        guard right.contains(frame), name == "MapsMedia" || rightInstrument != nil else { return nil }
        return frame
    }

    func dial(left: Bool) -> CGRect {
        if name.hasPrefix("Single") {
            return CGRect(x: left ? 660 : 30, y: 30, width: 600, height: 600)
        }
        if let frame = zones?[left ? "Speedometer" : "Tachometer"] ?? zones?[left ? "Left" : "Right"] {
            return frame
        }
        let height = name == "Modular" ? 554 : name == "MapsMedia" ? 574 : 600
        return CGRect(x: left ? 30 : 1290, y: height == 600 ? 30 : 46, width: 600, height: height)
    }
}

struct UltraSelection: Equatable, Sendable {
    var layout: UltraLayout
    var palette: UltraLayout.Palette
    var dark: Bool
}


struct UltraCenterSample {
    private(set) var minimum = 255
    private(set) var maximum = 0
    mutating func add(_ value: Int) {
        minimum = min(minimum, value)
        maximum = max(maximum, value)
    }
    var blank: Bool { maximum >= minimum && maximum - minimum <= 6 }
    // Decoded black can retain a few luma units. Low-contrast nonblack
    // pictures (including dark map tiles) must remain above this limit.
    var nearBlack: Bool { maximum >= minimum && maximum <= 8 }
}

/// Only the primary center-console layout is a home screen. The other
/// declaration in these packages is a temporary settings/camera overlay.
struct UltraConsoleProfile: Codable, Equatable, Sendable {
    let id, name, palette: String
    let palettes: [String]
    let requiresDark: Bool
}

/// State for Center_Display only. A transport ACK does not confirm the layout.
/// The phone paints this screen into 110. Its metadata must never update 111.
struct UltraConsole {
    typealias Fields = [String: Any]
    struct Reply {
        let type: Int
        let fields: Fields
    }
    private struct Event {
        let type: Int
        let pts: Double?
        let palette: String?
        let mode: Int?
        let marker: Bool?
        let regions: Int?
    }
    let profile: UltraConsoleProfile
    private(set) var palette: String
    private var targetDark: Bool
    private var preference = 0
    private(set) var confirmed = false
    private(set) var transitioning = false
    private(set) var token: Int
    private(set) var ownsFocus = true
    private var marker = false
    private var pending = [Event]()
    private var lastPTS: Double?
    private var lastMetadataPTS: Double?
    private(set) var regions = 0
    private(set) var rejected = 0
    private(set) var requests = 0
    private var requested = false
    var dark: Bool { profile.requiresDark || preference == 2 || (preference == 0 && targetDark) }
    var status: String {
        "layout=\(profile.name)/\(palette) dark=\(dark ? 1 : 0) confirmed=\(confirmed ? 1 : 0) " +
        "focus=\(ownsFocus ? "local" : "phone") transition=\(transitioning ? 1 : 0) " +
        "regions=\(regions) queued=\(pending.count) requests=\(requests) rejected=\(rejected)"
    }

    init(profile: UltraConsoleProfile, dark: Bool) {
        self.profile = profile
        palette = profile.palette
        targetDark = dark
        token = Int.random(in: 1...10_000)
    }

    mutating func reset(dark: Bool) {
        let old = token
        self = Self(profile: profile, dark: dark)
        if old == token { token = old % 10_000 + 1 }
    }

    mutating func request(allow: Bool) -> [Reply] {
        requests += 1
        requested = true
        var replies = [Reply(type: 5, fields: [
            "layoutID": profile.id, "paletteID": palette, "appearanceMode": dark ? 1 : 0,
            "activeComponents": [String: String](), "fadeInNewLayout": true, "fadeOutOldLayout": true
        ])]
        if allow { replies.append(Reply(type: 17, fields: ["allow": true])) }
        return replies
    }

    mutating func giveFocus() -> [Reply] {
        guard ownsFocus else { return [] }
        ownsFocus = false
        return [Reply(type: 7, fields: ["tokenID": token])]
    }

    private mutating func reject() -> [Reply] {
        rejected += 1
        return []
    }

    // PropertyListSerialization bridges booleans and numbers through NSNumber.
    private func integer(_ item: Any?) -> Int? {
        guard let n = item as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: n.objCType)) else { return nil }
        return item as? Int
    }

    mutating func receive(_ type: Int, _ data: Fields) -> [Reply] {
        switch type {
        case 5:
            return request(allow: false)
        case 7, 8:
            guard integer(data["tokenID"]) == token else { return reject() }
            if type == 8 { return ownsFocus ? giveFocus() : reject() }
            guard !ownsFocus else { return reject() }
            ownsFocus = true
        case 16:
            guard data["layoutIdentifier"] as? String == profile.id,
                  let id = data["paletteIdentifier"] as? String, profile.palettes.contains(id)
            else { return reject() }
            palette = id
        case 18:
            guard let mode = integer(data["appearanceMode"]), (0...1).contains(mode) else { return reject() }
            targetDark = mode == 1
        case 19:
            guard let value = integer(data["preference"]), (0...2).contains(value) else { return reject() }
            preference = value
        case 1, 2, 3, 4, 6, 9:
            guard pending.count < 512 else { return reject() }
            let pts = (data["pts"] as? NSNumber)?.doubleValue
            if data["pts"] != nil {
                guard let pts, pts.isFinite, pts >= 0, pts < 9e12 else { return reject() }
            }
            let mode = integer(data["appearanceMode"])
            let color = data["paletteID"] as? String
            if type == 3 || type == 6 {
                guard data["layoutID"] as? String == profile.id else { return reject() }
                if data["paletteID"] != nil && !profile.palettes.contains(color ?? "") { return reject() }
                if data["appearanceMode"] != nil && !(0...1).contains(mode ?? -1) { return reject() }
                if type == 6 && !transitioning && !pending.contains(where: { $0.type == 3 }) {
                    guard requested, data["activeComponents"] != nil, color != nil, mode != nil
                    else { return reject() }
                }
            }
            // The verified Wallpaper layout has no remote component zones.
            for key in ["activeComponents", "targetComponents"] where data[key] != nil {
                guard (data[key] as? Fields)?.isEmpty == true else { return reject() }
            }
            let count = (data["regions"] as? Fields)?.count ?? (data["regions"] as? [Any])?.count
            if type == 2 {
                guard let pts, pts > 0, pts >= (lastMetadataPTS ?? 0), count != nil else { return reject() }
                lastMetadataPTS = pts
            }
            let flag = data["isTransitioning"] as? Bool
            if type == 9 {
                guard let value = data["isTransitioning"] as? NSNumber,
                      CFGetTypeID(value) == CFBooleanGetTypeID() else { return reject() }
                if flag == false { lastMetadataPTS = nil }
            }
            pending.append(Event(type: type, pts: pts, palette: color, mode: mode, marker: flag, regions: count))
            // Late messages can refer to the last picture of a static screen.
            if let lastPTS { frame(lastPTS) }
        default: break
        }
        return []
    }

    mutating func frame(_ seconds: Double?) {
        if let seconds {
            guard seconds.isFinite, seconds >= 0 else { return }
            lastPTS = seconds
        }
        while let next = pending.first {
            if let pts = next.pts {
                guard let seconds, pts < seconds + 1.0 / 30 else { break }
            }
            pending.removeFirst()
            if next.type == 9 { marker = next.marker == true; continue }
            guard marker || next.type == 6 else { rejected += 1; continue }
            if let count = next.regions { regions = count }
            if next.type == 3 || next.type == 6 {
                if next.type == 6 && !transitioning && !requested { rejected += 1; continue }
                if let color = next.palette { palette = color }
                if let mode = next.mode { targetDark = mode == 1 }
                transitioning = next.type == 3
                confirmed = next.type == 6
                if confirmed { requested = false }
            }
        }
    }
}

/// Measures new decoded instrument pictures, not repeats of the same local
/// composite. A single requested keyframe does not prove live motion resumed.
struct UltraInstrumentProgress {
    enum Action: Equatable {
        case none, resumed, request(rebuild: Bool)
    }
    private let opened: TimeInterval
    private var nextRequest: TimeInterval
    private var awaitingPicture = false
    private var lastChecked: TimeInterval?
    private var liveChecks = 0
    private(set) var attempts = 0

    init(now: TimeInterval) {
        opened = now
        nextRequest = now + 6
    }

    mutating func check(now: TimeInterval, received: TimeInterval?, decoded: TimeInterval?,
                        canRequest: Bool) -> Action {
        let latest = max(opened, decoded ?? opened)
        if let decoded, decoded >= opened, decoded > (lastChecked ?? -.infinity),
           now - decoded < 6 {
            lastChecked = decoded
            liveChecks += 1
            if liveChecks >= 2 {
                attempts = 0
                nextRequest = decoded + 6
            }
            if awaitingPicture {
                awaitingPicture = false
                return .resumed
            }
        } else { liveChecks = 0 }
        guard now - latest >= 6, now >= nextRequest, canRequest else { return .none }
        attempts += 1
        nextRequest = now + (attempts == 1 ? 10 : attempts == 2 ? 20 : 60)
        awaitingPicture = true
        liveChecks = 0
        // A static or silent upstream is not a decoder failure.
        let stalled = received.map { $0 > latest && now - $0 < 6 } ?? false
        return .request(rebuild: stalled && attempts >= 2)
    }
}

/// Loading the first scene frame and failing to render it are distinct.
/// Local composition self-draws until a valid frame arrives and never waits;
/// DPManaged preserves its waiting/fallback behavior for phone synchronization.
enum UltraOverlaySource: Equatable {
    case waiting, factory, local

    static func resolve(attempt: UltraAttempt, frame: Bool, failed: Bool) -> Self {
        if attempt == .local { return frame ? .factory : .local }
        if frame { return .factory }
        return failed ? .local : .waiting
    }
}

struct UltraManagedFallback {
    private var waitingSince: TimeInterval?

    // Never advance protocol state here. This only authorizes local paint
    // while the independent display handshake continues in the background.
    mutating func active(at now: TimeInterval, eligible: Bool, synchronized: Bool,
                         main: Bool, cluster: Bool) -> Bool {
        guard eligible, main || cluster, !synchronized || !cluster else {
            waitingSince = nil
            return false
        }
        let start = waitingSince ?? now
        waitingSince = start
        return now - start >= 1.5
    }
}

struct UltraMapRecoveryClaim: Equatable, Sendable {
    let layoutID: String
    let mode: CarPlayClusterMode
    let view: UltraView
    let generation: UInt64
}

/// Bounded recovery for a managed cluster map that decodes as sustained
/// near-black while cluster layout sync is still missing. Healthy or
/// unmeasured pictures reset progress; this policy never advances protocol
/// state and never persists the startup preference.
struct UltraManagedMapRecovery {
    enum Observation: Equatable, Sendable {
        case nearBlack, other, missing
    }
    enum Action: Equatable, Sendable {
        case retryMap(url: String, attempt: Int)
        case switchLocal
    }
    struct Decision: Equatable, Sendable {
        let action: Action
        let claim: UltraMapRecoveryClaim
    }
    static let sustainDuration: TimeInterval = 4
    static let retrySpacing: TimeInterval = 5
    static let fallbackDelay: TimeInterval = 5

    private struct Context: Equatable {
        let layout: UltraLayout
        let mode: CarPlayClusterMode
        let view: UltraView
    }
    private var context: Context?
    private var startedAt: TimeInterval?
    private var retries = 0
    private var lastStepAt: TimeInterval?
    private var fallbackIssued = false
    private(set) var generation: UInt64 = 0

    static func mapMode(_ mode: CarPlayClusterMode) -> Bool {
        switch mode {
        case .map, .combined, .custom: return true
        case .main, .turn: return false
        }
    }

    // Session-only override for an automatic black-map fallback into local
    // composition. Manual local starts and saved preferences stay untouched.
    static func localFallbackMode(_ stored: CarPlayClusterMode) -> CarPlayClusterMode {
        mapMode(stored) ? stored : .combined
    }

    mutating func cancel() { reset() }

    private mutating func reset() {
        let wasActive = context != nil || startedAt != nil || retries != 0 || fallbackIssued
        context = nil
        startedAt = nil
        retries = 0
        lastStepAt = nil
        fallbackIssued = false
        if wasActive { generation &+= 1 }
    }

    mutating func evaluate(at now: TimeInterval, attempt: UltraAttempt, view: UltraView,
                           mode: CarPlayClusterMode, layout: UltraLayout,
                           synchronized: Bool, observation: Observation,
                           active: Bool, musicVisible: Bool = false) -> Decision? {
        guard attempt == .managed, view != .main, Self.mapMode(mode), !musicVisible,
              !synchronized, observation == .nearBlack, let url = mode.url else {
            reset()
            return nil
        }
        let next = Context(layout: layout, mode: mode, view: view)
        if context != next {
            reset()
            context = next
        }
        if startedAt == nil {
            startedAt = now
            retries = 0
            lastStepAt = nil
            fallbackIssued = false
        }
        guard !fallbackIssued else { return nil }
        let claim = UltraMapRecoveryClaim(layoutID: next.layout.id, mode: mode,
                                          view: view, generation: generation)
        let start = startedAt ?? now
        switch retries {
        case 0:
            guard now - start >= Self.sustainDuration else { return nil }
            retries = 1
            lastStepAt = now
            return Decision(action: .retryMap(url: url, attempt: 1), claim: claim)
        case 1:
            guard let last = lastStepAt, now - last >= Self.retrySpacing else { return nil }
            retries = 2
            lastStepAt = now
            return Decision(action: .retryMap(url: url, attempt: 2), claim: claim)
        default:
            guard active, let last = lastStepAt, now - last >= Self.fallbackDelay else { return nil }
            fallbackIssued = true
            return Decision(action: .switchLocal, claim: claim)
        }
    }
}

/// Each physical display has a fresh state machine per UI connection. The
/// reset rules mirror the signed ClusterControlSession: a crossing peer RESET
/// while our initial RESET is outstanding is ignored, the reset watchdog
/// renews the session number after one second, and confirmations for an older
/// session are never applied.
struct UltraSync {
    private typealias Fields = [String: Any]
    static let resetWatchdogTimeout: TimeInterval = 1
    private var session = 0, tx = 1, rx = 0, lastAck = 0
    private var phoneID: Any?
    private var waiting = false
    private var resetDeadline: TimeInterval?
    private let resetTimeout: TimeInterval
    private let acceptPeerReset: Bool
    private let requiresDark: Bool
    private var peerAnswer: Data?
    private var pendingReset: Data?
    private(set) var mapConfirmed = false
    private(set) var mapRequestID = 0
    private var pendingMap: (sequence: Int, packet: Data)?
    private var mapRetried = false
    private var mapAwaitingConfirmation = false
    private var transitionLayoutID: String?
    private var transitionMapMatched = false
    var awaitingPeerConfirmation: Bool {
        acceptPeerReset ? peerAnswer != nil : (waiting && !ready)
    }
    var pendingClusterHandshake: Data? {
        guard drivesCluster, waiting, !ready else { return nil }
        return acceptPeerReset ? (peerAnswer ?? pendingReset) : pendingReset
    }
    private(set) var ready = false
    private let layouts: [UltraLayout]
    private(set) var selected: UltraSelection
    private let automaticDark: Bool
    private let drivesCluster: Bool
    private(set) var console: UltraConsole?
    private(set) var lastConsoleCommand: Int?
    // Optional trace only. No peer identifiers or message bodies leave the parser.
    private(set) var clusterTrace: String?
    private(set) var ignoredPeerResets = 0
    private(set) var ignoredConfirmations = 0
    var sessionNumber: Int { session }

    init(console profile: UltraConsoleProfile, selection: UltraSelection, initialSession: Int = 0) {
        self.init(layouts: [], selection: selection, drivesCluster: false,
                  initialSession: initialSession)
        console = UltraConsole(profile: profile, dark: selection.dark)
    }

    private mutating func encode(_ replies: [UltraConsole.Reply], display: String) throws -> [Data] {
        var result = [Data]()
        for reply in replies {
            result.append(try packet(["displayUUID": display], 2, command: reply.type, content: reply.fields))
        }
        return result
    }

    mutating func consoleFrame(_ seconds: Double?) { console?.frame(seconds) }

    mutating func refreshConsole(display: String, layout: Bool) throws -> [Data] {
        guard ready, console != nil else { return [] }
        var replies = layout ? console?.request(allow: true) ?? [] : []
        replies += console?.giveFocus() ?? []
        return try encode(replies, display: display)
    }

    init(layouts: [UltraLayout], selection: UltraSelection, drivesCluster: Bool = true,
         acceptPeerReset: Bool = false, requiresDark: Bool = false,
         resetTimeout: TimeInterval = UltraSync.resetWatchdogTimeout,
         initialSession: Int = 0) {
        self.acceptPeerReset = acceptPeerReset && drivesCluster
        self.requiresDark = requiresDark && drivesCluster
        self.resetTimeout = max(0.05, resetTimeout)
        self.drivesCluster = drivesCluster
        self.layouts = layouts
        selected = selection
        automaticDark = selection.dark
        session = max(0, min(initialSession, Int.max - 1))
        if self.requiresDark { selected.dark = true }
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: n.objCType)) else { return nil }
        return n.intValue
    }

    private static func plist(_ data: Data) throws -> Fields {
        guard data.count < 512 * 1024, data.starts(with: "bplist00".utf8),
              let fields = try PropertyListSerialization.propertyList(from: data, format: nil) as? Fields
        else { throw ProtocolError.malformed("UI sync plist") }
        return fields
    }

    private static func sameIdentity(_ lhs: Any?, _ rhs: Any?) -> Bool {
        guard let lhs else {
            if case .none = rhs { return true }
            return false
        }
        guard let rhs else { return false }
        if let a = lhs as? NSObject, let b = rhs as? NSObject { return a.isEqual(b) }
        return String(describing: lhs) == String(describing: rhs)
    }

    private mutating func packet(_ panel: UltraPack.Map, _ kind: Int, version: Int? = nil,
                                 command: Int? = nil, content: Fields = [:]) throws -> Data {
        var frame = panel
        var header: Fields = ["type": kind, "ssn": session, "psn": tx, "asn": rx]
        tx += 1
        if let version {
            header["version"] = version
            if version == 2, let phoneID { header["id"] = phoneID }
        }
        if let command {
            let payload: Fields = ["type": command, "data": content]
            header["data"] = try PropertyListSerialization.data(fromPropertyList: payload, format: .binary, options: 0)
        }
        frame["data"] = try PropertyListSerialization.data(fromPropertyList: header, format: .binary, options: 0)
        return try UltraPack.encode(frame)
    }

    // Give a silent panel a fresh session at 1 s and 6 s. At 3 s replay the
    // pending packet so a slow response to the second attempt remains valid.
    mutating func bootstrapCluster(display: String, attempt: Int) throws -> Data? {
        try bootstrapCluster(display: display, attempt: attempt, at: ProcessInfo.processInfo.systemUptime)
    }

    mutating func bootstrapCluster(display: String, attempt: Int, at now: TimeInterval) throws -> Data? {
        guard drivesCluster, !ready, (1...4).contains(attempt) else { return nil }
        if acceptPeerReset {
            return try retryLegacyReset(display: display, renew: attempt == 2 || attempt == 4)
        }
        if attempt == 1, pendingReset != nil, waiting { return pendingReset }
        if attempt == 3, waiting, let pendingReset { return pendingReset }
        return try startReset(display: display, at: now)
    }

    // A retry after a short delay should not discard a late phone response.
    mutating func retryClusterReset(display: String, renew: Bool) throws -> Data {
        try retryClusterReset(display: display, renew: renew, at: ProcessInfo.processInfo.systemUptime)
    }

    mutating func retryClusterReset(display: String, renew: Bool, at now: TimeInterval) throws -> Data {
        if acceptPeerReset { return try retryLegacyReset(display: display, renew: renew) }
        if !renew, waiting, let pendingReset { return pendingReset }
        return try startReset(display: display, at: now)
    }

    private mutating func retryLegacyReset(display: String, renew: Bool) throws -> Data {
        if let peerAnswer { return peerAnswer }
        if !renew, waiting, let pendingReset { return pendingReset }
        return try beginLegacy(display: display)
    }

    private mutating func mapRequest(_ panel: UltraPack.Map) throws -> Data {
        let layout: Fields = ["layoutID": selected.layout.id, "paletteID": selected.palette.id,
                              "activeComponents": selected.layout.remoteComponents,
                              "appearanceMode": selected.dark ? 1 : 0,
                              "fadeInNewLayout": true, "fadeOutOldLayout": true]
        let sequence = tx
        let request = try packet(panel, 2, command: 5, content: layout)
        pendingMap = (sequence, request)
        mapConfirmed = false
        mapRetried = false
        mapAwaitingConfirmation = true
        transitionLayoutID = nil
        transitionMapMatched = false
        mapRequestID &+= 1
        return request
    }

    mutating func retryMapIfNeeded(_ requestID: Int) -> Data? {
        guard drivesCluster, ready, requestID == mapRequestID, !mapConfirmed,
              !mapRetried, let pendingMap else { return nil }
        mapRetried = true
        return pendingMap.packet
    }

    private mutating func startReset(display: String, at now: TimeInterval) throws -> Data {
        let dark = automaticDark
        console?.reset(dark: dark)
        session = session == Int.max ? 1 : session + 1
        tx = 1
        rx = 0
        lastAck = 0
        waiting = true
        ready = false
        pendingReset = nil
        pendingMap = nil
        mapConfirmed = false
        mapRetried = false
        mapAwaitingConfirmation = false
        transitionLayoutID = nil
        transitionMapMatched = false
        lastConsoleCommand = nil
        mapRequestID &+= 1
        let reset = try packet(["displayUUID": display], 0, version: 2)
        pendingReset = reset
        resetDeadline = now + resetTimeout
        return reset
    }

    /// A channel brings up each display independently. Retries advance the
    /// session number so a delayed completion cannot acknowledge a new reset.
    mutating func begin(display: String) throws -> Data {
        try begin(display: display, at: ProcessInfo.processInfo.systemUptime)
    }

    mutating func begin(display: String, at now: TimeInterval) throws -> Data {
        if acceptPeerReset { return try beginLegacy(display: display) }
        return try startReset(display: display, at: now)
    }

    private mutating func beginLegacy(display: String) throws -> Data {
        let dark = automaticDark
        console?.reset(dark: dark)
        if let peerAnswer { return peerAnswer }
        session = session == Int.max ? 1 : session + 1
        tx = 1
        rx = 0
        lastAck = 0
        waiting = true
        ready = false
        pendingReset = nil
        pendingMap = nil
        mapConfirmed = false
        mapRetried = false
        mapAwaitingConfirmation = false
        transitionLayoutID = nil
        transitionMapMatched = false
        resetDeadline = nil
        let reset = try packet(["displayUUID": display], 0, version: 2)
        pendingReset = reset
        return reset
    }

    /// Watchdog expiry starts a fresh session number and resets sequence state.
    /// A late RESET_COMPLETE from the expired session is ignored. Managed
    /// sidebar mode keeps the legacy retry cadence and has no watchdog.
    mutating func watchdog(display: String, now: TimeInterval) throws -> Data? {
        guard !acceptPeerReset, waiting, !ready, let deadline = resetDeadline, now >= deadline
        else { return nil }
        let packet = try startReset(display: display, at: now)
        clusterTrace = "watchdog ssn=\(session)"
        return packet
    }

    mutating func receive(_ message: Data) throws -> [Data] {
        try receive(panel: UltraPack.decode(message), at: ProcessInfo.processInfo.systemUptime)
    }

    mutating func receive(_ message: Data, at now: TimeInterval) throws -> [Data] {
        try receive(panel: UltraPack.decode(message), at: now)
    }

    mutating func receive(panel envelope: UltraPack.Map) throws -> [Data] {
        try receive(panel: envelope, at: ProcessInfo.processInfo.systemUptime)
    }

    mutating func receive(panel envelope: UltraPack.Map, at now: TimeInterval) throws -> [Data] {
        if acceptPeerReset { return try receiveLegacy(panel: envelope) }
        lastConsoleCommand = nil
        clusterTrace = nil
        guard let display = envelope["displayUUID"] as? String, !display.isEmpty,
              let body = envelope["data"] as? Data else { return [] }
        let panel: UltraPack.Map = ["displayUUID": display]
        let header = try Self.plist(body)
        guard let type = Self.integer(header["type"]) else { return [] }
        let headerSession = Self.integer(header["ssn"]) ?? -1
        let headerSequence = Self.integer(header["psn"]) ?? -1
        let version = min(2, max(1, Self.integer(header["version"]) ?? 1))
        if drivesCluster && (type == 0 || type == 1 || !ready) {
            clusterTrace = "type=\(type) ssn=\(headerSession) expected=\(session) psn=\(headerSequence) v=\(version)"
        }
        if type == 0 {
            if version >= 2, let phoneID {
                guard let id = header["id"], Self.sameIdentity(phoneID, id) else { return [] }
            }
            // A crossing peer RESET while our initial RESET is still waiting
            // for RESET_COMPLETE is ignored, matching the signed controller.
            if waiting && tx == 2 && pendingReset != nil {
                ignoredPeerResets += 1
                if drivesCluster { clusterTrace = (clusterTrace ?? "") + " ignored-reset=1" }
                return []
            }
            if case .none = phoneID { phoneID = header["id"] }
            return [try startReset(display: display, at: now)]
        }
        guard headerSession == session, session > 0 else {
            if type == 1 { ignoredConfirmations += 1 }
            return []
        }
        if type == 1 && waiting {
            if version >= 2, let phoneID {
                guard let id = header["id"], Self.sameIdentity(phoneID, id) else {
                    ignoredConfirmations += 1
                    return []
                }
            }
            let sequence = Self.integer(header["psn"]) ?? 0
            guard sequence >= 0 else { return [] }
            ready = true
            waiting = false
            resetDeadline = nil
            rx = sequence
            lastAck = Self.integer(header["asn"]) ?? 0
            if let id = header["id"] { phoneID = id }
            pendingReset = nil
            let confirmation = try packet(panel, 1, version: version)
            if !drivesCluster {
                let initial = console?.request(allow: true) ?? []
                return try [confirmation] + encode(initial, display: display)
            }
            let request = try mapRequest(panel)
            let allow = try packet(panel, 2, command: 17, content: ["allow": true])
            let focus = try packet(panel, 2, command: 7, content: ["tokenID": 4711])
            return [confirmation, request, allow, focus]
        }
        guard ready, type == 2 || type == 3 else { return [] }
        guard let sequence = Self.integer(header["psn"]), sequence > 0, sequence < Int.max else { return [] }
        if sequence > rx && sequence - rx > 1 {
            return [try startReset(display: display, at: now)]
        }
        // Old/duplicate sequence numbers are ignored; do not reply or re-apply.
        guard sequence > rx else { return [] }
        rx = sequence
        if let asn = Self.integer(header["asn"]) {
            guard asn >= lastAck, asn < tx else { return [] }
            lastAck = asn
            if let pendingMap, asn >= pendingMap.sequence { self.pendingMap = nil }
        }
        guard type == 2 else { return [] }
        var replies = [Data]()
        if header["noAck"] as? Bool != true { replies.append(try packet(panel, 3)) }
        guard let bytes = header["data"] as? Data else { return replies }
        if !drivesCluster {
            // An unsupported console command cannot tear down the cluster lane.
            guard console != nil, let command = try? Self.plist(bytes),
                  let code = Self.integer(command["type"]) else { return replies }
            lastConsoleCommand = code
            let response = console?.receive(code, command["data"] as? Fields ?? [:]) ?? []
            return try replies + encode(response, display: display)
        }
        let command = try Self.plist(bytes)
        let values = command["data"] as? Fields ?? [:]
        let code = Self.integer(command["type"])
        let components = (values["activeComponents"] ?? values["targetComponents"]) as? Fields
        if let code, [3, 5, 6, 16, 19].contains(code) || components != nil {
            let layoutID = (values["layoutID"] ?? values["layoutIdentifier"]) as? String
            let choice = layouts.first { $0.id == (layoutID ?? selected.layout.id) }
            let matches = components?.filter { key, item in
                guard let id = item as? String else { return false }
                return choice?.remoteComponents[key] == id
            }.count ?? 0
            if code == 3 || code == 6, let layoutID, let choice, layoutID == choice.id {
                let matched = matches > 0 && !choice.remoteComponents.isEmpty
                if code == 3 {
                    pendingMap = nil
                    transitionLayoutID = choice.id
                    transitionMapMatched = matched
                } else {
                    let verified = matched || (transitionLayoutID == choice.id && transitionMapMatched)
                    mapConfirmed = mapAwaitingConfirmation && verified && !choice.remoteComponents.isEmpty
                    if mapConfirmed {
                        mapAwaitingConfirmation = false
                        pendingMap = nil
                        mapRetried = false
                    }
                    var updated = selected
                    updated.layout = choice
                    let paletteID = (values["paletteID"] ?? values["paletteIdentifier"]) as? String
                    if let color = choice.palettes.first(where: { $0.id == paletteID })
                        ?? choice.palettes.first(where: { $0.id == selected.palette.id })
                        ?? choice.palettes.first {
                        updated.palette = color
                    }
                    if let mode = Self.integer(values["appearanceMode"]), (0...1).contains(mode) {
                        updated.dark = requiresDark || mode == 1
                    }
                    selected = updated
                    transitionLayoutID = nil
                    transitionMapMatched = false
                }
            }
            clusterTrace = "cmd=\(code ?? -1) layout=\(choice?.name ?? "?") components=\(components?.count ?? -1) matches=\(matches) mapConfirmed=\(mapConfirmed)"
        }
        switch code {
        case 5:
            // The signed controller acknowledges a peer REQUEST_LAYOUT without
            // emitting a competing request.
            break
        case 16:
            let id = (values["layoutIdentifier"] ?? values["layoutID"]) as? String
            let palette = (values["paletteIdentifier"] ?? values["paletteID"]) as? String
            if let id, id != selected.layout.id { break }
            if let palette, let layout = layouts.first(where: { $0.id == (id ?? selected.layout.id) }),
               let color = layout.palettes.first(where: { $0.id == palette }) {
                selected.layout = layout
                selected.palette = color
            }
        case 19:
            if let mode = Self.integer(values["preference"]), (0...2).contains(mode) {
                selected.dark = requiresDark || (mode == 0 ? automaticDark : mode == 2)
            }
        case 8:
            replies.append(try packet(panel, 2, command: 7, content: ["tokenID": 4711]))
        default: break
        }
        return replies
    }

    // Managed sidebar keeps the original HEAD peer-answer session behavior.
    // Factory fallback uses the signed controller rules above instead.
    private mutating func receiveLegacy(panel envelope: UltraPack.Map) throws -> [Data] {
        lastConsoleCommand = nil
        clusterTrace = nil
        guard let display = envelope["displayUUID"] as? String, !display.isEmpty,
              let body = envelope["data"] as? Data else { return [] }
        let panel: UltraPack.Map = ["displayUUID": display]
        let header = try Self.plist(body)
        guard let type = header["type"] as? Int else { return [] }
        if drivesCluster && (type == 0 || type == 1 || !ready) {
            let ssn = header["ssn"] as? Int ?? -1
            let psn = header["psn"] as? Int ?? -1
            let version = header["version"] as? Int ?? 1
            clusterTrace = "type=\(type) ssn=\(ssn) expected=\(session) psn=\(psn) v=\(version)"
        }
        if acceptPeerReset, type == 0 || type == 1, (header["version"] as? Int ?? 1) >= 2,
           let known = phoneID as? NSObject, !known.isEqual(header["id"]) { return [] }
        if type == 0 {
            // Like xcertplay iAP2-rewrite, keep a peer-initiated exchange in
            // the peer's session. Retries must not invalidate a late completion.
            if acceptPeerReset, session > 0, let ssn = header["ssn"] as? Int, ssn > 0,
               let psn = header["psn"] as? Int, psn > 0, psn < Int.max {
                if session == ssn, rx == psn, let peerAnswer { return [peerAnswer] }
                if session != ssn { tx = 1 }
                pendingMap = nil
                mapConfirmed = false
                pendingReset = nil
                session = ssn
                rx = psn
                ready = false
                waiting = true
                phoneID = header["id"] ?? phoneID
                let version = min(2, max(1, header["version"] as? Int ?? 1))
                let answer = try packet(panel, 1, version: version)
                peerAnswer = answer
                return [answer]
            }
            if waiting { return [] }
            phoneID = header["id"]
            return [try beginLegacy(display: display)]
        }
        guard header["ssn"] as? Int == session, session > 0 else { return [] }
        let sequence = header["psn"] as? Int ?? 0
        if type == 1 && waiting {
            guard sequence >= 0, sequence < Int.max else { return [] }
            ready = true
            waiting = false
            rx = sequence
            let version = min(2, max(1, header["version"] as? Int ?? 1))
            phoneID = header["id"] ?? phoneID
            if !drivesCluster {
                let ack = try packet(panel, 1, version: version)
                let initial = console?.request(allow: true) ?? []
                return try [ack] + encode(initial, display: display)
            }
            pendingReset = nil
            let confirmation = peerAnswer == nil ? [try packet(panel, 1, version: version)] : []
            peerAnswer = nil
            let request = try mapRequest(panel)
            let allow = try packet(panel, 2, command: 17, content: ["allow": true])
            let focus = try packet(panel, 2, command: 7, content: ["tokenID": 4711])
            return confirmation + [request, allow, focus]
        }
        guard ready, type == 2 || type == 3 else { return [] }
        guard sequence > 0, sequence < Int.max else { return [] }
        if sequence > rx && sequence - rx > 1 { return [try beginLegacy(display: display)] }
        if let pendingMap, let asn = header["asn"] as? Int,
           asn >= pendingMap.sequence, asn < tx {
            self.pendingMap = nil
        }
        let duplicate = sequence <= rx
        rx = max(rx, sequence)
        guard type == 2 else { return [] }
        var replies = [Data]()
        if header["noAck"] as? Bool != true { replies.append(try packet(panel, 3)) }
        guard !duplicate, let bytes = header["data"] as? Data else { return replies }
        if !drivesCluster {
            // An unsupported console command cannot tear down the cluster lane.
            guard console != nil, let command = try? Self.plist(bytes),
                  let code = command["type"] as? Int else { return replies }
            lastConsoleCommand = code
            let response = console?.receive(code, command["data"] as? Fields ?? [:]) ?? []
            return try replies + encode(response, display: display)
        }
        let command = try Self.plist(bytes)
        let values = command["data"] as? Fields ?? [:]
        if let code = command["type"] as? Int,
           [3, 5, 6, 16, 19].contains(code) || values["activeComponents"] != nil ||
               values["targetComponents"] != nil {
            let components = (values["activeComponents"] ?? values["targetComponents"]) as? Fields
            let layoutID = (values["layoutID"] ?? values["layoutIdentifier"]) as? String
            let choice = layouts.first { $0.id == (layoutID ?? selected.layout.id) }
            let matches = components?.filter { key, item in
                guard let id = item as? String else { return false }
                return choice?.remoteComponents[key] == id
            }.count ?? 0
            if (code == 3 || code == 6), choice != nil {
                pendingMap = nil
                mapConfirmed = code == 6 && matches > 0
            }
            clusterTrace = "cmd=\(code) layout=\(choice?.name ?? "?") components=\(components?.count ?? -1) matches=\(matches) mapConfirmed=\(mapConfirmed)"
        }
        switch command["type"] as? Int {
        case 5:
            replies.append(try mapRequest(panel))
        case 3, 6, 16:
            let id = (values["layoutID"] ?? values["layoutIdentifier"]) as? String
            let palette = (values["paletteID"] ?? values["paletteIdentifier"]) as? String
            if id != nil || palette != nil,
               let layout = layouts.first(where: { $0.id == (id ?? selected.layout.id) }),
               let color = layout.palettes.first(where: { $0.id == (palette ?? selected.palette.id) }) ??
                   layout.palettes.first {
                selected.layout = layout
                selected.palette = color
            }
        case 19:
            if let mode = values["preference"] as? Int, (0...2).contains(mode) {
                selected.dark = requiresDark || (mode == 0 ? automaticDark : mode == 2)
            }
        case 8: replies.append(try packet(panel, 2, command: 7, content: ["tokenID": 4711]))
        default: break
        }
        return replies
    }
}

/// Read-only wire observer for the native script UI session. It never emits
/// commands; it derives ready/layout/map confirmation only from real incoming
/// and outgoing messages so the compositor and diagnostics match the phone.
struct UltraWireObserver {
    typealias Fields = [String: Any]
    struct Snapshot: Equatable, Sendable {
        var ready = false
        var session: Int?
        var selected: UltraSelection
        var layoutConfirmed = false
        var mapConfirmed = false
        var layoutRequests = 0
        var resets = 0
        var peerResets = 0
        var commands = 0
        var ignoredConfirmations = 0
        var allowLayoutChange = false
    }
    let display: String
    let drivesCluster: Bool
    let layouts: [UltraLayout]
    let requiresDark: Bool
    let automaticDark: Bool
    private(set) var state: Snapshot
    private var lastResetSession: Int?
    private var awaitingReset = false
    private var pendingLayoutID: String?
    private var transitionLayoutID: String?
    private var transitionMapMatched = false

    init(display: String, drivesCluster: Bool, layouts: [UltraLayout],
         selection: UltraSelection, requiresDark: Bool = false, automaticDark: Bool? = nil) {
        self.display = display
        self.drivesCluster = drivesCluster
        self.layouts = layouts
        self.requiresDark = drivesCluster && requiresDark
        self.automaticDark = automaticDark ?? selection.dark
        var initial = selection
        if self.requiresDark { initial.dark = true }
        state = Snapshot(selected: initial)
        pendingLayoutID = nil
        transitionLayoutID = nil
        transitionMapMatched = false
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: n.objCType)) else { return nil }
        return n.intValue
    }

    private static func plist(_ data: Data) -> Fields? {
        guard data.count < 512 * 1024, data.starts(with: "bplist00".utf8),
              let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? Fields
        else { return nil }
        return value
    }

    private static func componentsMatch(_ values: Fields, layout: UltraLayout) -> Bool {
        guard let components = (values["activeComponents"] ?? values["targetComponents"]) as? Fields,
              !components.isEmpty, !layout.remoteComponents.isEmpty else { return false }
        return layout.remoteComponents.contains { zone, id in
            (components[zone] as? String) == id
        }
    }

    mutating func observeOutgoing(_ payload: Data) {
        guard let header = Self.plist(payload), let type = Self.integer(header["type"]) else { return }
        if type == 0 {
            state.resets += 1
            if let ssn = Self.integer(header["ssn"]) {
                lastResetSession = ssn
                state.session = ssn
            }
            state.ready = false
            state.layoutConfirmed = false
            state.mapConfirmed = false
            state.allowLayoutChange = false
            awaitingReset = true
            pendingLayoutID = nil
            transitionLayoutID = nil
            transitionMapMatched = false
            return
        }
        if type == 1 {
            if let ssn = Self.integer(header["ssn"]), ssn == lastResetSession,
               awaitingReset || !state.ready {
                state.ready = true
                state.session = ssn
                awaitingReset = false
            }
            return
        }
        guard type == 2, let commandData = header["data"] as? Data,
              let command = Self.plist(commandData), let code = Self.integer(command["type"]) else { return }
        let values = command["data"] as? Fields ?? [:]
        if code == 5 {
            state.layoutRequests += 1
            state.layoutConfirmed = false
            state.mapConfirmed = false
            pendingLayoutID = values["layoutID"] as? String
            transitionLayoutID = nil
            transitionMapMatched = false
        } else if code == 17 {
            state.allowLayoutChange = values["allow"] as? Bool == true
        }
    }

    mutating func observeIncoming(_ payload: Data) {
        guard let header = Self.plist(payload), let type = Self.integer(header["type"]) else { return }
        if type == 0 {
            state.peerResets += 1
            return
        }
        if type == 1 {
            guard let ssn = Self.integer(header["ssn"]), let expected = lastResetSession,
                  ssn == expected else {
                state.ignoredConfirmations += 1
                return
            }
            // Ready follows the Lua-accepted RESET_COMPLETE observed on the
            // outgoing queue, not merely an unmatched incoming packet.
            return
        }
        guard type == 2, state.ready, let ssn = Self.integer(header["ssn"]), ssn == state.session,
              let commandData = header["data"] as? Data,
              let command = Self.plist(commandData), let code = Self.integer(command["type"]) else { return }
        let values = command["data"] as? Fields ?? [:]
        state.commands += 1
        switch code {
        case 3:
            guard let layoutID = (values["layoutID"] as? String) ?? (values["layoutIdentifier"] as? String),
                  let layout = layouts.first(where: { $0.id == layoutID }) else { break }
            transitionLayoutID = layout.id
            transitionMapMatched = Self.componentsMatch(values, layout: layout)
        case 6:
            guard let layoutID = (values["layoutID"] as? String) ?? (values["layoutIdentifier"] as? String),
                  let layout = layouts.first(where: { $0.id == layoutID }) else { break }
            guard pendingLayoutID == layout.id || transitionLayoutID == layout.id else {
                state.ignoredConfirmations += 1
                break
            }
            let direct = Self.componentsMatch(values, layout: layout)
            let verifiedMap = direct || (transitionLayoutID == layout.id && transitionMapMatched)
            state.layoutConfirmed = true
            var updated = state.selected
            updated.layout = layout
            let paletteID = (values["paletteID"] as? String) ?? (values["paletteIdentifier"] as? String)
            if let color = layout.palettes.first(where: { $0.id == paletteID })
                ?? layout.palettes.first(where: { $0.id == state.selected.palette.id })
                ?? layout.palettes.first {
                updated.palette = color
            }
            if let mode = Self.integer(values["appearanceMode"]), (0...1).contains(mode) {
                updated.dark = requiresDark || mode == 1
            }
            if drivesCluster {
                state.mapConfirmed = !layout.remoteComponents.isEmpty && verifiedMap
            }
            state.selected = updated
            pendingLayoutID = nil
            transitionLayoutID = nil
            transitionMapMatched = false
        case 16:
            guard let layoutID = (values["layoutIdentifier"] as? String) ?? (values["layoutID"] as? String),
                  layoutID == state.selected.layout.id,
                  let paletteID = (values["paletteIdentifier"] as? String) ?? (values["paletteID"] as? String),
                  let layout = layouts.first(where: { $0.id == layoutID }),
                  let color = layout.palettes.first(where: { $0.id == paletteID }) else { break }
            var updated = state.selected
            updated.layout = layout
            updated.palette = color
            state.selected = updated
        case 19:
            guard let preference = Self.integer(values["preference"]), (0...2).contains(preference) else {
                break
            }
            state.selected.dark = requiresDark || (preference == 0 ? automaticDark : preference == 2)
        default:
            break
        }
    }
}

/// Native signed-script UI ownership is limited to managed factory mode with a
/// complete, digest-verified import. Sidebar, local composition and partial
/// imports keep the existing Swift session fallback.
enum UltraNativeScriptPolicy {
    static func enabled(attempt: UltraAttempt, mainBar: UltraMainBar, theme: UltraTheme?) -> Bool {
        guard attempt == .managed, mainBar == .factory, let theme else { return false }
        return theme.supportsNativeScriptUI
    }
}

/// Normalizes authenticated incoming transition commands 1...3 that carry
/// `current_ntp_time`; the consumed source timestamp is removed so only an
/// accurate double `pts` reaches the bounded Lua plist bridge.
enum UltraIncomingPlist {
    static func normalize(_ data: Data) -> Data? {
        guard data.count > 8, data.count <= 512 * 1024, data.starts(with: "bplist00".utf8),
              let header = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let type = integer(header["type"]), type == 2,
              let innerData = header["data"] as? Data,
              innerData.count <= 512 * 1024, innerData.starts(with: "bplist00".utf8),
              let inner = try? PropertyListSerialization.propertyList(from: innerData, format: nil) as? [String: Any],
              let code = integer(inner["type"]), (1...3).contains(code),
              var fields = inner["data"] as? [String: Any],
              let source = fields["current_ntp_time"] else { return nil }
        let existingPts = fields["pts"]
        fields.removeValue(forKey: "current_ntp_time")
        if existingPts == nil {
            guard let ntp = unsignedInteger(source), ntp > 0 else { return nil }
            let pts = Double(ntp >> 32) + Double(ntp & 0xffff_ffff) / 4_294_967_296.0
            fields["pts"] = pts
        }
        var updatedInner = inner
        updatedInner["data"] = fields
        guard let newInner = try? PropertyListSerialization.data(fromPropertyList: updatedInner,
                                                                 format: .binary, options: 0),
              newInner.count <= 512 * 1024 else { return nil }
        var updatedHeader = header
        updatedHeader["data"] = newInner
        guard let result = try? PropertyListSerialization.data(fromPropertyList: updatedHeader,
                                                               format: .binary, options: 0),
              result.count <= 512 * 1024 else { return nil }
        return result
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: n.objCType)) else { return nil }
        return n.intValue
    }

    private static func unsignedInteger(_ value: Any?) -> UInt64? {
        if let decimal = value as? NSDecimalNumber {
            return UInt64(decimal.stringValue)
        }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: n.objCType)) else { return nil }
        let type = String(cString: n.objCType)
        if ["Q", "L", "I", "S", "C"].contains(type) {
            let value = n.uint64Value
            return value > 0 ? value : nil
        }
        let signed = n.int64Value
        if signed > 0 { return UInt64(signed) }
        if signed < 0 {
            let bits = UInt64(bitPattern: signed)
            return bits > 0 ? bits : nil
        }
        return nil
    }
}
