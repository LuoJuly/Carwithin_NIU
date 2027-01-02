import Foundation

/// Session-only speed, with no coordinates or history. Reject a late or invalid
/// fix without erasing a newer usable speed, but never extend that speed's TTL.
struct UltraSpeedSample {
    private(set) var timestamp: TimeInterval?
    private var speed = 0
    private(set) var accepted = 0

    static func mayUpdate(foreground: Bool, authorized: Bool, backgroundAllowed: Bool) -> Bool {
        authorized && (foreground || backgroundAllowed)
    }

    mutating func accept(metersPerSecond: Double, timestamp: TimeInterval, now: TimeInterval) {
        let kmh = metersPerSecond * 3.6
        guard kmh.isFinite, (0...300).contains(kmh), (0...5).contains(now - timestamp),
              timestamp > (self.timestamp ?? -.infinity) else { return }
        self.timestamp = timestamp
        speed = Int(kmh.rounded())
        accepted += 1
    }

    func value(at now: TimeInterval) -> Int? {
        guard let timestamp, (0...5).contains(now - timestamp) else { return nil }
        return speed
    }
}

/// Captured once per projection so the phone and the local scene agree.
/// The display range is independent of the measured speed's valid range.
enum UltraSpeedScale: Int, CaseIterable, Sendable {
    case original = 300, slow = 40, city = 60, urban = 80, road = 100, highway = 120

    static let preference = "ultraSpeedScale"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.integer(forKey: preference)) ?? .original
    }

    var mph: Int { Int((Double(rawValue) / 1.609344).rounded()) }
    func fraction(_ kmh: Int?) -> Double? {
        guard let kmh, (0...300).contains(kmh) else { return nil }
        return min(1, Double(kmh) / Double(rawValue))
    }
}

enum UltraCenterReading: String, CaseIterable, Sendable {
    case battery, power, pressure
    static let preference = "ultraRightDial"
}

struct UltraDisplayOptions: Equatable, Sendable {
    enum Track: String, Sendable { case battery, power }
    enum Temperature: String, Sendable { case rear, battery, mos }
    enum Ambient: String, Sendable { case front, weather }
    enum Limit: Int, CaseIterable, Sendable { case low = 1200, medium = 2000, high = 3000 }
    var center: UltraCenterReading = .battery
    var track: Track = .battery
    var limit: Limit = .medium
    var temperature: Temperature = .rear
    var ambient: Ambient = .front
    var bottomPressure = true
    var proportion: UltraProportion = .golden
    var singlePower = false
    var mapOnly = false

    static let mapOnlyKey = "ultra.mapOnly"

    static let singlePowerKey = "ultra.singlePower"
    func showsPower(_ layoutName: String) -> Bool {
        singlePower && layoutName.hasPrefix("Single")
    }

    static let trackKey = "ultra.track"
    static let limitKey = "ultra.powerLimit"
    static let temperatureKey = "ultra.temperature"
    static let ambientKey = "ultra.ambient"
    static let bottomKey = "ultra.bottomPressure"
    static func load(_ d: UserDefaults = .standard) -> Self {
        Self(center: UltraCenterReading(rawValue: d.string(forKey: UltraCenterReading.preference) ?? "") ?? .battery,
             track: Track(rawValue: d.string(forKey: trackKey) ?? "") ?? .battery,
             limit: Limit(rawValue: d.integer(forKey: limitKey)) ?? .medium,
             temperature: Temperature(rawValue: d.string(forKey: temperatureKey) ?? "") ?? .rear,
             ambient: Ambient(rawValue: d.string(forKey: ambientKey) ?? "") ?? .front,
             bottomPressure: d.object(forKey: bottomKey) as? Bool ?? true,
             proportion: UltraProportion(rawValue: d.string(forKey: UltraProportion.key) ?? "") ?? .golden,
             singlePower: d.bool(forKey: singlePowerKey),
             mapOnly: d.bool(forKey: mapOnlyKey))
    }
}

struct UltraRightInstrument: Equatable, Sendable {
    let battery: Int?
    let powerKW: Double?
    let dual: Bool
    let pressureAvailable: Bool
    let options: UltraDisplayOptions

    init(_ values: UltraReadings, dual: Bool, options: UltraDisplayOptions = .init()) {
        battery = values.charge.flatMap { (0...100).contains($0) ? $0 : nil }
        powerKW = values.powerWatts.flatMap { $0.isFinite ? $0 / 1000 : nil }
        self.dual = dual
        self.options = options
        pressureAvailable = values.hasPressure
    }

    var powerScale: Bool { dual || options.track == .power }
    var maximum: Double { powerScale ? Double(options.limit.rawValue) / 1000 : 100 }
    private var powerFraction: Double? { powerKW.map { min(1, abs($0) / maximum) } }
    var trackFraction: Double? {
        if !dual && powerScale { return powerFraction }
        return battery.map { Double($0) / 100 }
    }
    var bandFraction: Double? { dual ? powerFraction : nil }
    func center(_ preferred: UltraCenterReading) -> UltraCenterReading {
        if preferred == .pressure && pressureAvailable { return .pressure }
        if preferred == .power && powerKW != nil { return .power }
        if battery != nil { return .battery }
        if powerKW != nil { return .power }
        return pressureAvailable ? .pressure : .battery
    }

    var rightWarning: UltraRightGaugeWarning {
        UltraRightGaugeWarning(track: options.track, fraction: trackFraction)
    }
}

enum UltraRightGaugeLayout: String, CaseIterable, Sendable {
    case digiRing = "DigiRing"
    case digiBand = "DigiBand"
    case modular = "Modular"

    init?(layoutName: String) { self.init(rawValue: layoutName) }

    var isBand: Bool { self == .digiBand }

    struct Geometry: Equatable, Sendable {
        enum Shape: Equatable, Sendable { case arc, line }
        enum Cap: Equatable, Sendable { case butt, round }
        let shape: Shape
        let radius: Double
        let startAngle: Double
        let endAngle: Double
        let clockwise: Bool
        let lineStartX: Double
        let lineStartY: Double
        let lineEndX: Double
        let lineEndY: Double
        let trackWidth: Double
        let warningWidth: Double
        let cap: Cap
    }

    var geometry: Geometry {
        switch self {
        case .digiRing:
            return Geometry(shape: .arc, radius: 265, startAngle: 2.4127379,
                            endAngle: 0.72885472, clockwise: true,
                            lineStartX: 0, lineStartY: 0, lineEndX: 0, lineEndY: 0,
                            trackWidth: 30, warningWidth: 10, cap: .round)
        case .digiBand:
            return Geometry(shape: .arc, radius: 233, startAngle: 2.356194490192345,
                            endAngle: 0.7853981633974483, clockwise: true,
                            lineStartX: 0, lineStartY: 0, lineEndX: 0, lineEndY: 0,
                            trackWidth: 94, warningWidth: 94, cap: .butt)
        case .modular:
            return Geometry(shape: .line, radius: 0, startAngle: 0, endAngle: 0, clockwise: false,
                            lineStartX: 43, lineStartY: 325, lineEndX: 557, lineEndY: 325,
                            trackWidth: 22, warningWidth: 7, cap: .round)
        }
    }
}

struct UltraRightGaugeRanges: Equatable, Sendable {
    let reserveStart: Double
    let reserveEnd: Double
    let crossedStart: Double
    let crossedEnd: Double

    static let none = UltraRightGaugeRanges(reserveStart: 0, reserveEnd: 0,
                                            crossedStart: 0, crossedEnd: 0)
}

struct UltraRightGaugeWarning: Equatable, Sendable {
    struct Segment: Equatable, Sendable {
        let start: Double
        let end: Double
        static let empty = Segment(start: 0, end: 0)
        var isEmpty: Bool { !(end > start) }
    }

    enum Kind: Equatable, Sendable { case none, battery, power }

    let kind: Kind
    let fraction: Double?
    let reserve: Segment
    var crossed: Segment { reserve }

    init(track: UltraDisplayOptions.Track, fraction: Double?) {
        guard let fraction, fraction.isFinite else {
            kind = .none
            self.fraction = nil
            reserve = .empty
            return
        }
        let p = min(1, max(0, fraction))
        self.fraction = p
        switch track {
        case .power:
            kind = .power
            reserve = Segment(start: 0.8, end: 1)
        case .battery:
            if p <= 0.2 {
                kind = .battery
                reserve = Segment(start: 0, end: 0.2)
            } else {
                kind = .none
                reserve = .empty
            }
        }
    }

    // Drawing overlay: only the portion of the reserved zone already covered by progress.
    var visibleCrossed: Segment {
        guard !crossed.isEmpty, let fraction else { return .empty }
        let end = min(crossed.end, fraction)
        return end > crossed.start ? Segment(start: crossed.start, end: end) : .empty
    }

    func ranges(for layout: UltraRightGaugeLayout) -> UltraRightGaugeRanges {
        let crossing = layout.isBand ? Segment.empty : crossed
        return UltraRightGaugeRanges(reserveStart: reserve.start, reserveEnd: reserve.end,
                                     crossedStart: crossing.start, crossedEnd: crossing.end)
    }
}

struct UltraReadings: Equatable, Sendable {
    var kmh: Int?
    var charge: Int?
    var range: Int?
    var front: Double?
    var rear: Double?

    // Keep historical readings out of the live values sent to the phone.
    // The cloud parser has already applied the vehicle and age checks.
    var previousFront: Double?
    var previousRear: Double?
    // Display only. Positive is discharge and negative is charging.
    var powerWatts: Double?
    var singlePowerText: String {
        guard let powerWatts, powerWatts.isFinite else { return "—" }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"),
                      abs(powerWatts) < 5 ? 0.0 : powerWatts / 1000)
    }

    func powerFraction(_ limit: UltraDisplayOptions.Limit) -> Double {
        guard let powerWatts, powerWatts.isFinite else { return 0 }
        return min(1, abs(powerWatts) / Double(limit.rawValue))
    }
    var frontC: Double?
    var rearC: Double?
    var batteryC: Double?
    var mosC: Double?
    var weatherC: Double?
    var weatherCode: Int?
    /// Parsed Open-Meteo current.is_day with the local-time fallback already applied.
    var weatherIsDay: Bool?

    /// Phone local 06:00–17:59 is day when Open-Meteo omits or invalidates is_day.
    static func daylight(isDay: Bool?, hour: @autoclosure () -> Int) -> Bool {
        isDay ?? (6..<18).contains(hour())
    }

    func weatherSymbol(isDay: Bool) -> String? {
        guard let weatherCode else { return nil }
        switch weatherCode {
        case 0, 1: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 80, 81: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 66, 67: return "cloud.sleet.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return nil
        }
    }
    var previousFrontC: Double?
    var previousRearC: Double?

    var hasPressure: Bool {
        [front, rear, previousFront, previousRear].contains { pressure($0) != nil }
    }
    // Presentation only. A missing location sample must stay unavailable to ride statistics.
    var mediaSpeedText: String { String(kmh ?? 0) }

    var hasMediaPressure: Bool {
        pressure(front ?? previousFront) != nil || pressure(rear ?? previousRear) != nil
    }

    func temperature(_ source: UltraDisplayOptions.Temperature) -> Double? {
        switch source {
        case .rear: return rearC ?? previousRearC
        case .battery: return batteryC
        case .mos: return mosC
        }
    }
    func outside(_ source: UltraDisplayOptions.Ambient) -> Double? {
        let tire = frontC ?? previousFrontC
        return source == .front ? tire ?? weatherC : weatherC ?? tire
    }

    private func pressure(_ bar: Double?) -> String? {
        guard let bar, bar.isFinite, (0...10).contains(bar) else { return nil }
        return String(format: "%.2f bar", bar)
    }

    var rows: [String] {
        return [charge.map { "\($0)%" } ?? "—", range.map { "\($0) km" } ?? "—",
                pressure(front) ?? "—", pressure(rear) ?? "—"]
    }

    var displayRows: [String] {
        var result = rows
        if front == nil, let value = pressure(previousFront) { result[2] = value }
        if rear == nil, let value = pressure(previousRear) { result[3] = value }
        return result
    }
}
