import Foundation
import UIKit
import Combine

// MARK: - Connection State
enum ConnectionState: String, CaseIterable {
    case disconnected
    case connecting
    case authenticating
    case connected
    case streaming
    case reconnecting
    case error

    var displayName: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting..."
        case .authenticating: return "Authenticating..."
        case .connected: return "Connected"
        case .streaming: return "Streaming"
        case .reconnecting: return "Reconnecting..."
        case .error: return "Error"
        }
    }

    var icon: String {
        switch self {
        case .disconnected: return "circle"
        case .connecting, .authenticating, .reconnecting: return "circle.dashed"
        case .connected, .streaming: return "circle.fill"
        case .error: return "exclamationmark.circle.fill"
        }
    }

    var color: String {
        switch self {
        case .disconnected: return "gray"
        case .connecting, .authenticating, .reconnecting: return "orange"
        case .connected, .streaming: return "green"
        case .error: return "red"
        }
    }

    var isConnected: Bool {
        switch self {
        case .connected, .streaming:
            return true
        default:
            return false
        }
    }

    var isTransitioning: Bool {
        switch self {
        case .connecting, .authenticating, .reconnecting:
            return true
        default:
            return false
        }
    }
}

// MARK: - Connection Manager
class ConnectionManager: ObservableObject {
    static let shared = ConnectionManager()

    @Published var state: ConnectionState = .disconnected
    @Published var currentDevice: RemoteDevice?
    @Published var errorMessage: String?
    @Published var connectionStats: ConnectionStats = ConnectionStats()

    // Services
    var networkService: iOSNetworkService?
    var streamingService: iOSStreamingService?
    var inputService: iOSInputService?

    // Reconnection
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 5
    private var reconnectTimer: Timer?

    private init() {}

    // MARK: - Connect
    func connect(to device: RemoteDevice) async throws {
        guard state == .disconnected || state == .error else { return }

        currentDevice = device
        state = .connecting
        errorMessage = nil

        do {
            // Initialize network service
            networkService = iOSNetworkService()

            // Connect to device
            try await networkService?.connect(to: device.endpoint)

            // Authenticate if needed
            state = .authenticating

            // Get session token if available
            let sessionToken = DeviceManager.shared.getSessionToken(for: device.deviceId)

            let authenticated = try await authenticate(with: device, sessionToken: sessionToken)

            if authenticated {
                state = .connected

                // Initialize streaming service
                streamingService = iOSStreamingService()
                streamingService?.setFrameHandler { [weak self] frame in
                    self?.handleFrame(frame)
                }

                // Initialize input service
                inputService = iOSInputService()
                inputService?.setNetworkService(networkService!)

                // Update device state
                device.connectionState = .connected

                // Start streaming
                state = .streaming

            } else {
                throw ConnectionError.authenticationFailed
            }
        } catch {
            state = .error
            errorMessage = error.localizedDescription
            throw error
        }
    }

    // MARK: - Disconnect
    func disconnect() {
        reconnectTimer?.invalidate()
        reconnectTimer = nil
        reconnectAttempts = 0

        streamingService?.stopDecoding()
        networkService?.disconnect()

        streamingService = nil
        networkService = nil
        inputService = nil

        if let device = currentDevice {
            device.connectionState = .disconnected
        }
        currentDevice = nil

        state = .disconnected
        errorMessage = nil
    }

    // MARK: - Reconnect
    func reconnect() {
        guard let device = currentDevice else { return }

        if reconnectAttempts >= maxReconnectAttempts {
            state = .error
            errorMessage = "Failed to reconnect after \(maxReconnectAttempts) attempts"
            return
        }

        state = .reconnecting
        reconnectAttempts += 1

        Task {
            do {
                try await connect(to: device)
                reconnectAttempts = 0
            } catch {
                // Schedule another attempt
                let delay = min(pow(2.0, Double(reconnectAttempts)), 30.0)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.reconnect()
                }
            }
        }
    }

    // MARK: - Authentication
    private func authenticate(with device: RemoteDevice, sessionToken: String?) async throws -> Bool {
        guard let networkService = networkService else { return false }

        // If we have a session token, try to use it
        if let token = sessionToken {
            let request = PairRequest(
                deviceId: UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString,
                deviceName: UIDevice.current.name,
                deviceType: UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone,
                publicKey: nil
            )

            // Send auth request with token
            // Implementation depends on your protocol
            return true
        }

        // No token, need to pair
        return false
    }

    // MARK: - Handle Frame
    private func handleFrame(_ frame: DecodedFrame) {
        // Frame is handled by the streaming service and displayed in RemoteDisplayView
        connectionStats.framesReceived += 1
    }

    // MARK: - Handle Disconnection
    func handleUnexpectedDisconnection() {
        if state == .streaming || state == .connected {
            reconnect()
        }
    }
}

// MARK: - Connection Stats
struct ConnectionStats {
    var bytesReceived: Int64 = 0
    var bytesSent: Int64 = 0
    var framesReceived: Int64 = 0
    var framesDropped: Int64 = 0
    var averageLatency: Double = 0
    var currentFPS: Double = 0
    var connectionUptime: TimeInterval = 0

    mutating func reset() {
        bytesReceived = 0
        bytesSent = 0
        framesReceived = 0
        framesDropped = 0
        averageLatency = 0
        currentFPS = 0
        connectionUptime = 0
    }
}

// MARK: - Connection Error
enum ConnectionError: Error, LocalizedError {
    case connectionFailed(String)
    case authenticationFailed
    case pairingRequired
    case timeout
    case invalidEndpoint
    case streamingFailed(String)
    case networkUnavailable

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let reason):
            return "Connection failed: \(reason)"
        case .authenticationFailed:
            return "Authentication failed"
        case .pairingRequired:
            return "Pairing required"
        case .timeout:
            return "Connection timed out"
        case .invalidEndpoint:
            return "Invalid server address"
        case .streamingFailed(let reason):
            return "Streaming failed: \(reason)"
        case .networkUnavailable:
            return "Network unavailable"
        }
    }
}

// Note: DecodedFrame is defined in StreamingService.swift

import CoreMedia
