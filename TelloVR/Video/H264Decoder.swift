import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

/// Hardware H.264 decoder (VideoToolbox). Groups NAL units into access units (frames), decodes each
/// one synchronously as soon as it is complete, and hands the decoded pixel buffer straight out.
/// Nothing is queued: if a frame can't be decoded it is dropped and we wait for the next keyframe.
final class H264Decoder {
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// Every complete access unit (AVCC sample, no timing) before it is decoded, with
    /// `isKeyframe`. Used by the flight recorder (no re-encoding).
    var onAccessUnit: ((CMSampleBuffer, _ isKeyframe: Bool) -> Void)?

    private var sps: [UInt8]?
    private var pps: [UInt8]?
    private var formatDescription: CMVideoFormatDescription?
    private var session: VTDecompressionSession?

    /// AVCC (4-byte length prefixed) slices of the access unit being collected.
    private var pendingAU: [UInt8] = []
    private var pendingHasIDR = false
    private var waitingForIDR = true

    private(set) var decodedFrames: UInt64 = 0
    private(set) var droppedFrames: UInt64 = 0

    init() {
        pendingAU.reserveCapacity(256 * 1024)
    }

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    func handle(nal: ArraySlice<UInt8>, endOfFrame: Bool) {
        guard let header = nal.first else { return }
        let type = header & 0x1F
        switch type {
        case 7: // SPS
            flushAccessUnit()
            let new = Array(nal)
            if new != sps { sps = new; invalidateSession() }
        case 8: // PPS
            flushAccessUnit()
            let new = Array(nal)
            if new != pps { pps = new; invalidateSession() }
        case 1, 5: // coded slice (non-IDR / IDR)
            // first_mb_in_slice == 0 (ue(v) "1" bit) marks the first slice of a new picture.
            if nal.count > 1, (nal[nal.startIndex + 1] & 0x80) != 0, !pendingAU.isEmpty {
                flushAccessUnit()
            }
            let len = UInt32(nal.count)
            pendingAU.append(UInt8(truncatingIfNeeded: len >> 24))
            pendingAU.append(UInt8(truncatingIfNeeded: len >> 16))
            pendingAU.append(UInt8(truncatingIfNeeded: len >> 8))
            pendingAU.append(UInt8(truncatingIfNeeded: len))
            pendingAU.append(contentsOf: nal)
            if type == 5 { pendingHasIDR = true }
        case 9: // access unit delimiter
            flushAccessUnit()
        default:
            break // SEI etc. are not needed for display
        }
        if endOfFrame { flushAccessUnit() }
    }

    func reset() {
        pendingAU.removeAll(keepingCapacity: true)
        pendingHasIDR = false
        waitingForIDR = true
        invalidateSession()
    }

    // MARK: - Private

    private func flushAccessUnit() {
        guard !pendingAU.isEmpty else { return }
        defer {
            pendingAU.removeAll(keepingCapacity: true)
            pendingHasIDR = false
        }
        if waitingForIDR && !pendingHasIDR {
            droppedFrames &+= 1
            return // P-frames are useless until we have a keyframe
        }
        guard ensureSession(), let session, let formatDescription else {
            droppedFrames &+= 1
            return
        }
        waitingForIDR = false
        decode(pendingAU, session: session, format: formatDescription, isKeyframe: pendingHasIDR)
    }

    private func invalidateSession() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        formatDescription = nil
        waitingForIDR = true
    }

    private func ensureSession() -> Bool {
        if session != nil { return true }
        guard let sps, let pps, !sps.isEmpty, !pps.isEmpty else { return false }

        var desc: CMFormatDescription?
        let status: OSStatus = sps.withUnsafeBufferPointer { spsPtr in
            pps.withUnsafeBufferPointer { ppsPtr in
                let pointers: [UnsafePointer<UInt8>] = [spsPtr.baseAddress!, ppsPtr.baseAddress!]
                let sizes: [Int] = [spsPtr.count, ppsPtr.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: kCFAllocatorDefault,
                    parameterSetCount: 2,
                    parameterSetPointers: pointers,
                    parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4,
                    formatDescriptionOut: &desc)
            }
        }
        guard status == noErr, let desc else { return false }

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ]
        var newSession: VTDecompressionSession?
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: desc,
            decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary,
            outputCallback: nil, // we use the block-based decode API
            decompressionSessionOut: &newSession)
        guard createStatus == noErr, let newSession else { return false }
        VTSessionSetProperty(newSession, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        session = newSession
        formatDescription = desc
        return true
    }

    private func decode(_ data: [UInt8], session: VTDecompressionSession, format: CMVideoFormatDescription,
                        isKeyframe: Bool) {
        var blockBuffer: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: data.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: data.count,
            flags: 0,
            blockBufferOut: &blockBuffer)
        guard status == kCMBlockBufferNoErr, let blockBuffer else { droppedFrames &+= 1; return }

        status = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: blockBuffer,
                                          offsetIntoDestination: 0, dataLength: data.count)
        }
        guard status == kCMBlockBufferNoErr else { droppedFrames &+= 1; return }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = data.count
        status = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: format,
            sampleCount: 1,
            sampleTimingEntryCount: 0,
            sampleTimingArray: nil,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer)
        guard status == noErr, let sampleBuffer else { droppedFrames &+= 1; return }
        onAccessUnit?(sampleBuffer, isKeyframe)

        // flags without EnableAsynchronousDecompression = synchronous: the frame is ready (or
        // dropped) before this call returns, so nothing ever waits in a queue.
        let flags: VTDecodeFrameFlags = [._1xRealTimePlayback]
        var errorSeen = false
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session, sampleBuffer: sampleBuffer, flags: flags, infoFlagsOut: nil
        ) { [weak self] frameStatus, _, imageBuffer, _, _ in
            guard let self else { return }
            if frameStatus == noErr, let imageBuffer {
                self.decodedFrames &+= 1
                self.onFrame?(imageBuffer)
            } else {
                errorSeen = true
            }
        }

        if decodeStatus == kVTInvalidSessionErr {
            // e.g. app returned from background: rebuild on the next keyframe.
            invalidateSession()
            droppedFrames &+= 1
        } else if decodeStatus != noErr || errorSeen {
            waitingForIDR = true
            droppedFrames &+= 1
        }
    }
}
