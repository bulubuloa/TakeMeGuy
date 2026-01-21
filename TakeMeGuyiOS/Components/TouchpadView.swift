import SwiftUI

// MARK: - Touchpad View
struct TouchpadView: View {
    @ObservedObject var inputService: iOSInputService

    @State private var touchLocation: CGPoint = .zero
    @State private var isPressed = false
    @State private var lastTouchTime: Date?
    @State private var tapCount = 0

    var body: some View {
        VStack(spacing: 16) {
            // Touchpad area
            GeometryReader { geometry in
                ZStack {
                    // Background
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(UIColor.secondarySystemBackground))

                    // Touch indicator
                    if isPressed {
                        Circle()
                            .fill(Color.accentColor.opacity(0.3))
                            .frame(width: 40, height: 40)
                            .position(touchLocation)
                    }

                    // Center indicator
                    Circle()
                        .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                        .frame(width: 60, height: 60)
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            handleTouchChanged(value, in: geometry.size)
                        }
                        .onEnded { value in
                            handleTouchEnded(value, in: geometry.size)
                        }
                )
                .simultaneousGesture(
                    TapGesture(count: 2)
                        .onEnded {
                            handleDoubleTap()
                        }
                )
            }
            .frame(height: 200)

            // Mouse buttons
            HStack(spacing: 16) {
                // Left click button
                MouseButton(title: "Left Click", isLeftButton: true) {
                    inputService.sendClick(at: .zero, button: .left)
                }

                // Right click button
                MouseButton(title: "Right Click", isLeftButton: false) {
                    inputService.sendClick(at: .zero, button: .right)
                }
            }
            .frame(height: 60)

            // Scroll area
            VStack(spacing: 8) {
                Text("Scroll")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(spacing: 20) {
                    // Scroll up
                    ScrollButton(direction: .up) {
                        inputService.sendScroll(deltaX: 0, deltaY: 50)
                    }

                    VStack(spacing: 20) {
                        // Scroll left
                        ScrollButton(direction: .left) {
                            inputService.sendScroll(deltaX: 50, deltaY: 0)
                        }

                        // Scroll right
                        ScrollButton(direction: .right) {
                            inputService.sendScroll(deltaX: -50, deltaY: 0)
                        }
                    }

                    // Scroll down
                    ScrollButton(direction: .down) {
                        inputService.sendScroll(deltaX: 0, deltaY: -50)
                    }
                }
            }
        }
        .padding()
    }

    // MARK: - Touch Handlers
    private func handleTouchChanged(_ value: DragGesture.Value, in size: CGSize) {
        let location = value.location
        touchLocation = location
        isPressed = true

        // Calculate relative movement
        let deltaX = value.translation.width
        let deltaY = value.translation.height

        // Send relative mouse movement
        inputService.sendMouseMoveRelative(deltaX: deltaX * 2, deltaY: deltaY * 2)
    }

    private func handleTouchEnded(_ value: DragGesture.Value, in size: CGSize) {
        isPressed = false

        // Check for tap
        let distance = sqrt(pow(value.translation.width, 2) + pow(value.translation.height, 2))
        if distance < 5 {
            // This is a tap
            let now = Date()
            if let lastTime = lastTouchTime, now.timeIntervalSince(lastTime) < 0.3 {
                tapCount += 1
            } else {
                tapCount = 1
            }
            lastTouchTime = now

            if tapCount == 1 {
                // Single tap - schedule single click
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
                    if self.tapCount == 1 {
                        self.inputService.sendClick(at: .zero, button: .left)
                    }
                }
            }
        }
    }

    private func handleDoubleTap() {
        tapCount = 2
        inputService.sendDoubleClick(at: .zero)
    }
}

// MARK: - Mouse Button
struct MouseButton: View {
    let title: String
    let isLeftButton: Bool
    let action: () -> Void

    @State private var isPressed = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(isPressed ? Color.accentColor.opacity(0.3) : Color(UIColor.secondarySystemBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.3), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    isPressed = true
                }
                .onEnded { _ in
                    isPressed = false
                }
        )
    }
}

// MARK: - Scroll Button
struct ScrollButton: View {
    enum Direction {
        case up, down, left, right

        var icon: String {
            switch self {
            case .up: return "chevron.up"
            case .down: return "chevron.down"
            case .left: return "chevron.left"
            case .right: return "chevron.right"
            }
        }
    }

    let direction: Direction
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: direction.icon)
                .font(.title2)
                .frame(width: 50, height: 50)
                .background(Color(UIColor.tertiarySystemBackground))
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Gesture Visualization
struct GestureVisualization: View {
    let gestureType: String
    let isActive: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconForGesture)
                .foregroundColor(isActive ? .accentColor : .secondary)

            Text(gestureType)
                .font(.caption)
                .foregroundColor(isActive ? .primary : .secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(isActive ? Color.accentColor.opacity(0.2) : Color.clear)
        )
    }

    private var iconForGesture: String {
        switch gestureType.lowercased() {
        case "tap": return "hand.tap"
        case "double tap": return "hand.tap.fill"
        case "long press": return "hand.point.up.left"
        case "pan": return "hand.draw"
        case "scroll": return "arrow.up.arrow.down"
        case "pinch": return "hand.pinch"
        default: return "hand.raised"
        }
    }
}

// MARK: - Touchpad Settings
struct TouchpadSettings: View {
    @Binding var sensitivity: Double
    @Binding var scrollSensitivity: Double
    @Binding var naturalScrolling: Bool
    @Binding var tapToClick: Bool

    var body: some View {
        Form {
            Section("Movement") {
                VStack(alignment: .leading) {
                    Text("Cursor Sensitivity")
                    Slider(value: $sensitivity, in: 0.5...3.0, step: 0.1)
                }

                VStack(alignment: .leading) {
                    Text("Scroll Sensitivity")
                    Slider(value: $scrollSensitivity, in: 0.5...3.0, step: 0.1)
                }
            }

            Section("Behavior") {
                Toggle("Natural Scrolling", isOn: $naturalScrolling)
                Toggle("Tap to Click", isOn: $tapToClick)
            }
        }
    }
}

#Preview {
    TouchpadView(inputService: iOSInputService())
        .padding()
        .background(Color.black)
}
