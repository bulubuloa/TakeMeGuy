import Foundation
import Network
import Combine

// MARK: - Discovery Service (iOS)
class DiscoveryService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isSearching = false
    @Published private(set) var discoveredServices: [DiscoveredService] = []
    @Published private(set) var resolvedDevices: [RemoteDevice] = []
    @Published private(set) var lastError: DiscoveryError?

    // MARK: - Private Properties
    private var browser: NWBrowser?
    private let browserQueue = DispatchQueue(label: "com.takemeguy.ios.discovery")
    private var pendingResolutions: [String: NWConnection] = [:]

    // MARK: - Constants
    static let serviceType = "_takemeguy._tcp"
    static let serviceDomain = "local."

    // MARK: - Initialization
    init() {}

    deinit {
        stopBrowsing()
    }

    // MARK: - Start Browsing
    func startBrowsing() {
        guard !isSearching else { return }

        let descriptor = NWBrowser.Descriptor.bonjour(type: Self.serviceType, domain: Self.serviceDomain)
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

        // Cancel pending resolutions
        for (_, connection) in pendingResolutions {
            connection.cancel()
        }
        pendingResolutions.removeAll()
    }

    // MARK: - Refresh
    func refresh() {
        stopBrowsing()
        discoveredServices.removeAll()
        resolvedDevices.removeAll()
        startBrowsing()
    }

    // MARK: - Resolve Service
    func resolveService(_ service: DiscoveredService, completion: @escaping (Result<RemoteDevice, DiscoveryError>) -> Void) {
        guard case .service(let name, let type, let domain, _) = service.endpoint else {
            completion(.failure(.resolveFailed("Invalid endpoint")))
            return
        }

        // Create connection to resolve
        let parameters = NWParameters.tcp
        let endpoint = NWEndpoint.service(name: name, type: type, domain: domain, interface: nil)
        let connection = NWConnection(to: endpoint, using: parameters)

        pendingResolutions[name] = connection

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                if let innerEndpoint = connection.currentPath?.remoteEndpoint,
                   case .hostPort(let host, let port) = innerEndpoint {

                    let device = RemoteDevice(
                        deviceId: service.deviceId ?? UUID().uuidString,
                        name: service.deviceName ?? name,
                        host: "\(host)",
                        port: port.rawValue
                    )

                    DispatchQueue.main.async {
                        // Add to resolved devices
                        self?.resolvedDevices.removeAll { $0.deviceId == device.deviceId }
                        self?.resolvedDevices.append(device)

                        // Also update DeviceManager
                        DeviceManager.shared.addDiscoveredDevice(device)

                        completion(.success(device))
                    }

                    connection.cancel()
                    self?.pendingResolutions.removeValue(forKey: name)
                }
            case .failed(let error):
                connection.cancel()
                self?.pendingResolutions.removeValue(forKey: name)
                completion(.failure(.resolveFailed(error.localizedDescription)))
            case .cancelled:
                self?.pendingResolutions.removeValue(forKey: name)
            default:
                break
            }
        }

        connection.start(queue: browserQueue)

        // Timeout after 10 seconds
        browserQueue.asyncAfter(deadline: .now() + 10) { [weak self] in
            if self?.pendingResolutions[name] != nil {
                connection.cancel()
                self?.pendingResolutions.removeValue(forKey: name)
                completion(.failure(.timeout))
            }
        }
    }

    // MARK: - Resolve All Discovered
    func resolveAllDiscovered() {
        for service in discoveredServices {
            resolveService(service) { result in
                // Results are handled in resolveService
            }
        }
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
            guard let self = self else { return }

            self.discoveredServices = results.compactMap { result -> DiscoveredService? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }

                var txtRecord: [String: String] = [:]
                if case .bonjour(let record) = result.metadata {
                    for key in record.dictionary.keys {
                        if let value = record.dictionary[key] {
                            txtRecord[key] = value
                        }
                    }
                }

                return DiscoveredService(
                    endpoint: result.endpoint,
                    txtRecord: txtRecord,
                    interfaces: result.interfaces
                )
            }

            // Auto-resolve new services
            for change in changes {
                if case .added(let result) = change {
                    if let service = self.discoveredServices.first(where: {
                        if case .service(let name, _, _, _) = $0.endpoint,
                           case .service(let resultName, _, _, _) = result.endpoint {
                            return name == resultName
                        }
                        return false
                    }) {
                        self.resolveService(service) { _ in }
                    }
                }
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

    var protocolVersion: String? {
        txtRecord["protocolVersion"]
    }
}

// MARK: - Discovery Error
enum DiscoveryError: Error, LocalizedError {
    case browseFailed(String)
    case resolveFailed(String)
    case timeout
    case noServicesFound

    var errorDescription: String? {
        switch self {
        case .browseFailed(let reason):
            return "Failed to browse: \(reason)"
        case .resolveFailed(let reason):
            return "Failed to resolve: \(reason)"
        case .timeout:
            return "Resolution timed out"
        case .noServicesFound:
            return "No services found"
        }
    }
}
