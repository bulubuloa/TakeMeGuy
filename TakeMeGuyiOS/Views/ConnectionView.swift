import SwiftUI

// MARK: - Connection View
struct ConnectionView: View {
    let device: RemoteDevice

    @StateObject private var connectionManager = ConnectionManager.shared
    @StateObject private var authService = iOSAuthService()

    @State private var isPairing = false
    @State private var showingPINEntry = false
    @State private var enteredPIN = ""
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var isConnected = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                // Device info header
                deviceHeader

                Divider()

                // Connection status
                connectionStatusView

                Spacer()

                // Action buttons
                actionButtons
            }
            .padding()
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
            .alert("Connection Error", isPresented: $showError) {
                Button("OK") {}
            } message: {
                Text(errorMessage)
            }
            .sheet(isPresented: $showingPINEntry) {
                PINEntryView(
                    pin: authService.currentPIN ?? "",
                    onConfirm: {
                        confirmPIN()
                    },
                    onCancel: {
                        cancelPairing()
                    }
                )
            }
            .fullScreenCover(isPresented: $isConnected) {
                RemoteView(connectionManager: connectionManager)
            }
            .onChange(of: authService.currentPIN) { newPIN in
                if newPIN != nil {
                    showingPINEntry = true
                }
            }
        }
    }

    // MARK: - Device Header
    private var deviceHeader: some View {
        VStack(spacing: 16) {
            // Device icon
            Image(systemName: "desktopcomputer")
                .font(.system(size: 64))
                .foregroundColor(.accentColor)
                .padding()
                .background(
                    Circle()
                        .fill(Color.accentColor.opacity(0.1))
                )

            VStack(spacing: 4) {
                Text(device.name)
                    .font(.title2)
                    .fontWeight(.bold)

                Text(device.host)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }

            // Status badge
            HStack(spacing: 6) {
                Circle()
                    .fill(device.isOnline ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)

                Text(device.isOnline ? "Online" : "Offline")
                    .font(.caption)
                    .foregroundColor(device.isOnline ? .green : .secondary)

                if device.isPaired {
                    Text("•")
                        .foregroundColor(.secondary)
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(.green)
                        .font(.caption)
                    Text("Paired")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - Connection Status View
    private var connectionStatusView: some View {
        VStack(spacing: 16) {
            switch connectionManager.state {
            case .disconnected:
                statusItem(icon: "wifi", title: "Ready to Connect", description: "Tap Connect to start remote session")

            case .connecting:
                statusItem(icon: "wifi", title: "Connecting...", description: "Establishing connection", showProgress: true)

            case .authenticating:
                statusItem(icon: "lock", title: "Authenticating...", description: "Verifying credentials", showProgress: true)

            case .connected, .streaming:
                statusItem(icon: "checkmark.circle", title: "Connected", description: "Remote session active", iconColor: .green)

            case .reconnecting:
                statusItem(icon: "arrow.clockwise", title: "Reconnecting...", description: "Connection interrupted", showProgress: true)

            case .error:
                statusItem(icon: "exclamationmark.triangle", title: "Connection Error", description: connectionManager.errorMessage ?? "Unknown error", iconColor: .red)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(12)
    }

    private func statusItem(icon: String, title: String, description: String, iconColor: Color = .accentColor, showProgress: Bool = false) -> some View {
        HStack(spacing: 16) {
            if showProgress {
                ProgressView()
                    .frame(width: 32, height: 32)
            } else {
                Image(systemName: icon)
                    .font(.title)
                    .foregroundColor(iconColor)
                    .frame(width: 32)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(description)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
    }

    // MARK: - Action Buttons
    private var actionButtons: some View {
        VStack(spacing: 12) {
            if connectionManager.state == .disconnected || connectionManager.state == .error {
                Button(action: connect) {
                    HStack {
                        Image(systemName: "link")
                        Text("Connect")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!device.isOnline)

                if !device.isPaired {
                    Text("First time connecting? You'll need to pair with a PIN.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else if connectionManager.state.isConnected {
                Button(action: startSession) {
                    HStack {
                        Image(systemName: "play.fill")
                        Text("Start Session")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button(action: disconnect) {
                    Text("Disconnect")
                }
                .buttonStyle(.bordered)
            } else {
                Button(action: cancelConnection) {
                    Text("Cancel")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Actions
    private func connect() {
        Task {
            do {
                try await connectionManager.connect(to: device)

                if !device.isPaired {
                    // Need to pair
                    isPairing = true
                    authService.setNetworkService(connectionManager.networkService!)
                    _ = try await authService.requestPairing()
                }
            } catch {
                errorMessage = error.localizedDescription
                showError = true
            }
        }
    }

    private func confirmPIN() {
        showingPINEntry = false
        authService.confirmPIN()
    }

    private func cancelPairing() {
        showingPINEntry = false
        authService.cancelPairing()
        connectionManager.disconnect()
    }

    private func startSession() {
        isConnected = true
    }

    private func disconnect() {
        connectionManager.disconnect()
    }

    private func cancelConnection() {
        connectionManager.disconnect()
    }
}

// MARK: - PIN Entry View
struct PINEntryView: View {
    let pin: String
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 32) {
            Image(systemName: "lock.shield")
                .font(.system(size: 64))
                .foregroundColor(.accentColor)

            VStack(spacing: 8) {
                Text("Pairing Request")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("Verify this PIN matches the one shown on your Mac")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            // PIN display
            Text(pin)
                .font(.system(size: 48, weight: .bold, design: .monospaced))
                .tracking(8)
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(uiColor: .secondarySystemBackground))
                )

            VStack(spacing: 12) {
                Button(action: onConfirm) {
                    Text("PIN Matches")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button(action: onCancel) {
                    Text("Cancel")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(32)
    }
}

#Preview {
    ConnectionView(device: RemoteDevice(
        deviceId: "test",
        name: "My Mac",
        host: "192.168.1.100",
        port: 9876
    ))
}
