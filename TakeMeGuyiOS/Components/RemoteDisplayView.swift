import SwiftUI
import MetalKit
import AVFoundation

// MARK: - Remote Display View
struct RemoteDisplayView: View {
    @ObservedObject var streamingService: iOSStreamingService
    @ObservedObject var inputService: iOSInputService

    @State private var viewSize: CGSize = .zero
    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastDragLocation: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Video display
                if let pixelBuffer = streamingService.currentFrame {
                    MetalVideoView(pixelBuffer: pixelBuffer)
                        .scaleEffect(scale)
                        .offset(offset)
                } else {
                    // Placeholder when no frame
                    Color.black
                        .overlay(
                            VStack(spacing: 16) {
                                ProgressView()
                                    .scaleEffect(1.5)
                                Text("Connecting...")
                                    .foregroundColor(.white)
                            }
                        )
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(tapGesture)
            .gesture(doubleTapGesture)
            .gesture(longPressGesture)
            .gesture(panGesture)
            .gesture(pinchGesture)
            .simultaneousGesture(twoFingerTapGesture)
            .onAppear {
                viewSize = geometry.size
                inputService.configure(
                    remoteSize: CGSize(width: 1920, height: 1080),
                    localSize: viewSize
                )
            }
            .onChange(of: geometry.size) { newSize in
                viewSize = newSize
                inputService.configure(
                    remoteSize: CGSize(width: 1920, height: 1080),
                    localSize: newSize
                )
            }
        }
    }

    // MARK: - Tap Gesture
    private var tapGesture: some Gesture {
        TapGesture()
            .onEnded { _ in
                // Single tap - left click at center or last touch location
                let location = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
                inputService.sendClick(at: location)
            }
    }

    // MARK: - Double Tap Gesture
    private var doubleTapGesture: some Gesture {
        TapGesture(count: 2)
            .onEnded { _ in
                // Double tap - double click
                let location = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
                inputService.sendDoubleClick(at: location)
            }
    }

    // MARK: - Long Press Gesture
    private var longPressGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.5)
            .onEnded { _ in
                // Long press - start drag or right click
                let location = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
                inputService.sendRightClick(at: location)
            }
    }

    // MARK: - Pan Gesture
    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if inputService.inputMode == .trackpad {
                    // Trackpad mode - relative movement
                    if let lastLocation = lastDragLocation {
                        let deltaX = value.location.x - lastLocation.x
                        let deltaY = value.location.y - lastLocation.y
                        inputService.sendMouseMoveRelative(deltaX: deltaX, deltaY: deltaY)
                    }
                    lastDragLocation = value.location
                } else {
                    // Direct touch mode - absolute position
                    inputService.sendMouseMove(to: value.location)
                }
            }
            .onEnded { _ in
                lastDragLocation = nil
            }
    }

    // MARK: - Pinch Gesture
    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                // Update display scale for viewing
                scale = value

                // Send zoom command
                // inputService could send pinch-to-zoom events
            }
            .onEnded { _ in
                // Optionally reset scale
                withAnimation {
                    scale = 1.0
                }
            }
    }

    // MARK: - Two Finger Tap
    private var twoFingerTapGesture: some Gesture {
        // Note: SwiftUI doesn't have a direct two-finger tap gesture
        // This is a workaround using simultaneous gestures
        TapGesture(count: 1)
            .onEnded { _ in
                // This will be handled by the UIKit wrapper for two-finger detection
            }
    }
}

// MARK: - Metal Video View (for efficient pixel buffer rendering)
struct MetalVideoView: UIViewRepresentable {
    let pixelBuffer: CVPixelBuffer

    func makeUIView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.device = MTLCreateSystemDefaultDevice()
        mtkView.delegate = context.coordinator
        mtkView.framebufferOnly = false
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        return mtkView
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.pixelBuffer = pixelBuffer
        uiView.setNeedsDisplay()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(pixelBuffer: pixelBuffer)
    }

    class Coordinator: NSObject, MTKViewDelegate {
        var pixelBuffer: CVPixelBuffer
        private var textureCache: CVMetalTextureCache?
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?

        init(pixelBuffer: CVPixelBuffer) {
            self.pixelBuffer = pixelBuffer
            super.init()
            setupMetal()
        }

        private func setupMetal() {
            guard let device = MTLCreateSystemDefaultDevice() else { return }

            // Create texture cache
            var cache: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
            textureCache = cache

            // Create command queue
            commandQueue = device.makeCommandQueue()

            // Create render pipeline
            guard let library = device.makeDefaultLibrary(),
                  let vertexFunction = library.makeFunction(name: "vertexShader"),
                  let fragmentFunction = library.makeFunction(name: "fragmentShader") else {
                return
            }

            let pipelineDescriptor = MTLRenderPipelineDescriptor()
            pipelineDescriptor.vertexFunction = vertexFunction
            pipelineDescriptor.fragmentFunction = fragmentFunction
            pipelineDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm

            pipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor)
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable,
                  let textureCache = textureCache else { return }

            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)

            // Create Metal texture from pixel buffer
            var cvTexture: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault,
                textureCache,
                pixelBuffer,
                nil,
                .bgra8Unorm,
                width,
                height,
                0,
                &cvTexture
            )

            guard let cvTex = cvTexture,
                  let texture = CVMetalTextureGetTexture(cvTex),
                  let commandBuffer = commandQueue?.makeCommandBuffer() else {
                return
            }

            // Simple blit
            let blitEncoder = commandBuffer.makeBlitCommandEncoder()
            blitEncoder?.copy(
                from: texture,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: drawable.texture,
                destinationSlice: 0,
                destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
            blitEncoder?.endEncoding()

            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}

// MARK: - Touch Handling UIKit Wrapper
struct TouchableRemoteDisplayView: UIViewRepresentable {
    @ObservedObject var streamingService: iOSStreamingService
    @ObservedObject var inputService: iOSInputService

    func makeUIView(context: Context) -> TouchableView {
        let view = TouchableView()
        view.inputService = inputService
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: TouchableView, context: Context) {
        uiView.inputService = inputService
        uiView.pixelBuffer = streamingService.currentFrame
        uiView.setNeedsDisplay()
    }
}

class TouchableView: UIView {
    var inputService: iOSInputService?
    var pixelBuffer: CVPixelBuffer?

    private var touchStartTime: Date?
    private var touchStartLocation: CGPoint?
    private var isLongPress = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)

        guard let touch = touches.first else { return }
        let location = touch.location(in: self)
        let touchCount = event?.allTouches?.count ?? 1

        touchStartTime = Date()
        touchStartLocation = location
        isLongPress = false

        // Schedule long press detection
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self,
                  let startTime = self.touchStartTime,
                  Date().timeIntervalSince(startTime) >= 0.5 else { return }

            self.isLongPress = true
            self.inputService?.sendMouseDown(at: location)
        }

        if touchCount == 2 {
            // Two finger tap = right click
            inputService?.sendRightClick(at: location)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)

        guard let touch = touches.first else { return }
        let location = touch.location(in: self)
        let touchCount = event?.allTouches?.count ?? 1

        if touchCount == 1 {
            // Single finger drag
            if isLongPress {
                inputService?.sendMouseMove(to: location)
            } else if inputService?.inputMode == .trackpad {
                if let prevLocation = touch.previousLocation(in: self) as CGPoint? {
                    let deltaX = location.x - prevLocation.x
                    let deltaY = location.y - prevLocation.y
                    inputService?.sendMouseMoveRelative(deltaX: deltaX, deltaY: deltaY)
                }
            } else {
                inputService?.sendMouseMove(to: location)
            }
        } else if touchCount == 2 {
            // Two finger scroll
            if let prevLocation = touch.previousLocation(in: self) as CGPoint? {
                let deltaX = location.x - prevLocation.x
                let deltaY = location.y - prevLocation.y
                inputService?.sendScroll(deltaX: deltaX, deltaY: deltaY)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)

        guard let touch = touches.first else { return }
        let location = touch.location(in: self)

        if isLongPress {
            inputService?.sendMouseUp(at: location)
        } else if let startTime = touchStartTime,
                  let startLocation = touchStartLocation,
                  Date().timeIntervalSince(startTime) < 0.3,
                  abs(location.x - startLocation.x) < 10,
                  abs(location.y - startLocation.y) < 10 {
            // Quick tap
            if touch.tapCount == 2 {
                inputService?.sendDoubleClick(at: location)
            } else {
                inputService?.sendClick(at: location)
            }
        }

        touchStartTime = nil
        touchStartLocation = nil
        isLongPress = false
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)

        if isLongPress {
            if let touch = touches.first {
                let location = touch.location(in: self)
                inputService?.sendMouseUp(at: location)
            }
        }

        touchStartTime = nil
        touchStartLocation = nil
        isLongPress = false
    }
}

#Preview {
    RemoteDisplayView(
        streamingService: iOSStreamingService(),
        inputService: iOSInputService()
    )
}
