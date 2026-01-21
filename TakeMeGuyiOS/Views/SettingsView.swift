import SwiftUI

// MARK: - iOS Settings View
struct iOSSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    // Input settings
    @AppStorage("tapSensitivity") private var tapSensitivity: Double = 1.0
    @AppStorage("scrollSensitivity") private var scrollSensitivity: Double = 1.0
    @AppStorage("naturalScrolling") private var naturalScrolling: Bool = true
    @AppStorage("tapToClick") private var tapToClick: Bool = true
    @AppStorage("trackpadMode") private var trackpadMode: Bool = false

    // Display settings
    @AppStorage("showFPS") private var showFPS: Bool = false
    @AppStorage("autoLowQuality") private var autoLowQuality: Bool = true
    @AppStorage("keepScreenOn") private var keepScreenOn: Bool = true

    // Connection settings
    @AppStorage("autoReconnect") private var autoReconnect: Bool = true
    @AppStorage("reconnectAttempts") private var reconnectAttempts: Int = 5

    var body: some View {
        NavigationStack {
            Form {
                // Input Section
                Section("Input") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Cursor Sensitivity")
                            Spacer()
                            Text(String(format: "%.1fx", tapSensitivity))
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $tapSensitivity, in: 0.5...3.0, step: 0.1)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Scroll Sensitivity")
                            Spacer()
                            Text(String(format: "%.1fx", scrollSensitivity))
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $scrollSensitivity, in: 0.5...3.0, step: 0.1)
                    }

                    Toggle("Natural Scrolling", isOn: $naturalScrolling)
                    Toggle("Tap to Click", isOn: $tapToClick)

                    Picker("Input Mode", selection: $trackpadMode) {
                        Text("Direct Touch").tag(false)
                        Text("Trackpad").tag(true)
                    }
                }

                // Display Section
                Section("Display") {
                    Toggle("Show FPS Counter", isOn: $showFPS)
                    Toggle("Auto Low Quality on Poor Connection", isOn: $autoLowQuality)
                    Toggle("Keep Screen On During Session", isOn: $keepScreenOn)
                }

                // Connection Section
                Section("Connection") {
                    Toggle("Auto Reconnect", isOn: $autoReconnect)

                    if autoReconnect {
                        Stepper("Reconnect Attempts: \(reconnectAttempts)", value: $reconnectAttempts, in: 1...10)
                    }
                }

                // Saved Devices Section
                Section("Saved Devices") {
                    NavigationLink {
                        SavedDevicesView()
                    } label: {
                        HStack {
                            Text("Manage Saved Devices")
                            Spacer()
                            Text("\(DeviceManager.shared.savedDevices.count)")
                                .foregroundColor(.secondary)
                        }
                    }
                }

                // About Section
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

                    Link(destination: URL(string: "https://github.com/takemeguy")!) {
                        HStack {
                            Text("GitHub")
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                        }
                    }
                }

                // Reset Section
                Section {
                    Button("Reset All Settings", role: .destructive) {
                        resetSettings()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    // MARK: - Reset Settings
    private func resetSettings() {
        tapSensitivity = 1.0
        scrollSensitivity = 1.0
        naturalScrolling = true
        tapToClick = true
        trackpadMode = false
        showFPS = false
        autoLowQuality = true
        keepScreenOn = true
        autoReconnect = true
        reconnectAttempts = 5
    }
}

// MARK: - Saved Devices View
struct SavedDevicesView: View {
    @StateObject private var deviceManager = DeviceManager.shared

    var body: some View {
        List {
            if deviceManager.savedDevices.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)
                    Text("No Saved Devices")
                        .font(.headline)
                    Text("Devices will appear here after pairing")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                ForEach(deviceManager.savedDevices) { device in
                    SavedDeviceDetailRow(device: device)
                }
                .onDelete(perform: deleteDevices)
            }
        }
        .navigationTitle("Saved Devices")
        .toolbar {
            if !deviceManager.savedDevices.isEmpty {
                EditButton()
            }
        }
    }

    private func deleteDevices(at offsets: IndexSet) {
        for index in offsets {
            let device = deviceManager.savedDevices[index]
            deviceManager.removeSavedDevice(device.deviceId)
        }
    }
}

// MARK: - Saved Device Detail Row
struct SavedDeviceDetailRow: View {
    let device: SavedDevice
    @StateObject private var deviceManager = DeviceManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "desktopcomputer")
                    .foregroundColor(.accentColor)

                Text(device.name)
                    .font(.headline)

                Spacer()

                if device.autoConnect {
                    Image(systemName: "bolt.fill")
                        .foregroundColor(.yellow)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Last IP: \(device.lastHost)")
                    .font(.caption)
                    .foregroundColor(.secondary)

                if let lastConnected = device.lastConnected {
                    Text("Connected: \(lastConnected, style: .relative) ago")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Text("Added: \(device.addedDate, style: .date)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Toggle("Auto Connect", isOn: Binding(
                get: { device.autoConnect },
                set: { deviceManager.setAutoConnect(for: device.deviceId, enabled: $0) }
            ))
            .font(.subheadline)
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    iOSSettingsView()
}
