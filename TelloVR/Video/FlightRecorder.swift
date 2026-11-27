import Foundation
import AVFoundation
import CoreMedia
import CoreImage
import Photos
import QuartzCore

/// Records the drone's H.264 stream straight into an .mp4 (no re-encoding, so no quality loss and
/// almost no CPU), then saves it to the Photos library.
///
/// `append` is called on the video receive thread; everything else on any thread. Internal state
/// is protected by a lock.
final class FlightRecorder {
    enum Event {
        case started
        case stopped(saved: Bool, message: String)
    }

    /// Delivered on the main queue.
    var onEvent: ((Event) -> Void)?
    /// Whether to keep the .mp4 in the app's Files folder after it was copied to Photos.
    var keepCopy = false

    private let lock = NSLock()
    private var wantRecording = false
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var format: CMFormatDescription?
    private var fileURL: URL?
    private var started = false

    var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return wantRecording
    }

    /// Starts on the next keyframe.
    func start() {
        lock.lock()
        wantRecording = true
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onEvent?(.started) }
    }

    func stop() {
        lock.lock()
        wantRecording = false
        let w = writer, i = input, url = fileURL, hadFrames = started
        writer = nil; input = nil; format = nil; fileURL = nil; started = false
        lock.unlock()
        finish(writer: w, input: i, url: url, hadFrames: hadFrames)
    }

    func append(_ sample: CMSampleBuffer, isKeyframe: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard wantRecording else { return }
        guard let fmt = CMSampleBufferGetFormatDescription(sample) else { return }

        if writer == nil {
            guard isKeyframe else { return } // a file must start with a keyframe
            guard openWriter(format: fmt) else { wantRecording = false; return }
        } else if let current = format, !CMFormatDescriptionEqual(current, otherFormatDescription: fmt) {
            // The stream's resolution/parameters changed: close this file, start a new one on the
            // next keyframe.
            let w = writer, i = input, url = fileURL, had = started
            writer = nil; input = nil; format = nil; fileURL = nil; started = false
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.finish(writer: w, input: i, url: url, hadFrames: had)
            }
            return
        }
        guard let writer, let input else { return }

        let pts = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 90_000)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var timed: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sample,
                                                    sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                    sampleBufferOut: &timed) == noErr,
              let timed else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(timed, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            let key = Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque()
            let flag: CFBoolean = isKeyframe ? kCFBooleanFalse! : kCFBooleanTrue!
            let value = Unmanaged.passUnretained(flag).toOpaque()
            CFDictionarySetValue(dict, key, value)
        }

        if !started {
            writer.startSession(atSourceTime: pts)
            started = true
        }
        if input.isReadyForMoreMediaData {
            input.append(timed)
        }
    }

    // MARK: - Private (lock held where noted)

    /// Lock held.
    private func openWriter(format fmt: CMFormatDescription) -> Bool {
        let url = FlightRecorder.newFileURL()
        do {
            let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: fmt)
            i.expectsMediaDataInRealTime = true
            guard w.canAdd(i) else { return false }
            w.add(i)
            guard w.startWriting() else { return false }
            writer = w; input = i; format = fmt; fileURL = url; started = false
            return true
        } catch {
            return false
        }
    }

    private func finish(writer: AVAssetWriter?, input: AVAssetWriterInput?, url: URL?, hadFrames: Bool) {
        guard let writer, let input, let url else {
            DispatchQueue.main.async { [weak self] in
                self?.onEvent?(.stopped(saved: false, message: "Recording stopped (no video was received)"))
            }
            return
        }
        guard hadFrames, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            DispatchQueue.main.async { [weak self] in
                self?.onEvent?(.stopped(saved: false, message: "Recording stopped (no video was received)"))
            }
            return
        }
        input.markAsFinished()
        let keep = keepCopy
        writer.finishWriting { [weak self] in
            guard writer.status == .completed else {
                DispatchQueue.main.async {
                    self?.onEvent?(.stopped(saved: false, message: "Recording failed: \(writer.error?.localizedDescription ?? "unknown error")"))
                }
                return
            }
            MediaSaver.saveVideo(url, keepCopy: keep) { saved, message in
                self?.onEvent?(.stopped(saved: saved, message: message))
            }
        }
    }

    static var recordingsFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func newFileURL() -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return recordingsFolder.appendingPathComponent("TelloVR_\(f.string(from: Date())).mp4")
    }
}

/// Saves photos and videos to the Photos library ("add only" permission).
enum MediaSaver {
    /// Completion on the main queue.
    static func saveVideo(_ url: URL, keepCopy: Bool, completion: @escaping (Bool, String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    completion(false, "Video kept in Files → TelloVR → Recordings (Photos access not allowed)")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { ok, error in
                if ok && !keepCopy { try? FileManager.default.removeItem(at: url) }
                DispatchQueue.main.async {
                    if ok {
                        completion(true, "Video saved to Photos")
                    } else {
                        completion(false, "Couldn't save to Photos (\(error?.localizedDescription ?? "unknown")) – kept in Files → TelloVR")
                    }
                }
            }
        }
    }

    /// Saves the given frame as a JPEG. Completion on the main queue.
    static func savePhoto(_ pixelBuffer: CVPixelBuffer, completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let image = CIImage(cvPixelBuffer: pixelBuffer)
            let context = CIContext()
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let jpeg = context.jpegRepresentation(of: image, colorSpace: space, options: [:]) else {
                DispatchQueue.main.async { completion(false, "Couldn't create the photo") }
                return
            }
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                guard status == .authorized || status == .limited else {
                    DispatchQueue.main.async { completion(false, "Allow Photos access in iOS Settings → TelloVR") }
                    return
                }
                PHPhotoLibrary.shared().performChanges({
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: jpeg, options: nil)
                }) { ok, _ in
                    DispatchQueue.main.async { completion(ok, ok ? "Photo saved" : "Couldn't save the photo") }
                }
            }
        }
    }
}
