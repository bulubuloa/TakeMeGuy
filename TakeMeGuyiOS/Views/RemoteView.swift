import SwiftUI

// MARK: - Remote View
struct RemoteView: View {
    @ObservedObject var connectionManager: ConnectionManager
    @StateObject private var streamingService = iOSStreamingService()
    @StateObject private var inputService = iOSInputService()

    @State private var showKeyboard = false
    @State private var showTouchpad = false
    @State private var showToolbar = true
    @State private var toolbarTimer: Timer?
    @State private var isFullscreen = false
    @State private var orientation = UIDevice.current.orientation

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Remote display
                TouchableRemoteDisplayView(
                    streamingService: streamingService,
                    inputService: inputService
                )
                .edgesIgnoringSafeArea(.all)
                .onTapGesture {
                    withAnimation {
                        showToolbar.toggle()
                    }
                    resetToolbarTimer()
                }

                // Toolbar overlay
                if showToolbar && !isFullscreen {
                    VStack {
                        // Top toolbar
                        topToolbar
                            .transition(.move(edge: .top))

                        Spacer()

                        // Bottom controls
                        VStack(spacing: 12) {
                            // Keyboard or Touchpad
                            if showKeyboard {
                                VirtualKeyboard(inputService: inputService)
                                    .transition(.move(edge: .bottom))
                            }

                            if showTouchpad {
                                TouchpadView(inputService: inputService)
                                    .frame(height: 350)
                                    .transition(.move(edge: .bottom))
                            }

                            // Bottom toolbar
                            bottomToolbar
                        }
                        .transition(.move(edge: .bottom))
                    }
                }

                // Connection status overlay
                if !connectionManager.state.isConnected {
                    connectionStatusOverlay
                }
            }
        }
        .statusBarHidden(isFullscreen)
        .onAppear {
            setupServices()
            startToolbarTimer()
        }
        .onDisappear {
            toolbarTimer?.invalidate()
        }
        .onChange(of: UIDevice.current.orientation) { newOrientation in
            orientation = newOrientation
        }
    }

    // MARK: - Top Toolbar
    private var topToolbar: some View {
        HStack {
            // Back button
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left")
                    .font(.title2)
            }

            Spacer()

            // Device name
            VStack(spacing: 2) {
                Text(connectionManager.currentDevice?.name ?? "Remote")
                    .font(.headline)

                HStack(spacing: 4) {
                    Circle()
                        .fill(connectionManager.state.isConnected ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)

                    Text(connectionManager.state.displayName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // More options
            Menu {
                Button(action: { disconnect() }) {
                    Label("Disconnect", systemImage: "wifi.slash")
                }

                Button(action: { toggleFullscreen() }) {
                    Label(isFullscreen ? "Exit Fullscreen" : "Fullscreen", systemImage: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }

                Divider()

                Button(action: { requestKeyframe() }) {
                    Label("Refresh Display", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title2)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
    }

    // MARK: - Bottom Toolbar
    private var bottomToolbar: some View {
        HStack(spacing: 20) {
            // Keyboard toggle
            ToolbarIconButton(
                icon: "keyboard",
                isActive: showKeyboard
            ) {
                withAnimation {
                    showKeyboard.toggle()
                    if showKeyboard { showTouchpad = false }
                }
            }

            // Touchpad toggle
            ToolbarIconButton(
                icon: "hand.draw",
                isActive: showTouchpad
            ) {
                withAnimation {
                    showTouchpad.toggle()
                    if showTouchpad { showKeyboard = false }
                }
            }

            Divider()
                .frame(height: 30)

            // Quick actions
            ToolbarIconButton(icon: "escape") {
                inputService.sendEscape()
            }

            ToolbarIconButton(icon: "house") {
                inputService.sendKeyPress(keyCode: 0x37, modifiers: .command)  // Cmd+H
            }

            ToolbarIconButton(icon: "square.on.square") {
                inputService.sendKeyPress(keyCode: 0x30, modifiers: .command)  // Cmd+Tab
            }

            Divider()
                .frame(height: 30)

            // File transfer
            NavigationLink(destination: FileTransferView()) {
                Image(systemName: "folder")
                    .font(.title3)
            }
        }
        .padding()
        .background(.ultraThinMaterial)
        .cornerRadius(16)
        .padding()
    }

    // MARK: - Connection Status Overlay
    private var connectionStatusOverlay: some View {
        VStack(spacing: 16) {
            if connectionManager.state.isTransitioning {
                ProgressView()
                    .scaleEffect(1.5)
            } else {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 48))
                    .foregroundColor(.orange)
            }

            Text(connectionManager.state.displayName)
                .font(.headline)

            if let error = connectionManager.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            if connectionManager.state == .error || connectionManager.state == .disconnected {
                Button("Reconnect") {
                    connectionManager.reconnect()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .background(.ultraThinMaterial)
        .cornerRadius(20)
    }

    // MARK: - Setup Services
    private func setupServices() {
        // Connect streaming service
        if let networkService = connectionManager.networkService {
            inputService.setNetworkService(networkService)

            // Set up frame handler
            networkService.onDataReceived = { [weak streamingService] data in
                streamingService?.processEncodedData(data, isKeyframe: false)
            }
        }
    }

    // MARK: - Toolbar Timer
    private func startToolbarTimer() {
        toolbarTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { _ in
            withAnimation {
                showToolbar = false
            }
        }
    }

    private func resetToolbarTimer() {
        toolbarTimer?.invalidate()
        startToolbarTimer()
    }

    // MARK: - Actions
    private func disconnect() {
        connectionManager.disconnect()
        dismiss()
    }

    private func toggleFullscreen() {
        withAnimation {
            isFullscreen.toggle()
            showToolbar = !isFullscreen
        }
    }

    private func requestKeyframe() {
        // Send request for keyframe
    }
}

// MARK: - Toolbar Icon Button
struct ToolbarIconButton: View {
    let icon: String
    var isActive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(isActive ? .accentColor : .primary)
                .frame(width: 44, height: 44)
                .background(isActive ? Color.accentColor.opacity(0.2) : Color.clear)
                .cornerRadius(10)
        }
    }
}

#Preview {
    RemoteView(connectionManager: ConnectionManager.shared)
}
