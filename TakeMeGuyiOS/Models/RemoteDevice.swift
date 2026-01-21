import Foundation
import Network

// MARK: - Remote Device
class RemoteDevice: ObservableObject, Identifiable {
    let id: String
    let deviceId: String
    @Published var name: String
    @Published var host: String
    @Published var port: UInt16
    @Published var isOnline: Bool
    @Published var isPaired: Bool
    @Published var connectionState: ConnectionState
    @Published var lastSeen: Date?
    @Published var streamInfo: StreamInfo?

    var endpoint: NWEndpoint {
        NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
    }

    init(
        deviceId: String,
        name: String,
        host: String,
        port: UInt16,
        isPaired: Bool = false
    ) {
        self.id = UUID().uuidString
        self.deviceId = deviceId
        self.name = name
        self.host = host
        self.port = port
        self.isOnline = true
        self.isPaired = isPaired
        self.connectionState = .disconnected
        self.lastSeen = Date()
    }

    // Create from discovered Bonjour service
    convenience init(from resolved: ResolvedService) {
        self.init(
            deviceId: resolved.deviceId ?? UUID().uuidString,
            name: resolved.deviceName ?? resolved.name,
            host: resolved.host,
            port: resolved.port
        )
    }

    // Create from saved device
    convenience init(from saved: SavedDevice) {
        self.init(
            deviceId: saved.deviceId,
            name: saved.name,
            host: saved.lastHost,
            port: saved.lastPort,
            isPaired: true
        )
        self.isOnline = false
    }
}

// MARK: - Stream Info
struct StreamInfo {
    var width: Int
    var height: Int
    var frameRate: Double
    var bitrate: Int
    var codec: String

    var resolution: String {
        "\(width)x\(height)"
    }

    var formattedBitrate: String {
        let mbps = Double(bitrate) / 1_000_000
        return String(format: "%.1f Mbps", mbps)
    }
}

// MARK: - Saved Device (for persistence)
struct SavedDevice: Codable, Identifiable {
    let id: String
    let deviceId: String
    var name: String
    var lastHost: String
    var lastPort: UInt16
    var sessionToken: String?
    var autoConnect: Bool
    var lastConnected: Date?
    var addedDate: Date

    init(from device: RemoteDevice, sessionToken: String? = nil) {
        self.id = UUID().uuidString
        self.deviceId = device.deviceId
        self.name = device.name
        self.lastHost = device.host
        self.lastPort = device.port
        self.sessionToken = sessionToken
        self.autoConnect = false
        self.lastConnected = Date()
        self.addedDate = Date()
    }
}

// MARK: - Resolved Service (from Bonjour)
struct ResolvedService {
    let name: String
    let type: String
    let domain: String
    let host: String
    let port: UInt16
    let txtRecord: [String: String]

    var deviceId: String? {
        txtRecord["deviceId"]
    }

    var deviceName: String? {
        txtRecord["deviceName"]
    }

    var osVersion: String? {
        txtRecord["osVersion"]
    }

    var protocolVersion: String? {
        txtRecord["protocolVersion"]
    }
}

// MARK: - Device Manager
class DeviceManager: ObservableObject {
    static let shared = DeviceManager()

    @Published var discoveredDevices: [RemoteDevice] = []
    @Published var savedDevices: [SavedDevice] = []
    @Published var currentDevice: RemoteDevice?

    private let savedDevicesKey = "saved_devices"

    private init() {
        loadSavedDevices()
    }

    // MARK: - Device Discovery
    func addDiscoveredDevice(_ device: RemoteDevice) {
        // Check if already exists
        if let index = discoveredDevices.firstIndex(where: { $0.deviceId == device.deviceId }) {
            // Update existing
            discoveredDevices[index].host = device.host
            discoveredDevices[index].port = device.port
            discoveredDevices[index].isOnline = true
            discoveredDevices[index].lastSeen = Date()
        } else {
            // Check if it's a saved device
            if let saved = savedDevices.first(where: { $0.deviceId == device.deviceId }) {
                device.isPaired = true
            }
            discoveredDevices.append(device)
        }
    }

    func removeDiscoveredDevice(_ deviceId: String) {
        discoveredDevices.removeAll { $0.deviceId == deviceId }
    }

    func markDeviceOffline(_ deviceId: String) {
        if let device = discoveredDevices.first(where: { $0.deviceId == deviceId }) {
            device.isOnline = false
        }
    }

    // MARK: - Saved Devices
    func saveDevice(_ device: RemoteDevice, sessionToken: String? = nil) {
        // Remove existing entry
        savedDevices.removeAll { $0.deviceId == device.deviceId }

        // Add new entry
        let saved = SavedDevice(from: device, sessionToken: sessionToken)
        savedDevices.append(saved)

        // Update discovered device
        device.isPaired = true

        persistSavedDevices()
    }

    func removeSavedDevice(_ deviceId: String) {
        savedDevices.removeAll { $0.deviceId == deviceId }

        // Update discovered device
        if let device = discoveredDevices.first(where: { $0.deviceId == deviceId }) {
            device.isPaired = false
        }

        persistSavedDevices()
    }

    func updateLastConnected(_ deviceId: String) {
        if let index = savedDevices.firstIndex(where: { $0.deviceId == deviceId }) {
            savedDevices[index].lastConnected = Date()
            persistSavedDevices()
        }
    }

    // MARK: - Persistence
    private func loadSavedDevices() {
        if let data = UserDefaults.standard.data(forKey: savedDevicesKey),
           let devices = try? JSONDecoder().decode([SavedDevice].self, from: data) {
            savedDevices = devices
        }
    }

    private func persistSavedDevices() {
        if let data = try? JSONEncoder().encode(savedDevices) {
            UserDefaults.standard.set(data, forKey: savedDevicesKey)
        }
    }

    // MARK: - Auto Connect
    func getAutoConnectDevices() -> [SavedDevice] {
        return savedDevices.filter { $0.autoConnect }
    }

    func setAutoConnect(for deviceId: String, enabled: Bool) {
        if let index = savedDevices.firstIndex(where: { $0.deviceId == deviceId }) {
            savedDevices[index].autoConnect = enabled
            persistSavedDevices()
        }
    }

    // MARK: - Session Token
    func getSessionToken(for deviceId: String) -> String? {
        return savedDevices.first { $0.deviceId == deviceId }?.sessionToken
    }

    func updateSessionToken(_ token: String?, for deviceId: String) {
        if let index = savedDevices.firstIndex(where: { $0.deviceId == deviceId }) {
            savedDevices[index].sessionToken = token
            persistSavedDevices()
        }
    }
}
