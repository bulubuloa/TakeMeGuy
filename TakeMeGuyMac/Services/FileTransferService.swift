import Foundation
import Combine

// MARK: - File Transfer Service
class FileTransferService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var activeTransfers: [String: TransferProgress] = [:]
    @Published private(set) var completedTransfers: [TransferProgress] = []
    @Published private(set) var lastError: FileTransferError?

    // MARK: - Private Properties
    private let fileManager = FileManager.default
    private let transferQueue = DispatchQueue(label: "com.takemeguy.filetransfer", qos: .utility)
    private var sendDataHandler: ((Data, String) -> Void)?

    // MARK: - Allowed Directories (for security)
    private var allowedPaths: [String] = [
        NSHomeDirectory(),
        "/Applications",
        "/Users/Shared"
    ]

    // MARK: - Initialization
    init() {}

    // MARK: - Set Data Handler
    func setSendDataHandler(_ handler: @escaping (Data, String) -> Void) {
        sendDataHandler = handler
    }

    // MARK: - List Directory
    func listDirectory(at path: String, includeHidden: Bool = false) -> FileListResponse {
        // Security check
        guard isPathAllowed(path) else {
            return FileListResponse(path: path, files: [], error: "Access denied to this path")
        }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return FileListResponse(path: path, files: [], error: "Path does not exist or is not a directory")
        }

        do {
            let contents = try fileManager.contentsOfDirectory(atPath: path)
            var files: [FileInfo] = []

            for name in contents {
                // Skip hidden files if not requested
                if !includeHidden && name.hasPrefix(".") {
                    continue
                }

                let fullPath = (path as NSString).appendingPathComponent(name)
                if let fileInfo = getFileInfo(at: fullPath) {
                    files.append(fileInfo)
                }
            }

            // Sort: directories first, then by name
            files.sort { file1, file2 in
                if file1.isDirectory != file2.isDirectory {
                    return file1.isDirectory
                }
                return file1.name.localizedCaseInsensitiveCompare(file2.name) == .orderedAscending
            }

            return FileListResponse(path: path, files: files)
        } catch {
            return FileListResponse(path: path, files: [], error: error.localizedDescription)
        }
    }

    // MARK: - Get File Info
    func getFileInfo(at path: String) -> FileInfo? {
        guard fileManager.fileExists(atPath: path) else { return nil }

        do {
            let attributes = try fileManager.attributesOfItem(atPath: path)
            let name = (path as NSString).lastPathComponent
            let size = attributes[.size] as? Int64 ?? 0
            let isDirectory = attributes[.type] as? FileAttributeType == .typeDirectory
            let modificationDate = attributes[.modificationDate] as? Date
            let creationDate = attributes[.creationDate] as? Date

            let permissions = FilePermissions(
                readable: fileManager.isReadableFile(atPath: path),
                writable: fileManager.isWritableFile(atPath: path),
                executable: fileManager.isExecutableFile(atPath: path)
            )

            return FileInfo(
                name: name,
                path: path,
                size: size,
                isDirectory: isDirectory,
                modificationDate: modificationDate,
                creationDate: creationDate,
                permissions: permissions
            )
        } catch {
            return nil
        }
    }

    // MARK: - Handle File List Request
    func handleFileListRequest(_ request: FileListRequest, clientId: String) {
        let response = listDirectory(at: request.path, includeHidden: request.includeHidden)

        do {
            let message = try ProtocolMessage(type: .fileListResponse, encodable: response)
            let data = try message.toData()
            sendDataHandler?(data, clientId)
        } catch {
            lastError = .sendFailed(error.localizedDescription)
        }
    }

    // MARK: - Start Upload (to client)
    func startDownload(request: FileTransferRequest, clientId: String) {
        guard isPathAllowed(request.sourcePath) else {
            sendTransferError(transferId: request.transferId, error: "Access denied", clientId: clientId)
            return
        }

        guard fileManager.fileExists(atPath: request.sourcePath) else {
            sendTransferError(transferId: request.transferId, error: "File not found", clientId: clientId)
            return
        }

        // Get file info
        guard let fileInfo = getFileInfo(at: request.sourcePath) else {
            sendTransferError(transferId: request.transferId, error: "Cannot read file", clientId: clientId)
            return
        }

        // Create progress tracker
        var progress = TransferProgress(
            transferId: request.transferId,
            fileName: fileInfo.name,
            totalBytes: fileInfo.size,
            direction: .download
        )
        progress.state = .inProgress

        DispatchQueue.main.async {
            self.activeTransfers[request.transferId] = progress
        }

        // Send file in chunks
        transferQueue.async { [weak self] in
            self?.sendFileChunks(
                path: request.sourcePath,
                transferId: request.transferId,
                clientId: clientId,
                totalSize: fileInfo.size
            )
        }
    }

    private func sendFileChunks(path: String, transferId: String, clientId: String, totalSize: Int64) {
        guard let fileHandle = FileHandle(forReadingAtPath: path) else {
            sendTransferError(transferId: transferId, error: "Cannot open file", clientId: clientId)
            return
        }

        defer { try? fileHandle.close() }

        let chunkSize = FileDataChunk.defaultChunkSize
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
                    let messageData = try message.toData()
                    sendDataHandler?(messageData, clientId)
                } catch {
                    // Handle error
                }

                offset += Int64(data.count)
                chunkIndex += 1

                // Update progress
                DispatchQueue.main.async { [weak self] in
                    self?.activeTransfers[transferId]?.transferredBytes = offset
                    if isLast {
                        self?.activeTransfers[transferId]?.state = .completed
                        if let completed = self?.activeTransfers.removeValue(forKey: transferId) {
                            self?.completedTransfers.append(completed)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Receive File (upload from client)
    func handleFileData(_ chunk: FileDataChunk) {
        guard var progress = activeTransfers[chunk.transferId] else { return }

        // Write chunk to temp file
        let tempPath = getTempPath(for: chunk.transferId)

        do {
            if chunk.chunkIndex == 0 {
                // Create new file
                fileManager.createFile(atPath: tempPath, contents: chunk.data, attributes: nil)
            } else {
                // Append to existing file
                let fileHandle = try FileHandle(forWritingTo: URL(fileURLWithPath: tempPath))
                try fileHandle.seekToEnd()
                try fileHandle.write(contentsOf: chunk.data)
                try fileHandle.close()
            }

            // Update progress
            progress.transferredBytes += Int64(chunk.data.count)

            if chunk.isLastChunk {
                progress.state = .completed
                activeTransfers.removeValue(forKey: chunk.transferId)
                completedTransfers.append(progress)

                // Move to final destination if needed
            } else {
                activeTransfers[chunk.transferId] = progress
            }

        } catch {
            lastError = .writeFailed(error.localizedDescription)
            progress.state = .failed
            progress.error = error.localizedDescription
            activeTransfers[chunk.transferId] = progress
        }
    }

    // MARK: - File Operations
    func copyFile(from source: String, to destination: String) -> FileOperationResponse {
        guard isPathAllowed(source) && isPathAllowed(destination) else {
            return FileOperationResponse(success: false, error: "Access denied")
        }

        do {
            try fileManager.copyItem(atPath: source, toPath: destination)
            return FileOperationResponse(success: true, resultPath: destination)
        } catch {
            return FileOperationResponse(success: false, error: error.localizedDescription)
        }
    }

    func moveFile(from source: String, to destination: String) -> FileOperationResponse {
        guard isPathAllowed(source) && isPathAllowed(destination) else {
            return FileOperationResponse(success: false, error: "Access denied")
        }

        do {
            try fileManager.moveItem(atPath: source, toPath: destination)
            return FileOperationResponse(success: true, resultPath: destination)
        } catch {
            return FileOperationResponse(success: false, error: error.localizedDescription)
        }
    }

    func deleteFile(at path: String) -> FileOperationResponse {
        guard isPathAllowed(path) else {
            return FileOperationResponse(success: false, error: "Access denied")
        }

        do {
            try fileManager.removeItem(atPath: path)
            return FileOperationResponse(success: true)
        } catch {
            return FileOperationResponse(success: false, error: error.localizedDescription)
        }
    }

    func createDirectory(at path: String) -> FileOperationResponse {
        guard isPathAllowed(path) else {
            return FileOperationResponse(success: false, error: "Access denied")
        }

        do {
            try fileManager.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
            return FileOperationResponse(success: true, resultPath: path)
        } catch {
            return FileOperationResponse(success: false, error: error.localizedDescription)
        }
    }

    func renameFile(at path: String, to newName: String) -> FileOperationResponse {
        guard isPathAllowed(path) else {
            return FileOperationResponse(success: false, error: "Access denied")
        }

        let directory = (path as NSString).deletingLastPathComponent
        let newPath = (directory as NSString).appendingPathComponent(newName)

        do {
            try fileManager.moveItem(atPath: path, toPath: newPath)
            return FileOperationResponse(success: true, resultPath: newPath)
        } catch {
            return FileOperationResponse(success: false, error: error.localizedDescription)
        }
    }

    // MARK: - Cancel Transfer
    func cancelTransfer(_ transferId: String) {
        guard var progress = activeTransfers[transferId] else { return }

        progress.state = .cancelled
        activeTransfers.removeValue(forKey: transferId)

        // Clean up temp file
        let tempPath = getTempPath(for: transferId)
        try? fileManager.removeItem(atPath: tempPath)
    }

    // MARK: - Helper Methods
    private func isPathAllowed(_ path: String) -> Bool {
        let resolvedPath = (path as NSString).expandingTildeInPath
        return allowedPaths.contains { resolvedPath.hasPrefix($0) }
    }

    private func getTempPath(for transferId: String) -> String {
        let tempDir = NSTemporaryDirectory()
        return (tempDir as NSString).appendingPathComponent("transfer_\(transferId)")
    }

    private func sendTransferError(transferId: String, error: String, clientId: String) {
        let response = FileTransferResponse(
            transferId: transferId,
            accepted: false,
            error: error
        )

        do {
            let message = try ProtocolMessage(type: .fileTransferResponse, encodable: response)
            let data = try message.toData()
            sendDataHandler?(data, clientId)
        } catch {
            lastError = .sendFailed(error.localizedDescription)
        }
    }

    // MARK: - Add Allowed Path
    func addAllowedPath(_ path: String) {
        if !allowedPaths.contains(path) {
            allowedPaths.append(path)
        }
    }

    func removeAllowedPath(_ path: String) {
        allowedPaths.removeAll { $0 == path }
    }
}

// MARK: - File Transfer Error
enum FileTransferError: Error, LocalizedError {
    case accessDenied
    case fileNotFound
    case readFailed(String)
    case writeFailed(String)
    case sendFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .accessDenied:
            return "Access denied"
        case .fileNotFound:
            return "File not found"
        case .readFailed(let reason):
            return "Read failed: \(reason)"
        case .writeFailed(let reason):
            return "Write failed: \(reason)"
        case .sendFailed(let reason):
            return "Send failed: \(reason)"
        case .cancelled:
            return "Transfer cancelled"
        }
    }
}
