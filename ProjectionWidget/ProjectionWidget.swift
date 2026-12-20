#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import AppIntents
import ImageIO
import UIKit
import SwiftUI
import WidgetKit

@main
struct CarWithinWidgets: WidgetBundle {
    var body: some Widget {
        CarPlayLauncherWidget()
        ProjectionWidget()
        if #available(iOS 18.0, *) {
            StartCarPlayControl()
            StopCarPlayControl()
        }
    }
}

@available(iOS 18.0, *)
private struct StartCarPlayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: CarPlayControlAction.startKind) {
            ControlWidgetButton(action: StartLocalCarPlayIntent()) {
                Label("Start CarPlay", systemImage: "play.circle.fill")
            }
        }
        .displayName("Start CarPlay")
        .description("Start local CarPlay using your current output settings.")
    }
}

@available(iOS 18.0, *)
private struct StopCarPlayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: CarPlayControlAction.stopKind) {
            ControlWidgetButton(action: StopCarPlayIntent()) {
                Label("Stop CarPlay", systemImage: "stop.circle.fill")
            }
        }
        .displayName("Stop CarPlay")
        .description("End the current CarPlay session.")
    }
}

// A widget instance owns these labels. They must never change the receiver's
// selected vehicle or connection policy when the user taps the widget.
enum DialVehicle: String, AppEnum {
    case automatic, carPlay = "CarPlay", nxtUltra = "NXT Ultra", nxPro = "NX Pro"
    case fxPro = "FX Pro", fxtUltra = "FXT Ultra", nxWind = "NX 风速 Pro"
    case nxHyper = "NX Hyper", nxtHyper = "NXT Hyper", u3Pro = "U3 Pro", uMax = "U MAX"

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Vehicle"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .automatic: "Automatic", .carPlay: "CarPlay", .nxtUltra: "NXT Ultra",
        .nxPro: "NX Pro", .fxPro: "FX Pro", .fxtUltra: "FXT Ultra",
        .nxWind: "NX 风速 Pro", .nxHyper: "NX Hyper", .nxtHyper: "NXT Hyper",
        .u3Pro: "U3 Pro", .uMax: "U MAX"
    ]
}

enum DialConnection: String, AppEnum {
    case hidden, instrument, compatible, external

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Connection"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .hidden: "Hidden", .instrument: "Instrument Wi-Fi",
        .compatible: "Compatible Wi-Fi", .external: "External Wi-Fi"
    ]

    var title: LocalizedStringKey? {
        switch self {
        case .hidden: nil
        case .instrument: "Instrument Wi-Fi"
        case .compatible: "Compatible Wi-Fi"
        case .external: "External Wi-Fi"
        }
    }
}

@available(iOS 17.0, *)
struct CarPlayDialConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "CarPlay dial"
    static let description = IntentDescription("Display only. CarPlay starts with the settings in the app.")

    @Parameter(title: "Vehicle", default: .automatic)
    var vehicle: DialVehicle
    @Parameter(title: "Connection", default: .hidden)
    var connection: DialConnection
}

private struct CarPlayEntry: TimelineEntry {
    var date: Date
    var vehicle: DialVehicle = .automatic
    var connection: DialConnection = .hidden
    var day: UIImage?
    var night: UIImage?
    var battery: ProjectionPreviewStore.Battery?
    var phase: ProjectionPreviewStore.Phase?
    var preview: UIImage?
    var captured: Date?
}

// Render a bounded bitmap in the extension process. The gallery and Home Screen
// must not need to resolve a named PNG in the host's bundle.
private struct WidgetImages {
    let maxPixels: Int

    init(context: TimelineProviderContext) {
        let wide = context.family == .systemMedium
        let width = context.displaySize.width * (wide ? 0.45 : 0.9)
        let height = context.displaySize.height * (wide ? 0.65 : 0.55)
        let limit = context.family == .systemLarge ? 720 : 400
        maxPixels = min(limit, max(120, Int(max(width, height) * 2.5)))
    }

    func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source)
    }

    func defaultVehicle() -> UIImage? {
        guard let url = Bundle.main.url(forResource: "DefaultScooter", withExtension: "png") else { return nil }
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = thumbnail(source) { return image }
        // UIKit also understands Xcode-optimized PNG files.
        let edge = CGFloat(maxPixels)
        return UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: CGSize(width: edge, height: edge))
    }

    private func thumbnail(_ source: CGImageSource) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg, scale: 2.5, orientation: .up)
    }
}

private struct CarPlayTimeline: TimelineProvider {
    func placeholder(in context: Context) -> CarPlayEntry {
        CarPlayEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (CarPlayEntry) -> Void) {
        completion(entries(for: context)[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CarPlayEntry>) -> Void) {
        completion(Timeline(entries: entries(for: context), policy: .never))
    }

    func entries(for context: Context, vehicle: DialVehicle = .automatic,
                 connection: DialConnection = .hidden) -> [CarPlayEntry] {
        let now = Date()
        var entry = CarPlayEntry(date: now, vehicle: vehicle, connection: connection)
        // Re-signed builds may have no shared container. A dial is fully local.
        guard ProjectionPreviewStore.available else { return [entry] }
        let images = WidgetImages(context: context)
        if vehicle == .automatic && connection == .hidden {
            let art = ProjectionPreviewStore.artwork()
            entry.night = art?.night.flatMap(images.decode)
            entry.day = art.flatMap { images.decode($0.day) } ?? entry.night ?? images.defaultVehicle()
        }
        let status = ProjectionPreviewStore.read(now: now)
        let preview = status?.jpeg.flatMap(images.decode)
        let battery = context.family == .systemSmall ? nil : ProjectionPreviewStore.battery(now: now)
        let dates = Set([now, status?.expiry, battery?.expiry].compactMap { $0 })
        return dates.sorted().map { date in
            var current = entry
            current.date = date
            if let status, date < status.expiry {
                current.phase = status.phase
                current.preview = preview
                current.captured = status.date
            } else if let battery, date < battery.expiry {
                current.battery = battery
            }
            return current
        }
    }
}

@available(iOS 17.0, *)
private struct EditableCarPlayTimeline: AppIntentTimelineProvider {
    private let provider = CarPlayTimeline()

    func placeholder(in context: Context) -> CarPlayEntry {
        provider.placeholder(in: context)
    }

    func snapshot(for configuration: CarPlayDialConfiguration, in context: Context) async -> CarPlayEntry {
        provider.entries(for: context, vehicle: configuration.vehicle, connection: configuration.connection)[0]
    }

    func timeline(for configuration: CarPlayDialConfiguration, in context: Context) async -> Timeline<CarPlayEntry> {
        let entries = provider.entries(for: context, vehicle: configuration.vehicle, connection: configuration.connection)
        return Timeline(entries: entries, policy: .never)
    }
}

private struct CarPlayLauncherWidget: Widget {
    var body: some WidgetConfiguration {
        makeWidgetConfiguration()
            .configurationDisplayName("Local CarPlay")
            .description("Start CarPlay or return to your current session.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }

    private func makeWidgetConfiguration() -> some WidgetConfiguration {
        if #available(iOS 17.0, *) {
            return AppIntentConfiguration(kind: ProjectionPreviewStore.kind,
                                          intent: CarPlayDialConfiguration.self,
                                          provider: EditableCarPlayTimeline()) { entry in
                CarPlayLauncherView(entry: entry).widgetURL(ProjectionPreviewStore.launchURL)
            }
        } else {
            return StaticConfiguration(kind: ProjectionPreviewStore.kind, provider: CarPlayTimeline()) { entry in
                CarPlayLauncherView(entry: entry).widgetURL(ProjectionPreviewStore.launchURL)
            }
        }
    }
}

private struct CarPlayLauncherView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let entry: CarPlayEntry
    private var dark: Bool { scheme == .dark }
    private var red: Color { Color(red: 0.96, green: 0.055, blue: 0.13) }
    private var backdrop: LinearGradient {
        LinearGradient(colors: dark ? [Color(white: 0.15), Color(white: 0.055)]
                                    : [Color(white: 0.99), Color(white: 0.90)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder var body: some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { backdrop }
        } else {
            content.background(backdrop)
        }
    }

    private var content: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let unit = min(w, h)
            if family == .systemMedium {
                VStack(spacing: h * 0.04) {
                    header(size: unit * 0.112)
                    HStack(spacing: w * 0.026) {
                        artwork.frame(width: w * 0.45)
                        Divider()
                        VStack(spacing: h * 0.05) {
                            details(size: unit * 0.095)
                            action(height: h * 0.23)
                        }
                    }
                }
                .padding(.horizontal, w * 0.04)
                .padding(.vertical, h * 0.095)
            } else {
                let large = family == .systemLarge
                VStack(spacing: 0) {
                    header(size: unit * (large ? 0.063 : 0.085))
                        .padding(.horizontal, w * 0.04)
                        .frame(height: h * 0.11)
                    details(size: unit * (large ? 0.055 : 0.066))
                        .padding(.horizontal, w * 0.04)
                    artwork.padding(.vertical, h * 0.022)
                    action(height: h * (large ? 0.145 : 0.185))
                }
                .padding(.horizontal, w * 0.05)
                .padding(.top, h * 0.07)
                .padding(.bottom, h * 0.065)
            }
        }
        .foregroundStyle(.primary)
        .lineLimit(1).minimumScaleFactor(0.65)
    }

    private func header(size: CGFloat) -> some View {
        HStack(spacing: size * 0.34) {
            ZStack {
                Circle().trim(from: 0.5, to: 1).stroke(red, lineWidth: size * 0.14)
                Capsule().fill(.primary).frame(width: size * 0.15, height: size * 0.61)
                    .offset(y: -size * 0.23).rotationEffect(.degrees(42))
            }
            .frame(width: size * 1.46, height: size * 1.46)
            .offset(y: size * 0.34)
            .frame(height: size)
            .accessibilityHidden(true)
            Text(verbatim: "CarWithin")
            Spacer(minLength: 2)
            Image(systemName: "arrow.up.right").font(.system(size: size * 0.82, weight: .semibold))
                .accessibilityHidden(true)
        }
        .font(.system(size: size, weight: .bold))
    }

    @ViewBuilder private var artwork: some View {
        ZStack {
            if let preview = entry.preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .privacySensitive()
            } else if let vehicle = dark ? (entry.night ?? entry.day) : entry.day {
                if dark {
                    RadialGradient(colors: [.white.opacity(0.14), .clear], center: .center,
                                   startRadius: 0, endRadius: family == .systemLarge ? 150 : 78)
                }
                Image(uiImage: vehicle).renderingMode(.original).resizable().scaledToFit()
            } else {
                CarPlayDial(vehicle: entry.vehicle, connection: entry.connection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(entry.preview != nil || entry.day != nil)
    }

    private var statusTitle: LocalizedStringKey {
        switch entry.phase {
        case .connecting: "Connecting"
        case .reconnecting: "Reconnecting"
        default: "Casting"
        }
    }

    @ViewBuilder private func details(size: CGFloat) -> some View {
        if let phase = entry.phase {
            HStack(spacing: size * 0.3) {
                Circle().fill(phase == .video ? Color.green : Color.orange)
                    .frame(width: size * 0.6, height: size * 0.6)
                Text(statusTitle).fontWeight(.semibold)
                if entry.preview != nil, let date = entry.captured {
                    Spacer(minLength: 2)
                    Text("Preview").foregroundStyle(.secondary)
                    Text(date, style: .time).monospacedDigit()
                }
            }
            .font(.system(size: size))
            .padding(.top, size * 0.3)
        } else if let battery = entry.battery {
            VStack(spacing: size * 0.15) {
                HStack(spacing: size * 0.45) {
                    if let percent = battery.percent {
                        ZStack {
                            Circle().stroke(.secondary.opacity(0.22), lineWidth: size * 0.22)
                            Circle().trim(from: 0, to: CGFloat(percent) / 100)
                                .stroke(percent <= 15 ? red : Color.green, style: StrokeStyle(lineWidth: size * 0.22, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }.frame(width: size, height: size)
                        Text(verbatim: "\(percent)%")
                    }
                    if let km = battery.rangeKm {
                        Text(verbatim: "\(km) km").accessibilityLabel(Text("Estimated range") + Text(" \(km) km"))
                    }
                }.font(.system(size: size * 1.38, weight: .bold, design: .rounded))
                HStack(spacing: 3) {
                    Text("Updated")
                    Text(battery.date, style: .time)
                }.font(.system(size: size * 0.75)).foregroundStyle(.secondary)
            }
            .padding(.top, size * 0.25)
            .privacySensitive()
        }
    }

    private func action(height: CGFloat) -> some View {
        HStack(spacing: height * 0.22) {
            Image(systemName: entry.phase == nil ? "play.fill" : "arrow.up.forward.app.fill")
                .font(.system(size: height * 0.43, weight: .bold))
            if entry.phase == nil { Text("Start CarPlay") } else { Text("Return to CarPlay") }
        }
        .font(.system(size: height * 0.455, weight: .bold))
        .foregroundStyle(.white)
        .padding(.horizontal, height * 0.3)
        .frame(maxWidth: .infinity).frame(height: height)
        .background(red, in: Capsule())
    }
}

private struct CarPlayDial: View {
    let vehicle: DialVehicle
    let connection: DialConnection

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let radius = min(w * 0.435, h * 0.72)
            let center = CGPoint(x: w / 2, y: h * 0.48 + radius * 0.50)
            ZStack {
                Path { arc in
                    arc.addArc(center: center, radius: radius, startAngle: .degrees(180),
                               endAngle: .degrees(360), clockwise: false)
                }
                .stroke(arcColor, style: StrokeStyle(lineWidth: radius * 0.033, lineCap: .round))
                Path { ticks in
                    for index in 1...5 {
                        let angle = CGFloat(index) * .pi / 6
                        let dx = cos(angle) * radius, dy = sin(angle) * radius
                        ticks.move(to: CGPoint(x: center.x + dx * 0.91, y: center.y - dy * 0.91))
                        ticks.addLine(to: CGPoint(x: center.x + dx * 0.82, y: center.y - dy * 0.82))
                    }
                }
                .stroke(Color.primary.opacity(0.72), style: StrokeStyle(lineWidth: radius * 0.018, lineCap: .round))
                VStack(spacing: radius * 0.015) {
                    Text(verbatim: vehicle == .automatic ? "CarPlay" : vehicle.rawValue)
                        .font(.system(size: radius * 0.29, weight: .heavy))
                    if let title = connection.title {
                        Text(title).font(.system(size: radius * 0.17, weight: .semibold))
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.65)
                .frame(width: radius * 1.48)
                .position(x: center.x, y: center.y - radius * 0.23)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var arcColor: LinearGradient {
        let red = Color(red: 0.96, green: 0.055, blue: 0.13)
        return LinearGradient(stops: [
            .init(color: red.opacity(0.18), location: 0.06),
            .init(color: red, location: 0.12),
            .init(color: red, location: 0.5),
            .init(color: .primary.opacity(0.44), location: 0.74),
            .init(color: .primary.opacity(0.12), location: 0.94)
        ], startPoint: .leading, endPoint: .trailing)
    }
}

struct ProjectionWidget: Widget {
    private func label(_ phase: ProjectionActivity.Phase) -> LocalizedStringKey {
        switch phase {
        case .battery: "Battery status"
        case .connecting: "Connecting"
        case .video: "CarPlay video active"
        case .reconnecting: "Reconnecting"
        }
    }

    @ViewBuilder
    private func batteryDetails(_ context: ActivityViewContext<ProjectionActivity>) -> some View {
        if context.state.showsBattery {
            if context.isStale || context.state.battery.isEmpty {
                Text("Waiting for battery data").font(.caption)
            } else {
                Text(context.state.battery.joined(separator: " · ")).font(.caption)
            }
        }
    }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ProjectionActivity.self) { context in
            HStack {
                Image(systemName: context.state.phase.symbol)
                VStack(alignment: .leading) {
                    Text(label(context.state.phase)).font(.headline)
                    if context.state.phase != .battery { Text(context.attributes.output).lineLimit(1) }
                    batteryDetails(context)
                }
                Spacer()
                if context.state.phase != .battery {
                    Text(context.attributes.startedAt, style: .timer)
                        .monospacedDigit().multilineTextAlignment(.trailing)
                }
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(label(context.state.phase), systemImage: context.state.phase.symbol)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.phase != .battery { Text(context.attributes.output).lineLimit(1) }
                    batteryDetails(context)
                }
            } compactLeading: {
                Image(systemName: context.state.phase.symbol)
            } compactTrailing: {
                if !context.isStale, let battery = context.state.battery.first {
                    Text(battery).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                } else if context.state.showsBattery {
                    Text("Waiting").lineLimit(1).minimumScaleFactor(0.75)
                } else {
                    Text(context.attributes.startedAt, style: .timer)
                        .monospacedDigit().frame(width: 48)
                }
            } minimal: {
                Image(systemName: context.state.phase.symbol)
            }
        }
    }
}
#else
import SwiftUI
import WidgetKit

@main
struct ProjectionWidget: Widget {
    var body: some WidgetConfiguration { EmptyWidgetConfiguration() }
}
#endif
