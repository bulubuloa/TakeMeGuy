import Foundation

// MARK: - Message Type Enum
enum MessageType: String, Codable {
    case pairRequest
    case pairResponse
    case offer          // WebRTC SDP offer
    case answer         // WebRTC SDP answer
    case iceCandidate   // WebRTC ICE candidate
    case mouseMove
    case mouseClick
    case mouseScroll
    case keyPress
    case keyRelease
    case fileList
    case fileListResponse
    case fileTransfer
    case fileTransferResponse
    case fileData
    case fileDataAck
    case disconnect
    case ping
    case pong
    case error
}

// MARK: - Base Protocol Message
struct ProtocolMessage: Codable {
    let type: MessageType
    let timestamp: Date
    let payload: Data?

    init(type: MessageType, payload: Data? = nil) {
        self.type = type
        self.timestamp = Date()
        self.payload = payload
    }

    init(type: MessageType, encodable: Encodable) throws {
        self.type = type
        self.timestamp = Date()
        self.payload = try JSONEncoder().encode(AnyEncodable(encodable))
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        guard let payload = payload else {
            throw ProtocolError.noPayload
        }
        return try JSONDecoder().decode(type, from: payload)
    }
}

// MARK: - Pair Request/Response
struct PairRequest: Codable {
    let deviceId: String
    let deviceName: String
    let deviceType: DeviceType
    let publicKey: Data?
}

struct PairResponse: Codable {
    let accepted: Bool
    let pin: String?
    let sessionToken: String?
    let errorMessage: String?
}

// MARK: - WebRTC Signaling
struct SDPMessage: Codable {
    let sdp: String
    let type: SDPType

    enum SDPType: String, Codable {
        case offer
        case answer
    }
}

struct ICECandidateMessage: Codable {
    let candidate: String
    let sdpMid: String?
    let sdpMLineIndex: Int32
}

// MARK: - Device Types
enum DeviceType: String, Codable {
    case mac
    case iPhone
    case iPad
}

// MARK: - Connection Info
struct ConnectionInfo: Codable {
    let deviceId: String
    let deviceName: String
    let deviceType: DeviceType
    let ipAddress: String
    let port: Int
    let isLocal: Bool
    let lastConnected: Date?
}

// MARK: - Stream Configuration
struct StreamConfiguration: Codable {
    var width: Int
    var height: Int
    var frameRate: Int
    var bitrate: Int
    var quality: StreamQuality

    enum StreamQuality: String, Codable {
        case low
        case medium
        case high
        case auto
    }

    static let `default` = StreamConfiguration(
        width: 1920,
        height: 1080,
        frameRate: 30,
        bitrate: 5_000_000,
        quality: .auto
    )

    static let lowBandwidth = StreamConfiguration(
        width: 1280,
        height: 720,
        frameRate: 24,
        bitrate: 2_000_000,
        quality: .low
    )
}

// MARK: - Error Types
enum ProtocolError: Error, LocalizedError {
    case noPayload
    case invalidMessage
    case encodingFailed
    case decodingFailed
    case connectionFailed(String)
    case authenticationFailed
    case timeout
    case disconnected

    var errorDescription: String? {
        switch self {
        case .noPayload:
            return "Message has no payload"
        case .invalidMessage:
            return "Invalid message format"
        case .encodingFailed:
            return "Failed to encode message"
        case .decodingFailed:
            return "Failed to decode message"
        case .connectionFailed(let reason):
            return "Connection failed: \(reason)"
        case .authenticationFailed:
            return "Authentication failed"
        case .timeout:
            return "Connection timed out"
        case .disconnected:
            return "Connection was disconnected"
        }
    }
}

// MARK: - Error Message
struct ErrorMessage: Codable {
    let code: Int
    let message: String
    let recoverable: Bool
}

// MARK: - Helper for encoding any Encodable
private struct AnyEncodable: Encodable {
    private let _encode: (Encoder) throws -> Void

    init(_ wrapped: Encodable) {
        _encode = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try _encode(encoder)
    }
}

// MARK: - Message Serialization
extension ProtocolMessage {
    func toData() throws -> Data {
        return try JSONEncoder().encode(self)
    }

    static func from(data: Data) throws -> ProtocolMessage {
        return try JSONDecoder().decode(ProtocolMessage.self, from: data)
    }
}
