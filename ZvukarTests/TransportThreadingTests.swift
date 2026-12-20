import XCTest
import Network
@testable import Zvukar

/// Výkon a vlákna transportu: dekódování mimo main, dávkování a slučování na main, neblokující send.
final class TransportThreadingTests: XCTestCase {
    private func json(_ o: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: o)
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    // MARK: MessagePump

    func testPumpDecodesOffMainAndDeliversOnMain() {
        let pump = MessagePump(window: 0.01)
        var decodedOnMain: [Bool] = []
        let lock = NSLock()
        pump.onDecoded = { onMain in lock.lock(); decodedOnMain.append(onMain); lock.unlock() }
        var got: [MessagePump.Item] = []
        var deliveredOnMain = true
        pump.deliver = { batch in deliveredOnMain = deliveredOnMain && Thread.isMainThread; got += batch }
        let q = DispatchQueue(label: "test.ble")
        for i in 0..<20 {
            let d = json(["id": i, "ok": true])
            q.async { pump.push(d) }
        }
        waitUntil { got.count == 20 }
        XCTAssertEqual(got.count, 20)
        XCTAssertTrue(deliveredOnMain)
        lock.lock(); let flags = decodedOnMain; lock.unlock()
        XCTAssertEqual(flags.count, 20)
        XCTAssertFalse(flags.contains(true), "JSON se dekódoval na hlavním vlákně")
        XCTAssertTrue(got.allSatisfy { $0.incoming != nil })
        XCTAssertEqual(got.compactMap { $0.incoming?.id }, Array(0..<20), "pořadí odpovědí")
    }

    func testPumpBatchesIntoFewMainHops() {
        let pump = MessagePump(window: 0.03)
        var batches = 0
        var total = 0
        pump.deliver = { b in batches += 1; total += b.count }
        let q = DispatchQueue(label: "test.ble2")
        q.sync { for i in 0..<100 { pump.push(self.json(["id": i, "ok": true])) } }
        waitUntil { total == 100 }
        XCTAssertEqual(total, 100)
        XCTAssertLessThanOrEqual(batches, 3, "100 zpráv najednou má přijít v jedné nebo pár dávkách")
    }

    func testCoalesceKeepsLastChangedPerPathLastStatusAndAllReplies() {
        func item(_ o: [String: Any]) -> MessagePump.Item {
            let d = json(o); return MessagePump.Item(data: d, incoming: try? Incoming.decode(d))
        }
        let batch = [
            item(["event": "changed", "path": "global.volume_db", "value": -30]),
            item(["id": 1, "ok": true]),
            item(["event": "status", "cpu_temp": 40.0]),
            item(["event": "changed", "path": "global.fader", "value": 0.2]),
            item(["event": "changed", "path": "global.volume_db", "value": -20]),
            item(["id": 2, "ok": true]),
            item(["event": "status", "cpu_temp": 41.0]),
            item(["event": "changed", "path": "global.volume_db", "value": -10]),
        ]
        let out = MessagePump.coalesce(batch)
        let desc: [String] = out.map {
            let i = $0.incoming!
            if let id = i.id { return "id\(id)" }
            if i.event == "status" { return "status\(i.cpuTemp ?? 0)" }
            return "\(i.path!)"
        }
        XCTAssertEqual(desc, ["id1", "global.fader", "id2", "status41.0", "global.volume_db"])
        if case .number(let v)? = out.last?.incoming?.value { XCTAssertEqual(v, -10) }
    }

    func testUndecodableMessageStillDeliveredAsRawData() {
        final class T: DecodingTransport {
            var onMessage: ((Data) -> Void)?
            var onStatus: ((LinkStatus) -> Void)?
            var onIncoming: ((Incoming) -> Void)?
            func start() {}; func stop() {}; func send(_ message: Data) {}
        }
        let t = T()
        var raw = 0, dec = 0
        t.onMessage = { _ in raw += 1 }
        t.onIncoming = { _ in dec += 1 }
        let good = json(["id": 1, "ok": true])
        t.dispatch([MessagePump.Item(data: good, incoming: try? Incoming.decode(good)),
                    MessagePump.Item(data: Data("{nope".utf8), incoming: nil)])
        XCTAssertEqual(dec, 1)
        XCTAssertEqual(raw, 1)
    }

    // MARK: TCP proti lokálnímu serveru (pomalé Pi: odpovídá za 60 ms)

    func testTCPSendNeverBlocksAndRepliesArriveInOrderOnMain() throws {
        let device = MockDevice()
        var rx = Data()
        var reasm = Reassembler()
        let serverQ = DispatchQueue(label: "test.server")
        let listener = try NWListener(using: .tcp, on: .any)
        var conns: [NWConnection] = []
        func serve(_ c: NWConnection) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, _ in
                if let d = data { rx.append(d) }
                while rx.count >= 2 {
                    let len = Int(rx[rx.startIndex]) << 8 | Int(rx[rx.startIndex + 1])
                    guard rx.count >= 2 + len else { break }
                    let p = Data(rx.dropFirst(2).prefix(len)); rx = Data(rx.dropFirst(2 + len))
                    if let m = reasm.feed(p) {
                        let replies = device.handle(m)
                        serverQ.asyncAfter(deadline: .now() + 0.06) {
                            for r in replies { c.send(content: TCPTransport.frame(r), completion: .contentProcessed { _ in }) }
                        }
                    }
                }
                if !done { serve(c) }
            }
        }
        listener.newConnectionHandler = { c in conns.append(c); c.start(queue: serverQ); serve(c) }
        let ready = expectation(description: "listener")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: serverQ)
        wait(for: [ready], timeout: 5)
        defer { conns.forEach { $0.cancel() }; listener.cancel() }

        let tr = TCPTransport(host: "127.0.0.1", port: try XCTUnwrap(listener.port?.rawValue))
        var link: LinkStatus = .scanning
        var ids: [Int] = []
        var allOnMain = true
        tr.onStatus = { s in link = s; allOnMain = allOnMain && Thread.isMainThread }
        tr.onIncoming = { inc in allOnMain = allOnMain && Thread.isMainThread; if let id = inc.id { ids.append(id) } }
        tr.start()
        waitUntil { link == .ready }
        XCTAssertEqual(link, .ready)

        var worst: TimeInterval = 0
        for i in 1...60 {
            let msg = json(["id": i, "cmd": "set", "path": "global.volume_db", "value": -30.0 + Double(i % 20)])
            let t0 = CFAbsoluteTimeGetCurrent()
            tr.send(msg)
            worst = max(worst, CFAbsoluteTimeGetCurrent() - t0)
        }
        XCTAssertLessThan(worst, 0.001, "send blokuje volajícího (\(worst * 1000) ms)")
        waitUntil(8) { ids.count >= 60 }
        XCTAssertEqual(ids, Array(1...60), "odpovědi musí přijít všechny a v pořadí")
        XCTAssertTrue(allOnMain, "callbacky musí chodit na hlavním vlákně")
        tr.stop()
    }

    // MARK: BLE (bez hardwaru jen základ: start i send hned vrací)

    func testBLESendAndStartReturnImmediately() {
        let tr = BLETransport()
        let t0 = CFAbsoluteTimeGetCurrent()
        tr.start()
        for _ in 0..<200 { tr.send(Data(repeating: 0x41, count: 400)) }
        tr.stop()
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - t0, 0.01)
    }
}
