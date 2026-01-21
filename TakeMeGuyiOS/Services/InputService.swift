import Foundation
import UIKit
import Combine

// MARK: - iOS Input Service
class iOSInputService: ObservableObject {
    // MARK: - Published Properties
    @Published var inputMode: InputMode = .touch
    @Published var gestureSettings = GestureSettings.default
    @Published private(set) var inputStats = InputStats()

    // MARK: - Private Properties
    private var networkService: iOSNetworkService?
    private let inputQueue = DispatchQueue(label: "com.takemeguy.ios.input", qos: .userInteractive)
    private var remoteScreenSize: CGSize = CGSize(width: 1920, height: 1080)
    private var localViewSize: CGSize = .zero

    // MARK: - Input Mode
    enum InputMode {
        case touch       // Direct touch to mouse position
        case trackpad    // Relative movement like a trackpad
        case keyboard    // Keyboard focus mode
    }

    // MARK: - Initialization
    init() {}

    // MARK: - Set Network Service
    func setNetworkService(_ service: iOSNetworkService) {
        networkService = service
    }

    // MARK: - Configure Screen Size
    func configure(remoteSize: CGSize, localSize: CGSize) {
        remoteScreenSize = remoteSize
        localViewSize = localSize
    }

    // MARK: - Send Protocol Message
    private func sendMessage<T: Encodable>(_ type: MessageType, payload: T) {
        guard let networkService = networkService else { return }

        inputQueue.async {
            do {
                let message = try ProtocolMessage(type: type, encodable: payload)
                networkService.send(message)
            } catch {
                print("Failed to send input event: \(error)")
            }
        }
    }

    // MARK: - Mouse Events
    func sendMouseMove(to point: CGPoint) {
        let screenPoint = convertToRemoteCoordinates(point)
        let event = MouseMoveEvent(x: Double(screenPoint.x), y: Double(screenPoint.y), isAbsolute: true)
        sendMessage(.mouseMove, payload: event)
        inputStats.mouseMovements += 1
    }

    func sendMouseMoveRelative(deltaX: Double, deltaY: Double) {
        let scaledDeltaX = deltaX * Double(remoteScreenSize.width / localViewSize.width) * gestureSettings.tapSensitivity
        let scaledDeltaY = deltaY * Double(remoteScreenSize.height / localViewSize.height) * gestureSettings.tapSensitivity

        let event = MouseMoveEvent(deltaX: scaledDeltaX, deltaY: scaledDeltaY)
        sendMessage(.mouseMove, payload: event)
        inputStats.mouseMovements += 1
    }

    func sendClick(at point: CGPoint, button: MouseClickEvent.MouseButton = .left, clickCount: Int = 1) {
        let screenPoint = convertToRemoteCoordinates(point)
        let clickType: MouseClickEvent.ClickType = clickCount == 2 ? .doubleClick : .click

        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: button,
            clickType: clickType,
            clickCount: clickCount
        )
        sendMessage(.mouseClick, payload: event)
        inputStats.mouseClicks += 1
    }

    func sendDoubleClick(at point: CGPoint) {
        sendClick(at: point, clickCount: 2)
    }

    func sendRightClick(at point: CGPoint) {
        sendClick(at: point, button: .right)
    }

    func sendMouseDown(at point: CGPoint, button: MouseClickEvent.MouseButton = .left) {
        let screenPoint = convertToRemoteCoordinates(point)

        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: button,
            clickType: .down,
            clickCount: 1
        )
        sendMessage(.mouseClick, payload: event)
    }

    func sendMouseUp(at point: CGPoint, button: MouseClickEvent.MouseButton = .left) {
        let screenPoint = convertToRemoteCoordinates(point)

        let event = MouseClickEvent(
            x: Double(screenPoint.x),
            y: Double(screenPoint.y),
            button: button,
            clickType: .up,
            clickCount: 1
        )
        sendMessage(.mouseClick, payload: event)
    }

    func sendScroll(deltaX: Double, deltaY: Double) {
        var scrollX = deltaX * gestureSettings.scrollSensitivity
        var scrollY = deltaY * gestureSettings.scrollSensitivity

        if gestureSettings.invertScroll {
            scrollX = -scrollX
            scrollY = -scrollY
        }

        let event = MouseScrollEvent(deltaX: scrollX, deltaY: scrollY)
        sendMessage(.mouseScroll, payload: event)
        inputStats.scrollEvents += 1
    }

    // MARK: - Keyboard Events
    func sendKeyPress(keyCode: UInt16, modifiers: KeyModifiers = KeyModifiers()) {
        let event = KeyEvent(
            keyCode: keyCode,
            characters: nil,
            modifiers: modifiers,
            eventType: .keyPress
        )
        sendMessage(.keyPress, payload: event)
        inputStats.keyPresses += 1
    }

    func sendKeyDown(keyCode: UInt16, modifiers: KeyModifiers = KeyModifiers()) {
        let event = KeyEvent(
            keyCode: keyCode,
            characters: nil,
            modifiers: modifiers,
            eventType: .keyDown
        )
        sendMessage(.keyPress, payload: event)
    }

    func sendKeyUp(keyCode: UInt16, modifiers: KeyModifiers = KeyModifiers()) {
        let event = KeyEvent(
            keyCode: keyCode,
            characters: nil,
            modifiers: modifiers,
            eventType: .keyUp
        )
        sendMessage(.keyPress, payload: event)
    }

    func sendText(_ text: String) {
        for character in text {
            if let keyCode = keyCodeForCharacter(character) {
                let needsShift = character.isUppercase || shiftCharacters.contains(character)
                let modifiers = needsShift ? KeyModifiers.shift : KeyModifiers()

                sendKeyPress(keyCode: keyCode, modifiers: modifiers)

                // Small delay between characters
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }

    // MARK: - Special Keys
    func sendEscape() {
        sendKeyPress(keyCode: 0x35)
    }

    func sendTab() {
        sendKeyPress(keyCode: 0x30)
    }

    func sendReturn() {
        sendKeyPress(keyCode: 0x24)
    }

    func sendBackspace() {
        sendKeyPress(keyCode: 0x33)
    }

    func sendDelete() {
        sendKeyPress(keyCode: 0x75)
    }

    func sendArrowUp() {
        sendKeyPress(keyCode: 0x7E)
    }

    func sendArrowDown() {
        sendKeyPress(keyCode: 0x7D)
    }

    func sendArrowLeft() {
        sendKeyPress(keyCode: 0x7B)
    }

    func sendArrowRight() {
        sendKeyPress(keyCode: 0x7C)
    }

    func sendHome() {
        sendKeyPress(keyCode: 0x73)
    }

    func sendEnd() {
        sendKeyPress(keyCode: 0x77)
    }

    func sendPageUp() {
        sendKeyPress(keyCode: 0x74)
    }

    func sendPageDown() {
        sendKeyPress(keyCode: 0x79)
    }

    // MARK: - Keyboard Shortcuts
    func sendCopy() {
        sendKeyPress(keyCode: 0x08, modifiers: [.command])  // Cmd+C
    }

    func sendPaste() {
        sendKeyPress(keyCode: 0x09, modifiers: [.command])  // Cmd+V
    }

    func sendCut() {
        sendKeyPress(keyCode: 0x07, modifiers: [.command])  // Cmd+X
    }

    func sendUndo() {
        sendKeyPress(keyCode: 0x06, modifiers: [.command])  // Cmd+Z
    }

    func sendRedo() {
        sendKeyPress(keyCode: 0x06, modifiers: [.command, .shift])  // Cmd+Shift+Z
    }

    func sendSelectAll() {
        sendKeyPress(keyCode: 0x00, modifiers: [.command])  // Cmd+A
    }

    // MARK: - Coordinate Conversion
    private func convertToRemoteCoordinates(_ point: CGPoint) -> CGPoint {
        guard localViewSize.width > 0 && localViewSize.height > 0 else { return point }

        let scaleX = remoteScreenSize.width / localViewSize.width
        let scaleY = remoteScreenSize.height / localViewSize.height

        return CGPoint(
            x: point.x * scaleX,
            y: point.y * scaleY
        )
    }

    // MARK: - Key Code Mapping
    private let shiftCharacters: Set<Character> = ["!", "@", "#", "$", "%", "^", "&", "*", "(", ")", "_", "+", "{", "}", "|", ":", "\"", "<", ">", "?", "~"]

    private func keyCodeForCharacter(_ character: Character) -> UInt16? {
        let lowercase = character.lowercased()

        let keyMap: [String: UInt16] = [
            "a": 0x00, "b": 0x0B, "c": 0x08, "d": 0x02, "e": 0x0E,
            "f": 0x03, "g": 0x05, "h": 0x04, "i": 0x22, "j": 0x26,
            "k": 0x28, "l": 0x25, "m": 0x2E, "n": 0x2D, "o": 0x1F,
            "p": 0x23, "q": 0x0C, "r": 0x0F, "s": 0x01, "t": 0x11,
            "u": 0x20, "v": 0x09, "w": 0x0D, "x": 0x07, "y": 0x10,
            "z": 0x06,
            "0": 0x1D, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15,
            "5": 0x17, "6": 0x16, "7": 0x1A, "8": 0x1C, "9": 0x19,
            " ": 0x31,
            "-": 0x1B, "=": 0x18, "[": 0x21, "]": 0x1E,
            "\\": 0x2A, ";": 0x29, "'": 0x27, "`": 0x32,
            ",": 0x2B, ".": 0x2F, "/": 0x2C
        ]

        return keyMap[lowercase]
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

// MARK: - Gesture Settings
struct GestureSettings: Codable {
    var tapSensitivity: Double = 1.0
    var scrollSensitivity: Double = 1.0
    var pinchSensitivity: Double = 1.0
    var enableThreeFingerGestures: Bool = true
    var enablePinchToZoom: Bool = true
    var invertScroll: Bool = false
    var trackpadMode: Bool = false

    static let `default` = GestureSettings()
}
