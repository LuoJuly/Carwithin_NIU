import UIKit
#if !targetEnvironment(macCatalyst)
import AppIntents
import WidgetKit

@available(iOS 16.0, *)
struct OpenCarWithinIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 CarWithin"
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        // Shortcuts brings the app forward. Projection follows its own settings.
        .result()
    }
}

@available(iOS 16.0, *)
struct StartLocalCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "启动本机 CarPlay"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SceneDelegate.routeProjection(.start)
        return .result()
    }
}

@available(iOS 16.0, *)
struct StopCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "停止 CarPlay"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        SceneDelegate.routeProjection(.stop)
        return .result()
    }
}

@available(iOS 16.0, *)
struct CarWithinShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartLocalCarPlayIntent(), phrases: [
            "\(.applicationName) 启动本机 CarPlay"
        ], shortTitle: "启动本机 CarPlay", systemImageName: "play.fill")
        AppShortcut(intent: StopCarPlayIntent(), phrases: [
            "\(.applicationName) 停止 CarPlay"
        ], shortTitle: "停止 CarPlay", systemImageName: "stop.fill")
    }
}
#endif

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    override init() {
        super.init()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // A previous process may have been terminated while streaming.
        if ProjectionPreviewStore.read(now: .now) != nil {
            ProjectionPreviewStore.clear()
            WidgetCenter.shared.reloadTimelines(ofKind: ProjectionPreviewStore.kind)
        }
        // Install before scene creation. SceneDelegate queues cold-launch requests.
        if #available(iOS 18.0, *) {
            CarPlayControlIntent.handle = { action in
                LocalDiagnosticLog.append("\(Date()) [控制中心] 主 App 收到 \(action.rawValue)")
                switch action {
                case .start: SceneDelegate.routeProjection(.start)
                case .stop: SceneDelegate.routeProjection(.stop)
                }
            }
            ControlCenter.shared.reloadAllControls()
        }
        #endif
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Receiver", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private weak var receiverController: ReceiverViewController?
    private static var pendingProjection: ReceiverViewController.ProjectionCommand?

    static func routeProjection(_ command: ReceiverViewController.ProjectionCommand) {
        // An intent can execute while Shortcuts is bringing the single main scene forward.
        let receiver = UIApplication.shared.connectedScenes.compactMap {
            ($0.delegate as? SceneDelegate)?.receiverController
        }.first
        if let receiver {
            receiver.handleProjectionCommand(command)
        } else {
            pendingProjection = command
        }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let controller = ReceiverViewController()
        receiverController = controller
        let navigation = UINavigationController(rootViewController: controller)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.tintColor = .systemBlue
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        self.window = window
        if let command = Self.pendingProjection {
            Self.pendingProjection = nil
            controller.handleProjectionCommand(command)
        }
        if let url = connectionOptions.urlContexts.first?.url { controller.handleProjectionURL(url) }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        receiverController?.runPendingProjectionCommand()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 18.0, *), LocalDiagnosticLog.isDebugModeEnabled {
            let plugin = Bundle.main.builtInPlugInsURL?.appendingPathComponent("ProjectionWidget.appex")
            let widget = plugin.flatMap { Bundle(url: $0) }
            let identifier = Bundle.main.bundleIdentifier ?? ""
            let matches = !identifier.isEmpty && (widget?.bundleIdentifier?.hasPrefix(identifier + ".") == true)
            let hasArt = widget?.url(forResource: "DefaultScooter", withExtension: "png") != nil
            LocalDiagnosticLog.append("\(Date()) [桌面小组件] 扩展标识前缀匹配=\(matches)，内置车图存在=\(hasArt)")
            Task {
                do {
                    let controls = try await ControlCenter.shared.currentControls()
                    let kinds = Set(controls.map(\.kind))
                    let start = kinds.contains("CarWithin.StartLocalCarPlay")
                    let stop = kinds.contains("CarWithin.StopCarPlay")
                    LocalDiagnosticLog.append("\(Date()) [控制中心] 已添加启动=\(start)，停止=\(stop)")
                } catch {
                    let failure = error as NSError
                    LocalDiagnosticLog.append("\(Date()) [控制中心] 查询失败 \(failure.domain) \(failure.code)")
                }
            }
        }
        #endif
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let url = contexts.first?.url { receiverController?.handleProjectionURL(url) }
    }
}
