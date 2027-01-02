import Foundation
import CoreFoundation

/// Normalized coordinates are relative to the composed picture, with the origin at the top left.
enum UltraView: String, CaseIterable, Sendable {
    case main, secondary, cluster, pair, separate

    static let preference = "ultraPresentation"
    static let defaultView: Self = .separate
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? defaultView
    }

    func resolved(main: Bool, cluster: Bool) -> Self? {
        // Separate never routes the interactive phone screen to an external sink.
        if self == .separate || self == .secondary { return cluster ? self : nil }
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
        guard (0...1).contains(x), self != .cluster, self != .secondary, self != .separate else { return nil }
        guard self == .pair && browserCanvas else { return x }
        return (0.25...0.75).contains(x) ? (x - 0.25) * 2 : nil
    }

    func mainY(_ y: Double) -> Double? {
        guard (0...1).contains(y) else { return nil }
        switch self {
        case .main: return y
        case .cluster, .secondary, .separate: return nil
        case .pair: return y >= 0.5 ? 2 * y - 1 : nil
        }
    }
}

enum UltraMapSource: String, Sendable {
    case factory, main, smart, independent
    static let preference = "ultraMapSource"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? .main
    }

    var needsSecondaryVideo: Bool { self == .factory || self == .smart }
    var usesMainVideo: Bool { self == .main || self == .smart }

    // A raw phone or vehicle feed also needs 111 when the dial mirrors 110.
    func clusterMode(_ mode: CarPlayClusterMode, phoneSecondary: Bool = false,
                     vehicleSecondary: Bool = false) -> CarPlayClusterMode {
        if !needsSecondaryVideo && !phoneSecondary && !vehicleSecondary { return .main }
        return mode == .main ? .map : mode
    }
}

/// A snapshot for a single connection. All identifiers passed here are local fingerprints.
/// Only the next negotiation reads a newly measured fraction.
struct UltraDockCalibration: Sendable {
    private static let lock = NSLock()
    let scope: String
    private let generation: Int
    let lastDock: UltraMainDock.Edge?
    private let side: CGFloat?
    private let bottom: CGFloat?

    private static func key(_ scope: String) -> String { "ultra.dock.v1." + scope }
    static func reportKey(_ scope: String) -> String { "ultra.crop.v1." + scope }

    init?(scope: String?, defaults: UserDefaults = .standard) {
        guard let scope, !scope.isEmpty else { return nil }
        self.scope = scope
        let record = defaults.dictionary(forKey: Self.key(scope)) ?? [:]
        generation = record["generation"] as? Int ?? 0
        lastDock = UltraMainDock.Edge(rawValue: record["edge"] as? String ?? "")
        func fraction(_ key: String) -> CGFloat? {
            guard let f = record[key] as? Double, (0.04...0.28).contains(f) else { return nil }
            return CGFloat(f)
        }
        side = fraction("side")
        bottom = fraction("bottom")
    }

    func fraction(bottom: Bool) -> CGFloat? { bottom ? self.bottom : side }

    func record(_ match: UltraMainDock.Match, size: CGSize, defaults: UserDefaults = .standard) {
        let short = Double(min(size.width, size.height))
        let f = Double(match.pixels) / short
        guard short >= 64, (0.04...0.28).contains(f) else { return }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let key = Self.key(scope)
        var record = defaults.dictionary(forKey: key) ?? [:]
        guard (record["generation"] as? Int ?? 0) == generation else { return }
        let axis = match.edge == .bottom ? "bottom" : "side"
        if let old = record[axis] as? Double, (0.04...0.28).contains(old), abs(f - old) * short <= 2 {
            if record["edge"] as? String == match.edge.rawValue { return }
        } else {
            record[axis] = f
        }
        record["edge"] = match.edge.rawValue
        defaults.set(record, forKey: key)
    }

    func report(_ value: String, defaults: UserDefaults = .standard) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let current = defaults.dictionary(forKey: Self.key(scope))?["generation"] as? Int ?? 0
        guard generation == current else { return }
        defaults.set(value, forKey: Self.reportKey(scope))
    }

    static func reset(scope: String?, defaults: UserDefaults = .standard) {
        guard let scope, !scope.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        let id = key(scope)
        let generation = defaults.dictionary(forKey: id)?["generation"] as? Int ?? 0
        // A still-running compositor may finish a probe after the user clears this device.
        defaults.set(["generation": generation &+ 1], forKey: id)
        defaults.removeObject(forKey: reportKey(scope))
    }
}

struct UltraDockSettings: Sendable {
    enum Layout: String, Sendable { case auto, side, bottom }
    enum Mode: String, Sendable { case auto, left, right, bottom, full }
    static let layoutKey = "ultraDockLayout"
    static let modeKey = "ultraDockMode"
    static let percentKey = "ultraDockPercent"
    var layout: Layout = .side
    var mode: Mode = .auto
    var percent = 0
    var lastDock: UltraMainDock.Edge?
    var calibration: UltraDockCalibration?

    static func load(_ defaults: UserDefaults = .standard, calibration: UltraDockCalibration? = nil) -> Self {
        let percent = defaults.integer(forKey: percentKey)
        let legacy = defaults.string(forKey: "ultraMainBar")
        let previous: Layout = legacy == "factory" ? .bottom : (legacy == "auto" ? .auto : .side)
        let layout = Layout(rawValue: defaults.string(forKey: layoutKey) ?? "") ?? previous
        return Self(layout: layout,
                    mode: Mode(rawValue: defaults.string(forKey: modeKey) ?? "") ?? .auto,
                    percent: (4...28).contains(percent) ? percent : 0,
                    lastDock: calibration?.lastDock, calibration: calibration)
    }

    private var manual: UltraMainDock.Edge? { UltraMainDock.Edge(rawValue: mode.rawValue) }
    var prefersBottom: Bool {
        if let manual { return manual == .bottom }
        return layout == .bottom || (layout == .auto && lastDock == .bottom)
    }
    var automatic: Bool { mode == .auto && percent == 0 }
    var learnedFraction: CGFloat? { automatic ? calibration?.fraction(bottom: prefersBottom) : nil }
    var fraction: CGFloat {
        if mode == .full { return 0 }
        if (4...28).contains(percent) { return CGFloat(percent) / 100 }
        return learnedFraction ?? (2.0 / 15)
    }

    // Use the decoded dimensions, including any encoder alignment or fallback.
    func crop(size: CGSize, zone: CGRect, detected: UltraMainDock.Edge?,
              innerBoundary: Int = 0) -> UltraMainDock.Match? {
        let short = min(size.width, size.height)
        guard mode != .full, short > 1, zone.width > 0, zone.height > 0 else { return nil }
        let ratio = zone.width / zone.height
        let horizontal = size.width - (size.height * ratio).rounded()
        let vertical = size.height - (size.width / ratio).rounded()
        // Layout is a request only. A host may return the opposite shape.
        let bottom = vertical > 0
        let fallback: UltraMainDock.Edge = bottom ? .bottom : (lastDock == .right ? .right : .left)
        let edge = manual ?? detected ?? fallback
        let excess = edge == .bottom ? vertical : horizontal
        let pixels: CGFloat
        if (4...28).contains(percent) {
            pixels = (short * fraction).rounded()
        } else if mode == .auto, detected != nil, innerBoundary > 0 {
            // The host can return a floating dock wider or narrower than the
            // requested margin. Preserve all map pixels up to its stable seam.
            pixels = min(CGFloat(innerBoundary), (short * 0.28).rounded())
        } else if horizontal == 0 && vertical == 0 {
            pixels = 0
        } else if excess > 0 && excess <= (short * 0.28).rounded() {
            pixels = excess
        } else {
            // A fixed 1920×720 host or a dock on the opposite axis cannot fit the
            // requested shape. Do not discard the rest of the navigation scene.
            pixels = (short * 2 / 15).rounded()
        }
        guard pixels > 0, pixels < short else { return nil }
        return UltraMainDock.Match(edge: edge, pixels: Int(pixels))
    }
}

enum UltraProportion: String, Sendable {
    case large, golden
    static let key = "ultra.proportion"
}

/// Size the demo badges from the short side and anchor them inside the map.
struct UltraPreviewRoute {
    let scale: CGFloat
    let w, h: CGFloat
    let turn = CGRect(x: 14, y: 14, width: 193, height: 68)
    var demo: CGRect { CGRect(x: w - 83, y: 17, width: 69, height: 26) }
    var logo: CGRect { CGRect(x: w - 59, y: h - 59, width: 43, height: 43) }
    var arrow: CGRect { CGRect(x: w * 0.47 - 20, y: h * 0.71 - 24, width: 40, height: 48) }
    var bendY: CGFloat { h * 0.45 }

    init(_ size: CGSize) {
        scale = min(size.width / 310, size.height / 255)
        w = size.width / scale
        h = size.height / scale
    }
}

/// Center the entire row, including the trailing unit, in a 156-point strip.
enum UltraPressureRow {
    static let frontCenter: CGFloat = -42
    static let rearCenter: CGFloat = 22
    static let iconOffset: CGFloat = -18
    static let valueOffset: CGFloat = 8
    static let unitX: CGFloat = 60
}

/// MapsMedia's 1920×720 scene includes the unit in the center slot. The visible
/// digits are about 64 px tall. Reserve room for both rows even when pressure is off.
struct UltraMediaSpeed {
    static let source = CGRect(x: 736, y: 514, width: 448, height: 106)
    let frame: CGRect

    init(strip: CGRect, pressure: Bool) {
        // The visible 64 px fit in half the strip, leaving the other half for pressure.
        let scale = min(strip.width / 1920, strip.height / 128)
        let w = Self.source.width * scale, h = Self.source.height * scale
        let cy = strip.minY + strip.height * (pressure ? 0.285 : 0.5)
        frame = CGRect(x: strip.midX - w / 2, y: cy - h / 2, width: w, height: h)
    }
}

/// Top-left coordinates in actual output pixels, shared by negotiation, preview and composition.
struct UltraPanel: Sendable {
    let size: CGSize
    let map: CGRect
    let left: CGRect
    let right: CGRect?
    let footer: CGRect?
    let media: Bool
    var canvas: CGRect { CGRect(origin: .zero, size: size) }
    /// MapsMedia draws the real video under the strip. Only the unobscured
    /// part above it hosts local turn and music cards.
    var videoMap: CGRect { media ? canvas : map }
    var visibleMapFraction: CGFloat { media ? map.height / size.height : 1 }
    func ci(_ box: CGRect) -> CGRect { CGRect(x: box.minX, y: size.height-box.maxY, width: box.width, height: box.height) }

    // Mask and touch-test the visible content, excluding aspect-fit padding.
    func fittedMap(_ source: CGSize, outputScaleX: CGFloat = 1) -> CGRect {
        let map = videoMap
        guard source.width > 0, source.height > 0, !map.isEmpty else { return map }
        let scale = min(map.width / source.width, map.height / source.height)
        let w = source.width * scale, h = source.height * scale
        if abs(w - map.width) * outputScaleX <= 1 && abs(h - map.height) <= 1 { return map }
        return CGRect(x: map.midX - w / 2, y: map.midY - h / 2, width: w, height: h)
    }

    // The phone's initial viewport and the compositor must use the same fallback
    // when a browser reports a canvas outside the renderer's limits.
    static func canvasSize(for output: CGSize) -> CGSize {
        guard output.width >= 120, output.height >= 60, output.width <= 4096, output.height <= 2160 else {
            return CGSize(width: 800, height: 336)
        }
        return CGSize(width: output.width.rounded(), height: output.height.rounded())
    }

    init(_ layout: UltraLayout, output: CGSize, options: UltraDisplayOptions) {
        let canvasSize = Self.canvasSize(for: output)
        let w = canvasSize.width, h = canvasSize.height
        size = CGSize(width: w, height: h)
        let gold = options.proportion == .golden
        let single = layout.name.hasPrefix("Single")
        media = options.mapOnly || layout.name == "MapsMedia"
        if options.mapOnly {
            map = CGRect(origin: .zero, size: canvasSize)
            left = .zero
            right = nil
            footer = nil
            return
        }
        let bar: CGFloat = options.bottomPressure ? max(22, min(h*0.125, w*0.056).rounded()) : 0
        if media {
            // Keep the navigation marker near the lower quarter clear of the readings.
            let strip = min(h*(gold ? 0.19 : 0.22), w*(gold ? 0.09 : 0.105)).rounded()
            map = CGRect(x: 0, y: 0, width: w, height: h-strip)
            left = CGRect(x: 0, y: h-strip, width: w, height: strip)
            right = nil
            footer = bar > 0 ? CGRect(x: 0, y: h-strip*0.43, width: w, height: strip*0.38) : nil
            return
        }
        let pad = max(3, (w*0.009).rounded())
        if w < h*1.5 {
            let body = h-bar
            let d = min(w*(single ? 0.78 : 0.46),body*0.43)
            let y = body-d-pad
            left = CGRect(x: (single ? w/2 : w/4)-d/2,y: y,width: d,height: d)
            right = single ? nil : CGRect(x: w*0.75-d/2,y: y,width: d,height: d)
            map = CGRect(x: pad,y: pad,width: w-2*pad,height: y-2*pad)
            footer = bar > 0 ? CGRect(x: 0,y: body,width: w,height: bar) : nil
            return
        }
        let phi: CGFloat = 0.61803398875
        let split = (w*(single ? 1-phi : phi/2)).rounded()
        let body = single ? h-bar : h
        let d = min(body-2*pad, gold ? split-2*pad-2 : (w*(single ? 0.46 : 0.315)).rounded())
        let x = gold ? split : d+2*pad+2
        let mw = single ? w-pad-x : w-2*x
        let mh = min(h-bar-2*pad,(mw*(single ? 1.05 : 1.13)).rounded())
        let my = ((h-bar-mh)/2).rounded()
        let side = gold ? ((split-d)/2).rounded() : pad
        let top = ((body-d)/2).rounded()
        left = CGRect(x: side,y: top,width: d,height: d)
        right = single ? nil : CGRect(x: w-side-d,y: top,width: d,height: d)
        map = CGRect(x: x,y: my,width: mw,height: mh)
        let bw = min(single ? w*0.85 : mw,bar*8.6)
        let bh = min(bar*0.86,bw/7.6)
        let cy = single ? h-bar/2 : my+mh+bar/2+pad*0.55
        footer = bar > 0 ? CGRect(x: (w-bw)/2,y: cy-bh/2,width: bw,height: bh) : nil
    }
}

enum UltraMapQuality: String, CaseIterable, Sendable {
    case smooth = "2×", hd = "3×", high = "4×", maximum = "4.5×"
    static let preference = "ultraMapQuality"
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey: preference) ?? "") ?? .smooth
    }
    var factor: CGFloat {
        switch self {
        case .smooth: return 2
        case .hd: return 3
        case .high: return 4
        case .maximum: return 4.5
        }
    }

    func request(layout: UltraLayout, output: CGSize, dock: UltraDockSettings = .init(),
                 options: UltraDisplayOptions? = nil, outputScaleX: CGFloat = 1) -> CGSize {
        let zone = options.map { UltraPanel(layout, output: output, options: $0).videoMap }
            ?? layout.localMapsMedia?.mapBox ?? layout.mapRect
        let scale: CGFloat = options == nil ? min(output.width / 1920, output.height / 720) : 1
        return request(zone: zone.size, scale: scale, dock: dock, outputScaleX: outputScaleX)
    }

    func request(zone: CGSize, scale: CGFloat = 1, dock: UltraDockSettings = .init(mode: .full),
                 outputScaleX: CGFloat = 1) -> CGSize {
        let aspect = zone.width / zone.height
        let f = dock.fraction
        let bottom = dock.prefersBottom
        let x = aspect + (bottom ? 0 : min(1, aspect / (1 - f)) * f)
        let y = 1 + (bottom ? min(aspect, 1 / (1 - f)) * f : 0)
        let desired = max(zone.height * scale * factor, 320 / min(x, y))
        let height = min(1080 / y, 1920 / x, ceil(desired / 8) * 8)
        let initial = CGSize(width: max(320, (height * x / 8).rounded() * 8),
                             height: max(320, (height * y / 8).rounded() * 8))
        guard let measured = dock.learnedFraction else { return initial }

        // Account for rounding the dock to whole decoded pixels as well as
        // rounding the video to 8-pixel blocks. Compare errors in output pixels.
        func error(_ size: CGSize) -> CGFloat {
            let cut = (min(size.width, size.height) * measured).rounded()
            let w = size.width - (bottom ? 0 : cut)
            let h = size.height - (bottom ? cut : 0)
            let fit = min(zone.width / w, zone.height / h)
            return max(abs(zone.width - w * fit) * outputScaleX, abs(zone.height - h * fit))
        }
        var best = initial
        var gap = error(initial)
        if gap <= 1 { return best }
        for dy: CGFloat in [0, 8, -8] {
            let h = initial.height + dy
            guard (320...1080).contains(h) else { continue }
            let w = min(1920, max(320, (h * x / y / 8).rounded() * 8))
            let candidate = CGSize(width: w, height: h)
            let miss = error(candidate)
            if miss < gap {
                best = candidate
                gap = miss
                if gap <= 1 { break }
            }
        }
        return best
    }
}

/// Render one shared basemap and lay out navigation labels for each destination.
struct UltraMapSurfaces: Equatable {
    let full: CGSize?
    let dial: CGSize?
    let dialVisibleFraction: CGFloat
    var canvas: CGSize {
        CGSize(width: max(full?.width ?? 0, dial?.width ?? 0),
               height: max(full?.height ?? 0, dial?.height ?? 0))
    }
    init(output: CGSize, window: CGSize, quality: UltraMapQuality, phoneMap: Bool, vehicleMap: Bool,
         visibleFraction: CGFloat = 1) {
        full = phoneMap || vehicleMap ? quality.request(zone: output) : nil
        dial = phoneMap && vehicleMap ? nil : window
        dialVisibleFraction = dial == nil ? 1 : visibleFraction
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
    enum Edge: String, Sendable { case left, right, bottom }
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
    private var previous: Match?
    // Unlike boundary (kept for smooth live cropping), this is non-nil only
    // on a fresh, stable third sample. Never feed a fallback crop into learning.
    private(set) var measurement: Match?
    private(set) var boundary: Match?
    var confirmed: Edge? { boundary?.edge }
    private var resolution = CGSize.zero
    mutating func sample(width: Int, height: Int, pixel: (Int, Int) -> UInt32) {
        measurement = nil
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
            var score = 0, position = 0
            for depth in stride(from: max(4, short / 25), through: short * 28 / 100, by: step) {
                var edges = 0, strong = 0, background = 0, icons = 0, strength = 0
                var groups = 0, inIcon = false
                // A floating toolbar leaves wallpaper at the frame edge. Also sample
                // its inset background, outside the central column of app icons.
                var insetBackground = 0, insetIcons = 0, insetGroups = 0, inInsetIcon = false
                for i in 1...48 {
                    let t = length * i / 49
                    let outer = color(step, t), inner = color(depth - 2 * step, t)
                    let contrast = difference(inner, color(depth + step, t))
                    // At night a translucent bar may have a thin dark outline
                    // but almost the same average colour as the map behind it.
                    let seam = difference(color(depth - step, t), color(depth, t))
                    let peak = max(contrast, seam)
                    if peak >= 22 && difference(color(depth - 3 * step, t), inner) < peak / 2 {
                        edges += 1
                        if peak >= 64 { strong += 1 }
                        strength += min(360, contrast) + min(360, seam)
                    }
                    if difference(outer, inner) < 90 { background += 1 }
                    let center = color(depth / 2, t)
                    let inset = color(max(step, depth / 5), t)
                    if difference(inset, inner) < 90 { insetBackground += 1 }
                    let insetIcon = difference(inset, center) > 100
                    if insetIcon {
                        insetIcons += 1
                        if !inInsetIcon { insetGroups += 1 }
                    }
                    inInsetIcon = insetIcon
                    let icon = difference(outer, center) > 100
                    if icon {
                        icons += 1
                        if !inIcon { groups += 1 }
                    }
                    inIcon = icon
                }
                let edgeBar = groups >= 2 && background >= 27 && (4...40).contains(icons)
                let floatingBar = insetGroups >= 2 && insetBackground >= 27 && (4...40).contains(insetIcons)
                if (strong >= 33 || edges >= 38) && (edgeBar || floatingBar) && strength > score {
                    score = strength
                    position = depth
                }
            }
            if score > best {
                second = best
                best = score
                candidate = Match(edge: edge, pixels: position + step)
            } else { second = max(second, score) }
        }
        if best * 4 <= second * 5 { candidate = nil }
        if let candidate, let last, candidate.edge == last.edge,
           abs(candidate.pixels - last.pixels) <= step {
            let next = Match(edge: candidate.edge, pixels: max(candidate.pixels, last.pixels))
            if let previous, previous.edge == next.edge,
               abs(previous.pixels - candidate.pixels) <= step, abs(previous.pixels - last.pixels) <= step {
                let middle = [previous.pixels, last.pixels, candidate.pixels].sorted()[1]
                measurement = Match(edge: next.edge, pixels: middle)
            }
            if let current = boundary, current.edge == next.edge, abs(current.pixels - next.pixels) <= step {
                boundary = Match(edge: next.edge, pixels: max(current.pixels, next.pixels))
            } else {
                boundary = next
            }
        }
        previous = last
        last = candidate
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
        /// Negotiated secondary display size for the local map stream.
        var secondarySize: CGSize { mapBox.size }
    }

    // CarDDP 986 bounded map zones (600×480 carousel, 600×600 single) use
    // 56 pt corners. Full-screen MapsMedia and unknown shapes stay square.
    var mapCornerRadius: CGFloat {
        guard name != "MapsMedia" else { return 0 }
        let zone = mapRect
        return zone.width == 600 && (zone.height == 480 || zone.height == 600) ? 56 : 0
    }

    // The strip overlays the same full-height map on both displays.
    var localMapsMedia: LocalMapsMedia? {
        guard name == "MapsMedia" else { return nil }
        return LocalMapsMedia(mapBox: CGRect(x: 0, y: 0, width: 1920, height: 720),
                              strip: CGRect(x: 0, y: 0, width: 1920, height: 204))
    }

    // Negotiate the secondary size independently from the interactive main video.
    var localMapSize: CGSize? {
        if let media = localMapsMedia { return media.secondarySize }
        let zone = mapRect
        guard zone.width == 600 else { return nil }
        if zone.height == 480 { return CGSize(width: 800, height: 640) }
        if zone.height == 600 { return CGSize(width: 800, height: 800) }
        return nil
    }

    func localMapCrop(_ frame: CGRect, mode: CarPlayClusterMode) -> CGRect {
        // MapsMedia keeps the entire frame including the area under the strip.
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
    private var sum = 0
    private var count = 0
    // Keep the current palette through twilight and brief changes in map labels.
    func mediaNight(previous: Bool) -> Bool {
        guard count > 0 else { return previous }
        return sum / count < (previous ? 144 : 112)
    }
    private(set) var minimum = 255
    private(set) var maximum = 0
    mutating func add(_ value: Int) {
        sum += value
        count += 1
        minimum = min(minimum, value)
        maximum = max(maximum, value)
    }
    var blank: Bool { maximum >= minimum && maximum - minimum <= 6 }
    // Decoded black can retain a few luma units. Low-contrast nonblack
    // pictures (including dark map tiles) must remain above this limit.
    var nearBlack: Bool { maximum >= minimum && maximum <= 8 }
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
