import XCTest
@testable import Zvukar

final class FramingTests: XCTestCase {
    private func roundTrip(_ msg: Data, maxPacket: Int) -> Data? {
        var r = Reassembler()
        var out: Data?
        for p in Framing.chunk(msg, maxPacket: maxPacket) {
            XCTAssertLessThanOrEqual(p.count, maxPacket)
            if let m = r.feed(p) { out = m }
        }
        return out
    }

    func testRoundTripVariousMTU() {
        let msg = Data((0..<5000).map { UInt8($0 % 251) })
        for maxPacket in [2, 20, 23, 100, 182, 509] {
            XCTAssertEqual(roundTrip(msg, maxPacket: maxPacket), msg, "maxPacket \(maxPacket)")
        }
    }

    func testSmallAndEmptyMessage() {
        XCTAssertEqual(Framing.chunk(Data([1, 2]), maxPacket: 20), [Data([0x80, 1, 2])])
        let empty = Framing.chunk(Data(), maxPacket: 20)
        XCTAssertEqual(empty, [Data([0x80])])
        var r = Reassembler()
        XCTAssertEqual(r.feed(empty[0]), Data())
    }

    func testHeaderIndexWrapsMod128() {
        let msg = Data(repeating: 7, count: 19 * 300)
        let packets = Framing.chunk(msg, maxPacket: 20)
        XCTAssertEqual(packets.count, 300)
        XCTAssertEqual(packets[127][0], 127)
        XCTAssertEqual(packets[128][0], 0)
        XCTAssertEqual(packets[299][0], 0x80 | UInt8(299 % 128))
        XCTAssertEqual(roundTrip(msg, maxPacket: 20), msg)
    }

    func testSeveralMessagesInSequence() {
        var r = Reassembler()
        var got: [Data] = []
        let msgs = [Data("{\"a\":1}".utf8), Data(repeating: 65, count: 70), Data("x".utf8)]
        for m in msgs {
            for p in Framing.chunk(m, maxPacket: 20) { if let d = r.feed(p) { got.append(d) } }
        }
        XCTAssertEqual(got, msgs)
    }

    func testLostPacketDropsMessageAndRecovers() {
        var r = Reassembler()
        let a = Framing.chunk(Data(repeating: 1, count: 60), maxPacket: 20)
        XCTAssertNil(r.feed(a[0]))
        // a[1] ztracen
        XCTAssertNil(r.feed(a[2]))
        XCTAssertNil(r.feed(a[3]))
        XCTAssertEqual(r.droppedMessages, 1)
        let b = Data("{\"ok\":true}".utf8)
        var out: Data?
        for p in Framing.chunk(b, maxPacket: 20) { if let d = r.feed(p) { out = d } }
        XCTAssertEqual(out, b)
    }

    func testLostFirstPacketIgnoresTail() {
        var r = Reassembler()
        let a = Framing.chunk(Data(repeating: 1, count: 40), maxPacket: 20)
        XCTAssertNil(r.feed(a[1]))
        XCTAssertNil(r.feed(a[2]))
    }

    func testNewMessageStartDiscardsUnfinished() {
        var r = Reassembler()
        let a = Framing.chunk(Data(repeating: 1, count: 60), maxPacket: 20)
        let b = Data(repeating: 2, count: 10)
        XCTAssertNil(r.feed(a[0]))
        XCTAssertEqual(r.feed(Framing.chunk(b, maxPacket: 20)[0]), b)
        XCTAssertEqual(r.droppedMessages, 1)
    }

    func testUTF8SplitAcrossPackets() throws {
        let s = "{\"name\":\"přední dveře ľ ř ž\"}"
        let msg = Data(s.utf8)
        let out = try XCTUnwrap(roundTrip(msg, maxPacket: 3))
        XCTAssertEqual(String(data: out, encoding: .utf8), s)
    }

    // MARK: golden vektory z pi/dsp/PROTOKOL_VEKTORY.json (stejné ověřuje Pi i python klient)

    private struct Vectors: Decodable {
        struct V: Decodable {
            let name: String
            let message_json: String
            let length_bytes: Int
            let packets_hex: [String: [String]]
        }
        let service_uuid: String
        let command_uuid: String
        let state_uuid: String
        let vectors: [V]
    }

    private func loadVectors() throws -> Vectors {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PROTOKOL_VEKTORY", withExtension: "json"))
        return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }

    private func hex(_ s: String) -> Data {
        var d = Data()
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            d.append(UInt8(s[i..<j], radix: 16)!)
            i = j
        }
        return d
    }

    func testGoldenVectors() throws {
        let v = try loadVectors()
        XCTAssertEqual(v.service_uuid, BLETransport.serviceUUID.uuidString)
        XCTAssertEqual(v.command_uuid, BLETransport.commandUUID.uuidString)
        XCTAssertEqual(v.state_uuid, BLETransport.stateUUID.uuidString)
        XCTAssertGreaterThan(v.vectors.count, 5)
        for vec in v.vectors {
            let msg = Data(vec.message_json.utf8)
            XCTAssertEqual(msg.count, vec.length_bytes, vec.name)
            for (mtuString, hexPackets) in vec.packets_hex {
                let mtu = try XCTUnwrap(Int(mtuString))
                let expected = hexPackets.map(hex)
                // maxPacket = ATT MTU - 3 (payload MTU - 4)
                XCTAssertEqual(Framing.chunk(msg, maxPacket: mtu - 3), expected, "\(vec.name) mtu \(mtu)")
                var r = Reassembler()
                var out: Data?
                for p in expected { if let d = r.feed(p) { out = d } }
                XCTAssertEqual(out, msg, "\(vec.name) mtu \(mtu) reassembly")
            }
        }
    }

    func testGoldenRepliesDecode() throws {
        let v = try loadVectors()
        for vec in v.vectors where !vec.message_json.contains("\"cmd\"") {
            XCTAssertNoThrow(try Incoming.decode(Data(vec.message_json.utf8)), vec.name)
        }
        let big = try XCTUnwrap(v.vectors.first { $0.name == "get_state_reply" })
        let msg = try Incoming.decode(Data(big.message_json.utf8))
        XCTAssertEqual(msg.state?.channels.count, 9)
    }
}
