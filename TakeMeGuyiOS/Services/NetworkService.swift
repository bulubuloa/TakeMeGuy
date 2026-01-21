import Foundation
import Network
import Combine

// MARK: - iOS Network Service
class iOSNetworkService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var connectionState: NWConnection.State = .setup
    @Published private(set) var isConnected = false
    @Published private(set) var lastError: NetworkError?
    @Published private(set) var stats = NetworkStats()

    // MARK: - Private Properties
    private var connection: NWConnection?
    private let connectionQueue = DispatchQueue(label: "com.takemeguy.ios.network", qos: .userInteractive)
    private var receiveBuffer = Data()
    private var messageHandlers: [MessageType: (ProtocolMessage) -> Void] = [:]
    private var reconnectAttempts = 0
    private let maxReconnectAttempts = 5

    // Callbacks
    var onConnected: (() -> Void)?
    var onDisconnected: ((Error?) -> Void)?
    var onMessageReceived: ((ProtocolMessage) -> Void)?
    var onDataReceived: ((Data) -> Void)?

    // MARK: - Initialization
    init() {}

    deinit {
        disconnect()
    }

    // MARK: - Connect
    func connect(to endpoint: NWEndpoint, useTLS: Bool = false) async throws {
        guard connection == nil else {
            throw NetworkError.alreadyConnected
        }

        let parameters: NWParameters
        if useTLS {
            parameters = createTLSParameters()
        } else {
            parameters = NWParameters.tcp
        }

        parameters.includePeerToPeer = true

        // Configure TCP options
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.enableKeepalive = true
        tcpOptions.keepaliveIdle = 30
        tcpOptions.keepaliveInterval = 10
        tcpOptions.keepaliveCount = 3
        tcpOptions.noDelay = true  // Disable Nagle's algorithm for lower latency
        parameters.defaultProtocolStack.transportProtocol = tcpOptions

        connection = NWConnection(to: endpoint, using: parameters)

        connection?.stateUpdateHandler = { [weak self] state in
            self?.handleConnectionState(state)
        }

        connection?.start(queue: connectionQueue)

        // Wait for connection
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false

            connectionQueue.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard !resumed else { return }
                resumed = true
                self?.disconnect()
                continuation.resume(throwing: NetworkError.timeout)
            }

            // Store continuation to resume when connected
            let stateHandler = connection?.stateUpdateHandler
            connection?.stateUpdateHandler = { [weak self] state in
                stateHandler?(state)

                if !resumed {
                    switch state {
                    case .ready:
                        resumed = true
                        continuation.resume()
                    case .failed(let error):
                        resumed = true
                        continuation.resume(throwing: NetworkError.connectionFailed(error.localizedDescription))
                    case .cancelled:
                        resumed = true
                        continuation.resume(throwing: NetworkError.cancelled)
                    default:
                        break
                    }
                }
            }
        }

        // Start receiving data
        receiveData()
    }

    // MARK: - Connect by Host/Port
    func connect(host: String, port: UInt16) async throws {
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
        try await connect(to: endpoint)
    }

    // MARK: - Disconnect
    func disconnect() {
        connection?.cancel()
        connection = nil
        isConnected = false
        receiveBuffer.removeAll()
        reconnectAttempts = 0
    }

    // MARK: - TLS Configuration
    private func createTLSParameters() -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)

        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        return parameters
    }

    // MARK: - Handle Connection State
    private func handleConnectionState(_ state: NWConnection.State) {
        DispatchQueue.main.async { [weak self] in
            self?.connectionState = state

            switch state {
            case .ready:
                self?.isConnected = true
                self?.reconnectAttempts = 0
                self?.onConnected?()
            case .failed(let error):
                self?.isConnected = false
                self?.lastError = .connectionFailed(error.localizedDescription)
                self?.onDisconnected?(error)
                self?.handleDisconnection()
            case .cancelled:
                self?.isConnected = false
                self?.onDisconnected?(nil)
            default:
                break
            }
        }
    }

    // MARK: - Handle Disconnection
    private func handleDisconnection() {
        // Attempt to reconnect if appropriate
        if reconnectAttempts < maxReconnectAttempts {
            reconnectAttempts += 1
            // Reconnection logic would go here
        }
    }

    // MARK: - Send Message
    func send(_ message: ProtocolMessage) {
        guard let connection = connection, isConnected else {
            lastError = .notConnected
            return
        }

        do {
            let data = try message.toData()
            sendRaw(data)
        } catch {
            lastError = .sendFailed(error.localizedDescription)
        }
    }

    func sendRaw(_ data: Data) {
        guard let connection = connection, isConnected else {
            lastError = .notConnected
            return
        }

        // Add length prefix (4 bytes, big endian)
        var length = UInt32(data.count).bigEndian
        var framedData = Data(bytes: &length, count: 4)
        framedData.append(data)

        connection.send(content: framedData, completion: .contentProcessed { [weak self] error in
            if let error = error {
                self?.lastError = .sendFailed(error.localizedDescription)
            } else {
                self?.stats.bytesSent += Int64(framedData.count)
            }
        })
    }

    // MARK: - Receive Data
    private func receiveData() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            if let data = content {
                self?.receiveBuffer.append(data)
                self?.stats.bytesReceived += Int64(data.count)
                self?.processReceiveBuffer()
            }

            if let error = error {
                self?.lastError = .receiveFailed(error.localizedDescription)
                return
            }

            if isComplete {
                self?.handleDisconnection()
            } else {
                // Continue receiving
                self?.receiveData()
            }
        }
    }

    private func processReceiveBuffer() {
        // Process framed messages (4-byte length prefix)
        while receiveBuffer.count >= 4 {
            let length = receiveBuffer.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
            let totalLength = Int(length) + 4

            guard receiveBuffer.count >= totalLength else { break }

            let messageData = receiveBuffer.subdata(in: 4..<totalLength)
            receiveBuffer.removeSubrange(0..<totalLength)

            // Try to parse as protocol message
            do {
                let message = try ProtocolMessage.from(data: messageData)

                // Call specific handler if registered
                if let handler = messageHandlers[message.type] {
                    DispatchQueue.main.async {
                        handler(message)
                    }
                }

                // Call general callback
                DispatchQueue.main.async { [weak self] in
                    self?.onMessageReceived?(message)
                }
            } catch {
                // If not a protocol message, treat as raw data (video frames)
                DispatchQueue.main.async { [weak self] in
                    self?.onDataReceived?(messageData)
                }
            }
        }
    }

    // MARK: - Register Message Handler
    func registerHandler(for messageType: MessageType, handler: @escaping (ProtocolMessage) -> Void) {
        messageHandlers[messageType] = handler
    }

    // MARK: - Unregister Message Handler
    func unregisterHandler(for messageType: MessageType) {
        messageHandlers.removeValue(forKey: messageType)
    }

    // MARK: - Ping
    func sendPing() {
        let message = ProtocolMessage(type: .ping)
        send(message)
    }
}

// MARK: - Network Stats
struct NetworkStats {
    var bytesSent: Int64 = 0
    var bytesReceived: Int64 = 0
    var latency: Double = 0
    var packetsDropped: Int = 0

    mutating func reset() {
        bytesSent = 0
        bytesReceived = 0
        latency = 0
        packetsDropped = 0
    }
}

// MARK: - Network Error
enum NetworkError: Error, LocalizedError {
    case alreadyConnected
    case connectionFailed(String)
    case notConnected
    case sendFailed(String)
    case receiveFailed(String)
    case timeout
    case cancelled

    var errorDescription: String? {
        switch self {
        case .alreadyConnected:
            return "Already connected"
        case .connectionFailed(let reason):
            return "Connection failed: \(reason)"
        case .notConnected:
            return "Not connected"
        case .sendFailed(let reason):
            return "Send failed: \(reason)"
        case .receiveFailed(let reason):
            return "Receive failed: \(reason)"
        case .timeout:
            return "Connection timed out"
        case .cancelled:
            return "Connection cancelled"
        }
    }
}
