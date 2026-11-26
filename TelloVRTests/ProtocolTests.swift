import XCTest
@testable import TelloVR

final class TelloStateTests: XCTestCase {
    func testParsesTypicalStatePacket() throws {
        let raw = "pitch:1;roll:-2;yaw:45;vgx:0;vgy:0;vgz:0;templ:60;temph:63;tof:10;h:120;bat:87;baro:12.34;time:42;agx:0.00;agy:0.00;agz:-1000.00;\r\n"
        let s = try XCTUnwrap(TelloState.parse(raw))
        XCTAssertEqual(s.battery, 87)
        XCTAssertEqual(s.height, 120)
        XCTAssertEqual(s.tempLow, 60)
        XCTAssertEqual(s.tempHigh, 63)
        XCTAssertEqual(s.flightTime, 42)
        XCTAssertEqual(s.yaw, 45)
        XCTAssertEqual(s.roll, -2)
        XCTAssertEqual(try XCTUnwrap(s.barometer), 12.34, accuracy: 1e-9)
    }

    func testRejectsNonStateText() {
        XCTAssertNil(TelloState.parse("ok"))
        XCTAssertNil(TelloState.parse(""))
    }

    func testIPv4Validation() {
        XCTAssertTrue(AppSettings.isValidIPv4("192.168.10.1"))
        XCTAssertTrue(AppSettings.isValidIPv4("10.0.0.255"))
        XCTAssertFalse(AppSettings.isValidIPv4("256.1.1.1"))
        XCTAssertFalse(AppSettings.isValidIPv4("192.168.1"))
        XCTAssertFalse(AppSettings.isValidIPv4("192.168.1.1.1"))
        XCTAssertFalse(AppSettings.isValidIPv4("abc.def.ghi.jkl"))
        XCTAssertFalse(AppSettings.isValidIPv4("1..2.3"))
    }
}

final class H264AssemblerTests: XCTestCase {
    private struct Emitted: Equatable {
        let bytes: [UInt8]
        let endOfFrame: Bool
    }

    private func collect(_ packets: [[UInt8]]) -> [Emitted] {
        let a = H264Assembler()
        var out: [Emitted] = []
        a.onNAL = { nal, eof in out.append(Emitted(bytes: Array(nal), endOfFrame: eof)) }
        for p in packets { a.push(p) }
        return out
    }

    private func packetize(_ stream: [UInt8], size: Int = H264Assembler.telloPacketSize) -> [[UInt8]] {
        stride(from: 0, to: stream.count, by: size).map { Array(stream[$0..<min($0 + size, stream.count)]) }
    }

    func testSplitsNALsOnStartCodesAndFlushesOnShortPacket() {
        let sps: [UInt8] = [0x67, 0x42, 0x00, 0x1E, 0xAB]
        let pps: [UInt8] = [0x68, 0xCE, 0x38, 0x80]
        let idr: [UInt8] = [0x65, 0x88] + Array(repeating: 0x5A, count: 3000) + [0x80]
        let stream: [UInt8] = [0, 0, 0, 1] + sps + [0, 0, 0, 1] + pps + [0, 0, 1] + idr
        let out = collect(packetize(stream)) // last packet is short -> end of frame
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0], Emitted(bytes: sps, endOfFrame: false))
        XCTAssertEqual(out[1], Emitted(bytes: pps, endOfFrame: false))
        XCTAssertEqual(out[2], Emitted(bytes: idr, endOfFrame: true))
    }

    func testStartCodeSplitAcrossPackets() {
        let nal1: [UInt8] = [0x41] + Array(repeating: 0x11, count: 1455)  // 1456 bytes
        let nal2: [UInt8] = [0x41, 0x9A, 0x22, 0x80]
        // [00 00 00 01] + 1456 = 1460 -> first packet is exactly full and ends right before "00 00 01".
        var stream: [UInt8] = [0, 0, 0, 1] + nal1
        stream += [0, 0, 1] + nal2
        let packets = [Array(stream[0..<1460]), Array(stream[1460...])]
        XCTAssertEqual(packets[0].count, 1460)
        let out = collect(packets)
        XCTAssertEqual(out.map(\.bytes), [nal1, nal2])
        XCTAssertEqual(out.last?.endOfFrame, true)
    }

    func testGarbageBeforeFirstStartCodeIsIgnored() {
        let nal: [UInt8] = [0x65, 0x01, 0x02]
        let out = collect([[0xFF, 0xEE, 0x00, 0x00, 0x01] + nal])
        XCTAssertEqual(out, [Emitted(bytes: nal, endOfFrame: true)])
    }
}
