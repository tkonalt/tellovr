import Foundation
import MetalKit
import CoreVideo
import SwiftUI
import QuartzCore
import simd

/// Settings-driven render options (changes rarely; compared by SwiftUI).
struct RenderParams: Equatable {
    var vrMode = false
    var style: VRStyle = .cinema
    var eyeSpacing: Float = 0      // fraction of the eye's half-width; + moves images apart
    var zoom: Float = 1
    var distortion = false
    var k1: Float = 0.22
    var k2: Float = 0.10
    var headsetFOV: Float = 90     // degrees, horizontal per eye
    var cinemaDegrees: Float = 60  // angular width of the cinema screen
    var horizonLock = true
    var invertRoll = false
    var invertPitch = false
    var invertHead = false
    var comfortFrame = true
    var hideIsland = true
    var vignetteStrength: Float = 0.7
}

/// Swift mirror of the Metal `EyeUniforms` struct (10 × float4 = 160 bytes).
struct EyeUniforms {
    var eye = SIMD4<Float>(repeating: 0)
    var lens = SIMD4<Float>(repeating: 0)
    var rot0 = SIMD4<Float>(1, 0, 0, 0)
    var rot1 = SIMD4<Float>(0, 1, 0, 0)
    var rot2 = SIMD4<Float>(0, 0, 1, 0)
    var eyePos = SIMD4<Float>(repeating: 0)
    var screen = SIMD4<Float>(repeating: 0)
    var video = SIMD4<Float>(repeating: 0)
    var horizon = SIMD4<Float>(1, 0, 0, -1.6)
    var comfort = SIMD4<Float>(2, 0, 0, 1)
}

/// Draws the newest decoded frame with Metal: full screen, or side-by-side for VR.
///
/// Head-tracked VR (cinema / immersive) redraws every display refresh (120 Hz on ProMotion
/// iPhones) using the newest head pose, so the room and screen stay locked to the world between
/// the drone's 30 fps video frames. Other modes also draw as soon as a new video frame is decoded.
final class VideoRenderer: NSObject, MTKViewDelegate {
    static let ipdMeters: Float = 0.063
    static let cinemaDistance: Float = 5.0
    static let immersiveDistance: Float = 2.0

    let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?
    private weak var view: MTKView?
    private let frameStore: FrameStore
    private let live: LiveRenderState
    private let head: HeadTracker
    private let drawPending = AtomicFlag(false)

    private var lastDraw: CFTimeInterval = 0
    private var sceneFade: Double = 1
    private var videoAlpha: Double = 0
    private var smoothRoll: Double = 0
    private var smoothPitch: Double = 0
    private var vignetteAmount: Double = 0
    private var continuous = false

    var params = RenderParams() {
        didSet { updateDrawMode() }
    }

    init(frameStore: FrameStore, live: LiveRenderState, head: HeadTracker) {
        self.frameStore = frameStore
        self.live = live
        self.head = head
        let device = MTLCreateSystemDefaultDevice()
        self.device = device
        self.commandQueue = device?.makeCommandQueue()
        super.init()
        if let device {
            var cache: CVMetalTextureCache?
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
            textureCache = cache
        }
        frameStore.setNewFrameHandler { [weak self] in self?.requestDraw() }
    }

    func attach(to view: MTKView) {
        self.view = view
        view.device = device
        view.delegate = self
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.backgroundColor = .black
        buildPipeline(pixelFormat: view.colorPixelFormat)
        continuous = false
        updateDrawMode()
        requestDraw()
    }

    /// Head-tracked VR runs at the display's full rate; everything else draws when a frame arrives
    /// plus a gentle 30 Hz tick so fades still animate if the video stalls.
    private func updateDrawMode() {
        guard let view else { return }
        let tracked = params.vrMode && (params.style.headTracked || live.forceCinema || live.calibrationGrid)
        view.isPaused = false
        view.preferredFramesPerSecond = tracked ? 120 : 30
        continuous = tracked
        if tracked { head.start() } else { head.stop() }
    }

    /// Thread-safe; coalesces multiple requests into one main-thread draw.
    func requestDraw() {
        if drawPending.value { return }
        drawPending.value = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.drawPending.value = false
            if !self.continuous { self.view?.draw() } // continuous mode picks it up next refresh
        }
    }

    private func buildPipeline(pixelFormat: MTLPixelFormat) {
        guard pipeline == nil, let device, let library = device.makeDefaultLibrary() else { return }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        desc.fragmentFunction = library.makeFunction(name: "eyeFragment")
        desc.colorAttachments[0].pixelFormat = pixelFormat
        pipeline = try? device.makeRenderPipelineState(descriptor: desc)
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        requestDraw()
    }

    func draw(in view: MTKView) {
        // Shots / the setup wizard can switch tracking on without a settings change.
        let wantTracked = params.vrMode && (params.style.headTracked || live.forceCinema || live.calibrationGrid)
        if wantTracked != continuous { updateDrawMode() }

        let now = CACurrentMediaTime()
        let dt = lastDraw > 0 ? min(0.1, now - lastDraw) : 0
        lastDraw = now
        animate(dt: dt)

        guard let commandQueue,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        var cvTexture: CVMetalTexture?
        var texture: MTLTexture?
        if let pixelBuffer = frameStore.current().buffer, let cache = textureCache {
            let w = CVPixelBufferGetWidth(pixelBuffer)
            let h = CVPixelBufferGetHeight(pixelBuffer)
            if CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pixelBuffer, nil,
                                                         .bgra8Unorm, w, h, 0, &cvTexture) == kCVReturnSuccess,
               let cvTexture {
                texture = CVMetalTextureGetTexture(cvTexture)
            }
        }

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let pipeline, let fallback = texture ?? placeholderTexture() {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(fallback, index: 0)
            for u in eyeUniforms(view: view, texture: texture) {
                encoder.setViewport(u.viewport)
                var uniforms = u.uniforms
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<EyeUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        }
        encoder.endEncoding()

        let keepAlive = cvTexture // CVMetalTexture must outlive the GPU work
        commandBuffer.addCompletedHandler { _ in _ = keepAlive }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Per-frame maths

    private func animate(dt: Double) {
        // Scene fade (snap turns / flips): out in 0.15 s, back in over 0.25 s.
        let target = live.sceneFadeTarget
        if sceneFade > target {
            sceneFade = max(target, sceneFade - dt / 0.15)
        } else {
            sceneFade = min(target, sceneFade + dt / 0.25)
        }
        // Video fade: never show a frozen picture. Fade out after 0.25 s without a new frame.
        let age = frameStore.secondsSinceLastFrame
        let alphaTarget = age < 0.25 ? 1.0 : max(0, 1 - (age - 0.25) / 0.5)
        if alphaTarget > videoAlpha {
            videoAlpha = min(alphaTarget, videoAlpha + dt / 0.15)
        } else {
            videoAlpha = alphaTarget
        }
        // Smooth the 10 Hz attitude telemetry so the horizon lock doesn't step.
        let k = dt > 0 ? 1 - exp(-dt / 0.12) : 1
        smoothRoll += (live.droneRoll - smoothRoll) * k
        smoothPitch += (live.dronePitch - smoothPitch) * k
        // Vignette closes quickly when motion starts and opens slowly afterwards.
        let m = live.motionAmount
        let tau = m > vignetteAmount ? 0.12 : 0.6
        let kv = dt > 0 ? 1 - exp(-dt / tau) : 1
        vignetteAmount += (m - vignetteAmount) * kv
    }

    private struct EyePass {
        let viewport: MTLViewport
        let uniforms: EyeUniforms
    }

    private func eyeUniforms(view: MTKView, texture: MTLTexture?) -> [EyePass] {
        let size = view.drawableSize
        let p = params
        let height = Double(size.height)
        let videoAspect: Float = texture.map { Float($0.width) / Float(max($0.height, 1)) } ?? (4.0 / 3.0)

        // Shared values.
        var base = EyeUniforms()
        base.video = SIMD4(videoAspect, Float(videoAlpha), 1, texture == nil ? 0 : 1)
        if p.horizonLock {
            let rollDeg = max(-30, min(30, smoothRoll * (p.invertRoll ? -1 : 1)))
            let roll = rollDeg * .pi / 180
            let pitchDown = -max(-30, min(30, smoothPitch)) * (p.invertPitch ? -1 : 1) * .pi / 180
            let shift = max(-0.6, min(0.6, tan(pitchDown) / TelloCamera.halfVerticalTan))
            base.horizon = SIMD4(Float(cos(roll)), Float(sin(roll)), Float(shift), -1.6)
        } else {
            base.horizon = SIMD4(1, 0, 0, -1.6)
        }
        base.comfort = SIMD4(2, 0, 0, Float(sceneFade))
        base.screen.w = p.comfortFrame ? 1 : 0

        guard p.vrMode else {
            var u = base
            u.eye = SIMD4(Float(Double(size.width) / max(height, 1)), 1, 0, 0)
            u.screen.w = 0 // no comfort frame on the phone screen
            return [EyePass(viewport: MTLViewport(originX: 0, originY: 0, width: Double(size.width), height: height,
                                                  znear: 0, zfar: 1), uniforms: u)]
        }

        let half = Double(size.width) / 2
        let eyeAspect = Float(half / max(height, 1))
        let style: VRStyle = live.forceCinema ? .cinema : p.style
        let mode: Float = live.calibrationGrid ? 2 : (style == .classic ? 0 : 1)

        // Lens FOV → tan of the half vertical angle in "height units".
        let tanHalfY = Float(tan(Double(p.headsetFOV) / 2 * .pi / 180)) / eyeAspect

        // Head pose (identity = looking straight at the screen).
        var rotation = matrix_identity_double3x3
        if mode >= 1 {
            let landscapeRight = view.window?.windowScene?.interfaceOrientation == .landscapeRight
            if let r = head.viewToRender(landscapeRight: landscapeRight, inverted: p.invertHead) {
                rotation = r
            }
        }
        let r = simd_float3x3(SIMD3<Float>(rotation.columns.0), SIMD3<Float>(rotation.columns.1), SIMD3<Float>(rotation.columns.2))

        // Screen geometry.
        var halfW: Float, halfH: Float, distance: Float, roomBrightness: Float
        if style == .cinema || live.calibrationGrid {
            distance = VideoRenderer.cinemaDistance
            halfW = distance * Float(tan(Double(p.cinemaDegrees) / 2 * .pi / 180))
            roomBrightness = 1
        } else {
            distance = VideoRenderer.immersiveDistance
            halfW = distance * Float(TelloCamera.halfHorizontalTan) * max(0.5, p.zoom)
            roomBrightness = 0.6
        }
        halfH = halfW / videoAspect
        let floorY = -max(1.6, halfH + 0.25)

        // Dynamic Island mask (same strip on both eyes' outer edges).
        var maskFraction: Float = 0
        if p.hideIsland, let window = view.window {
            let inset = max(window.safeAreaInsets.left, window.safeAreaInsets.right)
            if inset > 0 {
                let maskPoints = min(inset, 52) // the island is ~37 pt deep plus its margin
                maskFraction = Float(maskPoints * view.contentScaleFactor / CGFloat(max(half, 1)))
            }
        }

        let vignetteOn = p.vignetteStrength > 0.01 && mode == 1
        let amount = Float(vignetteAmount) * p.vignetteStrength
        let inner = 1.6 - 1.15 * min(1, amount) // 1.6 = no effect, 0.45 = tight tunnel

        var passes: [EyePass] = []
        for (index, sideSign) in [Float(-1), Float(1)].enumerated() {
            var u = base
            u.eye = SIMD4(eyeAspect, tanHalfY, mode, sideSign)
            u.lens = SIMD4(sideSign * p.eyeSpacing * eyeAspect, p.k1, p.k2, p.distortion ? 1 : 0)
            u.rot0 = SIMD4(r.columns.0, 0)
            u.rot1 = SIMD4(r.columns.1, 0)
            u.rot2 = SIMD4(r.columns.2, 0)
            let eyeOffset = r * SIMD3<Float>(sideSign * VideoRenderer.ipdMeters / 2, 0, 0)
            u.eyePos = SIMD4(eyeOffset, roomBrightness)
            u.screen = SIMD4(halfW, halfH, distance, base.screen.w)
            u.video.z = max(0.1, p.zoom)
            u.horizon.w = floorY
            u.comfort = SIMD4(vignetteOn ? inner : 2, vignetteOn ? 1 : 0, maskFraction, Float(sceneFade))
            let viewport = MTLViewport(originX: Double(index) * half, originY: 0, width: half, height: height,
                                       znear: 0, zfar: 1)
            passes.append(EyePass(viewport: viewport, uniforms: u))
        }
        return passes
    }

    private var placeholder: MTLTexture?

    /// 1×1 black texture so the room still renders before the first video frame.
    private func placeholderTexture() -> MTLTexture? {
        if let placeholder { return placeholder }
        guard let device else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        var pixel: [UInt8] = [0, 0, 0, 255]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &pixel, bytesPerRow: 4)
        placeholder = tex
        return tex
    }
}

/// SwiftUI wrapper around the MTKView.
struct VideoView: UIViewRepresentable {
    let frameStore: FrameStore
    let live: LiveRenderState
    let head: HeadTracker
    let params: RenderParams

    func makeCoordinator() -> VideoRenderer {
        VideoRenderer(frameStore: frameStore, live: live, head: head)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        context.coordinator.attach(to: view)
        context.coordinator.params = params
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        if context.coordinator.params != params {
            context.coordinator.params = params
            context.coordinator.requestDraw()
        }
    }
}
