import XCTest
@testable import Zvukar

final class ModelTests: XCTestCase {
    func stateJSON() throws -> String {
        String(data: try JSONEncoder().encode(DSPState.defaults()), encoding: .utf8)!
    }

    func testDecodeStateReply() throws {
        let json = "{\"id\":3,\"ok\":true,\"state\":\(try stateJSON())}"
        let m = try Incoming.decode(Data(json.utf8))
        XCTAssertEqual(m.id, 3)
        XCTAssertEqual(m.ok, true)
        XCTAssertEqual(m.state?.channels.map(\.id), DSPState.channelIds)
        XCTAssertNil(m.state?.activePreset)
    }

    func testDecodeSnakeCaseState() throws {
        let json = """
        {"v":1,"seq":7,"global":{"volume_db":-20,"mute":false,"balance":0.1,"fader":-0.5,"sub_db":3,"bass_db":0,"treble_db":-1.5},
         "channels":[{"id":"dash_l","name":"palubka l","gain_db":-3,"mute":true,"invert":false,"delay_ms":1.25,
           "hpf":{"on":true,"freq":80},"lpf":{"on":false,"freq":20000},
           "peq":[{"freq":100,"gain_db":0,"q":1},{"freq":1000,"gain_db":2,"q":0.7},{"freq":8000,"gain_db":0,"q":1}]}],
         "presets":["řidič"],"active_preset":"řidič"}
        """
        let s = try JSONDecoder().decode(DSPState.self, from: Data(json.utf8))
        XCTAssertEqual(s.global.volumeDb, -20)
        XCTAssertEqual(s.global.trebleDb, -1.5)
        XCTAssertEqual(s.channels[0].delayMs, 1.25)
        XCTAssertEqual(s.channels[0].peq[1].gainDb, 2)
        XCTAssertEqual(s.activePreset, "řidič")
    }

    func testDecodeEvents() throws {
        let c = try Incoming.decode(Data(#"{"event":"changed","path":"channels.dash_l.hpf.on","value":false}"#.utf8))
        XCTAssertEqual(c.event, "changed")
        XCTAssertEqual(c.value, .bool(false))
        let n = try Incoming.decode(Data(#"{"event":"changed","path":"global.volume_db","value":-12.5}"#.utf8))
        XCTAssertEqual(n.value, .number(-12.5))
        let st = try Incoming.decode(Data(#"{"event":"status","cards":{"startech":true,"small":false},"bt_audio":null,"cpu_temp":51.3,"throttled":false}"#.utf8))
        XCTAssertEqual(st.cards, Cards(startech: true, small: false))
        XCTAssertNil(st.btAudio)
        XCTAssertEqual(st.cpuTemp, 51.3)
        let err = try Incoming.decode(Data(#"{"id":9,"ok":false,"error":"mimo rozsah"}"#.utf8))
        XCTAssertEqual(err.ok, false)
        XCTAssertEqual(err.error, "mimo rozsah")
    }

    func testDecodeSpecialChangedEvents() throws {
        let full = try Incoming.decode(Data("{\"event\":\"changed\",\"path\":\"\",\"value\":\(try stateJSON())}".utf8))
        XCTAssertEqual(full.fullState, DSPState.defaults())
        let presets = try Incoming.decode(Data(#"{"event":"changed","path":"presets","value":["řidič","všichni"]}"#.utf8))
        XCTAssertEqual(presets.stringList, ["řidič", "všichni"])
        let active = try Incoming.decode(Data(#"{"event":"changed","path":"active_preset","value":"řidič"}"#.utf8))
        XCTAssertEqual(active.value, .string("řidič"))
        let none = try Incoming.decode(Data(#"{"event":"changed","path":"active_preset","value":null}"#.utf8))
        XCTAssertEqual(none.value, .null)
    }

    func testApplyAndReadPaths() {
        var s = DSPState.defaults()
        XCTAssertTrue(s.apply(path: "global.volume_db", value: .number(-10)))
        XCTAssertTrue(s.apply(path: "channels.pillar_r.lpf.freq", value: .number(5000)))
        XCTAssertTrue(s.apply(path: "channels.sub_center.peq.2.q", value: .number(2.5)))
        XCTAssertTrue(s.apply(path: "channels.dash_l.invert", value: .bool(true)))
        XCTAssertEqual(s.value(at: "global.volume_db"), .number(-10))
        XCTAssertEqual(s.value(at: "channels.pillar_r.lpf.freq"), .number(5000))
        XCTAssertEqual(s.value(at: "channels.sub_center.peq.2.q"), .number(2.5))
        XCTAssertEqual(s.value(at: "channels.dash_l.invert"), .bool(true))
        // špatné cesty a typy
        XCTAssertFalse(s.apply(path: "global.nic", value: .number(1)))
        XCTAssertFalse(s.apply(path: "global.mute", value: .number(1)))
        XCTAssertFalse(s.apply(path: "channels.xx.gain_db", value: .number(1)))
        XCTAssertFalse(s.apply(path: "channels.dash_l.peq.3.q", value: .number(1)))
        XCTAssertNil(s.value(at: "channels.dash_l.peq.9.q"))
    }

    func testEveryPathHasSpecAndState() {
        let s = DSPState.defaults()
        var paths = ["global.volume_db", "global.mute", "global.balance", "global.fader", "global.sub_db", "global.bass_db", "global.treble_db"]
        for id in DSPState.channelIds {
            let b = "channels.\(id)"
            paths += ["\(b).gain_db", "\(b).mute", "\(b).invert", "\(b).delay_ms", "\(b).hpf.on", "\(b).hpf.freq", "\(b).lpf.on", "\(b).lpf.freq"]
            for i in 0..<3 { paths += ["\(b).peq.\(i).freq", "\(b).peq.\(i).gain_db", "\(b).peq.\(i).q"] }
        }
        for p in paths {
            let spec = ParamSpec.spec(for: p)
            XCTAssertNotNil(spec, p)
            let v = s.value(at: p)
            XCTAssertNotNil(v, p)
            if let spec = spec, let v = v { XCTAssertTrue(spec.contains(v), "výchozí hodnota mimo rozsah: \(p)") }
        }
    }
}
