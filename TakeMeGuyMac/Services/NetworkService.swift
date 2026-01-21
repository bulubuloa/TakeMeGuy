import Foundation
import Network
import Combine

// MARK: - Network Service
class NetworkService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isListening = false
    @Published private(set) var connections: [String: ClientConnection] = [:]
    @Published private(set) var serverPort: UInt16 = 0
    @Published private(set) var lastError: NetworkError?

    // MARK: - Private Properties
    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.takemeguy.listener")
    private let connectionQueue = DispatchQueue(label: "com.takemeguy.connection")
    private var messageHandlers: [MessageType: (ProtocolMessage, ClientConnection) -> Void] = [:]

    // Callbacks
    var onClientConnected: ((ClientConnection) -> Void)?
    var onClientDisconnected: ((ClientConnection, Error?) -> Void)?
    var onMessageReceived: ((ProtocolMessage, ClientConnection) -> Void)?

    // MARK: - Constants
    static let defaultPort: UInt16 = 9876
    static let serviceName = "TakeMeGuy Remote Desktop"

    // MARK: - Initialization
    init() {}

    deinit {
        stopListening()
    }

    // MARK: - Start Listening
    func startListening(port: UInt16 = defaultPort, useTLS: Bool = true) throws {
        guard !isListening else { return }

        let parameters: NWParameters
        if useTLS {
            parameters = createTLSParameters()
        } else {
            parameters = NWParameters.tcp
        }

        parameters.includePeerToPeer = true

        // Allow local network
        let options = NWProtocolTCP.Options()
        options.enableKeepalive = true
        options.keepaliveIdle = 30
        options.keepaliveInterval = 10
        options.keepaliveCount = 3
        parameters.defaultProtocolStack.transportProtocol = options

        do {
            listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            throw NetworkError.listenerCreationFailed(error.localizedDescription)
        }

        listener?.stateUpdateHandler = { [weak self] state in
            self?.handleListenerState(state)
        }

        listener?.newConnectionHandler = { [weak self] connection in
            self?.handleNewConnection(connection)
        }

        listener?.start(queue: listenerQueue)
        serverPort = port
    }

    func stopListening() {
        listener?.cancel()
        listener = nil
        isListening = false

        // Disconnect all clients
        for (_, connection) in connections {
            connection.disconnect()
        }
        connections.removeAll()
    }

    // MARK: - TLS Configuration
    private func createTLSParameters() -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()

        // Configure TLS (in production, use proper certificates)
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)

        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        return parameters
    }

    // MARK: - Listener State Handler
    private func handleListenerState(_ state: NWListener.State) {
        DispatchQueue.main.async { [weak self] in
            switch state {
            case .ready:
                self?.isListening = true
                if let port = self?.listener?.port?.rawValue {
                    self?.serverPort = port
                }
            case .failed(let error):
                self?.isListening = false
                self?.lastError = .listenerFailed(error.localizedDescription)
            case .cancelled:
                self?.isListening = false
            default:
                break
            }
        }
    }

    // MARK: - New Connection Handler
    private func handleNewConnection(_ nwConnection: NWConnection) {
        let connection = ClientConnection(connection: nwConnection)

        connection.onStateChanged = { [weak self] state in
            self?.handleConnectionState(connection, state: state)
        }

        connection.onMessageReceived = { [weak self] message in
            self?.handleMessage(message, from: connection)
        }

        connection.start(queue: connectionQueue)
    }

    private func handleConnectionState(_ connection: ClientConnection, state: NWConnection.State) {
        DispatchQueue.main.async { [weak self] in
            switch state {
            case .ready:
                self?.connections[connection.id] = connection
                self?.onClientConnected?(connection)
            case .failed(let error):
                self?.connections.removeValue(forKey: connection.id)
                self?.onClientDisconnected?(connection, error)
            case .cancelled:
                self?.connections.removeValue(forKey: connection.id)
                self?.onClientDisconnected?(connection, nil)
            default:
                break
            }
        }
    }

    // MARK: - Message Handling
    private func handleMessage(_ message: ProtocolMessage, from connection: ClientConnection) {
        DispatchQueue.main.async { [weak self] in
            // Check for specific handler
            if let handler = self?.messageHandlers[message.type] {
                handler(message, connection)
            }

            // Notify general callback
            self?.onMessageReceived?(message, connection)
        }
    }

    func registerHandler(for messageType: MessageType, handler: @escaping (ProtocolMessage, ClientConnection) -> Void) {
        messageHandlers[messageType] = handler
    }

    // MARK: - Send Message
    func send(_ message: ProtocolMessage, to connectionId: String) {
        guard let connection = connections[connectionId] else { return }
        connection.send(message)
    }

    func broadcast(_ message: ProtocolMessage) {
        for (_, connection) in connections {
            connection.send(message)
        }
    }

    func sendData(_ data: Data, to connectionId: String) {
        guard let connection = connections[connectionId] else { return }
        connection.sendRaw(data)
    }

    func broadcastData(_ data: Data) {
        for (_, connection) in connections {
            connection.sendRaw(data)
        }
    }

    // MARK: - Disconnect Client
    func disconnectClient(_ connectionId: String) {
        guard let connection = connections[connectionId] else { return }
        connection.disconnect()
        connections.removeValue(forKey: connectionId)
    }

    // MARK: - Get Local IP
    func getLocalIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?

        guard getifaddrs(&ifaddr) == 0 else { return nil }
        defer { freeifaddrs(ifaddr) }

        var ptr = ifaddr
        while ptr != nil {
            defer { ptr = ptr?.pointee.ifa_next }

            let interface = ptr!.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family

            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" {  // WiFi interface
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                               &hostname, socklen_t(hostname.count),
                               nil, socklen_t(0), NI_NUMERICHOST)
                    address = String(cString: hostname)
                }
            }
        }

        return address
    }
}

// MARK: - Client Connection
class ClientConnection: Identifiable {
    let id: String
    private let connection: NWConnection
    private var receiveBuffer = Data()

    var onStateChanged: ((NWConnection.State) -> Void)?
    var onMessageReceived: ((ProtocolMessage) -> Void)?

    var isConnected: Bool {
        connection.state == .ready
    }

    var endpoint: NWEndpoint {
        connection.endpoint
    }

    var remoteAddress: String? {
        switch connection.endpoint {
        case .hostPort(let host, _):
            return "\(host)"
        default:
            return nil
        }
    }

    var nwConnection: NWConnection {
        connection
    }

    init(connection: NWConnection) {
        self.id = UUID().uuidString
        self.connection = connection
    }

    func start(queue: DispatchQueue) {
        connection.stateUpdateHandler = { [weak self] state in
            self?.onStateChanged?(state)
        }

        connection.start(queue: queue)
        receiveData()
    }

    func disconnect() {
        connection.cancel()
    }

    // MARK: - Send
    func send(_ message: ProtocolMessage) {
        do {
            let data = try message.toData()
            sendRaw(data)
        } catch {
            print("Failed to encode message: \(error)")
        }
    }

    func sendRaw(_ data: Data) {
        // Add length prefix (4 bytes)
        var length = UInt32(data.count).bigEndian
        var framedData = Data(bytes: &length, count: 4)
        framedData.append(data)

        connection.send(content: framedData, completion: .contentProcessed { error in
            if let error = error {
                print("Send error: \(error)")
            }
        })
    }

    // MARK: - Receive
    private func receiveData() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            if let data = content {
                self?.receiveBuffer.append(data)
                self?.processReceiveBuffer()
            }

            if let error = error {
                print("Receive error: \(error)")
                return
            }

            if isComplete {
                self?.disconnect()
            } else {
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

            do {
                let message = try ProtocolMessage.from(data: messageData)
                onMessageReceived?(message)
            } catch {
                print("Failed to decode message: \(error)")
            }
        }
    }
}

// MARK: - Network Error
enum NetworkError: Error, LocalizedError {
    case listenerCreationFailed(String)
    case listenerFailed(String)
    case connectionFailed(String)
    case sendFailed(String)
    case notConnected

    var errorDescription: String? {
        switch self {
        case .listenerCreationFailed(let reason):
            return "Failed to create listener: \(reason)"
        case .listenerFailed(let reason):
            return "Listener failed: \(reason)"
        case .connectionFailed(let reason):
            return "Connection failed: \(reason)"
        case .sendFailed(let reason):
            return "Send failed: \(reason)"
        case .notConnected:
            return "Not connected"
        }
    }
}
