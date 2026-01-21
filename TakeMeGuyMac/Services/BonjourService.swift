import Foundation
import Network

// MARK: - Bonjour Service
class BonjourService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isPublishing = false
    @Published private(set) var serviceName: String = ""
    @Published private(set) var lastError: BonjourError?

    // MARK: - Private Properties
    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.takemeguy.bonjour")

    // MARK: - Constants
    static let serviceType = "_takemeguy._tcp"
    static let serviceDomain = "local."

    // MARK: - Initialization
    init() {}

    deinit {
        stopPublishing()
    }

    // MARK: - Start Publishing
    func startPublishing(name: String, port: UInt16, txtRecord: [String: String]? = nil) throws {
        guard !isPublishing else { return }

        serviceName = name

        // Create parameters with TCP and Bonjour advertising
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true

        // Configure Bonjour service
        let options = NWProtocolTCP.Options()
        options.enableKeepalive = true
        parameters.defaultProtocolStack.transportProtocol = options

        do {
            listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            throw BonjourError.listenerCreationFailed(error.localizedDescription)
        }

        // Set up service
        if let txtRec = createTXTRecord(txtRecord) {
            listener?.service = NWListener.Service(
                name: name,
                type: Self.serviceType,
                domain: Self.serviceDomain,
                txtRecord: txtRec
            )
        } else {
            listener?.service = NWListener.Service(
                name: name,
                type: Self.serviceType,
                domain: Self.serviceDomain
            )
        }

        listener?.serviceRegistrationUpdateHandler = { [weak self] serviceChange in
            self?.handleServiceRegistration(serviceChange)
        }

        listener?.stateUpdateHandler = { [weak self] state in
            self?.handleListenerState(state)
        }

        listener?.start(queue: listenerQueue)
    }

    // MARK: - Stop Publishing
    func stopPublishing() {
        listener?.cancel()
        listener = nil
        isPublishing = false
    }

    // MARK: - Update TXT Record
    func updateTXTRecord(_ record: [String: String]) {
        if let txtRec = createTXTRecord(record) {
            listener?.service = NWListener.Service(
                name: serviceName,
                type: Self.serviceType,
                domain: Self.serviceDomain,
                txtRecord: txtRec
            )
        } else {
            listener?.service = NWListener.Service(
                name: serviceName,
                type: Self.serviceType,
                domain: Self.serviceDomain
            )
        }
    }

    // MARK: - Private Methods
    private func createTXTRecord(_ dictionary: [String: String]?) -> NWTXTRecord? {
        guard let dict = dictionary else { return nil }

        var txtRecord = NWTXTRecord()
        for (key, value) in dict {
            txtRecord[key] = value
        }
        return txtRecord
    }

    private func handleServiceRegistration(_ change: NWListener.ServiceRegistrationChange) {
        DispatchQueue.main.async { [weak self] in
            switch change {
            case .add(let endpoint):
                self?.isPublishing = true
                if case .service(let name, _, _, _) = endpoint {
                    self?.serviceName = name
                }
            case .remove:
                self?.isPublishing = false
            @unknown default:
                break
            }
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        DispatchQueue.main.async { [weak self] in
            switch state {
            case .ready:
                self?.isPublishing = true
            case .failed(let error):
                self?.isPublishing = false
                self?.lastError = .publishFailed(error.localizedDescription)
            case .cancelled:
                self?.isPublishing = false
            default:
                break
            }
        }
    }

    // MARK: - Get Device Info for TXT Record
    static func getDeviceInfo() -> [String: String] {
        var info: [String: String] = [:]

        // Device name
        info["deviceName"] = Host.current().localizedName ?? "Mac"

        // Device ID (machine UUID)
        if let uuid = getMachineUUID() {
            info["deviceId"] = uuid
        }

        // OS version
        let version = ProcessInfo.processInfo.operatingSystemVersion
        info["osVersion"] = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"

        // Protocol version
        info["protocolVersion"] = "1.0"

        return info
    }

    private static func getMachineUUID() -> String? {
        let platformExpert = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(platformExpert) }

        guard platformExpert != 0,
              let uuid = IORegistryEntryCreateCFProperty(platformExpert, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String else {
            return nil
        }

        return uuid
    }
}

// MARK: - Bonjour Browser (for discovering other devices)
class BonjourBrowser: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isSearching = false
    @Published private(set) var discoveredServices: [DiscoveredService] = []
    @Published private(set) var lastError: BonjourError?

    // MARK: - Private Properties
    private var browser: NWBrowser?
    private let browserQueue = DispatchQueue(label: "com.takemeguy.browser")

    // MARK: - Initialization
    init() {}

    deinit {
        stopBrowsing()
    }

    // MARK: - Start Browsing
    func startBrowsing(serviceType: String = BonjourService.serviceType) {
        guard !isSearching else { return }

        let descriptor = NWBrowser.Descriptor.bonjour(type: serviceType, domain: BonjourService.serviceDomain)
        let parameters = NWParameters()
        parameters.includePeerToPeer = true

        browser = NWBrowser(for: descriptor, using: parameters)

        browser?.stateUpdateHandler = { [weak self] state in
            self?.handleBrowserState(state)
        }

        browser?.browseResultsChangedHandler = { [weak self] results, changes in
            self?.handleBrowseResults(results, changes: changes)
        }

        browser?.start(queue: browserQueue)
    }

    // MARK: - Stop Browsing
    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        isSearching = false
        discoveredServices.removeAll()
    }

    // MARK: - Resolve Service
    func resolveService(_ service: DiscoveredService, completion: @escaping (Result<ResolvedService, BonjourError>) -> Void) {
        guard case .service(let name, let type, let domain, _) = service.endpoint else {
            completion(.failure(.resolveFailed("Invalid endpoint")))
            return
        }

        // Create connection to resolve
        let parameters = NWParameters.tcp
        let endpoint = NWEndpoint.service(name: name, type: type, domain: domain, interface: nil)
        let connection = NWConnection(to: endpoint, using: parameters)

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let innerEndpoint = connection.currentPath?.remoteEndpoint,
                   case .hostPort(let host, let port) = innerEndpoint {
                    let resolved = ResolvedService(
                        name: name,
                        type: type,
                        domain: domain,
                        host: "\(host)",
                        port: port.rawValue,
                        txtRecord: service.txtRecord
                    )
                    connection.cancel()
                    completion(.success(resolved))
                }
            case .failed(let error):
                connection.cancel()
                completion(.failure(.resolveFailed(error.localizedDescription)))
            default:
                break
            }
        }

        connection.start(queue: browserQueue)
    }

    // MARK: - Private Methods
    private func handleBrowserState(_ state: NWBrowser.State) {
        DispatchQueue.main.async { [weak self] in
            switch state {
            case .ready:
                self?.isSearching = true
            case .failed(let error):
                self?.isSearching = false
                self?.lastError = .browseFailed(error.localizedDescription)
            case .cancelled:
                self?.isSearching = false
            default:
                break
            }
        }
    }

    private func handleBrowseResults(_ results: Set<NWBrowser.Result>, changes: Set<NWBrowser.Result.Change>) {
        DispatchQueue.main.async { [weak self] in
            self?.discoveredServices = results.map { result in
                var txtRecord: [String: String] = [:]
                if case .service(_, _, _, let interface) = result.endpoint,
                   let txt = result.metadata as? NWBrowser.Result.Metadata {
                    // Extract TXT record if available
                    if case .bonjour(let record) = txt {
                        for key in record.dictionary.keys {
                            if let value = record.dictionary[key] {
                                txtRecord[key] = value
                            }
                        }
                    }
                }

                return DiscoveredService(
                    endpoint: result.endpoint,
                    txtRecord: txtRecord,
                    interfaces: result.interfaces
                )
            }
        }
    }
}

// MARK: - Discovered Service
struct DiscoveredService: Identifiable {
    var id: String {
        if case .service(let name, _, _, _) = endpoint {
            return name
        }
        return UUID().uuidString
    }

    let endpoint: NWEndpoint
    let txtRecord: [String: String]
    let interfaces: [NWInterface]

    var name: String {
        if case .service(let name, _, _, _) = endpoint {
            return name
        }
        return "Unknown"
    }

    var deviceId: String? {
        txtRecord["deviceId"]
    }

    var deviceName: String? {
        txtRecord["deviceName"]
    }

    var osVersion: String? {
        txtRecord["osVersion"]
    }
}

// MARK: - Resolved Service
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
}

// MARK: - Bonjour Error
enum BonjourError: Error, LocalizedError {
    case listenerCreationFailed(String)
    case publishFailed(String)
    case browseFailed(String)
    case resolveFailed(String)

    var errorDescription: String? {
        switch self {
        case .listenerCreationFailed(let reason):
            return "Failed to create Bonjour listener: \(reason)"
        case .publishFailed(let reason):
            return "Failed to publish Bonjour service: \(reason)"
        case .browseFailed(let reason):
            return "Failed to browse Bonjour services: \(reason)"
        case .resolveFailed(let reason):
            return "Failed to resolve Bonjour service: \(reason)"
        }
    }
}
