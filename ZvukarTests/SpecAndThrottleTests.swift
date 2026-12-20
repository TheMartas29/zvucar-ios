import XCTest
@testable import Zvukar

final class ManualScheduler: Scheduler {
    var now: TimeInterval = 100
    private var jobs: [(at: TimeInterval, block: () -> Void)] = []

    func after(_ delay: TimeInterval, _ block: @escaping () -> Void) {
        jobs.append((now + delay, block))
    }

    func advance(_ dt: TimeInterval) {
        let target = now + dt
        while let i = jobs.indices.filter({ jobs[$0].at <= target }).min(by: { jobs[$0].at < jobs[$1].at }) {
            let job = jobs.remove(at: i)
            now = job.at
            job.block()
        }
        now = target
    }
}

final class SpecTests: XCTestCase {
    func testRangesFromProtocol() {
        XCTAssertEqual(ParamSpec.spec(for: "global.volume_db"), .number(range: -60...0, step: 0.5))
        XCTAssertEqual(ParamSpec.spec(for: "channels.dash_l.hpf.freq"), .number(range: 20...2000, step: 1))
        XCTAssertEqual(ParamSpec.spec(for: "channels.dash_l.lpf.freq"), .number(range: 20...20000, step: 1))
        XCTAssertEqual(ParamSpec.spec(for: "channels.dash_l.peq.1.q"), .number(range: 0.3...10, step: 0.01))
        XCTAssertNil(ParamSpec.spec(for: "channels.kufr.gain_db"))
        XCTAssertNil(ParamSpec.spec(for: "channels.dash_l.peq.3.freq"))
    }

    func testNormalizeClampsAndRounds() {
        let vol = ParamSpec.spec(for: "global.volume_db")!
        XCTAssertEqual(vol.normalize(.number(5)), .number(0))
        XCTAssertEqual(vol.normalize(.number(-99)), .number(-60))
        XCTAssertEqual(vol.normalize(.number(-20.3)), .number(-20.5))
        XCTAssertNil(vol.normalize(.bool(true)))
        XCTAssertNil(vol.normalize(.number(.nan)))
        let bal = ParamSpec.spec(for: "global.balance")!
        XCTAssertEqual(bal.normalize(.number(0.30000000000000004)), .number(0.3))
        let q = ParamSpec.spec(for: "channels.dash_l.peq.0.q")!
        XCTAssertEqual(q.normalize(.number(0.1)), .number(0.3))
        XCTAssertEqual(ParamSpec.bool.normalize(.bool(false)), .bool(false))
    }

    func testLogScale() {
        let r = 20.0...20000.0
        XCTAssertEqual(LogScale.position(of: 20, in: r), 0, accuracy: 1e-9)
        XCTAssertEqual(LogScale.position(of: 20000, in: r), 1, accuracy: 1e-9)
        XCTAssertEqual(LogScale.value(at: 0.5, in: r), 632.455, accuracy: 0.01)
        XCTAssertEqual(LogScale.value(at: LogScale.position(of: 1234, in: r), in: r), 1234, accuracy: 1e-6)
    }
}

final class ThrottlerTests: XCTestCase {
    func testFirstImmediateThenCoalescedLastWins() {
        let s = ManualScheduler()
        let t = Throttler(interval: 0.1, scheduler: s)
        var sent: [Int] = []
        t.submit("a") { sent.append(1) }
        XCTAssertEqual(sent, [1])
        t.submit("a") { sent.append(2) }
        t.submit("a") { sent.append(3) }
        XCTAssertEqual(sent, [1])
        XCTAssertTrue(t.hasPending("a"))
        s.advance(0.1)
        XCTAssertEqual(sent, [1, 3])
        XCTAssertFalse(t.hasPending("a"))
    }

    func testRateLimitedDuringLongDrag() {
        let s = ManualScheduler()
        let t = Throttler(interval: 1.0 / 15.0, scheduler: s)
        var sent = 0
        var last = -1
        for i in 0..<120 {           // 2 s tažení při 60 událostech/s
            t.submit("a") { sent += 1; last = i }
            s.advance(1.0 / 60.0)
        }
        s.advance(1)
        XCTAssertLessThanOrEqual(sent, 32)
        XCTAssertGreaterThanOrEqual(sent, 25)
        XCTAssertEqual(last, 119, "poslední hodnota se musí vždy poslat")
    }

    func testKeysIndependent() {
        let s = ManualScheduler()
        let t = Throttler(interval: 0.1, scheduler: s)
        var sent: [String] = []
        t.submit("a") { sent.append("a") }
        t.submit("b") { sent.append("b") }
        XCTAssertEqual(sent, ["a", "b"])
    }

    func testCancelAll() {
        let s = ManualScheduler()
        let t = Throttler(interval: 0.1, scheduler: s)
        var sent = 0
        t.submit("a") { sent += 1 }
        t.submit("a") { sent += 1 }
        t.cancelAll()
        s.advance(1)
        XCTAssertEqual(sent, 1)
    }
}
