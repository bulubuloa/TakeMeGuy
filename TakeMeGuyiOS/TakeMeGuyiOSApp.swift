import SwiftUI
import UIKit

@main
struct TakeMeGuyiOSApp: App {
    @StateObject private var connectionManager = ConnectionManager.shared
    @StateObject private var deviceManager = DeviceManager.shared

    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Configure appearance
        configureAppearance()
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(connectionManager)
                .environmentObject(deviceManager)
        }
        .onChange(of: scenePhase) { newPhase in
            handleScenePhaseChange(newPhase)
        }
    }

    // MARK: - Configure Appearance
    private func configureAppearance() {
        // Navigation bar appearance
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithDefaultBackground()
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance

        // Tab bar appearance
        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithDefaultBackground()
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    // MARK: - Handle Scene Phase Change
    private func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // App became active
            resumeConnection()
        case .inactive:
            // App is about to become inactive
            break
        case .background:
            // App entered background
            handleBackgrounding()
        @unknown default:
            break
        }
    }

    private func resumeConnection() {
        // If we were connected before backgrounding, try to reconnect
        if connectionManager.state == .disconnected,
           let device = connectionManager.currentDevice {
            Task {
                try? await connectionManager.connect(to: device)
            }
        }
    }

    private func handleBackgrounding() {
        // Optionally disconnect when backgrounded
        // Or keep connection alive with background tasks
    }
}

// MARK: - App Delegate Adapter
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        // Setup idle timer (keep screen on during sessions)
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // Clean up connections
        ConnectionManager.shared.disconnect()
    }
}

// MARK: - Scene Delegate
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        // Configure window
        window = UIWindow(windowScene: windowScene)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        // Save state
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        // Restore state
    }
}

// MARK: - Extensions for iOS-specific functionality
extension UIApplication {
    static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }
}

// MARK: - Keep Screen On
class ScreenManager {
    static let shared = ScreenManager()

    private init() {}

    func keepScreenOn(_ enable: Bool) {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enable
        }
    }
}
