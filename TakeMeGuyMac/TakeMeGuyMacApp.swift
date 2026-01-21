import SwiftUI
import AppKit

@main
struct TakeMeGuyMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState.shared

    var body: some Scene {
        WindowGroup {
            MainView()
                .environmentObject(appState)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About TakeMeGuy") {
                    NSApplication.shared.orderFrontStandardAboutPanel(
                        options: [
                            .applicationName: "TakeMeGuy",
                            .applicationVersion: "1.0.0",
                            .credits: NSAttributedString(string: "Remote Desktop for Mac and iOS")
                        ]
                    )
                }
            }

            CommandGroup(after: .appSettings) {
                Button("Preferences...") {
                    openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        // Menu Bar Extra
        MenuBarExtra {
            MenuBarView()
                .environmentObject(appState)
        } label: {
            Image(systemName: "desktopcomputer")
        }
        .menuBarExtraStyle(.window)
    }

    private func openSettings() {
        if let window = NSApplication.shared.windows.first {
            // Show settings sheet
            let settingsView = SettingsView()
            let hostingController = NSHostingController(rootView: settingsView)
            window.contentViewController?.presentAsSheet(hostingController)
        }
    }
}

// MARK: - App Delegate
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Request permissions on first launch
        Task {
            await requestPermissions()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Clean up when app terminates
        Task { @MainActor in
            await AppState.shared.stopServer()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in menu bar
        return false
    }

    @MainActor
    private func requestPermissions() async {
        // Check screen recording permission
        let screenCaptureService = ScreenCaptureService()
        _ = await screenCaptureService.checkPermission()

        // Check accessibility permission
        let inputService = InputService()
        _ = inputService.checkAccessibilityPermission()
    }
}

// MARK: - Menu Bar View
struct MenuBarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Status
            HStack {
                Circle()
                    .fill(appState.isServerRunning ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text(appState.isServerRunning ? "Server Running" : "Server Stopped")
                    .font(.headline)
            }
            .padding(.horizontal)
            .padding(.top, 8)

            Divider()

            // Connection info
            if appState.isServerRunning {
                VStack(alignment: .leading, spacing: 4) {
                    Text("IP: \(appState.localIPAddress ?? "Unknown")")
                        .font(.caption)
                    Text("Port: \(appState.serverPort)")
                        .font(.caption)
                    Text("Clients: \(appState.networkService.connections.count)")
                        .font(.caption)
                }
                .padding(.horizontal)
                .foregroundColor(.secondary)

                Divider()
            }

            // Actions
            Button(action: toggleServer) {
                HStack {
                    Image(systemName: appState.isServerRunning ? "stop.fill" : "play.fill")
                    Text(appState.isServerRunning ? "Stop Server" : "Start Server")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)

            Button(action: openMainWindow) {
                HStack {
                    Image(systemName: "macwindow")
                    Text("Open Window")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)

            Divider()

            Button(action: quitApp) {
                HStack {
                    Image(systemName: "power")
                    Text("Quit")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .frame(width: 200)
    }

    private func toggleServer() {
        Task {
            if appState.isServerRunning {
                await appState.stopServer()
            } else {
                await appState.startServer()
            }
        }
    }

    private func openMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = NSApplication.shared.windows.first {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func quitApp() {
        Task {
            await appState.stopServer()
            NSApplication.shared.terminate(nil)
        }
    }
}
