import SwiftUI

// MARK: - Virtual Keyboard View
struct VirtualKeyboard: View {
    @ObservedObject var inputService: iOSInputService
    @State private var showFullKeyboard = false
    @State private var isShiftActive = false
    @State private var isCommandActive = false
    @State private var isOptionActive = false
    @State private var isControlActive = false

    var body: some View {
        VStack(spacing: 8) {
            // Modifier keys row
            HStack(spacing: 8) {
                ModifierKey(title: "ctrl", isActive: $isControlActive) {
                    isControlActive.toggle()
                }
                ModifierKey(title: "opt", isActive: $isOptionActive) {
                    isOptionActive.toggle()
                }
                ModifierKey(title: "cmd", isActive: $isCommandActive) {
                    isCommandActive.toggle()
                }
                ModifierKey(title: "shift", isActive: $isShiftActive) {
                    isShiftActive.toggle()
                }

                Spacer()

                // Toggle full keyboard
                Button(action: { showFullKeyboard.toggle() }) {
                    Image(systemName: showFullKeyboard ? "keyboard.chevron.compact.down" : "keyboard")
                        .font(.title2)
                }
                .buttonStyle(.bordered)
            }

            if showFullKeyboard {
                fullKeyboardView
            } else {
                compactToolbar
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }

    // MARK: - Compact Toolbar
    private var compactToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                // Common shortcuts
                ToolbarButton(title: "Esc", systemImage: "escape") {
                    inputService.sendEscape()
                }

                ToolbarButton(title: "Tab", systemImage: "arrow.right.to.line") {
                    inputService.sendTab()
                }

                Divider().frame(height: 30)

                // Arrow keys
                HStack(spacing: 4) {
                    ToolbarButton(systemImage: "arrow.left") {
                        inputService.sendArrowLeft()
                    }
                    ToolbarButton(systemImage: "arrow.up") {
                        inputService.sendArrowUp()
                    }
                    ToolbarButton(systemImage: "arrow.down") {
                        inputService.sendArrowDown()
                    }
                    ToolbarButton(systemImage: "arrow.right") {
                        inputService.sendArrowRight()
                    }
                }

                Divider().frame(height: 30)

                // Edit shortcuts
                ToolbarButton(title: "Copy", systemImage: "doc.on.doc") {
                    inputService.sendCopy()
                }
                ToolbarButton(title: "Paste", systemImage: "doc.on.clipboard") {
                    inputService.sendPaste()
                }
                ToolbarButton(title: "Cut", systemImage: "scissors") {
                    inputService.sendCut()
                }
                ToolbarButton(title: "Undo", systemImage: "arrow.uturn.backward") {
                    inputService.sendUndo()
                }

                Divider().frame(height: 30)

                // System shortcuts
                ToolbarButton(title: "Select", systemImage: "selection.pin.in.out") {
                    inputService.sendSelectAll()
                }
            }
        }
    }

    // MARK: - Full Keyboard View
    private var fullKeyboardView: some View {
        VStack(spacing: 6) {
            // Number row
            KeyboardRow(keys: ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="], inputService: inputService, modifiers: currentModifiers)

            // Top letter row
            KeyboardRow(keys: ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "[", "]"], inputService: inputService, modifiers: currentModifiers)

            // Home row
            KeyboardRow(keys: ["a", "s", "d", "f", "g", "h", "j", "k", "l", ";", "'"], inputService: inputService, modifiers: currentModifiers)

            // Bottom row
            KeyboardRow(keys: ["z", "x", "c", "v", "b", "n", "m", ",", ".", "/"], inputService: inputService, modifiers: currentModifiers)

            // Space bar row
            HStack(spacing: 8) {
                KeyButton(label: "delete", width: 80) {
                    inputService.sendBackspace()
                }

                KeyButton(label: "space", width: 150) {
                    inputService.sendKeyPress(keyCode: 0x31, modifiers: currentModifiers)
                }

                KeyButton(label: "return", width: 80) {
                    inputService.sendReturn()
                }
            }
        }
    }

    // MARK: - Current Modifiers
    private var currentModifiers: KeyModifiers {
        var modifiers: KeyModifiers = []
        if isShiftActive { modifiers.insert(.shift) }
        if isControlActive { modifiers.insert(.control) }
        if isOptionActive { modifiers.insert(.option) }
        if isCommandActive { modifiers.insert(.command) }
        return modifiers
    }
}

// MARK: - Keyboard Row
struct KeyboardRow: View {
    let keys: [String]
    let inputService: iOSInputService
    let modifiers: KeyModifiers

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                KeyButton(label: key) {
                    if let keyCode = keyCodeForCharacter(key.first!) {
                        inputService.sendKeyPress(keyCode: keyCode, modifiers: modifiers)
                    }
                }
            }
        }
    }

    private func keyCodeForCharacter(_ character: Character) -> UInt16? {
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
            ".": 0x2F, "`": 0x32, " ": 0x31
        ]
        return keyMap[character]
    }
}

// MARK: - Key Button
struct KeyButton: View {
    let label: String
    var width: CGFloat = 32
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .frame(width: width, height: 40)
                .background(Color(UIColor.tertiarySystemBackground))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Modifier Key
struct ModifierKey: View {
    let title: String
    @Binding var isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: {
            action()
        }) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(isActive ? Color.accentColor : Color(UIColor.tertiarySystemBackground))
                .foregroundColor(isActive ? .white : .primary)
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Toolbar Button
struct ToolbarButton: View {
    var title: String?
    var systemImage: String
    let action: () -> Void

    init(title: String? = nil, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.title3)
                if let title = title {
                    Text(title)
                        .font(.caption2)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.bordered)
    }
}

// MARK: - Text Input Field
struct TextInputField: View {
    @ObservedObject var inputService: iOSInputService
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            TextField("Type text...", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit {
                    if !text.isEmpty {
                        inputService.sendText(text)
                        inputService.sendReturn()
                        text = ""
                    }
                }

            Button(action: {
                if !text.isEmpty {
                    inputService.sendText(text)
                    text = ""
                }
            }) {
                Image(systemName: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(text.isEmpty)
        }
    }
}

#Preview {
    VirtualKeyboard(inputService: iOSInputService())
}
