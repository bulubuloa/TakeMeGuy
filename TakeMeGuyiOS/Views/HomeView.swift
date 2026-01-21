import SwiftUI

// MARK: - Home View
struct HomeView: View {
    @StateObject private var discoveryService = DiscoveryService()
    @StateObject private var deviceManager = DeviceManager.shared
    @StateObject private var connectionManager = ConnectionManager.shared

    @State private var showingSettings = false
    @State private var selectedDevice: RemoteDevice?
    @State private var isConnecting = false

    var body: some View {
        NavigationStack {
            List {
                // Discovered Devices Section
                if !discoveryService.resolvedDevices.isEmpty {
                    Section("Discovered Devices") {
                        ForEach(discoveryService.resolvedDevices) { device in
                            DeviceRow(device: device, isPaired: device.isPaired)
                                .onTapGesture {
                                    selectedDevice = device
                                }
                        }
                    }
                }

                // Saved Devices Section
                if !deviceManager.savedDevices.isEmpty {
                    Section("Saved Devices") {
                        ForEach(deviceManager.savedDevices) { savedDevice in
                            SavedDeviceRow(device: savedDevice)
                                .onTapGesture {
                                    connectToSavedDevice(savedDevice)
                                }
                        }
                        .onDelete(perform: deleteSavedDevices)
                    }
                }

                // Empty State
                if discoveryService.resolvedDevices.isEmpty && deviceManager.savedDevices.isEmpty {
                    Section {
                        VStack(spacing: 16) {
                            Image(systemName: "desktopcomputer.trianglebadge.exclamationmark")
                                .font(.system(size: 48))
                                .foregroundColor(.secondary)
                            Text("No Devices Found")
                                .font(.headline)
                            Text("Make sure TakeMeGuy is running on your Mac and both devices are on the same network.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Refresh") {
                                discoveryService.refresh()
                            }
                            .buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    }
                }
            }
            .navigationTitle("TakeMeGuy")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if discoveryService.isSearching {
                        ProgressView()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        Button(action: { discoveryService.refresh() }) {
                            Image(systemName: "arrow.clockwise")
                        }

                        Button(action: { showingSettings = true }) {
                            Image(systemName: "gear")
                        }
                    }
                }
            }
            .refreshable {
                discoveryService.refresh()
            }
            .sheet(isPresented: $showingSettings) {
                iOSSettingsView()
            }
            .sheet(item: $selectedDevice) { device in
                ConnectionView(device: device)
            }
            .onAppear {
                discoveryService.startBrowsing()
            }
            .onDisappear {
                // Keep browsing in background
            }
        }
    }

    // MARK: - Connect to Saved Device
    private func connectToSavedDevice(_ savedDevice: SavedDevice) {
        // Create RemoteDevice from saved
        let device = RemoteDevice(from: savedDevice)

        // Check if device is online
        if let discovered = discoveryService.resolvedDevices.first(where: { $0.deviceId == savedDevice.deviceId }) {
            // Use discovered device info (may have updated IP)
            device.host = discovered.host
            device.port = discovered.port
            device.isOnline = true
        }

        selectedDevice = device
    }

    // MARK: - Delete Saved Devices
    private func deleteSavedDevices(at offsets: IndexSet) {
        for index in offsets {
            let device = deviceManager.savedDevices[index]
            deviceManager.removeSavedDevice(device.deviceId)
        }
    }
}

// MARK: - Device Row
struct DeviceRow: View {
    let device: RemoteDevice
    let isPaired: Bool

    var body: some View {
        HStack(spacing: 12) {
            // Device icon
            Image(systemName: "desktopcomputer")
                .font(.title2)
                .foregroundColor(.accentColor)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.1))
                .cornerRadius(10)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(device.name)
                        .font(.headline)

                    if isPaired {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.green)
                            .font(.caption)
                    }
                }

                Text(device.host)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Status indicator
            Circle()
                .fill(device.isOnline ? Color.green : Color.gray)
                .frame(width: 10, height: 10)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Saved Device Row
struct SavedDeviceRow: View {
    let device: SavedDevice

    var body: some View {
        HStack(spacing: 12) {
            // Device icon
            Image(systemName: "desktopcomputer")
                .font(.title2)
                .foregroundColor(.secondary)
                .frame(width: 44, height: 44)
                .background(Color.secondary.opacity(0.1))
                .cornerRadius(10)

            VStack(alignment: .leading, spacing: 4) {
                Text(device.name)
                    .font(.headline)

                if let lastConnected = device.lastConnected {
                    Text("Last connected \(lastConnected, style: .relative) ago")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Text(device.lastHost)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if device.autoConnect {
                Image(systemName: "bolt.fill")
                    .foregroundColor(.yellow)
                    .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    HomeView()
}
