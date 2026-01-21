import SwiftUI

struct MainView: View {
    @StateObject private var appState = AppState.shared
    @State private var showingSettings = false
    @State private var showingConnections = false
    @State private var showingPairAlert = false
    @State private var pendingPairRequest: LocalPairRequest?

    var body: some View {
        VStack(spacing: 0) {
            // Header
            headerView

            Divider()

            // Main Content
            ScrollView {
                VStack(spacing: 20) {
                    // Server Status Card
                    serverStatusCard

                    // Connection Info Card
                    connectionInfoCard

                    // Stats Card
                    statsCard

                    // Connected Clients
                    if !appState.networkService.connections.isEmpty {
                        connectedClientsCard
                    }
                }
                .padding()
            }

            Divider()

            // Footer with actions
            footerView
        }
        .frame(minWidth: 400, minHeight: 500)
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showingConnections) {
            ConnectionsView()
        }
        .alert("Pairing Request", isPresented: $showingPairAlert, presenting: pendingPairRequest) { request in
            Button("Accept") {
                acceptPairing(request)
            }
            Button("Reject", role: .cancel) {
                rejectPairing(request)
            }
        } message: { request in
            Text("\(request.deviceName) wants to connect.\n\nPIN: \(appState.authService.currentPin ?? "------")")
        }
        .onAppear {
            setupPairRequestHandler()
        }
    }

    // MARK: - Header View
    private var headerView: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("TakeMeGuy")
                    .font(.title2)
                    .fontWeight(.bold)

                Text("Remote Desktop Server")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            // Status indicator
            HStack(spacing: 8) {
                Circle()
                    .fill(appState.isServerRunning ? Color.green : Color.red)
                    .frame(width: 10, height: 10)

                Text(appState.isServerRunning ? "Running" : "Stopped")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.1))
            .cornerRadius(8)
        }
        .padding()
    }

    // MARK: - Server Status Card
    private var serverStatusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Server Status", systemImage: "server.rack")
                .font(.headline)

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Status")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(appState.isServerRunning ? "Online" : "Offline")
                        .font(.body)
                        .fontWeight(.medium)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("Port")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text("\(appState.serverPort)")
                        .font(.body)
                        .fontWeight(.medium)
                }
            }

            // Toggle button
            Button(action: toggleServer) {
                HStack {
                    Image(systemName: appState.isServerRunning ? "stop.fill" : "play.fill")
                    Text(appState.isServerRunning ? "Stop Server" : "Start Server")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(appState.isServerRunning ? .red : .green)
        }
        .padding()
        .background(Color.secondary.opacity(0.05))
        .cornerRadius(12)
    }

    // MARK: - Connection Info Card
    private var connectionInfoCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Connection Info", systemImage: "network")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                InfoRow(label: "Local IP", value: appState.localIPAddress ?? "Unknown")
                InfoRow(label: "Service Name", value: appState.serviceName)
                InfoRow(label: "Bonjour", value: appState.bonjourService.isPublishing ? "Published" : "Not Published")
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.05))
        .cornerRadius(12)
    }

    // MARK: - Stats Card
    private var statsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Statistics", systemImage: "chart.bar.fill")
                .font(.headline)

            HStack(spacing: 20) {
                StatItem(title: "FPS", value: String(format: "%.1f", appState.screenCaptureService.frameRate))
                StatItem(title: "Clients", value: "\(appState.networkService.connections.count)")
                StatItem(title: "Frames", value: "\(appState.streamingService.streamStats.framesEncoded)")
                StatItem(title: "Bitrate", value: "\(appState.streamingService.streamStats.currentBitrate / 1_000_000) Mbps")
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.05))
        .cornerRadius(12)
    }

    // MARK: - Connected Clients Card
    private var connectedClientsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Connected Clients", systemImage: "iphone.and.arrow.forward")
                    .font(.headline)

                Spacer()

                Button(action: { showingConnections = true }) {
                    Text("Manage")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }

            ForEach(Array(appState.networkService.connections.values), id: \.id) { connection in
                HStack {
                    Image(systemName: "iphone")
                        .foregroundColor(.blue)

                    VStack(alignment: .leading) {
                        Text(connection.remoteAddress ?? "Unknown")
                            .font(.body)
                        Text("Connected")
                            .font(.caption)
                            .foregroundColor(.green)
                    }

                    Spacer()

                    Button(action: { disconnectClient(connection.id) }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.red)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 4)
            }
        }
        .padding()
        .background(Color.secondary.opacity(0.05))
        .cornerRadius(12)
    }

    // MARK: - Footer View
    private var footerView: some View {
        HStack {
            Button(action: { showingSettings = true }) {
                Label("Settings", systemImage: "gear")
            }
            .buttonStyle(.borderless)

            Spacer()

            Button(action: { showingConnections = true }) {
                Label("Paired Devices", systemImage: "link")
            }
            .buttonStyle(.borderless)
        }
        .padding()
    }

    // MARK: - Actions
    private func toggleServer() {
        Task {
            if appState.isServerRunning {
                await appState.stopServer()
            } else {
                await appState.startServer()
            }
        }
    }

    private func disconnectClient(_ clientId: String) {
        appState.networkService.disconnectClient(clientId)
    }

    private func setupPairRequestHandler() {
        appState.authService.onPairRequest = { request in
            pendingPairRequest = request
            showingPairAlert = true
        }
    }

    private func acceptPairing(_ request: LocalPairRequest) {
        // Find the connection for this request
        // In a real implementation, you'd track the connection with the request
        if let clientConnection = appState.networkService.connections.values.first {
            appState.authService.acceptPairing(for: request, connection: clientConnection.nwConnection)
        }
        pendingPairRequest = nil
    }

    private func rejectPairing(_ request: LocalPairRequest) {
        if let clientConnection = appState.networkService.connections.values.first {
            appState.authService.rejectPairing(for: request, connection: clientConnection.nwConnection)
        }
        pendingPairRequest = nil
    }
}

// MARK: - Supporting Views
struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .fontWeight(.medium)
        }
    }
}

struct StatItem: View {
    let title: String
    let value: String

    var body: some View {
        VStack {
            Text(value)
                .font(.title2)
                .fontWeight(.bold)
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - App State (Singleton)
@MainActor
class AppState: ObservableObject {
    static let shared = AppState()

    @Published var isServerRunning = false
    @Published var serverPort: UInt16 = 9876
    @Published var localIPAddress: String?
    @Published var serviceName: String = "TakeMeGuy-\(Host.current().localizedName ?? "Mac")"

    let screenCaptureService = ScreenCaptureService()
    let inputService = InputService()
    let streamingService = StreamingService()
    let networkService = NetworkService()
    let bonjourService = BonjourService()
    let fileTransferService = FileTransferService()
    let authService = AuthService()

    private init() {
        localIPAddress = networkService.getLocalIPAddress()
        setupMessageHandlers()
    }

    func startServer() async {
        do {
            // Check permissions
            guard await screenCaptureService.checkPermission() else {
                print("Screen capture permission denied")
                return
            }

            guard inputService.checkAccessibilityPermission() else {
                print("Accessibility permission denied")
                return
            }

            // Start network listener
            try networkService.startListening(port: serverPort)

            // Start Bonjour publishing
            let txtRecord = BonjourService.getDeviceInfo()
            try bonjourService.startPublishing(name: serviceName, port: serverPort, txtRecord: txtRecord)

            // Start screen capture
            try await screenCaptureService.startCapture { [weak self] sampleBuffer in
                self?.streamingService.encodeFrame(sampleBuffer)
            }

            // Start streaming
            try streamingService.startStreaming(config: .default)

            // Set up frame handler
            streamingService.setFrameHandler { [weak self] encodedFrame in
                self?.broadcastFrame(encodedFrame)
            }

            // Enable input service
            _ = inputService.enable()

            isServerRunning = true
        } catch {
            print("Failed to start server: \(error)")
        }
    }

    func stopServer() async {
        await screenCaptureService.stopCapture()
        streamingService.stopStreaming()
        networkService.stopListening()
        bonjourService.stopPublishing()
        inputService.disable()

        isServerRunning = false
    }

    private func setupMessageHandlers() {
        networkService.onMessageReceived = { [weak self] message, connection in
            self?.handleMessage(message, from: connection)
        }
    }

    private func handleMessage(_ message: ProtocolMessage, from connection: ClientConnection) {
        switch message.type {
        case .pairRequest:
            if let request = try? message.decode(PairRequest.self) {
                // Note: This uses the protocol's PairRequest, convert to LocalPairRequest for UI
                let localRequest = LocalPairRequest(
                    deviceId: request.deviceId,
                    deviceName: request.deviceName,
                    deviceType: request.deviceType,
                    publicKey: request.publicKey
                )
                authService.handlePairRequest(localRequest, from: connection.nwConnection)
            }
        case .mouseMove:
            if let event = try? message.decode(MouseMoveEvent.self) {
                let point = CGPoint(x: event.x, y: event.y)
                inputService.moveMouse(to: point)
            }
        case .mouseClick:
            if let event = try? message.decode(MouseClickEvent.self) {
                let point = CGPoint(x: event.x, y: event.y)
                let button: CGMouseButton = event.button == .right ? .right : .left
                inputService.click(at: point, button: button, clickCount: event.clickCount)
            }
        case .mouseScroll:
            if let event = try? message.decode(MouseScrollEvent.self) {
                inputService.scroll(deltaX: event.deltaX, deltaY: event.deltaY)
            }
        case .keyPress:
            if let event = try? message.decode(KeyEvent.self) {
                let modifiers = event.modifiers.toCGEventFlags
                inputService.keyPress(keyCode: event.keyCode, modifiers: modifiers)
            }
        case .fileList:
            if let request = try? message.decode(FileListRequest.self) {
                fileTransferService.handleFileListRequest(request, clientId: connection.id)
            }
        case .fileTransfer:
            if let request = try? message.decode(FileTransferRequest.self) {
                fileTransferService.startDownload(request: request, clientId: connection.id)
            }
        case .disconnect:
            networkService.disconnectClient(connection.id)
        default:
            break
        }
    }

    private func broadcastFrame(_ frame: EncodedFrame) {
        networkService.broadcastData(frame.data)
    }
}

// Extension to make PairRequest work
extension AuthService {
    typealias PairRequest = TakeMeGuyMac.PairRequest
}

#Preview {
    MainView()
}
