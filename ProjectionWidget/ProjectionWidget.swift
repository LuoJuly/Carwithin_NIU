#if os(iOS) && !targetEnvironment(macCatalyst)
import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import UIKit
import WidgetKit

@main
struct CarWithinWidgets: WidgetBundle {
    var body: some Widget {
        CarPlayLauncherWidget()
        ProjectionWidget()
    }
}

enum LauncherStyle: String, AppEnum {
    case map, projection, power

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Artwork"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .map: "Map illustration", .projection: "Screen mirroring", .power: "Power symbol"
    ]
}

// Keep the existing intent identifier so installed launchers retain their kind.
@available(iOS 17.0, *)
struct CarPlayDialConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Local CarPlay"

    @Parameter(title: "Artwork", default: .map)
    var artwork: LauncherStyle
}

private struct LauncherEntry: TimelineEntry {
    let date = Date()
    var artwork: LauncherStyle = .map

    var timeline: Timeline<Self> { Timeline(entries: [self], policy: .never) }
}

private struct LegacyLauncherProvider: TimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry { LauncherEntry() }
    func getSnapshot(in context: Context, completion: @escaping (LauncherEntry) -> Void) {
        completion(LauncherEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LauncherEntry>) -> Void) {
        completion(LauncherEntry().timeline)
    }
}

@available(iOS 17.0, *)
private struct LauncherProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> LauncherEntry { LauncherEntry() }

    func snapshot(for configuration: CarPlayDialConfiguration, in context: Context) async -> LauncherEntry {
        LauncherEntry(artwork: configuration.artwork)
    }

    func timeline(for configuration: CarPlayDialConfiguration, in context: Context) async -> Timeline<LauncherEntry> {
        LauncherEntry(artwork: configuration.artwork).timeline
    }
}

private struct CarPlayLauncherWidget: Widget {
    var body: some WidgetConfiguration {
        configuration()
            .configurationDisplayName("Local CarPlay")
            .description("Choose a static illustration. Tap to start CarPlay or return to your session.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            .contentMarginsDisabled()
    }

    private func configuration() -> some WidgetConfiguration {
        if #available(iOS 17.0, *) {
            return AppIntentConfiguration(kind: CarPlayLauncher.kind, intent: CarPlayDialConfiguration.self,
                                          provider: LauncherProvider()) { entry in
                CarPlayLauncherView(artwork: entry.artwork)
            }
        } else {
            return StaticConfiguration(kind: CarPlayLauncher.kind, provider: LegacyLauncherProvider()) { entry in
                CarPlayLauncherView(artwork: entry.artwork)
            }
        }
    }
}

private struct CarPlayLauncherView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let artwork: LauncherStyle
    private var dark: Bool { scheme == .dark }
    private var red: Color { Color(red: 0.96, green: 0.035, blue: 0.115) }
    private var backdrop: LinearGradient {
        LinearGradient(colors: dark ? [Color(white: 0.15), Color(white: 0.055)]
                                    : [Color(white: 0.99), Color(white: 0.90)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        // This launcher contains only bundled illustrations and public, fixed labels.
        card.unredacted().widgetURL(CarPlayLauncher.launchURL)
    }

    @ViewBuilder private var card: some View {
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
                VStack(spacing: h * 0.05) {
                    header(size: unit * 0.107).frame(height: h * 0.14)
                    HStack(spacing: w * 0.04) {
                        illustration.frame(width: w * 0.485)
                        action(height: h * 0.23)
                    }
                }
                .padding(.horizontal, w * 0.04)
                .padding(.top, h * 0.09)
                .padding(.bottom, h * 0.085)
            } else {
                let large = family == .systemLarge
                VStack(spacing: 0) {
                    header(size: unit * (large ? 0.069 : 0.085))
                        .padding(.horizontal, w * 0.04)
                        .frame(height: h * 0.11)
                    illustration.padding(.vertical, h * 0.022)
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

    // Hand WidgetKit a decoded bitmap rather than a reference to an extension file.
    private var bundledImage: UIImage? {
        let name = artwork.rawValue + (dark ? "-dark" : "-light")
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Artwork"),
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        let edge: CGFloat = family == .systemLarge ? 880 : 540
        return image.preparingThumbnail(of: CGSize(width: edge, height: edge)) ?? image.preparingForDisplay() ?? image
    }

    private var illustration: some View {
        return Group {
            if let image = bundledImage {
                Image(uiImage: image).renderingMode(.original).resizable().scaledToFit()
            } else {
                Image(systemName: "carplay").resizable().scaledToFit().padding(12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private func action(height: CGFloat) -> some View {
        HStack(spacing: height * 0.22) {
            Image(systemName: "play.fill")
                .font(.system(size: height * 0.43, weight: .bold))
                .accessibilityHidden(true)
            Text("Start CarPlay")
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
