import Foundation
import CoreGraphics

// MARK: - Mouse Events
struct MouseMoveEvent: Codable {
    let x: Double
    let y: Double
    let deltaX: Double?
    let deltaY: Double?
    let isAbsolute: Bool  // true = absolute position, false = relative movement

    init(x: Double, y: Double, isAbsolute: Bool = true) {
        self.x = x
        self.y = y
        self.deltaX = nil
        self.deltaY = nil
        self.isAbsolute = isAbsolute
    }

    init(deltaX: Double, deltaY: Double) {
        self.x = 0
        self.y = 0
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.isAbsolute = false
    }
}

struct MouseClickEvent: Codable {
    let x: Double
    let y: Double
    let button: MouseButton
    let clickType: ClickType
    let clickCount: Int

    enum MouseButton: String, Codable {
        case left
        case right
        case middle
    }

    enum ClickType: String, Codable {
        case down
        case up
        case click  // down + up
        case doubleClick
    }

    init(x: Double, y: Double, button: MouseButton = .left, clickType: ClickType = .click, clickCount: Int = 1) {
        self.x = x
        self.y = y
        self.button = button
        self.clickType = clickType
        self.clickCount = clickCount
    }
}

struct MouseScrollEvent: Codable {
    let deltaX: Double
    let deltaY: Double
    let x: Double?  // Optional position for scroll
    let y: Double?

    init(deltaX: Double, deltaY: Double, x: Double? = nil, y: Double? = nil) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.x = x
        self.y = y
    }
}

struct MouseDragEvent: Codable {
    let startX: Double
    let startY: Double
    let endX: Double
    let endY: Double
    let button: MouseClickEvent.MouseButton

    init(startX: Double, startY: Double, endX: Double, endY: Double, button: MouseClickEvent.MouseButton = .left) {
        self.startX = startX
        self.startY = startY
        self.endX = endX
        self.endY = endY
        self.button = button
    }
}

// MARK: - Keyboard Events
struct KeyEvent: Codable {
    let keyCode: UInt16
    let characters: String?
    let modifiers: KeyModifiers
    let eventType: KeyEventType

    enum KeyEventType: String, Codable {
        case keyDown
        case keyUp
        case keyPress  // down + up
    }

    init(keyCode: UInt16, characters: String? = nil, modifiers: KeyModifiers = KeyModifiers(), eventType: KeyEventType = .keyPress) {
        self.keyCode = keyCode
        self.characters = characters
        self.modifiers = modifiers
        self.eventType = eventType
    }
}

struct KeyModifiers: Codable, OptionSet {
    let rawValue: Int

    static let shift = KeyModifiers(rawValue: 1 << 0)
    static let control = KeyModifiers(rawValue: 1 << 1)
    static let option = KeyModifiers(rawValue: 1 << 2)
    static let command = KeyModifiers(rawValue: 1 << 3)
    static let capsLock = KeyModifiers(rawValue: 1 << 4)
    static let function = KeyModifiers(rawValue: 1 << 5)

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    init() {
        self.rawValue = 0
    }

    #if os(macOS)
    init(from flags: CGEventFlags) {
        var value = 0
        if flags.contains(.maskShift) { value |= KeyModifiers.shift.rawValue }
        if flags.contains(.maskControl) { value |= KeyModifiers.control.rawValue }
        if flags.contains(.maskAlternate) { value |= KeyModifiers.option.rawValue }
        if flags.contains(.maskCommand) { value |= KeyModifiers.command.rawValue }
        if flags.contains(.maskAlphaShift) { value |= KeyModifiers.capsLock.rawValue }
        if flags.contains(.maskSecondaryFn) { value |= KeyModifiers.function.rawValue }
        self.rawValue = value
    }

    var toCGEventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.shift) { flags.insert(.maskShift) }
        if contains(.control) { flags.insert(.maskControl) }
        if contains(.option) { flags.insert(.maskAlternate) }
        if contains(.command) { flags.insert(.maskCommand) }
        if contains(.capsLock) { flags.insert(.maskAlphaShift) }
        if contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }
    #endif
}

// MARK: - Common Key Codes
enum CommonKeyCode: UInt16 {
    // Letters
    case a = 0x00, s = 0x01, d = 0x02, f = 0x03, h = 0x04
    case g = 0x05, z = 0x06, x = 0x07, c = 0x08, v = 0x09
    case b = 0x0B, q = 0x0C, w = 0x0D, e = 0x0E, r = 0x0F
    case y = 0x10, t = 0x11, one = 0x12, two = 0x13, three = 0x14
    case four = 0x15, six = 0x16, five = 0x17, equal = 0x18, nine = 0x19
    case seven = 0x1A, minus = 0x1B, eight = 0x1C, zero = 0x1D
    case rightBracket = 0x1E, o = 0x1F, u = 0x20, leftBracket = 0x21
    case i = 0x22, p = 0x23, l = 0x25, j = 0x26, quote = 0x27
    case k = 0x28, semicolon = 0x29, backslash = 0x2A, comma = 0x2B
    case slash = 0x2C, n = 0x2D, m = 0x2E, period = 0x2F
    case grave = 0x32

    // Special keys
    case returnKey = 0x24
    case tab = 0x30
    case space = 0x31
    case delete = 0x33
    case escape = 0x35
    case command = 0x37
    case shift = 0x38
    case capsLock = 0x39
    case option = 0x3A
    case control = 0x3B
    case rightShift = 0x3C
    case rightOption = 0x3D
    case rightControl = 0x3E
    case function = 0x3F

    // Arrow keys
    case leftArrow = 0x7B
    case rightArrow = 0x7C
    case downArrow = 0x7D
    case upArrow = 0x7E

    // Function keys
    case f1 = 0x7A, f2 = 0x78, f3 = 0x63, f4 = 0x76
    case f5 = 0x60, f6 = 0x61, f7 = 0x62, f8 = 0x64
    case f9 = 0x65, f10 = 0x6D, f11 = 0x67, f12 = 0x6F

    // Other
    case home = 0x73
    case pageUp = 0x74
    case forwardDelete = 0x75
    case end = 0x77
    case pageDown = 0x79
}

// MARK: - Touch to Input Mapping
struct TouchInputMapping {
    // Convert normalized touch coordinates (0-1) to screen coordinates
    static func normalizedToScreen(x: Double, y: Double, screenWidth: Double, screenHeight: Double) -> (x: Double, y: Double) {
        return (x: x * screenWidth, y: y * screenHeight)
    }

    // Convert iOS touch velocity to scroll delta
    static func velocityToScrollDelta(velocityX: Double, velocityY: Double, sensitivity: Double = 1.0) -> (deltaX: Double, deltaY: Double) {
        let multiplier = sensitivity * 0.1
        return (deltaX: velocityX * multiplier, deltaY: -velocityY * multiplier)
    }
}

// MARK: - Gesture Types for iOS
enum GestureType: String, Codable {
    case tap
    case doubleTap
    case twoFingerTap
    case longPress
    case pan
    case pinch
    case rotation
    case swipe
    case threeFingerSwipe
}

struct GestureEvent: Codable {
    let gestureType: GestureType
    let location: CGPoint
    let translation: CGPoint?
    let velocity: CGPoint?
    let scale: Double?
    let rotation: Double?
    let numberOfTouches: Int
    let state: GestureState

    enum GestureState: String, Codable {
        case began
        case changed
        case ended
        case cancelled
    }

    init(
        gestureType: GestureType,
        location: CGPoint,
        translation: CGPoint? = nil,
        velocity: CGPoint? = nil,
        scale: Double? = nil,
        rotation: Double? = nil,
        numberOfTouches: Int = 1,
        state: GestureState = .ended
    ) {
        self.gestureType = gestureType
        self.location = location
        self.translation = translation
        self.velocity = velocity
        self.scale = scale
        self.rotation = rotation
        self.numberOfTouches = numberOfTouches
        self.state = state
    }
}
