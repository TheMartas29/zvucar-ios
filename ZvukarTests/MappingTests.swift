import XCTest
@testable import Zvukar

final class MappingTests: XCTestCase {
    var sched: ManualScheduler!
    var tr: LoopbackTransport!
    var store: DSPStore!

    override func setUp() {
        sched = ManualScheduler()
        tr = LoopbackTransport()
        store = DSPStore(transport: tr, scheduler: sched, demo: false)
        store.start()
    }

    private func outputs(_ s: DSPState?) -> [String: String] {
        var d: [String: String] = [:]
        s?.channels.forEach { d[$0.id] = $0.output }
        return d
    }

    func testDefaultsMatchProtocolTable() {
        XCTAssertEqual(outputs(DSPState.defaults()), DSPState.defaultOutputs)
        XCTAssertTrue(DSPState.defaults().hasMapping)
        XCTAssertEqual(Set(DSPState.defaultOutputs.values), Set(CardOutput.all + ["small"]))
    }

    func testDecodeWithAndWithoutOutput() throws {
        let with = #"{"id":"dash_l","name":"palubka l","gain_db":0,"mute":false,"invert":false,"delay_ms":0,"hpf":{"on":true,"freq":80},"lpf":{"on":false,"freq":20000},"peq":[],"output":"SL"}"#
        XCTAssertEqual(try JSONDecoder().decode(ChannelParams.self, from: Data(with.utf8)).output, "SL")
        let without = #"{"id":"dash_l","name":"palubka l","gain_db":0,"mute":false,"invert":false,"delay_ms":0,"hpf":{"on":true,"freq":80},"lpf":{"on":false,"freq":20000},"peq":[]}"#
        XCTAssertNil(try JSONDecoder().decode(ChannelParams.self, from: Data(without.utf8)).output)
    }

    func testOldPiHidesMapping() {
        var s = DSPState.defaults()
        for i in s.channels.indices { s.channels[i].output = nil }
        XCTAssertFalse(s.hasMapping)
        // starý stav se zakóduje bez pole output
        let json = String(data: try! JSONEncoder().encode(s), encoding: .utf8)!
        XCTAssertFalse(json.contains("output"))
    }

    func testSpec() {
        XCTAssertEqual(ParamSpec.spec(for: "channels.dash_l.output"), .choice(CardOutput.all))
        XCTAssertNil(ParamSpec.spec(for: "channels.sub_center.output"))
        let spec = ParamSpec.spec(for: "channels.dash_l.output")!
        XCTAssertNil(spec.normalize(.string("small")))
        XCTAssertNil(spec.normalize(.string("XX")))
        XCTAssertEqual(spec.normalize(.string("RL")), .string("RL"))
    }

    func testApplySwaps() {
        var s = DSPState.defaults()
        XCTAssertTrue(s.apply(path: "channels.dash_l.output", value: .string("SR")))
        let o = outputs(s)
        XCTAssertEqual(o["dash_l"], "SR")
        XCTAssertEqual(o["front_door_r"], "FL")
        XCTAssertEqual(Set(o.values).count, 9, "každý výstup právě jednou")
    }

    func testStoreSwapAndPiFullState() {
        store.setOutput(channel: "pillar_l", to: "FC")
        XCTAssertEqual(store.state?.channels.first { $0.id == "pillar_l" }?.output, "FC")
        XCTAssertEqual(store.state?.channels.first { $0.id == "rear_door_l" }?.output, "RL")
        XCTAssertEqual(tr.sets.last?["path"] as? String, "channels.pillar_l.output")
        XCTAssertEqual(tr.sets.last?["value"] as? String, "FC")
        XCTAssertEqual(outputs(tr.device.state), outputs(store.state))
    }

    func testInvalidOutputNotSent() {
        let before = tr.sent.count
        store.setOutput(channel: "dash_l", to: "small")
        store.setOutput(channel: "sub_center", to: "FL")
        sched.advance(1)
        XCTAssertEqual(tr.sent.count, before)
    }

    func testResetMapping() {
        store.setOutput(channel: "dash_l", to: "RR")
        sched.advance(2)
        store.resetMapping()
        XCTAssertEqual(tr.sent.last?["cmd"] as? String, "reset_mapping")
        XCTAssertEqual(outputs(store.state), DSPState.defaultOutputs)
        XCTAssertEqual(outputs(tr.device.state), DSPState.defaultOutputs)
    }

    func testResetDefaultsKeepsMappingInMock() {
        store.setOutput(channel: "dash_l", to: "RR")
        store.resetDefaults()
        XCTAssertEqual(store.state?.channels.first?.output, "RR")
    }
}
