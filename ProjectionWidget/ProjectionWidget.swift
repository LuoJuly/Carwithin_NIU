#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import AppIntents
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
private struct CarPlaySymbolProvider: ControlValueProvider {
    let previewValue: String
    func currentValue() async throws -> String { previewValue }
}

@available(iOS 18.0, *)
private struct StartCarPlayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "CarWithin.StartLocalCarPlay",
                                   provider: CarPlaySymbolProvider(previewValue: "play.circle.fill")) { symbol in
            ControlWidgetButton(action: CarPlayControlIntent(.start)) {
                Label("Start CarPlay", systemImage: symbol)
            } actionLabel: { _ in
                Image(systemName: symbol)
            }
        }
        .displayName("Start CarPlay")
        .description("Start local CarPlay using your current output settings.")
    }
}

@available(iOS 18.0, *)
private struct StopCarPlayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "CarWithin.StopCarPlay",
                                   provider: CarPlaySymbolProvider(previewValue: "stop.circle.fill")) { symbol in
            ControlWidgetButton(action: CarPlayControlIntent(.stop)) {
                Label("Stop CarPlay", systemImage: symbol)
            } actionLabel: { _ in
                Image(systemName: symbol)
            }
        }
        .displayName("Stop CarPlay")
        .description("End the current CarPlay session.")
    }
}

private struct CarPlayEntry: TimelineEntry {
    var date: Date
    var day: UIImage?
    var night: UIImage?
    var battery: ProjectionPreviewStore.Battery?
    var phase: ProjectionPreviewStore.Phase?
    var preview: UIImage?
    var captured: Date?
}

private struct CarPlayTimeline: TimelineProvider {
    func placeholder(in context: Context) -> CarPlayEntry { CarPlayEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (CarPlayEntry) -> Void) {
        completion(entries(for: context.family)[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CarPlayEntry>) -> Void) {
        completion(Timeline(entries: entries(for: context.family), policy: .never))
    }

    private func entries(for family: WidgetFamily) -> [CarPlayEntry] {
        let now = Date()
        let art = ProjectionPreviewStore.artwork()
        var entry = CarPlayEntry(date: now)
        entry.day = art.flatMap { UIImage(data: $0.day) }
        entry.night = art?.night.flatMap { UIImage(data: $0) }
        let status = ProjectionPreviewStore.read(now: now)
        let battery = family == .systemSmall ? nil : ProjectionPreviewStore.battery(now: now)
        let dates = Set([now, status?.expiry, battery?.expiry].compactMap { $0 })
        return dates.sorted().map { date in
            var current = entry
            current.date = date
            if let status, date < status.expiry {
                current.phase = status.phase
                current.preview = status.jpeg.flatMap { UIImage(data: $0) }
                current.captured = status.date
            } else if let battery, date < battery.expiry {
                current.battery = battery
            }
            return current
        }
    }
}

private struct CarPlayLauncherWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ProjectionPreviewStore.kind, provider: CarPlayTimeline()) { entry in
            CarPlayLauncherView(entry: entry)
                .widgetURL(ProjectionPreviewStore.launchURL)
        }
        .configurationDisplayName("Local CarPlay")
        .description("Start CarPlay or return to your current session.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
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
            Image(systemName: "speedometer").foregroundStyle(red).accessibilityHidden(true)
            Text(verbatim: "CarWithin")
            Spacer(minLength: 2)
            Image(systemName: "arrow.up.right").font(.system(size: size * 0.82, weight: .semibold))
                .accessibilityHidden(true)
        }
        .font(.system(size: size, weight: .bold))
    }

    @ViewBuilder private var artwork: some View {
        Group {
            if let preview = entry.preview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .privacySensitive()
            } else {
                let vehicle = dark ? (entry.night ?? entry.day) : entry.day
                let image = vehicle.map { Image(uiImage: $0) } ?? Image("DefaultScooter")
                image.resizable().scaledToFit()
                    .shadow(color: .black.opacity(dark ? 0.45 : 0.18), radius: 3, y: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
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
