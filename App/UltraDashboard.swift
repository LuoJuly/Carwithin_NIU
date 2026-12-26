import Foundation
import UIKit
import CoreImage

enum UltraPreferences {
    static let layoutKey = "ultraLayout"
    static let paletteKey = "ultraPalette"
    private static let key = "ultraTheme.v1"

    static func load() -> UltraTheme? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(UltraTheme.self, from: data)
    }

    static func store(_ theme: UltraTheme?) throws {
        let defaults = UserDefaults.standard
        if let theme { defaults.set(try PropertyListEncoder().encode(theme), forKey: key) }
        else { defaults.removeObject(forKey: key) }
        defaults.removeObject(forKey: layoutKey)
        defaults.removeObject(forKey: paletteKey)
    }

    static func selection(_ theme: UltraTheme?, dark: Bool) -> UltraSelection? {
        guard let layouts = theme?.layouts,
              let layout = layouts.first(where: { $0.id == UserDefaults.standard.string(forKey: layoutKey) }) ?? layouts.first,
              let palette = layout.palettes.first(where: { $0.id == UserDefaults.standard.string(forKey: paletteKey) }) ?? layout.palettes.first
        else { return nil }
        return UltraSelection(layout: layout, palette: palette, dark: dark)
    }
}

/// Shared by the probe, media session and NIU output of one local projection.
final class UltraDashboard: @unchecked Sendable {
    private let lock = NSLock()
    let theme: UltraTheme?
    private let speed = NiuMapSpeed()
    private var available = false
    private var sample = UltraReadings()
    private var updated: TimeInterval = 0
    private var choice: UltraSelection?
    private var synced = false
    @MainActor private var timer: Timer?

    init(theme: UltraTheme?, dark: Bool) {
        self.theme = theme
        choice = UltraPreferences.selection(theme, dark: dark)
    }

    func setAvailable(_ value: Bool) { lock.withLock { available = value } }
    var negotiated: UltraTheme? { lock.withLock { available ? theme : nil } }
    var selection: UltraSelection? { lock.withLock { available ? choice : nil } }

    func sync(_ selection: UltraSelection?, ready: Bool) {
        lock.withLock {
            if let selection { choice = selection }
            synced = ready
        }
    }

    var readings: UltraReadings {
        lock.withLock { ProcessInfo.processInfo.systemUptime - updated < 2 ? sample : UltraReadings() }
    }

    @MainActor func start() {
        guard timer == nil else { return }
        speed.start()
        refresh()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in self.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @MainActor func stop() {
        timer?.invalidate()
        timer = nil
        speed.stop()
        lock.withLock { updated = 0; sample = UltraReadings(); synced = false }
    }

    @MainActor private func refresh() {
        let values = NiuDashData.ultraSnapshot()
        let kmh = speed.kmh.flatMap { $0.isFinite && (0...300).contains($0) ? Int($0.rounded()) : nil }
        let snapshot = UltraReadings(kmh: kmh, charge: values.socIsLastKnown ? nil : values.soc,
            range: values.socIsLastKnown ? nil : values.rangeKm,
            front: values.frontWheelHistorical ? nil : values.frontPressureBar,
            rear: values.backWheelHistorical ? nil : values.backPressureBar)
        lock.withLock { updated = ProcessInfo.processInfo.systemUptime; sample = snapshot }
    }

    struct Drawing: Equatable {
        let selection: UltraSelection
        let values: UltraReadings
    }

    var drawing: Drawing? {
        guard let active = lock.withLock({ available && synced ? choice : nil }) else { return nil }
        return Drawing(selection: active, values: readings)
    }

    /// Compact companion overlay for the NIU display. Keep the center of the
    /// phone's navigation video unobstructed and use only fresh sensor values.
    func render(_ drawing: Drawing) -> CIImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let selected = drawing.selection
        let accent = selected.dark ? selected.palette.dark : selected.palette.light
        let rgba = UInt32(accent.dropFirst(), radix: 16) ?? 0x54eedaff
        let color = UIColor(red: CGFloat(rgba >> 24) / 255, green: CGFloat(rgba >> 16 & 255) / 255,
                            blue: CGFloat(rgba >> 8 & 255) / 255, alpha: 1)
        let ring = theme.flatMap { UIImage(data: $0.ring) }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 500, height: 206), format: format)
        let frame = renderer.image { _ in
            let rect = CGRect(x: 0, y: 0, width: 500, height: 206)
            UIColor(white: selected.dark ? 0.04 : 0.97, alpha: 0.94).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 40).fill()
            let ink: UIColor = selected.dark ? .white : .black
            func text(_ string: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat, tint: UIColor) {
                let style = NSMutableParagraphStyle()
                style.alignment = .center
                (string as NSString).draw(in: CGRect(x: x, y: y, width: width, height: size * 1.3),
                    withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
                                     .foregroundColor: tint, .paragraphStyle: style])
            }
            let speed = drawing.values.kmh
            let band = selected.layout.name.contains("Band") || selected.layout.name == "Modular"
            if !band { ring?.draw(in: CGRect(x: 12, y: 12, width: 182, height: 182)) }
            color.setStroke()
            let line = UIBezierPath()
            line.lineWidth = 6
            line.lineCapStyle = .round
            if band {
                line.move(to: CGPoint(x: 24, y: 24))
                line.addLine(to: CGPoint(x: 182, y: 24))
            } else {
                line.addArc(withCenter: CGPoint(x: 103, y: 103), radius: 91, startAngle: .pi * 0.74,
                            endAngle: .pi * 2.26, clockwise: true)
            }
            line.stroke()
            text(speed.map { String($0) } ?? "—", x: 6, y: 42, width: 194, size: 78, tint: ink)
            text("km/h", x: 6, y: 134, width: 194, size: 30, tint: ink)
            let rows = drawing.values.rows
            let icons = ["battery.75", "road.lanes", "arrow.up.circle", "arrow.down.circle"]
            for i in 0..<4 {
                let y = CGFloat(12 + 46 * i)
                UIImage(systemName: icons[i])?.withTintColor(color, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(x: 220, y: y + 6, width: 32, height: 32))
                text(rows[i], x: 255, y: y, width: 239, size: 35, tint: ink)
            }
        }
        guard let cg = frame.cgImage else { return nil }
        return CIImage(cgImage: cg)
    }
}
