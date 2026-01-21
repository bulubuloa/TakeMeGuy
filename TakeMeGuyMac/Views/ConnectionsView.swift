import SwiftUI

struct ConnectionsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var appState = AppState.shared

    @State private var selectedTab = 0
    @State private var showingDeleteConfirmation = false
    @State private var deviceToDelete: PairedDevice?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Connections")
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

            // Tab Picker
            Picker("", selection: $selectedTab) {
                Text("Active").tag(0)
                Text("Paired Devices").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            // Content
            if selectedTab == 0 {
                activeConnectionsView
            } else {
                pairedDevicesView
            }
        }
        .frame(width: 500, height: 500)
        .confirmationDialog(
            "Remove Paired Device",
            isPresented: $showingDeleteConfirmation,
            presenting: deviceToDelete
        ) { device in
            Button("Remove", role: .destructive) {
                appState.authService.removePairedDevice(device.deviceId)
            }
            Button("Cancel", role: .cancel) {}
        } message: { device in
            Text("Are you sure you want to remove \(device.deviceName) from paired devices? They will need to pair again to connect.")
        }
    }

    // MARK: - Active Connections View
    private var activeConnectionsView: some View {
        Group {
            if appState.networkService.connections.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)

                    Text("No Active Connections")
                        .font(.headline)

                    Text("Waiting for devices to connect...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(appState.networkService.connections.values), id: \.id) { connection in
                        ActiveConnectionRow(
                            connection: connection,
                            onDisconnect: {
                                appState.networkService.disconnectClient(connection.id)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Paired Devices View
    private var pairedDevicesView: some View {
        Group {
            if appState.authService.pairedDevices.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)

                    Text("No Paired Devices")
                        .font(.headline)

                    Text("Devices will appear here after pairing")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(appState.authService.pairedDevices) { device in
                        PairedDeviceRow(
                            device: device,
                            onAutoConnectChanged: { enabled in
                                appState.authService.setAutoConnect(for: device.deviceId, enabled: enabled)
                            },
                            onDelete: {
                                deviceToDelete = device
                                showingDeleteConfirmation = true
                            }
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Active Connection Row
struct ActiveConnectionRow: View {
    let connection: ClientConnection
    let onDisconnect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone")
                .font(.title2)
                .foregroundColor(.blue)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 4) {
                Text(connection.remoteAddress ?? "Unknown Device")
                    .font(.headline)

                HStack {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    Text("Connected")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            Button(action: onDisconnect) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.red)
                    .font(.title2)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Paired Device Row
struct PairedDeviceRow: View {
    let device: PairedDevice
    let onAutoConnectChanged: (Bool) -> Void
    let onDelete: () -> Void

    @State private var autoConnect: Bool

    init(device: PairedDevice, onAutoConnectChanged: @escaping (Bool) -> Void, onDelete: @escaping () -> Void) {
        self.device = device
        self.onAutoConnectChanged = onAutoConnectChanged
        self.onDelete = onDelete
        self._autoConnect = State(initialValue: device.autoConnect)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: deviceIcon)
                .font(.title2)
                .foregroundColor(.blue)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 4) {
                Text(device.deviceName)
                    .font(.headline)

                HStack {
                    Text(device.deviceType.rawValue.capitalized)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let lastConnected = device.lastConnected {
                        Text("•")
                            .foregroundColor(.secondary)
                        Text(lastConnected, style: .relative)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                Toggle("Auto-connect", isOn: $autoConnect)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .onChange(of: autoConnect) { newValue in
                        onAutoConnectChanged(newValue)
                    }

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundColor(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }

    private var deviceIcon: String {
        switch device.deviceType {
        case .iPhone:
            return "iphone"
        case .iPad:
            return "ipad"
        case .mac:
            return "desktopcomputer"
        }
    }
}

// MARK: - Pending Pair Requests Section
struct PendingPairRequestsView: View {
    let requests: [LocalPairRequest]
    let onAccept: (LocalPairRequest) -> Void
    let onReject: (LocalPairRequest) -> Void

    var body: some View {
        if !requests.isEmpty {
            Section("Pending Requests") {
                ForEach(requests, id: \.id) { request in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(request.deviceName)
                                .font(.headline)
                            Text(request.deviceType.rawValue.capitalized)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        HStack(spacing: 8) {
                            Button("Accept") {
                                onAccept(request)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)

                            Button("Reject") {
                                onReject(request)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

#Preview {
    ConnectionsView()
}
