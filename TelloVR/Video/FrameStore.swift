import Foundation
import CoreVideo
import QuartzCore

/// Single-slot "latest frame" store. Writing a new frame replaces the old one, so the display
/// always shows the newest decoded frame and late frames are simply overwritten (never queued).
final class FrameStore {
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var sequence: UInt64 = 0
    private var lastFrameTime: CFTimeInterval = 0
    private var newFrameHandler: (() -> Void)?

    func setNewFrameHandler(_ handler: (() -> Void)?) {
        lock.lock(); newFrameHandler = handler; lock.unlock()
    }

    func push(_ pixelBuffer: CVPixelBuffer) {
        lock.lock()
        latest = pixelBuffer
        sequence &+= 1
        lastFrameTime = CACurrentMediaTime()
        let handler = newFrameHandler
        lock.unlock()
        handler?()
    }

    func current() -> (buffer: CVPixelBuffer?, sequence: UInt64) {
        lock.lock(); defer { lock.unlock() }
        return (latest, sequence)
    }

    /// Total frames received so far (for fps display).
    var frameCount: UInt64 {
        lock.lock(); defer { lock.unlock() }
        return sequence
    }

    var secondsSinceLastFrame: CFTimeInterval {
        lock.lock(); defer { lock.unlock() }
        return lastFrameTime == 0 ? .infinity : CACurrentMediaTime() - lastFrameTime
    }

    func clear() {
        lock.lock()
        latest = nil
        lastFrameTime = 0
        let handler = newFrameHandler
        lock.unlock()
        handler?()
    }
}

/// Socket thread → assembler → decoder → frame store. Owned by one receive thread only.
final class VideoPipeline {
    private let assembler = H264Assembler()
    private let decoder = H264Decoder()

    init(frameStore: FrameStore, recorder: FlightRecorder?) {
        let decoder = self.decoder
        assembler.onNAL = { nal, endOfFrame in
            decoder.handle(nal: nal, endOfFrame: endOfFrame)
        }
        decoder.onFrame = { [weak frameStore] pixelBuffer in
            frameStore?.push(pixelBuffer)
        }
        if let recorder {
            decoder.onAccessUnit = { [weak recorder] sample, isKeyframe in
                recorder?.append(sample, isKeyframe: isKeyframe)
            }
        }
    }

    func push(_ packet: UnsafeRawBufferPointer) {
        assembler.push(packet)
    }
}
