import XCTest
import Network
@testable import Zvukar

/// TCP transport proti lokálnímu serveru: pakety s 2bajtovou délkou, MockDevice jako Pi.
final class TCPTransportTests: XCTestCase {
    var listener: NWListener!
    var serverConns: [NWConnection] = []
    let device = MockDevice()
    var serverRx = Data()
    var serverReasm = Reassembler()
    var receivedPacketSizes: [Int] = []

    override func setUpWithError() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [unowned self] c in
            self.serverConns.append(c)
            c.start(queue: .main)
            self.serve(c)
        }
        let ready = expectation(description: "listener")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .main)
        wait(for: [ready], timeout: 5)
    }

    override func tearDown() {
        serverConns.forEach { $0.cancel() }
        listener.cancel()
    }

    private func serve(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, _ in
            guard let self = self else { return }
            if let d = data { self.serverRx.append(d); self.drain(c) }
            if !done { self.serve(c) }
        }
    }

    private func drain(_ c: NWConnection) {
        while serverRx.count >= 2 {
            let len = Int(serverRx[serverRx.startIndex]) << 8 | Int(serverRx[serverRx.startIndex + 1])
            guard serverRx.count >= 2 + len else { return }
            let p = Data(serverRx.dropFirst(2).prefix(len))
            serverRx = Data(serverRx.dropFirst(2 + len))
            receivedPacketSizes.append(p.count)
            if let msg = serverReasm.feed(p) {
                for reply in device.handle(msg) { send(reply, on: c) }
            }
        }
    }

    private func send(_ msg: Data, on c: NWConnection) {
        var out = Data()
        for p in Framing.chunk(msg, maxPacket: 182) {
            out.append(UInt8(p.count >> 8)); out.append(UInt8(p.count & 0xFF)); out.append(p)
        }
        c.send(content: out, completion: .contentProcessed { _ in })
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ cond: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testSpecParsing() {
        let a = TCPTransport(spec: "1")
        XCTAssertEqual(a.host, "127.0.0.1"); XCTAssertEqual(a.port, 7878)
        let b = TCPTransport(spec: "10.0.0.5:9000")
        XCTAssertEqual(b.host, "10.0.0.5"); XCTAssertEqual(b.port, 9000)
    }

    func testStoreOverTCPGetStateSetAndReconnect() throws {
        let port = try XCTUnwrap(listener.port?.rawValue)
        let tr = TCPTransport(host: "127.0.0.1", port: port)
        let store = DSPStore(transport: tr, demo: false)
        store.start()
        waitUntil { store.state != nil }
        XCTAssertEqual(store.link, .ready)
        XCTAssertEqual(store.state?.channels.count, 9)

        store.set("channels.dash_l.hpf.freq", 150.0)
        waitUntil { self.device.state.channels[0].hpf.freq == 150 }
        XCTAssertEqual(device.state.channels[0].hpf.freq, 150)
        XCTAssertTrue(receivedPacketSizes.allSatisfy { $0 <= 182 })

        // výpadek a automatické znovupřipojení
        tr.simulateDrop()
        waitUntil { store.link != .ready }
        serverRx.removeAll(); serverReasm = Reassembler()
        waitUntil(6) { store.link == .ready }
        XCTAssertEqual(store.link, .ready)
        waitUntil { store.state?.channels[0].hpf.freq == 150 }
        XCTAssertEqual(store.state?.channels[0].hpf.freq, 150)
    }
}
