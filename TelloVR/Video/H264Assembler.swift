import Foundation

/// Reassembles a raw H.264 Annex-B byte stream (as sent by the Tello on UDP 11111) into NAL units.
///
/// The Tello splits each encoded frame into 1460-byte UDP packets; the last packet of a frame is
/// shorter. We use that as a zero-latency "end of frame" signal: when a short packet arrives the
/// NAL in progress is emitted immediately instead of waiting for the next start code (which would
/// add a full frame of latency). Start codes (00 00 01 / 00 00 00 01) are always honoured too, so
/// the parser is correct for any packet size.
final class H264Assembler {
    static let telloPacketSize = 1460

    /// Called for every complete NAL unit (without start code). The slice is only valid during
    /// the call. `endOfFrame` is true when the NAL was terminated by a short (end-of-frame) packet.
    var onNAL: ((ArraySlice<UInt8>, _ endOfFrame: Bool) -> Void)?

    var maxBufferBytes = 4 * 1024 * 1024

    private var buf: [UInt8] = []
    /// Index of the first payload byte of the NAL currently being collected.
    private var nalStart: Int?
    /// Next index to examine for a start code.
    private var scanPos = 0

    init() {
        buf.reserveCapacity(256 * 1024)
    }

    func push(_ packet: UnsafeRawBufferPointer) {
        guard packet.count > 0 else { return }
        buf.append(contentsOf: packet)
        scan()
        if packet.count < H264Assembler.telloPacketSize {
            flush(endOfFrame: true)
        } else {
            compact()
        }
        if buf.count > maxBufferBytes { reset() }
    }

    func push(_ bytes: [UInt8]) {
        bytes.withUnsafeBytes { push($0) }
    }

    /// Emits the NAL in progress (if any) and clears the buffer.
    func flush(endOfFrame: Bool) {
        if let s = nalStart { emit(from: s, to: buf.count, endOfFrame: endOfFrame) }
        nalStart = nil
        buf.removeAll(keepingCapacity: true)
        scanPos = 0
    }

    func reset() {
        nalStart = nil
        buf.removeAll(keepingCapacity: true)
        scanPos = 0
    }

    private func scan() {
        var i = scanPos
        let n = buf.count
        while i + 2 < n {
            let b2 = buf[i + 2]
            if b2 > 1 { i += 3; continue } // no start code can begin at i, i+1 or i+2
            if b2 == 1 && buf[i] == 0 && buf[i + 1] == 0 {
                if let s = nalStart { emit(from: s, to: i, endOfFrame: false) }
                nalStart = i + 3
                i += 3
            } else {
                i += 1
            }
        }
        scanPos = i
    }

    private func emit(from s: Int, to e: Int, endOfFrame: Bool) {
        var end = e
        // Strip trailing zero bytes (the leading 0 of a 4-byte start code / trailing_zero_8bits).
        while end > s && buf[end - 1] == 0 { end -= 1 }
        guard end > s else { return }
        onNAL?(buf[s..<end], endOfFrame)
    }

    private func compact() {
        if let s = nalStart {
            if s > 0 {
                buf.removeFirst(s)
                nalStart = 0
                scanPos -= s
            }
        } else {
            // No NAL in progress: only the last 2 bytes could be the start of a split start code.
            let keep = min(buf.count, 2)
            let drop = buf.count - keep
            if drop > 0 {
                buf.removeFirst(drop)
                scanPos = max(0, scanPos - drop)
            }
        }
    }
}
