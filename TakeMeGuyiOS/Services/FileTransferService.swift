import Foundation
import Combine

// MARK: - iOS File Transfer Service
class iOSFileTransferService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var currentPath: String = "~"
    @Published private(set) var files: [FileInfo] = []
    @Published private(set) var activeTransfers: [String: TransferProgress] = [:]
    @Published private(set) var completedTransfers: [TransferProgress] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: FileTransferError?

    // MARK: - Private Properties
    private var networkService: iOSNetworkService?
    private let fileManager = FileManager.default
    private var pendingTransfers: [String: Data] = [:]  // For receiving files

    // MARK: - Local Downloads Directory
    var localDownloadsPath: String {
        let paths = fileManager.urls(for: .documentDirectory, in: .userDomainMask)
        return paths[0].appendingPathComponent("Downloads").path
    }

    // MARK: - Initialization
    init() {
        createLocalDownloadsDirectory()
    }

    // MARK: - Set Network Service
    func setNetworkService(_ service: iOSNetworkService) {
        networkService = service
        setupMessageHandlers()
    }

    // MARK: - Setup Message Handlers
    private func setupMessageHandlers() {
        networkService?.registerHandler(for: .fileListResponse) { [weak self] message in
            self?.handleFileListResponse(message)
        }

        networkService?.registerHandler(for: .fileData) { [weak self] message in
            self?.handleFileData(message)
        }

        networkService?.registerHandler(for: .fileTransferResponse) { [weak self] message in
            self?.handleFileTransferResponse(message)
        }
    }

    // MARK: - Request File List
    func requestFileList(at path: String, includeHidden: Bool = false) {
        guard let networkService = networkService else { return }

        isLoading = true
        currentPath = path

        let request = FileListRequest(path: path, includeHidden: includeHidden)

        do {
            let message = try ProtocolMessage(type: .fileList, encodable: request)
            networkService.send(message)
        } catch {
            isLoading = false
            lastError = .requestFailed(error.localizedDescription)
        }
    }

    // MARK: - Navigate
    func navigateTo(_ path: String) {
        requestFileList(at: path)
    }

    func navigateUp() {
        let parentPath = (currentPath as NSString).deletingLastPathComponent
        requestFileList(at: parentPath)
    }

    func navigateToHome() {
        requestFileList(at: "~")
    }

    // MARK: - Download File
    func downloadFile(_ file: FileInfo, to localPath: String? = nil) {
        guard let networkService = networkService else { return }
        guard !file.isDirectory else { return }

        let destinationPath = localPath ?? (localDownloadsPath as NSString).appendingPathComponent(file.name)

        let request = FileTransferRequest(
            sourcePath: file.path,
            destinationPath: destinationPath,
            direction: .download,
            fileSize: file.size
        )

        // Create progress tracker
        var progress = TransferProgress(
            transferId: request.transferId,
            fileName: file.name,
            totalBytes: file.size,
            direction: .download
        )
        progress.state = .pending

        activeTransfers[request.transferId] = progress

        do {
            let message = try ProtocolMessage(type: .fileTransfer, encodable: request)
            networkService.send(message)

            // Update state
            activeTransfers[request.transferId]?.state = .inProgress
        } catch {
            activeTransfers.removeValue(forKey: request.transferId)
            lastError = .requestFailed(error.localizedDescription)
        }
    }

    // MARK: - Upload File
    func uploadFile(from localPath: String, to remotePath: String) {
        guard let networkService = networkService else { return }

        guard let attributes = try? fileManager.attributesOfItem(atPath: localPath),
              let fileSize = attributes[.size] as? Int64 else {
            lastError = .fileNotFound
            return
        }

        let fileName = (localPath as NSString).lastPathComponent
        let destinationPath = (remotePath as NSString).appendingPathComponent(fileName)

        let request = FileTransferRequest(
            sourcePath: localPath,
            destinationPath: destinationPath,
            direction: .upload,
            fileSize: fileSize
        )

        // Create progress tracker
        var progress = TransferProgress(
            transferId: request.transferId,
            fileName: fileName,
            totalBytes: fileSize,
            direction: .upload
        )
        progress.state = .pending

        activeTransfers[request.transferId] = progress

        do {
            let message = try ProtocolMessage(type: .fileTransfer, encodable: request)
            networkService.send(message)

            // Upload will be initiated after we receive acceptance
            activeTransfers[request.transferId]?.state = .inProgress
        } catch {
            activeTransfers.removeValue(forKey: request.transferId)
            lastError = .requestFailed(error.localizedDescription)
        }
    }

    // MARK: - Send File Chunks
    private func sendFileChunks(transferId: String, localPath: String) {
        guard let networkService = networkService else { return }
        guard let fileHandle = FileHandle(forReadingAtPath: localPath) else {
            lastError = .fileNotFound
            return
        }

        defer { try? fileHandle.close() }

        let chunkSize = FileDataChunk.defaultChunkSize
        let totalSize = (try? fileManager.attributesOfItem(atPath: localPath)[.size] as? Int64) ?? 0
        var offset: Int64 = 0
        var chunkIndex = 0

        while offset < totalSize {
            autoreleasepool {
                let data = fileHandle.readData(ofLength: chunkSize)
                let isLast = offset + Int64(data.count) >= totalSize

                let chunk = FileDataChunk(
                    transferId: transferId,
                    chunkIndex: chunkIndex,
                    offset: offset,
                    data: data,
                    isLastChunk: isLast
                )

                do {
                    let message = try ProtocolMessage(type: .fileData, encodable: chunk)
                    networkService.send(message)
                } catch {
                    // Handle error
                }

                offset += Int64(data.count)
                chunkIndex += 1

                // Update progress
                DispatchQueue.main.async { [weak self] in
                    self?.activeTransfers[transferId]?.transferredBytes = offset
                }
            }
        }
    }

    // MARK: - Handle File List Response
    private func handleFileListResponse(_ message: ProtocolMessage) {
        isLoading = false

        do {
            let response = try message.decode(FileListResponse.self)

            if let error = response.error {
                lastError = .serverError(error)
            } else {
                currentPath = response.path
                files = response.files
            }
        } catch {
            lastError = .decodeFailed(error.localizedDescription)
        }
    }

    // MARK: - Handle File Transfer Response
    private func handleFileTransferResponse(_ message: ProtocolMessage) {
        do {
            let response = try message.decode(FileTransferResponse.self)

            if response.accepted {
                // If this is an upload, start sending chunks
                if let progress = activeTransfers[response.transferId],
                   progress.direction == .upload {
                    // Find local path and send chunks
                    // (Would need to track the local path with the transfer)
                }
            } else {
                // Transfer rejected
                if let error = response.error {
                    lastError = .serverError(error)
                }
                activeTransfers.removeValue(forKey: response.transferId)
            }
        } catch {
            lastError = .decodeFailed(error.localizedDescription)
        }
    }

    // MARK: - Handle File Data
    private func handleFileData(_ message: ProtocolMessage) {
        do {
            let chunk = try message.decode(FileDataChunk.self)

            guard var progress = activeTransfers[chunk.transferId] else { return }

            // Append data to pending transfer
            if pendingTransfers[chunk.transferId] == nil {
                pendingTransfers[chunk.transferId] = Data()
            }
            pendingTransfers[chunk.transferId]?.append(chunk.data)

            // Update progress
            progress.transferredBytes += Int64(chunk.data.count)
            activeTransfers[chunk.transferId] = progress

            if chunk.isLastChunk {
                // Save file
                if let data = pendingTransfers[chunk.transferId] {
                    let destinationPath = (localDownloadsPath as NSString).appendingPathComponent(progress.fileName)
                    try? data.write(to: URL(fileURLWithPath: destinationPath))
                }

                // Complete transfer
                progress.state = .completed
                activeTransfers.removeValue(forKey: chunk.transferId)
                completedTransfers.append(progress)
                pendingTransfers.removeValue(forKey: chunk.transferId)
            }
        } catch {
            lastError = .decodeFailed(error.localizedDescription)
        }
    }

    // MARK: - Cancel Transfer
    func cancelTransfer(_ transferId: String) {
        activeTransfers.removeValue(forKey: transferId)
        pendingTransfers.removeValue(forKey: transferId)
    }

    // MARK: - Get Local Files
    func getLocalFiles(at path: String? = nil) -> [LocalFileInfo] {
        let targetPath = path ?? localDownloadsPath

        guard let contents = try? fileManager.contentsOfDirectory(atPath: targetPath) else {
            return []
        }

        return contents.compactMap { name -> LocalFileInfo? in
            let fullPath = (targetPath as NSString).appendingPathComponent(name)
            guard let attributes = try? fileManager.attributesOfItem(atPath: fullPath) else { return nil }

            return LocalFileInfo(
                name: name,
                path: fullPath,
                size: attributes[.size] as? Int64 ?? 0,
                isDirectory: attributes[.type] as? FileAttributeType == .typeDirectory,
                modificationDate: attributes[.modificationDate] as? Date
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Delete Local File
    func deleteLocalFile(at path: String) throws {
        try fileManager.removeItem(atPath: path)
    }

    // MARK: - Create Local Downloads Directory
    private func createLocalDownloadsDirectory() {
        if !fileManager.fileExists(atPath: localDownloadsPath) {
            try? fileManager.createDirectory(atPath: localDownloadsPath, withIntermediateDirectories: true)
        }
    }
}

// MARK: - Local File Info
struct LocalFileInfo: Identifiable {
    let id = UUID()
    let name: String
    let path: String
    let size: Int64
    let isDirectory: Bool
    let modificationDate: Date?

    var formattedSize: String {
        size.humanReadableSize
    }
}

// MARK: - File Transfer Error
enum FileTransferError: Error, LocalizedError {
    case requestFailed(String)
    case serverError(String)
    case decodeFailed(String)
    case fileNotFound
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .requestFailed(let reason):
            return "Request failed: \(reason)"
        case .serverError(let error):
            return "Server error: \(error)"
        case .decodeFailed(let reason):
            return "Decode failed: \(reason)"
        case .fileNotFound:
            return "File not found"
        case .writeFailed(let reason):
            return "Write failed: \(reason)"
        }
    }
}

// Note: humanReadableSize extension is defined in Shared/Protocol/FileTransferProtocol.swift
