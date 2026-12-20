#if DEBUG
import Foundation
import Network

/// Ladicí transport (jen DEBUG): stejné pakety jako BLE, po TCP s 2bajtovou délkou (big endian) před každým paketem.
/// Pi má debug server na 127.0.0.1:7878, z Macu: ssh -N -L 7878:127.0.0.1:7878 audi-dsp
///
/// Vlákna: NWConnection, skládání paketů a dekódování běží na vlastní sériové frontě `netQueue`,
/// na hlavní vlákno jdou jen hotové zprávy po dávkách (`MessagePump`) a změny stavu. `send` neblokuje.
final class TCPTransport: DecodingTransport {
    var onMessage: ((Data) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?
    var onIncoming: ((Incoming) -> Void)?

    let netQueue = DispatchQueue(label: "com.example.zvukar.tcp", qos: .userInitiated)
    private let pump = MessagePump()

    let host: String
    let port: UInt16
    static let maxPacket = 182
    private var conn: NWConnection?
    private var reassembler = Reassembler()
    private var rx = Data()
    private var running = false
    // stav jen na netQueue, ven na main
    private var status: LinkStatus = .scanning {
        didSet {
            guard oldValue != status else { return }
            let s = status
            DispatchQueue.main.async { [weak self] in self?.onStatus?(s) }
        }
    }

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
        pump.deliver = { [weak self] batch in self?.dispatch(batch) }
    }

    /// "host:port", "1" nebo prázdné = 127.0.0.1:7878
    convenience init(spec: String) {
        let parts = spec.split(separator: ":")
        if parts.count == 2, let p = UInt16(parts[1]) {
            self.init(host: String(parts[0]), port: p)
        } else {
            self.init(host: "127.0.0.1", port: 7878)
        }
    }

    func start() {
        netQueue.async { [weak self] in
            guard let self = self else { return }
            self.running = true
            guard self.conn == nil else { return }
            self.connect()
        }
    }

    func stop() {
        netQueue.async { [weak self] in
            guard let self = self else { return }
            self.running = false
            self.conn?.cancel()
            self.conn = nil
        }
    }

    /// Simulace výpadku: zavře spojení, transport se sám znovu připojí.
    func simulateDrop() {
        netQueue.async { [weak self] in self?.conn?.cancel() }
    }

    private func connect() {
        reassembler = Reassembler()
        rx.removeAll()
        pump.reset()
        status = .connecting
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        conn = c
        c.stateUpdateHandler = { [weak self, weak c] st in
            guard let self = self, let c = c, c === self.conn else { return }
            switch st {
            case .ready:
                self.status = .ready
                self.receive(c)
            case .failed, .cancelled:
                self.lost()
            case .waiting:
                c.cancel()
            default:
                break
            }
        }
        c.start(queue: netQueue)
    }

    private func lost() {
        conn = nil
        status = .scanning
        guard running else { return }
        netQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self = self, self.running, self.conn == nil else { return }
            self.connect()
        }
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak c] data, _, done, err in
            guard let self = self, let c = c, c === self.conn else { return }
            if let d = data { self.rx.append(d); self.drain() }
            if done || err != nil { c.cancel(); return }
            self.receive(c)
        }
    }

    private func drain() {
        while rx.count >= 2 {
            let b = [UInt8](rx.prefix(2))
            let len = Int(b[0]) << 8 | Int(b[1])
            guard rx.count >= 2 + len else { return }
            let packet = Data(rx.dropFirst(2).prefix(len))
            rx = Data(rx.dropFirst(2 + len))
            if let msg = reassembler.feed(packet) { pump.push(msg) }
        }
    }

    /// Pakety jedné zprávy jdou jedním zápisem, takže se zprávy nikdy neprokládají. Neblokuje.
    func send(_ message: Data) {
        netQueue.async { [weak self] in
            guard let self = self, let c = self.conn, self.status == .ready else { return }
            c.send(content: Self.frame(message), completion: .contentProcessed { _ in })
        }
    }

    static func frame(_ message: Data) -> Data {
        var out = Data()
        for p in Framing.chunk(message, maxPacket: maxPacket) {
            out.append(UInt8(p.count >> 8))
            out.append(UInt8(p.count & 0xFF))
            out.append(p)
        }
        return out
    }
}
#endif
