import Foundation
import MetalKit
import CoreVideo
import SwiftUI

struct RenderParams: Equatable {
    var vrMode = false
    var eyeSpacing: Float = 0      // fraction of the eye's half-width; + moves images apart
    var zoom: Float = 1
    var distortion = false
    var k1: Float = 0.22
    var k2: Float = 0.10
}

/// Swift mirror of the Metal `EyeUniforms` struct (8 × Float = 32 bytes).
struct EyeUniforms {
    var eyeAspect: Float
    var videoAspect: Float
    var zoom: Float
    var offsetX: Float
    var k1: Float
    var k2: Float
    var distortion: Float
    var pad: Float = 0
}

/// Draws the newest decoded frame with Metal, either full screen or side-by-side for VR.
/// Draws are triggered by new frames (not a fixed display timer), so a frame is on screen as soon
/// as it is decoded. The view is paused; we call `draw()` ourselves on the main thread.
final class VideoRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var textureCache: CVMetalTextureCache?
    private weak var view: MTKView?
    private let frameStore: FrameStore
    private let drawPending = AtomicFlag(false)

    var params = RenderParams()

    init(frameStore: FrameStore) {
        self.frameStore = frameStore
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
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.backgroundColor = .black
        buildPipeline(pixelFormat: view.colorPixelFormat)
        requestDraw()
    }

    /// Thread-safe; coalesces multiple requests into one main-thread draw.
    func requestDraw() {
        if drawPending.value { return }
        drawPending.value = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.drawPending.value = false
            self.view?.draw()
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
        if let texture, let pipeline {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(texture, index: 0)

            let size = view.drawableSize
            let videoAspect = Float(texture.width) / Float(max(texture.height, 1))
            let p = params
            let eyes: [(x: Double, width: Double, offset: Float)]
            if p.vrMode {
                let half = Double(size.width) / 2
                eyes = [(0, half, -p.eyeSpacing), (half, half, p.eyeSpacing)]
            } else {
                eyes = [(0, Double(size.width), 0)]
            }

            for eye in eyes {
                encoder.setViewport(MTLViewport(originX: eye.x, originY: 0,
                                                width: eye.width, height: Double(size.height),
                                                znear: 0, zfar: 1))
                let eyeAspect = Float(eye.width / max(Double(size.height), 1))
                var u = EyeUniforms(eyeAspect: eyeAspect,
                                    videoAspect: videoAspect,
                                    zoom: p.vrMode ? max(0.1, p.zoom) : 1,
                                    offsetX: eye.offset * eyeAspect,
                                    k1: p.k1,
                                    k2: p.k2,
                                    distortion: (p.vrMode && p.distortion) ? 1 : 0)
                encoder.setFragmentBytes(&u, length: MemoryLayout<EyeUniforms>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
        }
        encoder.endEncoding()

        let keepAlive = cvTexture // CVMetalTexture must outlive the GPU work
        commandBuffer.addCompletedHandler { _ in _ = keepAlive }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

/// SwiftUI wrapper around the MTKView.
struct VideoView: UIViewRepresentable {
    let frameStore: FrameStore
    let params: RenderParams

    func makeCoordinator() -> VideoRenderer {
        VideoRenderer(frameStore: frameStore)
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        context.coordinator.params = params
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        if context.coordinator.params != params {
            context.coordinator.params = params
            context.coordinator.requestDraw()
        }
    }
}
