import Foundation
import Security
import UIKit

// MARK: - iOS Auth Service
class iOSAuthService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isPairing = false
    @Published private(set) var currentPIN: String?
    @Published private(set) var lastError: AuthError?

    // MARK: - Private Properties
    private let keychainService = "com.takemeguy.ios.auth"
    private var networkService: iOSNetworkService?
    private var pendingPairCompletion: ((Result<String, AuthError>) -> Void)?

    // MARK: - Device Info
    var deviceId: String {
        UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
    }

    var deviceName: String {
        UIDevice.current.name
    }

    var deviceType: DeviceType {
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
    }

    // MARK: - Initialization
    init() {}

    // MARK: - Set Network Service
    func setNetworkService(_ service: iOSNetworkService) {
        networkService = service
        setupMessageHandlers()
    }

    // MARK: - Setup Message Handlers
    private func setupMessageHandlers() {
        networkService?.registerHandler(for: .pairResponse) { [weak self] message in
            self?.handlePairResponse(message)
        }
    }

    // MARK: - Request Pairing
    func requestPairing() async throws -> String {
        guard let networkService = networkService else {
            throw AuthError.notConnected
        }

        isPairing = true
        currentPIN = nil

        // Create pair request
        let request = PairRequest(
            deviceId: deviceId,
            deviceName: deviceName,
            deviceType: deviceType,
            publicKey: nil
        )

        return try await withCheckedThrowingContinuation { continuation in
            pendingPairCompletion = { result in
                switch result {
                case .success(let token):
                    continuation.resume(returning: token)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }

            do {
                let message = try ProtocolMessage(type: .pairRequest, encodable: request)
                networkService.send(message)
            } catch {
                isPairing = false
                pendingPairCompletion = nil
                continuation.resume(throwing: AuthError.requestFailed(error.localizedDescription))
            }
        }
    }

    // MARK: - Handle Pair Response
    private func handlePairResponse(_ message: ProtocolMessage) {
        do {
            let response = try message.decode(PairResponse.self)

            if response.accepted {
                // Pairing successful
                isPairing = false
                currentPIN = nil

                if let token = response.sessionToken {
                    pendingPairCompletion?(.success(token))
                } else {
                    pendingPairCompletion?(.failure(.pairingFailed("No session token received")))
                }
            } else if let pin = response.pin {
                // PIN received, waiting for user confirmation
                currentPIN = pin
            } else if let error = response.errorMessage {
                // Pairing failed
                isPairing = false
                currentPIN = nil
                pendingPairCompletion?(.failure(.pairingFailed(error)))
            }
        } catch {
            isPairing = false
            currentPIN = nil
            pendingPairCompletion?(.failure(.decodeFailed(error.localizedDescription)))
        }

        pendingPairCompletion = nil
    }

    // MARK: - Confirm PIN
    func confirmPIN() {
        // User has confirmed the PIN on both devices
        // The Mac app will send acceptance
    }

    // MARK: - Cancel Pairing
    func cancelPairing() {
        isPairing = false
        currentPIN = nil
        pendingPairCompletion?(.failure(.cancelled))
        pendingPairCompletion = nil

        // Send disconnect message
        if let networkService = networkService {
            let message = ProtocolMessage(type: .disconnect)
            networkService.send(message)
        }
    }

    // MARK: - Session Token Storage
    func saveSessionToken(_ token: String, for deviceId: String) {
        let key = "session_\(deviceId)"

        // Delete existing
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        // Add new
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key,
            kSecValueData as String: token.data(using: .utf8)!
        ]

        SecItemAdd(addQuery as CFDictionary, nil)
    }

    func getSessionToken(for deviceId: String) -> String? {
        let key = "session_\(deviceId)"

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecSuccess, let data = result as? Data {
            return String(data: data, encoding: .utf8)
        }

        return nil
    }

    func deleteSessionToken(for deviceId: String) {
        let key = "session_\(deviceId)"

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: key
        ]

        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Authenticate with Token
    func authenticateWithToken(_ token: String, for deviceId: String) async throws -> Bool {
        guard let networkService = networkService else {
            throw AuthError.notConnected
        }

        // Send authentication request with existing token
        let request = PairRequest(
            deviceId: self.deviceId,
            deviceName: deviceName,
            deviceType: deviceType,
            publicKey: nil
        )

        return try await withCheckedThrowingContinuation { continuation in
            pendingPairCompletion = { result in
                switch result {
                case .success:
                    continuation.resume(returning: true)
                case .failure:
                    continuation.resume(returning: false)
                }
            }

            do {
                let message = try ProtocolMessage(type: .pairRequest, encodable: request)
                networkService.send(message)

                // Timeout after 10 seconds
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                    if self?.pendingPairCompletion != nil {
                        self?.pendingPairCompletion?(.failure(.timeout))
                        self?.pendingPairCompletion = nil
                    }
                }
            } catch {
                continuation.resume(throwing: AuthError.requestFailed(error.localizedDescription))
            }
        }
    }
}

// MARK: - Auth Error
enum AuthError: Error, LocalizedError {
    case notConnected
    case requestFailed(String)
    case pairingFailed(String)
    case decodeFailed(String)
    case timeout
    case cancelled
    case invalidToken

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Not connected to server"
        case .requestFailed(let reason):
            return "Request failed: \(reason)"
        case .pairingFailed(let reason):
            return "Pairing failed: \(reason)"
        case .decodeFailed(let reason):
            return "Decode failed: \(reason)"
        case .timeout:
            return "Authentication timed out"
        case .cancelled:
            return "Authentication cancelled"
        case .invalidToken:
            return "Invalid session token"
        }
    }
}
