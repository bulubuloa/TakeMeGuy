import Foundation
import Security
import CryptoKit
import Network

// MARK: - Auth Service
class AuthService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var pairedDevices: [PairedDevice] = []
    @Published private(set) var pendingPairRequests: [LocalPairRequest] = []
    @Published private(set) var currentPin: String?
    @Published private(set) var lastError: AuthError?

    // MARK: - Private Properties
    private let keychainService = "com.takemeguy.auth"
    private let pairedDevicesKey = "paired_devices"
    private var pinExpirationTimer: Timer?
    private let pinValidDuration: TimeInterval = 300  // 5 minutes

    // Callbacks
    var onPairRequest: ((LocalPairRequest) -> Void)?
    var onPairCompleted: ((PairedDevice) -> Void)?

    // MARK: - Initialization
    init() {
        loadPairedDevices()
    }

    // MARK: - PIN Generation
    func generatePin() -> String {
        let pin = String(format: "%06d", Int.random(in: 0...999999))
        currentPin = pin

        // Set expiration timer
        pinExpirationTimer?.invalidate()
        pinExpirationTimer = Timer.scheduledTimer(withTimeInterval: pinValidDuration, repeats: false) { [weak self] _ in
            self?.currentPin = nil
        }

        return pin
    }

    func clearPin() {
        currentPin = nil
        pinExpirationTimer?.invalidate()
        pinExpirationTimer = nil
    }

    // MARK: - Validate PIN
    func validatePin(_ enteredPin: String) -> Bool {
        guard let currentPin = currentPin else { return false }
        let isValid = enteredPin == currentPin

        if isValid {
            clearPin()
        }

        return isValid
    }

    // MARK: - Handle Pair Request
    func handlePairRequest(_ request: LocalPairRequest, from connection: NWConnection) {
        // Check if device is already paired
        if let existingDevice = pairedDevices.first(where: { $0.deviceId == request.deviceId }) {
            // Device already paired, check if session is valid
            if existingDevice.isSessionValid {
                // Auto-accept with existing session
                sendPairResponse(accepted: true, sessionToken: existingDevice.sessionToken, to: connection)
                return
            }
        }

        // Generate new PIN for pairing
        let pin = generatePin()

        // Store pending request
        let pendingRequest = LocalPairRequest(
            deviceId: request.deviceId,
            deviceName: request.deviceName,
            deviceType: request.deviceType,
            publicKey: request.publicKey
        )
        pendingPairRequests.append(pendingRequest)

        // Notify UI
        onPairRequest?(pendingRequest)

        // Send PIN to client (PIN will be displayed on both devices)
        let response = PairResponse(
            accepted: false,  // Not yet accepted, PIN required
            pin: pin,
            sessionToken: nil,
            errorMessage: nil
        )

        do {
            let message = try ProtocolMessage(type: .pairResponse, encodable: response)
            sendMessage(message, to: connection)
        } catch {
            lastError = .messageFailed(error.localizedDescription)
        }
    }

    // MARK: - Accept/Reject Pairing
    func acceptPairing(for request: LocalPairRequest, connection: NWConnection) {
        // Remove from pending
        pendingPairRequests.removeAll { $0.deviceId == request.deviceId }

        // Generate session token
        let sessionToken = generateSessionToken()

        // Get remote address from endpoint
        let remoteAddress = getRemoteAddress(from: connection)

        // Create paired device
        let pairedDevice = PairedDevice(
            from: Connection(
                deviceId: request.deviceId,
                deviceName: request.deviceName,
                deviceType: request.deviceType,
                ipAddress: remoteAddress,
                port: 0
            ),
            sessionToken: sessionToken
        )

        // Save to paired devices
        addPairedDevice(pairedDevice)

        // Send acceptance
        sendPairResponse(accepted: true, sessionToken: sessionToken, to: connection)

        // Notify
        onPairCompleted?(pairedDevice)

        // Clear PIN
        clearPin()
    }

    func rejectPairing(for request: LocalPairRequest, connection: NWConnection) {
        // Remove from pending
        pendingPairRequests.removeAll { $0.deviceId == request.deviceId }

        // Send rejection
        sendPairResponse(accepted: false, sessionToken: nil, to: connection, error: "Pairing rejected")

        // Clear PIN
        clearPin()
    }

    private func sendPairResponse(accepted: Bool, sessionToken: String?, to connection: NWConnection, error: String? = nil) {
        let response = PairResponse(
            accepted: accepted,
            pin: nil,
            sessionToken: sessionToken,
            errorMessage: error
        )

        do {
            let message = try ProtocolMessage(type: .pairResponse, encodable: response)
            sendMessage(message, to: connection)
        } catch {
            lastError = .messageFailed(error.localizedDescription)
        }
    }

    // MARK: - Network Helpers
    private func sendMessage(_ message: ProtocolMessage, to connection: NWConnection) {
        do {
            let data = try JSONEncoder().encode(message)
            connection.send(content: data, completion: .contentProcessed { error in
                if let error = error {
                    self.lastError = .messageFailed(error.localizedDescription)
                }
            })
        } catch {
            lastError = .messageFailed(error.localizedDescription)
        }
    }

    private func getRemoteAddress(from connection: NWConnection) -> String {
        switch connection.endpoint {
        case .hostPort(let host, _):
            return "\(host)"
        default:
            return "unknown"
        }
    }

    // MARK: - Session Token
    private func generateSessionToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }

    func validateSessionToken(_ token: String, for deviceId: String) -> Bool {
        guard let device = pairedDevices.first(where: { $0.deviceId == deviceId }) else {
            return false
        }

        return device.sessionToken == token && device.isSessionValid
    }

    // MARK: - Paired Devices Management
    private func addPairedDevice(_ device: PairedDevice) {
        // Remove existing entry for this device
        pairedDevices.removeAll { $0.deviceId == device.deviceId }

        // Add new entry
        pairedDevices.append(device)

        // Save to keychain
        savePairedDevices()
    }

    func removePairedDevice(_ deviceId: String) {
        pairedDevices.removeAll { $0.deviceId == deviceId }
        savePairedDevices()
    }

    func updateLastConnected(for deviceId: String) {
        guard let index = pairedDevices.firstIndex(where: { $0.deviceId == deviceId }) else { return }

        var device = pairedDevices[index]
        device.lastConnected = Date()
        pairedDevices[index] = device

        savePairedDevices()
    }

    // MARK: - Keychain Storage
    private func savePairedDevices() {
        do {
            let data = try JSONEncoder().encode(pairedDevices)

            // Delete existing item
            let deleteQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: pairedDevicesKey
            ]
            SecItemDelete(deleteQuery as CFDictionary)

            // Add new item
            let addQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: pairedDevicesKey,
                kSecValueData as String: data
            ]

            let status = SecItemAdd(addQuery as CFDictionary, nil)
            if status != errSecSuccess && status != errSecDuplicateItem {
                lastError = .keychainError(status)
            }
        } catch {
            lastError = .encodingFailed(error.localizedDescription)
        }
    }

    private func loadPairedDevices() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: pairedDevicesKey,
            kSecReturnData as String: true
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecSuccess, let data = result as? Data {
            do {
                pairedDevices = try JSONDecoder().decode([PairedDevice].self, from: data)
            } catch {
                lastError = .decodingFailed(error.localizedDescription)
            }
        }
    }

    // MARK: - Check if Device is Paired
    func isPaired(deviceId: String) -> Bool {
        return pairedDevices.contains { $0.deviceId == deviceId }
    }

    func getPairedDevice(deviceId: String) -> PairedDevice? {
        return pairedDevices.first { $0.deviceId == deviceId }
    }

    // MARK: - Trust Duration
    func setTrustDuration(for deviceId: String, duration: TimeInterval) {
        guard let index = pairedDevices.firstIndex(where: { $0.deviceId == deviceId }) else { return }

        var device = pairedDevices[index]
        device.trustedUntil = Date().addingTimeInterval(duration)
        pairedDevices[index] = device

        savePairedDevices()
    }

    // MARK: - Auto Connect
    func setAutoConnect(for deviceId: String, enabled: Bool) {
        guard let index = pairedDevices.firstIndex(where: { $0.deviceId == deviceId }) else { return }

        var device = pairedDevices[index]
        device.autoConnect = enabled
        pairedDevices[index] = device

        savePairedDevices()
    }

    func getAutoConnectDevices() -> [PairedDevice] {
        return pairedDevices.filter { $0.autoConnect }
    }
}

// MARK: - Local Pair Request (UI model with Identifiable)
struct LocalPairRequest: Identifiable {
    let id = UUID()
    let deviceId: String
    let deviceName: String
    let deviceType: DeviceType
    let publicKey: Data?
    let timestamp = Date()
}

// MARK: - Auth Error
enum AuthError: Error, LocalizedError {
    case invalidPin
    case pairingFailed(String)
    case sessionExpired
    case deviceNotPaired
    case keychainError(OSStatus)
    case encodingFailed(String)
    case decodingFailed(String)
    case messageFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPin:
            return "Invalid PIN"
        case .pairingFailed(let reason):
            return "Pairing failed: \(reason)"
        case .sessionExpired:
            return "Session expired"
        case .deviceNotPaired:
            return "Device not paired"
        case .keychainError(let status):
            return "Keychain error: \(status)"
        case .encodingFailed(let reason):
            return "Encoding failed: \(reason)"
        case .decodingFailed(let reason):
            return "Decoding failed: \(reason)"
        case .messageFailed(let reason):
            return "Message failed: \(reason)"
        }
    }
}
