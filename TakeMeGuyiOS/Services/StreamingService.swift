import Foundation
import AVFoundation
import VideoToolbox
import CoreMedia
import Combine

// MARK: - iOS Streaming Service
class iOSStreamingService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isDecoding = false
    @Published private(set) var currentFrame: CVPixelBuffer?
    @Published private(set) var streamStats = StreamStats()
    @Published private(set) var lastError: StreamingError?

    // MARK: - Private Properties
    private var decompressionSession: VTDecompressionSession?
    private var formatDescription: CMVideoFormatDescription?
    private let decoderQueue = DispatchQueue(label: "com.takemeguy.ios.decoder", qos: .userInteractive)
    private var frameBuffer: [DecodedFrame] = []
    private let maxBufferSize = 3
    private var statsTimer: Timer?
    private var lastFrameTime: CFTimeInterval = 0

    // SPS/PPS data
    private var spsData: Data?
    private var ppsData: Data?

    // Callbacks
    private var frameHandler: ((DecodedFrame) -> Void)?

    // MARK: - Initialization
    init() {}

    deinit {
        stopDecoding()
    }

    // MARK: - Set Frame Handler
    func setFrameHandler(_ handler: @escaping (DecodedFrame) -> Void) {
        frameHandler = handler
    }

    // MARK: - Start Decoding
    func startDecoding() throws {
        guard !isDecoding else { return }

        isDecoding = true
        startStatsTimer()
    }

    // MARK: - Stop Decoding
    func stopDecoding() {
        isDecoding = false
        stopStatsTimer()

        if let session = decompressionSession {
            VTDecompressionSessionInvalidate(session)
            decompressionSession = nil
        }

        formatDescription = nil
        spsData = nil
        ppsData = nil
        frameBuffer.removeAll()
    }

    // MARK: - Process Encoded Data
    func processEncodedData(_ data: Data, isKeyframe: Bool) {
        guard isDecoding else { return }

        decoderQueue.async { [weak self] in
            self?.decodeFrame(data: data, isKeyframe: isKeyframe)
        }
    }

    // MARK: - Decode Frame
    private func decodeFrame(data: Data, isKeyframe: Bool) {
        // If this is a keyframe, extract SPS/PPS
        if isKeyframe {
            extractParameterSets(from: data)
        }

        // Create format description if needed
        if formatDescription == nil {
            guard createFormatDescription() else {
                lastError = .formatDescriptionFailed
                return
            }
        }

        // Create decompression session if needed
        if decompressionSession == nil {
            guard createDecompressionSession() else {
                lastError = .decoderCreationFailed
                return
            }
        }

        // Create block buffer from data
        var blockBuffer: CMBlockBuffer?
        let dataLength = data.count

        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let baseAddress = bytes.baseAddress else { return }

            var status = CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: dataLength,
                blockAllocator: nil,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: dataLength,
                flags: 0,
                blockBufferOut: &blockBuffer
            )

            guard status == kCMBlockBufferNoErr, let buffer = blockBuffer else { return }

            status = CMBlockBufferReplaceDataBytes(
                with: baseAddress,
                blockBuffer: buffer,
                offsetIntoDestination: 0,
                dataLength: dataLength
            )
        }

        guard let buffer = blockBuffer else {
            lastError = .blockBufferFailed
            return
        }

        // Create sample buffer
        var sampleBuffer: CMSampleBuffer?
        var timingInfo = CMSampleTimingInfo(
            duration: CMTime.invalid,
            presentationTimeStamp: CMTime(value: Int64(CACurrentMediaTime() * 1000), timescale: 1000),
            decodeTimeStamp: CMTime.invalid
        )

        let status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: buffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timingInfo,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )

        guard status == noErr, let sample = sampleBuffer else {
            lastError = .sampleBufferFailed
            return
        }

        // Decode the frame
        var flags: VTDecodeInfoFlags = []
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            decompressionSession!,
            sampleBuffer: sample,
            flags: [._EnableAsynchronousDecompression],
            frameRefcon: nil,
            infoFlagsOut: &flags
        )

        if decodeStatus != noErr {
            lastError = .decodingFailed(decodeStatus)
            streamStats.framesDropped += 1
        }
    }

    // MARK: - Extract Parameter Sets
    private func extractParameterSets(from data: Data) {
        // Simple NAL unit parsing for H.264
        // This assumes Annex B format with start codes
        var offset = 0
        let bytes = [UInt8](data)

        while offset < bytes.count - 4 {
            // Look for start code (0x00 0x00 0x00 0x01 or 0x00 0x00 0x01)
            if bytes[offset] == 0 && bytes[offset + 1] == 0 {
                var startCodeLength = 0
                if bytes[offset + 2] == 1 {
                    startCodeLength = 3
                } else if bytes[offset + 2] == 0 && offset + 3 < bytes.count && bytes[offset + 3] == 1 {
                    startCodeLength = 4
                }

                if startCodeLength > 0 {
                    let nalStart = offset + startCodeLength
                    if nalStart < bytes.count {
                        let nalType = bytes[nalStart] & 0x1F

                        // Find end of NAL unit
                        var nalEnd = nalStart + 1
                        while nalEnd < bytes.count - 3 {
                            if bytes[nalEnd] == 0 && bytes[nalEnd + 1] == 0 &&
                                (bytes[nalEnd + 2] == 1 || (bytes[nalEnd + 2] == 0 && nalEnd + 3 < bytes.count && bytes[nalEnd + 3] == 1)) {
                                break
                            }
                            nalEnd += 1
                        }
                        if nalEnd >= bytes.count - 3 {
                            nalEnd = bytes.count
                        }

                        let nalData = Data(bytes[nalStart..<nalEnd])

                        if nalType == 7 {  // SPS
                            spsData = nalData
                        } else if nalType == 8 {  // PPS
                            ppsData = nalData
                        }

                        offset = nalEnd
                        continue
                    }
                }
            }
            offset += 1
        }
    }

    // MARK: - Create Format Description
    private func createFormatDescription() -> Bool {
        guard let sps = spsData, let pps = ppsData else {
            return false
        }

        let parameterSets: [Data] = [sps, pps]
        var formatDescriptionOut: CMFormatDescription?

        let parameterSetPointers: [UnsafePointer<UInt8>] = parameterSets.map { data in
            data.withUnsafeBytes { $0.baseAddress!.assumingMemoryBound(to: UInt8.self) }
        }
        let parameterSetSizes: [Int] = parameterSets.map { $0.count }

        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: kCFAllocatorDefault,
            parameterSetCount: 2,
            parameterSetPointers: parameterSetPointers,
            parameterSetSizes: parameterSetSizes,
            nalUnitHeaderLength: 4,
            formatDescriptionOut: &formatDescriptionOut
        )

        if status == noErr, let fd = formatDescriptionOut {
            formatDescription = fd
            return true
        }

        return false
    }

    // MARK: - Create Decompression Session
    private func createDecompressionSession() -> Bool {
        guard let formatDescription = formatDescription else { return false }

        // Destination pixel buffer attributes
        let destinationAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]

        // Output callback
        var outputCallback = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: { (decompressionOutputRefCon, sourceFrameRefCon, status, infoFlags, imageBuffer, presentationTimeStamp, presentationDuration) in
                guard let refCon = decompressionOutputRefCon else { return }
                let service = Unmanaged<iOSStreamingService>.fromOpaque(refCon).takeUnretainedValue()
                service.handleDecodedFrame(status: status, imageBuffer: imageBuffer, presentationTime: presentationTimeStamp)
            },
            decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: nil,
            imageBufferAttributes: destinationAttributes as CFDictionary,
            outputCallback: &outputCallback,
            decompressionSessionOut: &session
        )

        if status == noErr, let s = session {
            decompressionSession = s
            return true
        }

        return false
    }

    // MARK: - Handle Decoded Frame
    private func handleDecodedFrame(status: OSStatus, imageBuffer: CVImageBuffer?, presentationTime: CMTime) {
        guard status == noErr, let pixelBuffer = imageBuffer else {
            streamStats.framesDropped += 1
            return
        }

        let frame = DecodedFrame(
            pixelBuffer: pixelBuffer,
            presentationTime: presentationTime,
            timestamp: Date()
        )

        // Update stats
        let currentTime = CACurrentMediaTime()
        if lastFrameTime > 0 {
            let interval = currentTime - lastFrameTime
            streamStats.currentFPS = 1.0 / interval
        }
        lastFrameTime = currentTime
        streamStats.framesDecoded += 1

        // Update current frame
        DispatchQueue.main.async { [weak self] in
            self?.currentFrame = pixelBuffer
        }

        // Call handler
        frameHandler?(frame)
    }

    // MARK: - Stats Timer
    private func startStatsTimer() {
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            // Stats are updated in real-time
        }
    }

    private func stopStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
    }
}

// MARK: - Stream Stats
struct StreamStats {
    var framesDecoded: Int = 0
    var framesDropped: Int = 0
    var bytesReceived: Int64 = 0
    var currentFPS: Double = 0
    var averageLatency: Double = 0

    mutating func reset() {
        framesDecoded = 0
        framesDropped = 0
        bytesReceived = 0
        currentFPS = 0
        averageLatency = 0
    }
}

// MARK: - Streaming Error
enum StreamingError: Error, LocalizedError {
    case formatDescriptionFailed
    case decoderCreationFailed
    case blockBufferFailed
    case sampleBufferFailed
    case decodingFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .formatDescriptionFailed:
            return "Failed to create format description"
        case .decoderCreationFailed:
            return "Failed to create video decoder"
        case .blockBufferFailed:
            return "Failed to create block buffer"
        case .sampleBufferFailed:
            return "Failed to create sample buffer"
        case .decodingFailed(let status):
            return "Decoding failed with status: \(status)"
        }
    }
}

// MARK: - Decoded Frame
struct DecodedFrame {
    let pixelBuffer: CVPixelBuffer
    let presentationTime: CMTime
    let timestamp: Date

    var size: CGSize {
        CGSize(
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
    }
}
