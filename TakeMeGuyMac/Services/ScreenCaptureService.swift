import Foundation
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import VideoToolbox
import Combine

// MARK: - Screen Capture Service
@MainActor
class ScreenCaptureService: NSObject, ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isCapturing = false
    @Published private(set) var currentDisplay: SCDisplay?
    @Published private(set) var availableDisplays: [SCDisplay] = []
    @Published private(set) var availableWindows: [SCWindow] = []
    @Published private(set) var captureError: Error?
    @Published private(set) var frameRate: Double = 0
    @Published private(set) var captureStats: CaptureStats = CaptureStats()

    // MARK: - Private Properties
    private var stream: SCStream?
    private var streamOutput: StreamOutput?
    private var configuration: SCStreamConfiguration?
    private var filter: SCContentFilter?
    private var frameHandler: ((CMSampleBuffer) -> Void)?
    private var lastFrameTime: CFTimeInterval = 0
    private var frameCount: Int = 0
    private var statsTimer: Timer?

    // MARK: - Initialization
    override init() {
        super.init()
    }

    // MARK: - Permission Check
    func checkPermission() async -> Bool {
        do {
            // Attempt to get shareable content - this will prompt for permission if needed
            _ = try await SCShareableContent.current
            return true
        } catch {
            captureError = ScreenCaptureError.permissionDenied
            return false
        }
    }

    // MARK: - Refresh Available Content
    func refreshAvailableContent() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            availableDisplays = content.displays
            availableWindows = content.windows.filter { $0.isOnScreen && $0.frame.width > 100 }

            if currentDisplay == nil, let mainDisplay = content.displays.first {
                currentDisplay = mainDisplay
            }
        } catch {
            captureError = error
        }
    }

    // MARK: - Start Capture
    func startCapture(
        display: SCDisplay? = nil,
        config: StreamConfig = .default,
        frameHandler: @escaping (CMSampleBuffer) -> Void
    ) async throws {
        guard !isCapturing else { return }

        // Refresh content first
        await refreshAvailableContent()

        guard let targetDisplay = display ?? currentDisplay else {
            throw ScreenCaptureError.noDisplayAvailable
        }

        self.frameHandler = frameHandler
        currentDisplay = targetDisplay

        // Create content filter
        filter = SCContentFilter(display: targetDisplay, excludingWindows: [])

        // Configure stream
        let streamConfig = SCStreamConfiguration()

        // Set resolution
        if let dimensions = config.resolution.dimensions {
            streamConfig.width = dimensions.width
            streamConfig.height = dimensions.height
        } else {
            streamConfig.width = Int(targetDisplay.width)
            streamConfig.height = Int(targetDisplay.height)
        }

        // Set frame rate
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.frameRate))

        // Set quality
        streamConfig.queueDepth = 5
        streamConfig.showsCursor = config.showCursor
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA

        // Set color space
        switch config.colorSpace {
        case .sRGB:
            streamConfig.colorSpaceName = CGColorSpace.sRGB
        case .displayP3:
            streamConfig.colorSpaceName = CGColorSpace.displayP3
        case .bt709:
            streamConfig.colorSpaceName = CGColorSpace.itur_709
        }

        configuration = streamConfig

        // Create stream output handler
        streamOutput = StreamOutput { [weak self] sampleBuffer in
            self?.processCapturedFrame(sampleBuffer)
        }

        // Create and start stream
        guard let filter = filter else {
            throw ScreenCaptureError.filterCreationFailed
        }

        stream = SCStream(filter: filter, configuration: streamConfig, delegate: nil)

        guard let stream = stream, let output = streamOutput else {
            throw ScreenCaptureError.streamCreationFailed
        }

        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))

        try await stream.startCapture()

        isCapturing = true
        startStatsTimer()
    }

    // MARK: - Start Window Capture
    func startWindowCapture(
        window: SCWindow,
        config: StreamConfig = .default,
        frameHandler: @escaping (CMSampleBuffer) -> Void
    ) async throws {
        guard !isCapturing else { return }

        self.frameHandler = frameHandler

        // Create content filter for window
        filter = SCContentFilter(desktopIndependentWindow: window)

        // Configure stream
        let streamConfig = SCStreamConfiguration()
        streamConfig.width = Int(window.frame.width)
        streamConfig.height = Int(window.frame.height)
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.frameRate))
        streamConfig.queueDepth = 5
        streamConfig.showsCursor = config.showCursor
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA

        configuration = streamConfig

        // Create stream output handler
        streamOutput = StreamOutput { [weak self] sampleBuffer in
            self?.processCapturedFrame(sampleBuffer)
        }

        // Create and start stream
        guard let filter = filter else {
            throw ScreenCaptureError.filterCreationFailed
        }

        stream = SCStream(filter: filter, configuration: streamConfig, delegate: nil)

        guard let stream = stream, let output = streamOutput else {
            throw ScreenCaptureError.streamCreationFailed
        }

        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: .global(qos: .userInteractive))

        try await stream.startCapture()

        isCapturing = true
        startStatsTimer()
    }

    // MARK: - Stop Capture
    func stopCapture() async {
        guard isCapturing else { return }

        stopStatsTimer()

        do {
            try await stream?.stopCapture()
        } catch {
            captureError = error
        }

        stream = nil
        streamOutput = nil
        isCapturing = false
        frameHandler = nil
    }

    // MARK: - Update Configuration
    func updateConfiguration(_ config: StreamConfig) async throws {
        guard let stream = stream, isCapturing else { return }

        let streamConfig = SCStreamConfiguration()

        if let dimensions = config.resolution.dimensions {
            streamConfig.width = dimensions.width
            streamConfig.height = dimensions.height
        } else if let display = currentDisplay {
            streamConfig.width = Int(display.width)
            streamConfig.height = Int(display.height)
        }

        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(config.frameRate))
        streamConfig.showsCursor = config.showCursor

        try await stream.updateConfiguration(streamConfig)
        configuration = streamConfig
    }

    // MARK: - Private Methods
    private func processCapturedFrame(_ sampleBuffer: CMSampleBuffer) {
        let currentTime = CACurrentMediaTime()
        if lastFrameTime > 0 {
            let interval = currentTime - lastFrameTime
            frameRate = 1.0 / interval
        }
        lastFrameTime = currentTime
        frameCount += 1

        // Update stats
        Task { @MainActor in
            captureStats.framesCapture += 1
            if let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                let width = CVPixelBufferGetWidth(imageBuffer)
                let height = CVPixelBufferGetHeight(imageBuffer)
                captureStats.currentResolution = "\(width)x\(height)"
            }
        }

        // Call frame handler
        frameHandler?(sampleBuffer)
    }

    private func startStatsTimer() {
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.captureStats.currentFPS = self.frameRate
            }
        }
    }

    private func stopStatsTimer() {
        statsTimer?.invalidate()
        statsTimer = nil
    }
}

// MARK: - Stream Output Handler
private class StreamOutput: NSObject, SCStreamOutput {
    private let handler: (CMSampleBuffer) -> Void

    init(handler: @escaping (CMSampleBuffer) -> Void) {
        self.handler = handler
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        handler(sampleBuffer)
    }
}

// MARK: - Capture Stats
struct CaptureStats {
    var framesCapture: Int = 0
    var framesDropped: Int = 0
    var currentFPS: Double = 0
    var currentResolution: String = "Unknown"
    var bytesProcessed: Int64 = 0
}

// MARK: - Screen Capture Errors
enum ScreenCaptureError: Error, LocalizedError {
    case permissionDenied
    case noDisplayAvailable
    case filterCreationFailed
    case streamCreationFailed
    case captureAlreadyRunning
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen recording permission denied. Please grant permission in System Preferences > Privacy & Security > Screen Recording."
        case .noDisplayAvailable:
            return "No display available for capture"
        case .filterCreationFailed:
            return "Failed to create capture filter"
        case .streamCreationFailed:
            return "Failed to create capture stream"
        case .captureAlreadyRunning:
            return "Screen capture is already running"
        case .encodingFailed:
            return "Failed to encode captured frame"
        }
    }
}
