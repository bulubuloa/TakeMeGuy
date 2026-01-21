import Foundation
import Network

// MARK: - Connection Model
class Connection: ObservableObject, Identifiable {
    let id: String
    let deviceId: String
    @Published var deviceName: String
    @Published var deviceType: DeviceType
    @Published var ipAddress: String
    @Published var port: Int
    @Published var state: ConnectionState
    @Published var isAuthenticated: Bool
    @Published var lastActivity: Date
    @Published var streamConfig: StreamConfig?
    @Published var stats: ConnectionStats

    init(
        deviceId: String,
        deviceName: String,
        deviceType: DeviceType,
        ipAddress: String,
        port: Int
    ) {
        self.id = UUID().uuidString
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.deviceType = deviceType
        self.ipAddress = ipAddress
        self.port = port
        self.state = .disconnected
        self.isAuthenticated = false
        self.lastActivity = Date()
        self.stats = ConnectionStats()
    }
}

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
}

// MARK: - Connection Stats
struct ConnectionStats {
    var bytesSent: Int64 = 0
    var bytesReceived: Int64 = 0
    var framesSent: Int64 = 0
    var framesDropped: Int64 = 0
    var averageLatency: Double = 0
    var currentBitrate: Int = 0
    var connectionUptime: TimeInterval = 0
    var lastMeasurement: Date = Date()

    var formattedBytesSent: String { bytesSent.humanReadableSize }
    var formattedBytesReceived: String { bytesReceived.humanReadableSize }
    var formattedLatency: String { String(format: "%.1f ms", averageLatency) }
    var formattedBitrate: String { "\(currentBitrate / 1_000_000) Mbps" }

    mutating func reset() {
        bytesSent = 0
        bytesReceived = 0
        framesSent = 0
        framesDropped = 0
        averageLatency = 0
        currentBitrate = 0
        connectionUptime = 0
        lastMeasurement = Date()
    }
}

// MARK: - Paired Device (for persistent storage)
struct PairedDevice: Codable, Identifiable {
    let id: String
    let deviceId: String
    var deviceName: String
    var deviceType: DeviceType
    var lastKnownIP: String?
    var lastKnownPort: Int?
    var lastConnected: Date?
    var pairingDate: Date
    var sessionToken: String?
    var autoConnect: Bool
    var trustedUntil: Date?

    init(from connection: Connection, sessionToken: String? = nil) {
        self.id = UUID().uuidString
        self.deviceId = connection.deviceId
        self.deviceName = connection.deviceName
        self.deviceType = connection.deviceType
        self.lastKnownIP = connection.ipAddress
        self.lastKnownPort = connection.port
        self.lastConnected = Date()
        self.pairingDate = Date()
        self.sessionToken = sessionToken
        self.autoConnect = false
        self.trustedUntil = nil
    }

    var isSessionValid: Bool {
        guard sessionToken != nil else { return false }
        if let trustedUntil = trustedUntil {
            return Date() < trustedUntil
        }
        return true
    }
}

// MARK: - Connection Request
struct ConnectionRequest {
    let deviceId: String
    let deviceName: String
    let deviceType: DeviceType
    let endpoint: NWEndpoint
    let timestamp: Date

    init(deviceId: String, deviceName: String, deviceType: DeviceType, endpoint: NWEndpoint) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.deviceType = deviceType
        self.endpoint = endpoint
        self.timestamp = Date()
    }
}

// MARK: - Connection Error
enum ConnectionError: Error, LocalizedError {
    case connectionFailed(String)
    case authenticationFailed
    case timeout
    case invalidEndpoint
    case alreadyConnected
    case notConnected
    case streamingError(String)
    case permissionDenied
    case networkUnavailable

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let reason):
            return "Connection failed: \(reason)"
        case .authenticationFailed:
            return "Authentication failed"
        case .timeout:
            return "Connection timed out"
        case .invalidEndpoint:
            return "Invalid endpoint"
        case .alreadyConnected:
            return "Already connected to this device"
        case .notConnected:
            return "Not connected"
        case .streamingError(let reason):
            return "Streaming error: \(reason)"
        case .permissionDenied:
            return "Permission denied"
        case .networkUnavailable:
            return "Network unavailable"
        }
    }
}

// MARK: - Connection Manager Delegate
protocol ConnectionDelegate: AnyObject {
    func connectionDidConnect(_ connection: Connection)
    func connectionDidDisconnect(_ connection: Connection, error: Error?)
    func connectionDidReceiveMessage(_ connection: Connection, message: ProtocolMessage)
    func connectionDidUpdateStats(_ connection: Connection, stats: ConnectionStats)
}

// Note: humanReadableSize extension is defined in FileTransferProtocol.swift
