import Foundation
import CoreGraphics

// MARK: - Input Event Types
enum InputEventType: String, Codable {
    case mouseMove
    case mouseDown
    case mouseUp
    case mouseClick
    case mouseDrag
    case mouseScroll
    case keyDown
    case keyUp
    case keyPress
    case modifierChanged
}

// MARK: - Mac Input Event
struct MacInputEvent: Codable {
    let type: InputEventType
    let timestamp: Date
    let mouseEvent: MacMouseEvent?
    let keyEvent: MacKeyEvent?
    let modifiers: UInt64

    init(type: InputEventType, mouseEvent: MacMouseEvent? = nil, keyEvent: MacKeyEvent? = nil, modifiers: UInt64 = 0) {
        self.type = type
        self.timestamp = Date()
        self.mouseEvent = mouseEvent
        self.keyEvent = keyEvent
        self.modifiers = modifiers
    }
}

// MARK: - Mac Mouse Event
struct MacMouseEvent: Codable {
    let x: Double
    let y: Double
    let button: MouseButton
    let clickCount: Int
    let deltaX: Double
    let deltaY: Double
    let scrollDeltaX: Double
    let scrollDeltaY: Double

    enum MouseButton: Int, Codable {
        case none = -1
        case left = 0
        case right = 1
        case middle = 2
        case other = 3

        var cgButton: CGMouseButton {
            switch self {
            case .left, .none: return .left
            case .right: return .right
            case .middle, .other: return .center
            }
        }
    }

    init(
        x: Double,
        y: Double,
        button: MouseButton = .none,
        clickCount: Int = 0,
        deltaX: Double = 0,
        deltaY: Double = 0,
        scrollDeltaX: Double = 0,
        scrollDeltaY: Double = 0
    ) {
        self.x = x
        self.y = y
        self.button = button
        self.clickCount = clickCount
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.scrollDeltaX = scrollDeltaX
        self.scrollDeltaY = scrollDeltaY
    }

    var point: CGPoint {
        CGPoint(x: x, y: y)
    }
}

// MARK: - Mac Key Event
struct MacKeyEvent: Codable {
    let keyCode: UInt16
    let characters: String?
    let charactersIgnoringModifiers: String?
    let isRepeat: Bool

    init(keyCode: UInt16, characters: String? = nil, charactersIgnoringModifiers: String? = nil, isRepeat: Bool = false) {
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.isRepeat = isRepeat
    }
}

// MARK: - Input Event Queue
class InputEventQueue {
    private var queue: [MacInputEvent] = []
    private let lock = NSLock()
    private let maxQueueSize: Int

    init(maxSize: Int = 100) {
        self.maxQueueSize = maxSize
    }

    func enqueue(_ event: MacInputEvent) {
        lock.lock()
        defer { lock.unlock() }

        if queue.count >= maxQueueSize {
            queue.removeFirst()
        }
        queue.append(event)
    }

    func dequeue() -> MacInputEvent? {
        lock.lock()
        defer { lock.unlock() }

        return queue.isEmpty ? nil : queue.removeFirst()
    }

    func dequeueAll() -> [MacInputEvent] {
        lock.lock()
        defer { lock.unlock() }

        let events = queue
        queue.removeAll()
        return events
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        queue.removeAll()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return queue.count
    }

    var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return queue.isEmpty
    }
}

// MARK: - Input Coordinate Converter
struct InputCoordinateConverter {
    let sourceWidth: Double
    let sourceHeight: Double
    let targetWidth: Double
    let targetHeight: Double

    // Convert normalized coordinates (0-1) to target screen coordinates
    func normalizedToTarget(x: Double, y: Double) -> CGPoint {
        CGPoint(x: x * targetWidth, y: y * targetHeight)
    }

    // Convert source coordinates to target coordinates
    func sourceToTarget(x: Double, y: Double) -> CGPoint {
        let normalizedX = x / sourceWidth
        let normalizedY = y / sourceHeight
        return normalizedToTarget(x: normalizedX, y: normalizedY)
    }

    // Convert target coordinates to source coordinates
    func targetToSource(x: Double, y: Double) -> CGPoint {
        let normalizedX = x / targetWidth
        let normalizedY = y / targetHeight
        return CGPoint(x: normalizedX * sourceWidth, y: normalizedY * sourceHeight)
    }

    // Scale delta values from source to target
    func scaleDelta(deltaX: Double, deltaY: Double) -> (x: Double, y: Double) {
        let scaleX = targetWidth / sourceWidth
        let scaleY = targetHeight / sourceHeight
        return (deltaX * scaleX, deltaY * scaleY)
    }
}

// MARK: - Modifier Key State
struct ModifierKeyState: OptionSet {
    let rawValue: UInt64

    static let shift     = ModifierKeyState(rawValue: 1 << 0)
    static let control   = ModifierKeyState(rawValue: 1 << 1)
    static let option    = ModifierKeyState(rawValue: 1 << 2)
    static let command   = ModifierKeyState(rawValue: 1 << 3)
    static let capsLock  = ModifierKeyState(rawValue: 1 << 4)
    static let function  = ModifierKeyState(rawValue: 1 << 5)

    var cgEventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if contains(.shift)    { flags.insert(.maskShift) }
        if contains(.control)  { flags.insert(.maskControl) }
        if contains(.option)   { flags.insert(.maskAlternate) }
        if contains(.command)  { flags.insert(.maskCommand) }
        if contains(.capsLock) { flags.insert(.maskAlphaShift) }
        if contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    init(from flags: CGEventFlags) {
        var value: UInt64 = 0
        if flags.contains(.maskShift)      { value |= ModifierKeyState.shift.rawValue }
        if flags.contains(.maskControl)    { value |= ModifierKeyState.control.rawValue }
        if flags.contains(.maskAlternate)  { value |= ModifierKeyState.option.rawValue }
        if flags.contains(.maskCommand)    { value |= ModifierKeyState.command.rawValue }
        if flags.contains(.maskAlphaShift) { value |= ModifierKeyState.capsLock.rawValue }
        if flags.contains(.maskSecondaryFn){ value |= ModifierKeyState.function.rawValue }
        self.rawValue = value
    }
}

// MARK: - Input Event Builder
class InputEventBuilder {
    static func mouseMove(to point: CGPoint, delta: CGPoint? = nil) -> MacInputEvent {
        let mouseEvent = MacMouseEvent(
            x: Double(point.x),
            y: Double(point.y),
            deltaX: Double(delta?.x ?? 0),
            deltaY: Double(delta?.y ?? 0)
        )
        return MacInputEvent(type: .mouseMove, mouseEvent: mouseEvent)
    }

    static func mouseClick(at point: CGPoint, button: MacMouseEvent.MouseButton = .left, clickCount: Int = 1) -> MacInputEvent {
        let mouseEvent = MacMouseEvent(
            x: Double(point.x),
            y: Double(point.y),
            button: button,
            clickCount: clickCount
        )
        return MacInputEvent(type: .mouseClick, mouseEvent: mouseEvent)
    }

    static func mouseDown(at point: CGPoint, button: MacMouseEvent.MouseButton = .left) -> MacInputEvent {
        let mouseEvent = MacMouseEvent(
            x: Double(point.x),
            y: Double(point.y),
            button: button
        )
        return MacInputEvent(type: .mouseDown, mouseEvent: mouseEvent)
    }

    static func mouseUp(at point: CGPoint, button: MacMouseEvent.MouseButton = .left) -> MacInputEvent {
        let mouseEvent = MacMouseEvent(
            x: Double(point.x),
            y: Double(point.y),
            button: button
        )
        return MacInputEvent(type: .mouseUp, mouseEvent: mouseEvent)
    }

    static func mouseScroll(deltaX: Double, deltaY: Double, at point: CGPoint? = nil) -> MacInputEvent {
        let mouseEvent = MacMouseEvent(
            x: Double(point?.x ?? 0),
            y: Double(point?.y ?? 0),
            scrollDeltaX: deltaX,
            scrollDeltaY: deltaY
        )
        return MacInputEvent(type: .mouseScroll, mouseEvent: mouseEvent)
    }

    static func keyPress(keyCode: UInt16, characters: String? = nil, modifiers: ModifierKeyState = []) -> MacInputEvent {
        let keyEvent = MacKeyEvent(keyCode: keyCode, characters: characters)
        return MacInputEvent(type: .keyPress, keyEvent: keyEvent, modifiers: modifiers.rawValue)
    }

    static func keyDown(keyCode: UInt16, characters: String? = nil, modifiers: ModifierKeyState = []) -> MacInputEvent {
        let keyEvent = MacKeyEvent(keyCode: keyCode, characters: characters)
        return MacInputEvent(type: .keyDown, keyEvent: keyEvent, modifiers: modifiers.rawValue)
    }

    static func keyUp(keyCode: UInt16, characters: String? = nil, modifiers: ModifierKeyState = []) -> MacInputEvent {
        let keyEvent = MacKeyEvent(keyCode: keyCode, characters: characters)
        return MacInputEvent(type: .keyUp, keyEvent: keyEvent, modifiers: modifiers.rawValue)
    }
}
