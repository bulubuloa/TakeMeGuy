import Foundation
import CoreMedia
import VideoToolbox
import Network
import Combine

// MARK: - Streaming Service
class StreamingService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isStreaming = false
    @Published private(set) var connectedClients: [String: StreamClient] = [:]
    @Published private(set) var streamStats = StreamStats()
    @Published private(set) var lastError: StreamError?

    // MARK: - Private Properties
    private var compressionSession: VTCompressionSession?
    private var encoderSettings: EncoderSettings = .default
    private var streamConfig: StreamConfig?
    private var frameQueue = DispatchQueue(label: "com.takemeguy.stream.encode", qos: .userInteractive)
    private var networkQueue = DispatchQueue(label: "com.takemeguy.stream.network", qos: .userInteractive)
    private var statsTimer: Timer?
    private var frameBuffer: [EncodedFrame] = []
    private let maxBufferSize = 30  // Buffer up to 1 second at 30fps

    // Callbacks
    private var onEncodedFrame: ((EncodedFrame) -> Void)?

    // MARK: - Initialization
    init() {}

    deinit {
        stopStreaming()
    }

    // MARK: - Start/Stop Streaming
    func startStreaming(config: StreamConfig, encoderSettings: EncoderSettings = .default) throws {
        guard !isStreaming else { return }

        self.streamConfig = config
        self.encoderSettings = encoderSettings

        try setupEncoder(config: config, settings: encoderSettings)
        isStreaming = true
        startStatsTimer()
    }

    func stopStreaming() {
        guard isStreaming else { return }

        isStreaming = false
        stopStatsTimer()

        if let session = compressionSession {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
            compressionSession = nil
        }

        frameBuffer.removeAll()
    }

    // MARK: - Encoder Setup
    private func setupEncoder(config: StreamConfig, settings: EncoderSettings) throws {
        var width: Int32
        var height: Int32

        if let dimensions = config.resolution.dimensions {
            width = Int32(dimensions.width)
            height = Int32(dimensions.height)
        } else {
            // Use native display resolution
            width = 1920
            height = 1080
        }

        // Determine codec type
        let codecType: CMVideoCodecType = settings.codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264

        // Create compression session
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: codecType,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: { outputCallbackRefCon, sourceFrameRefCon, status, infoFlags, sampleBuffer in
                guard let refCon = outputCallbackRefCon else { return }
                let service = Unmanaged<StreamingService>.fromOpaque(refCon).takeUnretainedValue()
                service.handleEncodedFrame(status: status, sampleBuffer: sampleBuffer)
            },
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &session
        )

        guard status == noErr, let compressionSession = session else {
            throw StreamError.encoderCreationFailed(status)
        }

        self.compressionSession = compressionSession

        // Configure encoder
        try configureEncoder(session: compressionSession, config: config, settings: settings)
    }

    private func configureEncoder(session: VTCompressionSession, config: StreamConfig, settings: EncoderSettings) throws {
        // Real-time encoding
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: settings.realtime ? kCFBooleanTrue : kCFBooleanFalse)

        // Profile level
        let profileLevel: CFString = {
            switch settings.profile {
            case .baseline: return kVTProfileLevel_H264_Baseline_AutoLevel
            case .main: return kVTProfileLevel_H264_Main_AutoLevel
            case .high: return kVTProfileLevel_H264_High_AutoLevel
            }
        }()
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: profileLevel)

        // Bitrate
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: config.bitrate as CFNumber)

        // Allow frame reordering (B-frames)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: settings.allowBFrames ? kCFBooleanTrue : kCFBooleanFalse)

        // Maximum key frame interval
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: settings.keyFrameInterval as CFNumber)

        // Expected frame rate
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: config.frameRate as CFNumber)

        // Entropy mode (CABAC or CAVLC)
        let entropyMode: CFString = settings.entropyMode == .cabac ? kVTH264EntropyMode_CABAC : kVTH264EntropyMode_CAVLC
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_H264EntropyMode, value: entropyMode)

        // Prepare to encode frames
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    // MARK: - Encode Frame
    func encodeFrame(_ sampleBuffer: CMSampleBuffer) {
        guard isStreaming, let session = compressionSession else { return }

        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let presentationTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let duration = CMSampleBufferGetDuration(sampleBuffer)

        frameQueue.async { [weak self] in
            let status = VTCompressionSessionEncodeFrame(
                session,
                imageBuffer: imageBuffer,
                presentationTimeStamp: presentationTime,
                duration: duration,
                frameProperties: nil,
                sourceFrameRefcon: nil,
                infoFlagsOut: nil
            )

            if status != noErr {
                self?.lastError = .encodingFailed(status)
            }
        }
    }

    // MARK: - Handle Encoded Frame
    private func handleEncodedFrame(status: OSStatus, sampleBuffer: CMSampleBuffer?) {
        guard status == noErr, let buffer = sampleBuffer else {
            if status != noErr {
                lastError = .encodingFailed(status)
            }
            return
        }

        // Extract encoded data
        guard let dataBuffer = CMSampleBufferGetDataBuffer(buffer) else { return }

        var length: Int = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &dataPointer)

        guard let pointer = dataPointer else { return }
        let data = Data(bytes: pointer, count: length)

        // Check if keyframe
        let isKeyframe = isKeyFrame(sampleBuffer: buffer)

        // Get timing info
        let presentationTime = CMSampleBufferGetPresentationTimeStamp(buffer)

        let encodedFrame = EncodedFrame(
            data: data,
            presentationTime: presentationTime,
            isKeyframe: isKeyframe,
            timestamp: Date()
        )

        // Update stats
        streamStats.framesEncoded += 1
        streamStats.bytesEncoded += Int64(data.count)
        if isKeyframe {
            streamStats.keyframesEncoded += 1
        }

        // Buffer the frame
        addToBuffer(encodedFrame)

        // Notify callback
        onEncodedFrame?(encodedFrame)
    }

    private func isKeyFrame(sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else {
            return false
        }

        // Check if not dependent on other frames (i.e., is a keyframe)
        if let dependsOnOthers = first[kCMSampleAttachmentKey_DependsOnOthers] as? Bool {
            return !dependsOnOthers
        }

        return false
    }

    // MARK: - Frame Buffer Management
    private func addToBuffer(_ frame: EncodedFrame) {
        frameQueue.async { [weak self] in
            guard let self = self else { return }

            self.frameBuffer.append(frame)

            // Keep buffer size limited
            while self.frameBuffer.count > self.maxBufferSize {
                self.frameBuffer.removeFirst()
            }
        }
    }

    func getLatestKeyframe() -> EncodedFrame? {
        return frameBuffer.last { $0.isKeyframe }
    }

    // MARK: - Client Management
    func addClient(_ client: StreamClient) {
        connectedClients[client.id] = client
    }

    func removeClient(_ clientId: String) {
        connectedClients.removeValue(forKey: clientId)
    }

    // MARK: - Callbacks
    func setFrameHandler(_ handler: @escaping (EncodedFrame) -> Void) {
        onEncodedFrame = handler
    }

    // MARK: - Stats Timer
    private func startStatsTimer() {
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateStats()
        }
    }

    private func stopStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
    }

    private func updateStats() {
        // Calculate FPS
        let currentFrames = streamStats.framesEncoded
        streamStats.currentFPS = Double(currentFrames - streamStats.lastFrameCount)
        streamStats.lastFrameCount = currentFrames

        // Calculate bitrate
        let currentBytes = streamStats.bytesEncoded
        streamStats.currentBitrate = Int((currentBytes - streamStats.lastByteCount) * 8)
        streamStats.lastByteCount = currentBytes
    }

    // MARK: - Request Keyframe
    func requestKeyframe() {
        guard let session = compressionSession else { return }

        let properties: [CFString: Any] = [
            kVTEncodeFrameOptionKey_ForceKeyFrame: true
        ]

        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }

    // MARK: - Update Bitrate
    func updateBitrate(_ bitrate: Int) {
        guard let session = compressionSession else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
    }
}

// MARK: - Encoded Frame
struct EncodedFrame {
    let data: Data
    let presentationTime: CMTime
    let isKeyframe: Bool
    let timestamp: Date

    var size: Int { data.count }
}

// MARK: - Stream Client
struct StreamClient: Identifiable {
    let id: String
    let deviceId: String
    let deviceName: String
    var lastFrameSent: Date?
    var framesDropped: Int = 0
    var bytesTransferred: Int64 = 0
}

// MARK: - Stream Stats
struct StreamStats {
    var framesEncoded: Int = 0
    var keyframesEncoded: Int = 0
    var bytesEncoded: Int64 = 0
    var currentFPS: Double = 0
    var currentBitrate: Int = 0
    var lastFrameCount: Int = 0
    var lastByteCount: Int64 = 0

    mutating func reset() {
        framesEncoded = 0
        keyframesEncoded = 0
        bytesEncoded = 0
        currentFPS = 0
        currentBitrate = 0
        lastFrameCount = 0
        lastByteCount = 0
    }
}

// MARK: - Stream Error
enum StreamError: Error, LocalizedError {
    case encoderCreationFailed(OSStatus)
    case encodingFailed(OSStatus)
    case noClientsConnected
    case sendFailed(String)

    var errorDescription: String? {
        switch self {
        case .encoderCreationFailed(let status):
            return "Failed to create video encoder: \(status)"
        case .encodingFailed(let status):
            return "Video encoding failed: \(status)"
        case .noClientsConnected:
            return "No clients connected to receive stream"
        case .sendFailed(let reason):
            return "Failed to send frame: \(reason)"
        }
    }
}
