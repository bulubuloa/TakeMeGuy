import Foundation
import CoreGraphics
import AppKit

// MARK: - Input Service
class InputService: ObservableObject {
    // MARK: - Published Properties
    @Published private(set) var isEnabled = false
    @Published private(set) var lastError: InputError?
    @Published private(set) var inputStats = InputStats()

    // MARK: - Private Properties
    private var eventSource: CGEventSource?
    private let inputQueue = DispatchQueue(label: "com.takemeguy.input", qos: .userInteractive)
    private var currentModifiers: CGEventFlags = []
    private var mousePosition: CGPoint = .zero

    // MARK: - Initialization
    init() {
        setupEventSource()
    }

    private func setupEventSource() {
        eventSource = CGEventSource(stateID: .combinedSessionState)
    }

    // MARK: - Enable/Disable
    func enable() -> Bool {
        guard checkAccessibilityPermission() else {
            lastError = .accessibilityPermissionDenied
            return false
        }

        isEnabled = true
        return true
    }

    func disable() {
        isEnabled = false
    }

    // MARK: - Permission Check
    func checkAccessibilityPermission() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Mouse Movement
    func moveMouse(to point: CGPoint) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performMouseMove(to: point)
        }
    }

    func moveMouseRelative(deltaX: Double, deltaY: Double) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            guard let self = self else { return }
            let newX = self.mousePosition.x + deltaX
            let newY = self.mousePosition.y + deltaY
            self.performMouseMove(to: CGPoint(x: newX, y: newY))
        }
    }

    private func performMouseMove(to point: CGPoint) {
        guard let event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else {
            return
        }

        event.flags = currentModifiers
        event.post(tap: .cghidEventTap)
        mousePosition = point
        inputStats.mouseMovements += 1
    }

    // MARK: - Mouse Clicks
    func mouseDown(at point: CGPoint, button: CGMouseButton = .left) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performMouseDown(at: point, button: button)
        }
    }

    func mouseUp(at point: CGPoint, button: CGMouseButton = .left) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performMouseUp(at: point, button: button)
        }
    }

    func click(at point: CGPoint, button: CGMouseButton = .left, clickCount: Int = 1) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performClick(at: point, button: button, clickCount: clickCount)
        }
    }

    func doubleClick(at point: CGPoint, button: CGMouseButton = .left) {
        click(at: point, button: button, clickCount: 2)
    }

    func rightClick(at point: CGPoint) {
        click(at: point, button: .right)
    }

    private func performMouseDown(at point: CGPoint, button: CGMouseButton) {
        let eventType: CGEventType = {
            switch button {
            case .left: return .leftMouseDown
            case .right: return .rightMouseDown
            case .center: return .otherMouseDown
            @unknown default: return .leftMouseDown
            }
        }()

        guard let event = CGEvent(mouseEventSource: eventSource, mouseType: eventType, mouseCursorPosition: point, mouseButton: button) else {
            return
        }

        event.flags = currentModifiers
        event.post(tap: .cghidEventTap)
        mousePosition = point
        inputStats.mouseClicks += 1
    }

    private func performMouseUp(at point: CGPoint, button: CGMouseButton) {
        let eventType: CGEventType = {
            switch button {
            case .left: return .leftMouseUp
            case .right: return .rightMouseUp
            case .center: return .otherMouseUp
            @unknown default: return .leftMouseUp
            }
        }()

        guard let event = CGEvent(mouseEventSource: eventSource, mouseType: eventType, mouseCursorPosition: point, mouseButton: button) else {
            return
        }

        event.flags = currentModifiers
        event.post(tap: .cghidEventTap)
        mousePosition = point
    }

    private func performClick(at point: CGPoint, button: CGMouseButton, clickCount: Int) {
        let downType: CGEventType
        let upType: CGEventType

        switch button {
        case .left:
            downType = .leftMouseDown
            upType = .leftMouseUp
        case .right:
            downType = .rightMouseDown
            upType = .rightMouseUp
        case .center:
            downType = .otherMouseDown
            upType = .otherMouseUp
        @unknown default:
            downType = .leftMouseDown
            upType = .leftMouseUp
        }

        guard let downEvent = CGEvent(mouseEventSource: eventSource, mouseType: downType, mouseCursorPosition: point, mouseButton: button),
              let upEvent = CGEvent(mouseEventSource: eventSource, mouseType: upType, mouseCursorPosition: point, mouseButton: button) else {
            return
        }

        downEvent.flags = currentModifiers
        upEvent.flags = currentModifiers

        downEvent.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        upEvent.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))

        downEvent.post(tap: .cghidEventTap)
        upEvent.post(tap: .cghidEventTap)

        mousePosition = point
        inputStats.mouseClicks += 1
    }

    // MARK: - Mouse Dragging
    func drag(from start: CGPoint, to end: CGPoint, button: CGMouseButton = .left) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performDrag(from: start, to: end, button: button)
        }
    }

    private func performDrag(from start: CGPoint, to end: CGPoint, button: CGMouseButton) {
        let dragType: CGEventType = {
            switch button {
            case .left: return .leftMouseDragged
            case .right: return .rightMouseDragged
            case .center: return .otherMouseDragged
            @unknown default: return .leftMouseDragged
            }
        }()

        // Mouse down at start
        performMouseDown(at: start, button: button)

        // Drag to end
        guard let dragEvent = CGEvent(mouseEventSource: eventSource, mouseType: dragType, mouseCursorPosition: end, mouseButton: button) else {
            performMouseUp(at: end, button: button)
            return
        }

        dragEvent.flags = currentModifiers
        dragEvent.post(tap: .cghidEventTap)

        // Mouse up at end
        performMouseUp(at: end, button: button)
        mousePosition = end
    }

    // MARK: - Mouse Scrolling
    func scroll(deltaX: Double, deltaY: Double) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performScroll(deltaX: deltaX, deltaY: deltaY)
        }
    }

    private func performScroll(deltaX: Double, deltaY: Double) {
        guard let event = CGEvent(scrollWheelEvent2Source: eventSource, units: .pixel, wheelCount: 2, wheel1: Int32(deltaY), wheel2: Int32(deltaX), wheel3: 0) else {
            return
        }

        event.post(tap: .cghidEventTap)
        inputStats.scrollEvents += 1
    }

    // MARK: - Keyboard Events
    func keyDown(keyCode: UInt16, modifiers: CGEventFlags? = nil) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performKeyDown(keyCode: keyCode, modifiers: modifiers)
        }
    }

    func keyUp(keyCode: UInt16, modifiers: CGEventFlags? = nil) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performKeyUp(keyCode: keyCode, modifiers: modifiers)
        }
    }

    func keyPress(keyCode: UInt16, modifiers: CGEventFlags? = nil) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performKeyPress(keyCode: keyCode, modifiers: modifiers)
        }
    }

    func typeText(_ text: String) {
        guard isEnabled else { return }

        inputQueue.async { [weak self] in
            self?.performTypeText(text)
        }
    }

    private func performKeyDown(keyCode: UInt16, modifiers: CGEventFlags?) {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true) else {
            return
        }

        if let mods = modifiers {
            event.flags = mods
        } else {
            event.flags = currentModifiers
        }

        event.post(tap: .cghidEventTap)
        inputStats.keyPresses += 1
    }

    private func performKeyUp(keyCode: UInt16, modifiers: CGEventFlags?) {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false) else {
            return
        }

        if let mods = modifiers {
            event.flags = mods
        } else {
            event.flags = currentModifiers
        }

        event.post(tap: .cghidEventTap)
    }

    private func performKeyPress(keyCode: UInt16, modifiers: CGEventFlags?) {
        performKeyDown(keyCode: keyCode, modifiers: modifiers)
        Thread.sleep(forTimeInterval: 0.01)  // Small delay between down and up
        performKeyUp(keyCode: keyCode, modifiers: modifiers)
    }

    private func performTypeText(_ text: String) {
        for character in text {
            if let keyCode = keyCodeForCharacter(character) {
                let needsShift = character.isUppercase || shiftCharacters.contains(character)
                let modifiers: CGEventFlags = needsShift ? .maskShift : []
                performKeyPress(keyCode: keyCode, modifiers: modifiers)
                Thread.sleep(forTimeInterval: 0.02)  // Delay between characters
            }
        }
    }

    // MARK: - Modifier Keys
    func setModifiers(_ modifiers: CGEventFlags) {
        currentModifiers = modifiers
    }

    func pressModifier(_ modifier: CGEventFlags) {
        currentModifiers.insert(modifier)
    }

    func releaseModifier(_ modifier: CGEventFlags) {
        currentModifiers.remove(modifier)
    }

    func releaseAllModifiers() {
        currentModifiers = []
    }

    // MARK: - Helper Functions
    private let shiftCharacters: Set<Character> = Set("~!@#$%^&*()_+{}|:\"<>?")

    private func keyCodeForCharacter(_ character: Character) -> UInt16? {
        let lowercase = character.lowercased().first ?? character
        let keyMap: [Character: UInt16] = [
            "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04,
            "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09,
            "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F,
            "y": 0x10, "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14,
            "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18, "9": 0x19,
            "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E,
            "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22, "p": 0x23,
            "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
            "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E,
            ".": 0x2F, "`": 0x32, " ": 0x31, "\n": 0x24, "\t": 0x30
        ]

        return keyMap[lowercase]
    }

    // MARK: - Process Input Event
    func processInputEvent(_ event: MacInputEvent) {
        switch event.type {
        case .mouseMove:
            if let mouseEvent = event.mouseEvent {
                moveMouse(to: mouseEvent.point)
            }
        case .mouseDown:
            if let mouseEvent = event.mouseEvent {
                mouseDown(at: mouseEvent.point, button: mouseEvent.button.cgButton)
            }
        case .mouseUp:
            if let mouseEvent = event.mouseEvent {
                mouseUp(at: mouseEvent.point, button: mouseEvent.button.cgButton)
            }
        case .mouseClick:
            if let mouseEvent = event.mouseEvent {
                click(at: mouseEvent.point, button: mouseEvent.button.cgButton, clickCount: mouseEvent.clickCount)
            }
        case .mouseDrag:
            // Drag events are handled via mouseDown/mouseMove/mouseUp
            break
        case .mouseScroll:
            if let mouseEvent = event.mouseEvent {
                scroll(deltaX: mouseEvent.scrollDeltaX, deltaY: mouseEvent.scrollDeltaY)
            }
        case .keyDown:
            if let keyEvent = event.keyEvent {
                let modifiers = ModifierKeyState(rawValue: event.modifiers).cgEventFlags
                keyDown(keyCode: keyEvent.keyCode, modifiers: modifiers)
            }
        case .keyUp:
            if let keyEvent = event.keyEvent {
                let modifiers = ModifierKeyState(rawValue: event.modifiers).cgEventFlags
                keyUp(keyCode: keyEvent.keyCode, modifiers: modifiers)
            }
        case .keyPress:
            if let keyEvent = event.keyEvent {
                let modifiers = ModifierKeyState(rawValue: event.modifiers).cgEventFlags
                keyPress(keyCode: keyEvent.keyCode, modifiers: modifiers)
            }
        case .modifierChanged:
            let modifiers = ModifierKeyState(rawValue: event.modifiers).cgEventFlags
            setModifiers(modifiers)
        }
    }
}

// MARK: - Input Stats
struct InputStats {
    var mouseMovements: Int = 0
    var mouseClicks: Int = 0
    var scrollEvents: Int = 0
    var keyPresses: Int = 0

    mutating func reset() {
        mouseMovements = 0
        mouseClicks = 0
        scrollEvents = 0
        keyPresses = 0
    }
}

// MARK: - Input Error
enum InputError: Error, LocalizedError {
    case accessibilityPermissionDenied
    case eventCreationFailed
    case eventPostFailed

    var errorDescription: String? {
        switch self {
        case .accessibilityPermissionDenied:
            return "Accessibility permission denied. Please grant permission in System Preferences > Privacy & Security > Accessibility."
        case .eventCreationFailed:
            return "Failed to create input event"
        case .eventPostFailed:
            return "Failed to post input event"
        }
    }
}
