import XCTest
@testable import Zvukar

/// Synchronní transport: zprávy jdou přes rámování do MockDevice a odpovědi hned zpět.
final class LoopbackTransport: DSPTransport {
    var onMessage: ((Data) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?
    let device = MockDevice()
    var sent: [[String: Any]] = []
    var maxPacket = 20

    func start() { onStatus?(.ready) }
    func stop() {}

    func send(_ message: Data) {
        sent.append((try? JSONSerialization.jsonObject(with: message) as? [String: Any]) ?? [:])
        var r = Reassembler()
        var full: Data?
        for p in Framing.chunk(message, maxPacket: maxPacket) { if let m = r.feed(p) { full = m } }
        for reply in device.handle(full!) { push(reply) }
    }

    func push(_ msg: Data) {
        var r = Reassembler()
        for p in Framing.chunk(msg, maxPacket: maxPacket) { if let m = r.feed(p) { onMessage?(m) } }
    }

    var sets: [[String: Any]] { sent.filter { $0["cmd"] as? String == "set" } }
}

final class StoreTests: XCTestCase {
    var sched: ManualScheduler!
    var tr: LoopbackTransport!
    var store: DSPStore!

    override func setUp() {
        sched = ManualScheduler()
        tr = LoopbackTransport()
        store = DSPStore(transport: tr, scheduler: sched, demo: false)
        store.start()
    }

    func testConnectLoadsState() {
        XCTAssertEqual(store.link, .ready)
        XCTAssertEqual(store.state?.channels.count, 9)
        XCTAssertEqual(tr.sent.first?["cmd"] as? String, "get_state")
    }

    func testSetIsOptimisticClampedAndSent() {
        store.set("global.volume_db", 10.0)
        XCTAssertEqual(store.double("global.volume_db"), 0)
        XCTAssertEqual(tr.sets.last?["path"] as? String, "global.volume_db")
        XCTAssertEqual(tr.sets.last?["value"] as? Double, 0)
        XCTAssertEqual(tr.device.state.global.volumeDb, 0)
        XCTAssertNil(store.lastError)
    }

    func testSliderDragThrottledLastValueArrives() {
        for i in 0..<60 {
            store.set("channels.dash_l.gain_db", -30 + Double(i) * 0.5)
            sched.advance(1.0 / 60.0)
        }
        sched.advance(1)
        XCTAssertLessThan(tr.sets.count, 20)
        XCTAssertEqual(tr.device.state.channels[0].gainDb, -0.5)
        XCTAssertEqual(store.double("channels.dash_l.gain_db"), -0.5)
    }

    func testRemoteChangeApplied() {
        tr.push(MockDevice.encode(["event": "changed", "path": "channels.pillar_l.hpf.on", "value": false]))
        XCTAssertFalse(store.bool("channels.pillar_l.hpf.on"))
    }

    func testEchoOfOwnChangeIgnoredWhileDragging() {
        store.set("global.balance", 0.5)
        // stará ozvěna od Pi nesmí vrátit slider zpět
        tr.push(MockDevice.encode(["event": "changed", "path": "global.balance", "value": 0.2]))
        XCTAssertEqual(store.double("global.balance"), 0.5)
        sched.advance(2)
        tr.push(MockDevice.encode(["event": "changed", "path": "global.balance", "value": 0.2]))
        XCTAssertEqual(store.double("global.balance"), 0.2)
    }

    func testPresetsFlowWithChangedEvents() {
        store.set("global.bass_db", 4.0)
        store.savePreset("řidič")
        XCTAssertEqual(store.state?.presets, ["řidič"])
        XCTAssertEqual(store.state?.activePreset, "řidič")
        sched.advance(2)
        store.set("global.bass_db", -2.0)
        XCTAssertNil(store.state?.activePreset)
        store.loadPreset("řidič")
        XCTAssertEqual(store.double("global.bass_db"), 4)
        XCTAssertEqual(store.state?.activePreset, "řidič")
        store.deletePreset("řidič")
        XCTAssertEqual(store.state?.presets, [])
        XCTAssertNil(store.state?.activePreset)
    }

    func testFullStateEventReplacesState() {
        var s = DSPState.defaults()
        s.global.volumeDb = -42
        s.presets = ["x"]
        let obj = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(s))
        tr.push(MockDevice.encode(["event": "changed", "path": "", "value": obj]))
        XCTAssertEqual(store.state, s)
    }

    func testResetDefaults() {
        store.set("global.volume_db", -10.0)
        store.resetDefaults()
        XCTAssertEqual(store.double("global.volume_db"), DSPState.defaults().global.volumeDb)
    }

    func testErrorShownAndStateRefetched() {
        tr.push(MockDevice.encode(["id": 999, "ok": false, "error": "mimo rozsah"]))
        XCTAssertEqual(store.lastError, "mimo rozsah")
        sched.advance(5)
        XCTAssertNil(store.lastError)
    }

    func testStatusEvent() {
        tr.push(tr.device.statusEvent())
        XCTAssertEqual(store.device.cards, Cards(startech: true, small: false))
        XCTAssertEqual(store.device.throttled, false)
    }

    func testTestToneStartStop() {
        store.testTone(channel: "dash_r", kind: "sine", freq: 440.4)
        XCTAssertEqual(store.testToneChannel, "dash_r")
        XCTAssertEqual(tr.device.testTone, "dash_r")
        XCTAssertEqual(tr.sent.last?["freq"] as? Double, 440)
        store.testTone(channel: nil)
        XCTAssertNil(store.testToneChannel)
        XCTAssertTrue(tr.sent.last?["channel"] is NSNull)
    }

    func testDisconnectBlocksSending() {
        tr.onStatus?(.scanning)
        let before = tr.sent.count
        store.set("global.mute", true)
        sched.advance(1)
        XCTAssertEqual(tr.sent.count, before)
    }
}
