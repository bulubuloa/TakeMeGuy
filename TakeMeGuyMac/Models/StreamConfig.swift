import Foundation
import CoreGraphics
import ScreenCaptureKit

// MARK: - Stream Configuration
struct StreamConfig: Codable {
    var captureType: CaptureType
    var displayId: CGDirectDisplayID?
    var windowId: CGWindowID?
    var resolution: Resolution
    var frameRate: Int
    var bitrate: Int
    var quality: Quality
    var showCursor: Bool
    var captureAudio: Bool
    var audioSampleRate: Int
    var colorSpace: ColorSpace

    enum CaptureType: String, Codable {
        case display
        case window
        case application
    }

    enum Resolution: String, Codable, CaseIterable {
        case native
        case hd1080  // 1920x1080
        case hd720   // 1280x720
        case sd480   // 854x480
        case custom

        var dimensions: (width: Int, height: Int)? {
            switch self {
            case .native: return nil
            case .hd1080: return (1920, 1080)
            case .hd720: return (1280, 720)
            case .sd480: return (854, 480)
            case .custom: return nil
            }
        }

        var displayName: String {
            switch self {
            case .native: return "Native"
            case .hd1080: return "1080p HD"
            case .hd720: return "720p HD"
            case .sd480: return "480p SD"
            case .custom: return "Custom"
            }
        }
    }

    enum Quality: String, Codable, CaseIterable {
        case low
        case medium
        case high
        case ultra

        var compressionRatio: Double {
            switch self {
            case .low: return 0.3
            case .medium: return 0.5
            case .high: return 0.7
            case .ultra: return 0.9
            }
        }

        var displayName: String {
            switch self {
            case .low: return "Low"
            case .medium: return "Medium"
            case .high: return "High"
            case .ultra: return "Ultra"
            }
        }
    }

    enum ColorSpace: String, Codable, CaseIterable {
        case sRGB
        case displayP3
        case bt709

        var displayName: String {
            switch self {
            case .sRGB: return "sRGB"
            case .displayP3: return "Display P3"
            case .bt709: return "BT.709"
            }
        }
    }

    // Default configurations
    static let `default` = StreamConfig(
        captureType: .display,
        displayId: CGMainDisplayID(),
        windowId: nil,
        resolution: .native,
        frameRate: 30,
        bitrate: 5_000_000,
        quality: .high,
        showCursor: true,
        captureAudio: false,
        audioSampleRate: 44100,
        colorSpace: .sRGB
    )

    static let lowBandwidth = StreamConfig(
        captureType: .display,
        displayId: CGMainDisplayID(),
        windowId: nil,
        resolution: .hd720,
        frameRate: 24,
        bitrate: 2_000_000,
        quality: .medium,
        showCursor: true,
        captureAudio: false,
        audioSampleRate: 44100,
        colorSpace: .sRGB
    )

    static let highQuality = StreamConfig(
        captureType: .display,
        displayId: CGMainDisplayID(),
        windowId: nil,
        resolution: .native,
        frameRate: 60,
        bitrate: 15_000_000,
        quality: .ultra,
        showCursor: true,
        captureAudio: true,
        audioSampleRate: 48000,
        colorSpace: .displayP3
    )

    // Computed properties
    var estimatedBandwidth: Int {
        // Rough estimate based on bitrate + overhead
        return Int(Double(bitrate) * 1.1)
    }

    var displayName: String {
        "\(resolution.displayName) @ \(frameRate)fps"
    }
}

// MARK: - Display Info
struct DisplayInfo: Identifiable {
    let id: CGDirectDisplayID
    let name: String
    let width: Int
    let height: Int
    let isMain: Bool
    let isBuiltIn: Bool
    let refreshRate: Double

    var resolution: String {
        "\(width) x \(height)"
    }

    var aspectRatio: String {
        let gcd = gcdFunc(width, height)
        return "\(width/gcd):\(height/gcd)"
    }

    private func gcdFunc(_ a: Int, _ b: Int) -> Int {
        return b == 0 ? a : gcdFunc(b, a % b)
    }

    static func getAvailableDisplays() -> [DisplayInfo] {
        var displays: [DisplayInfo] = []
        var displayCount: UInt32 = 0

        CGGetActiveDisplayList(0, nil, &displayCount)
        var activeDisplays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &activeDisplays, &displayCount)

        for displayId in activeDisplays {
            let mode = CGDisplayCopyDisplayMode(displayId)
            let width = Int(CGDisplayPixelsWide(displayId))
            let height = Int(CGDisplayPixelsHigh(displayId))
            let isMain = CGDisplayIsMain(displayId) != 0
            let isBuiltIn = CGDisplayIsBuiltin(displayId) != 0
            let refreshRate = mode?.refreshRate ?? 60.0

            let name = isMain ? "Main Display" : (isBuiltIn ? "Built-in Display" : "External Display \(displayId)")

            displays.append(DisplayInfo(
                id: displayId,
                name: name,
                width: width,
                height: height,
                isMain: isMain,
                isBuiltIn: isBuiltIn,
                refreshRate: refreshRate
            ))
        }

        return displays
    }
}

// MARK: - Window Info
struct WindowInfo: Identifiable {
    let id: CGWindowID
    let name: String
    let ownerName: String
    let ownerPID: Int32
    let bounds: CGRect
    let isOnScreen: Bool

    var displayName: String {
        if name.isEmpty {
            return ownerName
        }
        return "\(ownerName) - \(name)"
    }

    static func getAvailableWindows() -> [WindowInfo] {
        var windows: [WindowInfo] = []

        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return windows
        }

        for windowInfo in windowList {
            guard let windowId = windowInfo[kCGWindowNumber as String] as? CGWindowID,
                  let ownerName = windowInfo[kCGWindowOwnerName as String] as? String,
                  let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? Int32,
                  let boundsDict = windowInfo[kCGWindowBounds as String] as? [String: CGFloat] else {
                continue
            }

            // Skip small windows and system UI elements
            let bounds = CGRect(
                x: boundsDict["X"] ?? 0,
                y: boundsDict["Y"] ?? 0,
                width: boundsDict["Width"] ?? 0,
                height: boundsDict["Height"] ?? 0
            )

            guard bounds.width >= 100 && bounds.height >= 100 else { continue }

            let name = windowInfo[kCGWindowName as String] as? String ?? ""
            let isOnScreen = windowInfo[kCGWindowIsOnscreen as String] as? Bool ?? false

            windows.append(WindowInfo(
                id: windowId,
                name: name,
                ownerName: ownerName,
                ownerPID: ownerPID,
                bounds: bounds,
                isOnScreen: isOnScreen
            ))
        }

        return windows
    }
}

// MARK: - Encoder Settings
struct EncoderSettings: Codable {
    var codec: VideoCodec
    var profile: H264Profile
    var level: H264Level
    var keyFrameInterval: Int
    var bFrameCount: Int
    var entropyMode: EntropyMode
    var allowBFrames: Bool
    var realtime: Bool

    enum VideoCodec: String, Codable, CaseIterable {
        case h264
        case hevc

        var displayName: String {
            switch self {
            case .h264: return "H.264"
            case .hevc: return "HEVC (H.265)"
            }
        }
    }

    enum H264Profile: String, Codable, CaseIterable {
        case baseline
        case main
        case high

        var displayName: String {
            switch self {
            case .baseline: return "Baseline"
            case .main: return "Main"
            case .high: return "High"
            }
        }
    }

    enum H264Level: String, Codable, CaseIterable {
        case level31 = "3.1"
        case level40 = "4.0"
        case level41 = "4.1"
        case level50 = "5.0"
        case level51 = "5.1"

        var displayName: String { rawValue }
    }

    enum EntropyMode: String, Codable, CaseIterable {
        case cavlc
        case cabac

        var displayName: String {
            switch self {
            case .cavlc: return "CAVLC"
            case .cabac: return "CABAC"
            }
        }
    }

    static let `default` = EncoderSettings(
        codec: .h264,
        profile: .high,
        level: .level41,
        keyFrameInterval: 30,
        bFrameCount: 0,
        entropyMode: .cabac,
        allowBFrames: false,
        realtime: true
    )

    static let highQuality = EncoderSettings(
        codec: .h264,
        profile: .high,
        level: .level51,
        keyFrameInterval: 60,
        bFrameCount: 2,
        entropyMode: .cabac,
        allowBFrames: true,
        realtime: false
    )
}
