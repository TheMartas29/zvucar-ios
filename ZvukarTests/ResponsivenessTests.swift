import XCTest
import Combine
@testable import Zvukar

/// Transport, který nikdy neodpoví (Pi „přemýšlí“). UI na něj nesmí čekat.
final class SilentTransport: DSPTransport {
    var onMessage: ((Data) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?
    var sent: [[String: Any]] = []
    func start() { onStatus?(.ready) }
    func stop() {}
    func send(_ message: Data) {
        sent.append((try? JSONSerialization.jsonObject(with: message) as? [String: Any]) ?? [:])
    }
    var sets: [[String: Any]] { sent.filter { $0["cmd"] as? String == "set" } }
}

final class ResponsivenessTests: XCTestCase {
    var sched: ManualScheduler!
    var tr: LoopbackTransport!
    var store: DSPStore!
    var bag: Set<AnyCancellable> = []
    var publishes = 0

    override func setUp() {
        sched = ManualScheduler()
        tr = LoopbackTransport()
        store = DSPStore(transport: tr, scheduler: sched, demo: false)
        store.start()
        publishes = 0
        store.objectWillChange.sink { [unowned self] in self.publishes += 1 }.store(in: &bag)
    }

    func testSetDoesNotWaitForReply() {
        let silent = SilentTransport()
        let s = DSPStore(transport: silent, scheduler: sched, demo: false)
        s.start()
        silent.onMessage?(MockDevice.encode(["id": 1, "ok": true, "state": DSPState.defaults().jsonObject]))
        s.set("global.volume_db", -12.0)
        // stav je hned nový, odeslání proběhlo, odpověď nepřišla a nic nečeká
        XCTAssertEqual(s.double("global.volume_db"), -12)
        XCTAssertEqual(silent.sets.last?["value"] as? Double, -12)
        s.set("global.volume_db", -11.0)
        sched.advance(0.1)
        XCTAssertEqual(s.double("global.volume_db"), -11)
        XCTAssertEqual(silent.sets.last?["value"] as? Double, -11, "další hodnota odešla bez čekání na odpověď")
    }

    func testDragDoesNotPublishAndSendsLastValue() {
        for i in 0..<60 {
            store.drag("global.volume_db", -40 + Double(i) * 0.5)
            sched.advance(1.0 / 60.0)
        }
        XCTAssertEqual(publishes, 0, "tažení nesmí překreslovat celé UI")
        XCTAssertLessThan(tr.sets.count, 20, "throttle")
        store.endDrag("global.volume_db")
        sched.advance(1)
        XCTAssertEqual(tr.device.state.global.volumeDb, -10.5, "poslední hodnota dorazila")
        XCTAssertEqual(store.double("global.volume_db"), -10.5)
        XCTAssertEqual(publishes, 1, "na konci tažení jedna publikace")
    }

    func testDragAutoCommitsWithoutEndDrag() {
        store.drag("global.balance", 0.3)
        sched.advance(0.5)
        XCTAssertEqual(store.double("global.balance"), 0.3)
        XCTAssertFalse(store.isDragging("global.balance"))
    }

    func testChangedEventIgnoredWhileDragging() {
        store.drag("global.bass_db", 4)
        tr.push(MockDevice.encode(["event": "changed", "path": "global.bass_db", "value": -6]))
        XCTAssertEqual(store.liveDouble("global.bass_db"), 4)
        // ani celý stav z Pi nepřepíše taženou hodnotu
        var other = tr.device.state
        other.global.bassDb = -6
        tr.push(MockDevice.encode(["event": "changed", "path": "", "value": other.jsonObject]))
        store.endDrag("global.bass_db")
        XCTAssertEqual(store.double("global.bass_db"), 4)
    }

    func testStatusEventDoesNotRedrawStore() {
        tr.push(tr.device.statusEvent())
        XCTAssertEqual(publishes, 0, "status jde do DeviceInfo, ne do celého store")
        XCTAssertEqual(store.device.cards?.startech, true)
    }

    func testIdenticalFullStateDoesNotPublish() {
        tr.push(MockDevice.encode(["event": "changed", "path": "", "value": tr.device.state.jsonObject]))
        XCTAssertEqual(publishes, 0)
    }

    func testBuiltinPresetIsOptimistic() {
        let silent = SilentTransport()
        let s = DSPStore(transport: silent, scheduler: sched, demo: false)
        s.start()
        silent.onMessage?(MockDevice.encode(["id": 1, "ok": true, "state": DSPState.defaults().jsonObject]))
        s.loadPreset("basy")
        XCTAssertEqual(s.state?.activePreset, "basy")
        XCTAssertEqual(s.state?.global.eq10, Profiles.profile("basy")?.eq10, "profil je vidět hned, bez odpovědi Pi")
        XCTAssertEqual(silent.sent.last?["cmd"] as? String, "preset_load")
    }

    func testPositionIsOnePublish() {
        store.setPosition("ridic")
        XCTAssertEqual(publishes, 1)
        XCTAssertEqual(store.currentPosition, "ridic")
    }

    func testVolumeKeepsActivePreset() {
        store.loadPreset("hlas")
        store.set("global.volume_db", -20.0)
        XCTAssertEqual(store.state?.activePreset, "hlas")
        XCTAssertEqual(tr.device.state.activePreset, "hlas")
    }

    func testReceiveOffMainDeliversOnMain() {
        let done = expectation(description: "main")
        var other = tr.device.state
        other.global.trebleDb = 5
        let data = MockDevice.encode(["event": "changed", "path": "global.treble_db", "value": 5])
        DispatchQueue.global().async { self.store.receive(data) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            XCTAssertEqual(self.store.double("global.treble_db"), 5)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testSlowMockKeepsUIResponsive() {
        let mock = MockTransport()
        mock.latency = 0.03...0.09
        let s = DSPStore(transport: mock, scheduler: MainScheduler(), demo: true)
        s.start()
        let ready = expectation(description: "ready")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { ready.fulfill() }
        wait(for: [ready], timeout: 3)
        XCTAssertNotNil(s.state)
        // 120 změn jako při tažení: každá musí být hotová hned (lokálně), ne až po odpovědi
        let t0 = CACurrentMediaTime()
        for i in 0..<120 { s.drag("global.volume_db", -60 + Double(i) * 0.5) }
        let perChange = (CACurrentMediaTime() - t0) / 120
        XCTAssertLessThan(perChange, 0.002, "jedna změna při tažení trvá \(perChange * 1000) ms")
        s.endDrag("global.volume_db")
        let sent = expectation(description: "sent")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sent.fulfill() }
        wait(for: [sent], timeout: 3)
        XCTAssertEqual(mock.device.state.global.volumeDb, -0.5)
    }
}

extension DSPState {
    var jsonObject: Any { (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(self))) ?? NSNull() }
}
