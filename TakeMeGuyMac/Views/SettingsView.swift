import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("serverPort") private var serverPort: Int = 9876
    @AppStorage("autoStart") private var autoStart: Bool = false
    @AppStorage("showInMenuBar") private var showInMenuBar: Bool = true
    @AppStorage("requireAuthentication") private var requireAuthentication: Bool = true

    @State private var selectedDisplay: CGDirectDisplayID = CGMainDisplayID()
    @State private var resolution: StreamConfig.Resolution = .native
    @State private var frameRate: Int = 30
    @State private var quality: StreamConfig.Quality = .high
    @State private var showCursor: Bool = true
    @State private var captureAudio: Bool = false

    @State private var availableDisplays: [DisplayInfo] = []
    @State private var showingPermissionAlert = false
    @State private var permissionAlertMessage = ""

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Settings")
                    .font(.title2)
                    .fontWeight(.bold)

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.return)
            }
            .padding()

            Divider()

            // Settings content
            Form {
                // Server Settings
                Section("Server") {
                    HStack {
                        Text("Port")
                        Spacer()
                        TextField("Port", value: $serverPort, format: .number)
                            .frame(width: 80)
                            .textFieldStyle(.roundedBorder)
                    }

                    Toggle("Start server on launch", isOn: $autoStart)
                    Toggle("Show in menu bar", isOn: $showInMenuBar)
                    Toggle("Require authentication", isOn: $requireAuthentication)
                }

                // Display Settings
                Section("Display") {
                    Picker("Display", selection: $selectedDisplay) {
                        ForEach(availableDisplays) { display in
                            Text(display.name)
                                .tag(display.id)
                        }
                    }

                    Picker("Resolution", selection: $resolution) {
                        ForEach(StreamConfig.Resolution.allCases, id: \.self) { res in
                            Text(res.displayName)
                                .tag(res)
                        }
                    }

                    Picker("Frame Rate", selection: $frameRate) {
                        Text("24 FPS").tag(24)
                        Text("30 FPS").tag(30)
                        Text("60 FPS").tag(60)
                    }

                    Picker("Quality", selection: $quality) {
                        ForEach(StreamConfig.Quality.allCases, id: \.self) { q in
                            Text(q.displayName)
                                .tag(q)
                        }
                    }

                    Toggle("Show cursor", isOn: $showCursor)
                    Toggle("Capture audio", isOn: $captureAudio)
                }

                // Permissions
                Section("Permissions") {
                    PermissionRow(
                        title: "Screen Recording",
                        description: "Required to capture your screen",
                        isGranted: checkScreenRecordingPermission(),
                        action: openScreenRecordingPrefs
                    )

                    PermissionRow(
                        title: "Accessibility",
                        description: "Required to control mouse and keyboard",
                        isGranted: checkAccessibilityPermission(),
                        action: openAccessibilityPrefs
                    )
                }

                // About
                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundColor(.secondary)
                    }

                    HStack {
                        Text("Protocol Version")
                        Spacer()
                        Text("1.0")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 500, height: 600)
        .onAppear {
            loadDisplays()
        }
        .alert("Permission Required", isPresented: $showingPermissionAlert) {
            Button("Open System Preferences", action: openSystemPreferences)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(permissionAlertMessage)
        }
    }

    // MARK: - Display Loading
    private func loadDisplays() {
        availableDisplays = DisplayInfo.getAvailableDisplays()
        if let mainDisplay = availableDisplays.first(where: { $0.isMain }) {
            selectedDisplay = mainDisplay.id
        }
    }

    // MARK: - Permission Checks
    private func checkScreenRecordingPermission() -> Bool {
        // Check if we can capture screen
        let content = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        return content != nil && !content!.isEmpty
    }

    private func checkAccessibilityPermission() -> Bool {
        return AXIsProcessTrusted()
    }

    // MARK: - Open Preferences
    private func openScreenRecordingPrefs() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openAccessibilityPrefs() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openSystemPreferences() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Permission Row
struct PermissionRow: View {
    let title: String
    let description: String
    let isGranted: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            if isGranted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
            } else {
                Button("Grant") {
                    action()
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

#Preview {
    SettingsView()
}
