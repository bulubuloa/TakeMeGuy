import Foundation

// MARK: - File Info
struct FileInfo: Codable, Identifiable {
    let id: String
    let name: String
    let path: String
    let size: Int64
    let isDirectory: Bool
    let modificationDate: Date?
    let creationDate: Date?
    let permissions: FilePermissions?
    let fileType: FileType

    init(
        name: String,
        path: String,
        size: Int64 = 0,
        isDirectory: Bool = false,
        modificationDate: Date? = nil,
        creationDate: Date? = nil,
        permissions: FilePermissions? = nil
    ) {
        self.id = UUID().uuidString
        self.name = name
        self.path = path
        self.size = size
        self.isDirectory = isDirectory
        self.modificationDate = modificationDate
        self.creationDate = creationDate
        self.permissions = permissions
        self.fileType = FileType.from(name: name, isDirectory: isDirectory)
    }
}

struct FilePermissions: Codable {
    let readable: Bool
    let writable: Bool
    let executable: Bool

    init(readable: Bool = true, writable: Bool = true, executable: Bool = false) {
        self.readable = readable
        self.writable = writable
        self.executable = executable
    }
}

enum FileType: String, Codable {
    case directory
    case image
    case video
    case audio
    case document
    case archive
    case code
    case text
    case pdf
    case spreadsheet
    case presentation
    case unknown

    static func from(name: String, isDirectory: Bool) -> FileType {
        if isDirectory { return .directory }

        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "gif", "bmp", "tiff", "heic", "webp", "svg":
            return .image
        case "mp4", "mov", "avi", "mkv", "wmv", "flv", "webm", "m4v":
            return .video
        case "mp3", "wav", "aac", "flac", "m4a", "ogg", "wma":
            return .audio
        case "doc", "docx", "odt", "rtf":
            return .document
        case "zip", "tar", "gz", "rar", "7z", "bz2", "xz":
            return .archive
        case "swift", "js", "ts", "py", "java", "cpp", "c", "h", "m", "cs", "go", "rs", "rb", "php", "html", "css", "json", "xml", "yaml", "yml":
            return .code
        case "txt", "md", "log":
            return .text
        case "pdf":
            return .pdf
        case "xls", "xlsx", "csv", "numbers":
            return .spreadsheet
        case "ppt", "pptx", "key":
            return .presentation
        default:
            return .unknown
        }
    }

    var icon: String {
        switch self {
        case .directory: return "folder.fill"
        case .image: return "photo.fill"
        case .video: return "video.fill"
        case .audio: return "music.note"
        case .document: return "doc.fill"
        case .archive: return "archivebox.fill"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .text: return "doc.text.fill"
        case .pdf: return "doc.richtext.fill"
        case .spreadsheet: return "tablecells.fill"
        case .presentation: return "rectangle.on.rectangle.fill"
        case .unknown: return "doc.fill"
        }
    }
}

// MARK: - File List Request/Response
struct FileListRequest: Codable {
    let path: String
    let includeHidden: Bool
    let sortBy: SortOption
    let sortAscending: Bool

    enum SortOption: String, Codable {
        case name
        case size
        case date
        case type
    }

    init(path: String, includeHidden: Bool = false, sortBy: SortOption = .name, sortAscending: Bool = true) {
        self.path = path
        self.includeHidden = includeHidden
        self.sortBy = sortBy
        self.sortAscending = sortAscending
    }
}

struct FileListResponse: Codable {
    let path: String
    let files: [FileInfo]
    let totalCount: Int
    let error: String?

    init(path: String, files: [FileInfo], error: String? = nil) {
        self.path = path
        self.files = files
        self.totalCount = files.count
        self.error = error
    }
}

// MARK: - File Transfer
struct FileTransferRequest: Codable {
    let transferId: String
    let sourcePath: String
    let destinationPath: String
    let direction: TransferDirection
    let fileSize: Int64
    let checksum: String?

    enum TransferDirection: String, Codable {
        case upload    // iOS -> Mac
        case download  // Mac -> iOS
    }

    init(sourcePath: String, destinationPath: String, direction: TransferDirection, fileSize: Int64, checksum: String? = nil) {
        self.transferId = UUID().uuidString
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.direction = direction
        self.fileSize = fileSize
        self.checksum = checksum
    }
}

struct FileTransferResponse: Codable {
    let transferId: String
    let accepted: Bool
    let error: String?
    let resumeOffset: Int64?  // For resumable transfers

    init(transferId: String, accepted: Bool, error: String? = nil, resumeOffset: Int64? = nil) {
        self.transferId = transferId
        self.accepted = accepted
        self.error = error
        self.resumeOffset = resumeOffset
    }
}

struct FileDataChunk: Codable {
    let transferId: String
    let chunkIndex: Int
    let offset: Int64
    let data: Data
    let isLastChunk: Bool
    let checksum: String?

    static let defaultChunkSize: Int = 64 * 1024  // 64KB chunks

    init(transferId: String, chunkIndex: Int, offset: Int64, data: Data, isLastChunk: Bool, checksum: String? = nil) {
        self.transferId = transferId
        self.chunkIndex = chunkIndex
        self.offset = offset
        self.data = data
        self.isLastChunk = isLastChunk
        self.checksum = checksum
    }
}

struct FileDataAck: Codable {
    let transferId: String
    let chunkIndex: Int
    let success: Bool
    let error: String?
    let bytesReceived: Int64

    init(transferId: String, chunkIndex: Int, success: Bool, bytesReceived: Int64, error: String? = nil) {
        self.transferId = transferId
        self.chunkIndex = chunkIndex
        self.success = success
        self.bytesReceived = bytesReceived
        self.error = error
    }
}

// MARK: - Transfer Progress
struct TransferProgress: Identifiable {
    let id: String  // transferId
    let fileName: String
    let totalBytes: Int64
    var transferredBytes: Int64
    var state: TransferState
    var error: String?
    let direction: FileTransferRequest.TransferDirection
    let startTime: Date

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(transferredBytes) / Double(totalBytes)
    }

    var speed: Double {  // bytes per second
        let elapsed = Date().timeIntervalSince(startTime)
        guard elapsed > 0 else { return 0 }
        return Double(transferredBytes) / elapsed
    }

    var estimatedTimeRemaining: TimeInterval? {
        guard speed > 0 else { return nil }
        let remainingBytes = totalBytes - transferredBytes
        return Double(remainingBytes) / speed
    }

    enum TransferState: String {
        case pending
        case inProgress
        case paused
        case completed
        case failed
        case cancelled
    }

    init(transferId: String, fileName: String, totalBytes: Int64, direction: FileTransferRequest.TransferDirection) {
        self.id = transferId
        self.fileName = fileName
        self.totalBytes = totalBytes
        self.transferredBytes = 0
        self.state = .pending
        self.direction = direction
        self.startTime = Date()
    }
}

// MARK: - File Operations
enum FileOperation: String, Codable {
    case copy
    case move
    case delete
    case rename
    case createDirectory
}

struct FileOperationRequest: Codable {
    let operation: FileOperation
    let sourcePath: String
    let destinationPath: String?
    let newName: String?

    init(operation: FileOperation, sourcePath: String, destinationPath: String? = nil, newName: String? = nil) {
        self.operation = operation
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.newName = newName
    }
}

struct FileOperationResponse: Codable {
    let success: Bool
    let error: String?
    let resultPath: String?

    init(success: Bool, error: String? = nil, resultPath: String? = nil) {
        self.success = success
        self.error = error
        self.resultPath = resultPath
    }
}

// MARK: - Checksum Utilities
extension Data {
    var md5Checksum: String {
        // Simple implementation - in production, use CryptoKit
        var result = [UInt8](repeating: 0, count: 16)
        self.withUnsafeBytes { buffer in
            if let baseAddress = buffer.baseAddress {
                // Simplified hash for demonstration
                for (index, byte) in buffer.enumerated() {
                    result[index % 16] ^= byte
                }
            }
        }
        return result.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Human Readable File Size
extension Int64 {
    var humanReadableSize: String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var size = Double(self)
        var unitIndex = 0

        while size >= 1024 && unitIndex < units.count - 1 {
            size /= 1024
            unitIndex += 1
        }

        if unitIndex == 0 {
            return "\(Int(size)) \(units[unitIndex])"
        } else {
            return String(format: "%.1f %@", size, units[unitIndex])
        }
    }
}
