import Foundation
import UIKit

// MARK: - Touch Event
struct TouchEvent {
    let type: TouchEventType
    let location: CGPoint
    let normalizedLocation: CGPoint  // 0-1 coordinates
    let timestamp: Date
    let touchId: Int
    let force: CGFloat
    let phase: UITouch.Phase

    init(
        type: TouchEventType,
        location: CGPoint,
        viewSize: CGSize,
        touchId: Int = 0,
        force: CGFloat = 0,
        phase: UITouch.Phase = .ended
    ) {
        self.type = type
        self.location = location
        self.normalizedLocation = CGPoint(
            x: location.x / viewSize.width,
            y: location.y / viewSize.height
        )
        self.timestamp = Date()
        self.touchId = touchId
        self.force = force
        self.phase = phase
    }
}

// MARK: - Touch Event Type
enum TouchEventType {
    case tap
    case doubleTap
    case longPress
    case pan(translation: CGPoint, velocity: CGPoint)
    case pinch(scale: CGFloat, velocity: CGFloat)
    case rotation(angle: CGFloat, velocity: CGFloat)
    case twoFingerTap
    case threeFingerSwipe(direction: SwipeDirection)
}

// MARK: - Swipe Direction
enum SwipeDirection {
    case up
    case down
    case left
    case right
}

// MARK: - Input Event Callback
struct InputEventMessage {
    let type: MessageType
    let payload: Encodable
}

// MARK: - Touch Input Handler
class TouchInputHandler: ObservableObject {
    @Published var currentTouches: [Int: TouchEvent] = [:]
    @Published var lastGesture: TouchEventType?

    // Settings
    var tapSensitivity: Double = 1.0
    var scrollSensitivity: Double = 1.0
    var pinchSensitivity: Double = 1.0

    // Screen dimensions (for normalization)
    var remoteScreenSize: CGSize = CGSize(width: 1920, height: 1080)
    var localViewSize: CGSize = .zero

    // Callback for sending protocol messages
    var onSendMessage: ((MessageType, Encodable) -> Void)?

    // MARK: - Handle Tap
    func handleTap(at location: CGPoint) {
        let screenPoint = convertToRemoteCoordinates(location)
        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: .left,
            clickType: .click,
            clickCount: 1
        )
        onSendMessage?(.mouseClick, event)
        lastGesture = .tap
    }

    // MARK: - Handle Double Tap
    func handleDoubleTap(at location: CGPoint) {
        let screenPoint = convertToRemoteCoordinates(location)
        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: .left,
            clickType: .doubleClick,
            clickCount: 2
        )
        onSendMessage?(.mouseClick, event)
        lastGesture = .doubleTap
    }

    // MARK: - Handle Two-Finger Tap (Right Click)
    func handleTwoFingerTap(at location: CGPoint) {
        let screenPoint = convertToRemoteCoordinates(location)
        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: .right,
            clickType: .click,
            clickCount: 1
        )
        onSendMessage?(.mouseClick, event)
        lastGesture = .twoFingerTap
    }

    // MARK: - Handle Long Press (Start Drag)
    func handleLongPress(at location: CGPoint, phase: UIGestureRecognizer.State) {
        let screenPoint = convertToRemoteCoordinates(location)
        let clickType: MouseClickEvent.ClickType = phase == .began ? .down : .up
        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: .left,
            clickType: clickType,
            clickCount: 1
        )
        onSendMessage?(.mouseClick, event)
        lastGesture = .longPress
    }

    // MARK: - Handle Pan (Mouse Move or Scroll)
    func handlePan(translation: CGPoint, velocity: CGPoint, location: CGPoint, numberOfTouches: Int, state: UIGestureRecognizer.State) {
        if numberOfTouches == 1 {
            // Single finger = mouse move (trackpad mode) or drag
            handleMouseMove(translation: translation, location: location, state: state)
        } else if numberOfTouches == 2 {
            // Two fingers = scroll
            handleScroll(translation: translation, velocity: velocity)
        }
        lastGesture = .pan(translation: translation, velocity: velocity)
    }

    private func handleMouseMove(translation: CGPoint, location: CGPoint, state: UIGestureRecognizer.State) {
        // Convert delta to remote screen coordinates
        let deltaX = Double(translation.x) * Double(remoteScreenSize.width / localViewSize.width) * tapSensitivity
        let deltaY = Double(translation.y) * Double(remoteScreenSize.height / localViewSize.height) * tapSensitivity

        let event = MouseMoveEvent(deltaX: deltaX, deltaY: deltaY)
        onSendMessage?(.mouseMove, event)
    }

    private func handleScroll(translation: CGPoint, velocity: CGPoint) {
        let deltaX = Double(translation.x) * scrollSensitivity * -0.5
        let deltaY = Double(translation.y) * scrollSensitivity * -0.5

        let event = MouseScrollEvent(deltaX: deltaX, deltaY: deltaY)
        onSendMessage?(.mouseScroll, event)
    }

    // MARK: - Handle Pinch (Zoom)
    func handlePinch(scale: CGFloat, velocity: CGFloat, location: CGPoint) {
        // Convert pinch to Command +/- key events
        let isZoomIn = scale > 1.0

        // Send Command + or Command -
        let keyCode: UInt16 = isZoomIn ? 0x18 : 0x1B  // = or - key
        let event = KeyEvent(
            keyCode: keyCode,
            characters: nil,
            modifiers: [.command],
            eventType: .keyPress
        )
        onSendMessage?(.keyPress, event)
        lastGesture = .pinch(scale: scale, velocity: velocity)
    }

    // MARK: - Handle Three-Finger Swipe (Mission Control / App Switcher)
    func handleThreeFingerSwipe(direction: SwipeDirection) {
        var keyCode: UInt16 = 0

        switch direction {
        case .up:
            keyCode = 0x7E  // Up arrow - Mission Control
        case .down:
            keyCode = 0x7D  // Down arrow - App Exposé
        case .left:
            keyCode = 0x7B  // Left arrow - Previous space
        case .right:
            keyCode = 0x7C  // Right arrow - Next space
        }

        let event = KeyEvent(
            keyCode: keyCode,
            characters: nil,
            modifiers: [.control],
            eventType: .keyPress
        )
        onSendMessage?(.keyPress, event)
        lastGesture = .threeFingerSwipe(direction: direction)
    }

    // MARK: - Handle Key Press
    func handleKeyPress(keyCode: UInt16, modifiers: KeyModifiers = KeyModifiers()) {
        let event = KeyEvent(
            keyCode: keyCode,
            characters: nil,
            modifiers: modifiers,
            eventType: .keyPress
        )
        onSendMessage?(.keyPress, event)
    }

    // MARK: - Handle Text Input
    func handleTextInput(_ text: String) {
        for character in text {
            if let keyCode = keyCodeForCharacter(character) {
                let needsShift = character.isUppercase || shiftCharacters.contains(character)
                let modifiers = needsShift ? KeyModifiers.shift : KeyModifiers()

                let event = KeyEvent(
                    keyCode: keyCode,
                    characters: String(character),
                    modifiers: modifiers,
                    eventType: .keyPress
                )
                onSendMessage?(.keyPress, event)
            }
        }
    }

    // MARK: - Coordinate Conversion
    func convertToRemoteCoordinates(_ localPoint: CGPoint) -> CGPoint {
        guard localViewSize.width > 0, localViewSize.height > 0 else {
            return localPoint
        }

        let x = localPoint.x / localViewSize.width * remoteScreenSize.width
        let y = localPoint.y / localViewSize.height * remoteScreenSize.height

        return CGPoint(x: x, y: y)
    }

    // MARK: - Key Code Mapping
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
}
