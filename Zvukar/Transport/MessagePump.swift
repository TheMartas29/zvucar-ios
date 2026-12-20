import Foundation

/// Transport, který umí zprávy dekódovat už na své frontě (mimo hlavní vlákno).
/// Když je `onIncoming` nastavené, chodí hotové `Incoming` (na hlavním vlákně, v dávkách);
/// jinak se volá původní `onMessage` se surovými daty.
protocol DecodingTransport: DSPTransport {
    var onIncoming: ((Incoming) -> Void)? { get set }
}

/// Předává zprávy z fronty transportu na hlavní vlákno po dávkách.
///
/// - `push` se volá na frontě transportu: dekóduje JSON tam (ne na main).
/// - Na main jde nejvýš jeden blok za `window` (výchozí 16 ms, jeden snímek): SwiftUI tak
///   přepočítá obrazovku jednou za dávku, ne po každé zprávě.
/// - Slučování: z eventů `changed` se stejnou cestou zůstane jen poslední (výsledný stav je stejný),
///   z eventů `status` jen poslední. Odpovědi na příkazy (s `id`) se nikdy nezahazují a pořadí zůstává.
final class MessagePump {
    struct Item {
        let data: Data
        let incoming: Incoming?
    }

    var window: TimeInterval
    private let lock = NSLock()
    private var queue: [Item] = []
    private var scheduled = false
    private let deliverQueue: DispatchQueue
    /// Volá se na `deliverQueue` (main) s dávkou v pořadí příchodu.
    var deliver: (([Item]) -> Void)?
    /// Pro testy: po dekódování, s informací, jestli běželo na hlavním vlákně.
    var onDecoded: ((Bool) -> Void)?

    init(window: TimeInterval = 0.016, deliverQueue: DispatchQueue = .main) {
        self.window = window
        self.deliverQueue = deliverQueue
    }

    /// Volat na frontě transportu. Dekóduje a zařadí zprávu.
    func push(_ data: Data) {
        let inc = try? Incoming.decode(data)
        onDecoded?(Thread.isMainThread)
        lock.lock()
        queue.append(Item(data: data, incoming: inc))
        let needSchedule = !scheduled
        scheduled = true
        lock.unlock()
        if needSchedule {
            deliverQueue.asyncAfter(deadline: .now() + window) { [weak self] in self?.flush() }
        }
    }

    /// Okamžitě vydá čekající zprávy (na `deliverQueue`).
    func flush() {
        lock.lock()
        let batch = queue
        queue.removeAll()
        scheduled = false
        lock.unlock()
        guard !batch.isEmpty else { return }
        deliver?(Self.coalesce(batch))
    }

    /// Zahodí čekající zprávy (např. při odpojení).
    func reset() {
        lock.lock()
        queue.removeAll()
        lock.unlock()
    }

    static func coalesce(_ batch: [Item]) -> [Item] {
        var lastChanged: [String: Int] = [:]
        var lastStatus: Int?
        for (i, it) in batch.enumerated() {
            guard let inc = it.incoming, inc.id == nil, let ev = inc.event else { continue }
            if ev == "changed", let p = inc.path { lastChanged[p] = i }
            if ev == "status" { lastStatus = i }
        }
        var out: [Item] = []
        out.reserveCapacity(batch.count)
        for (i, it) in batch.enumerated() {
            if let inc = it.incoming, inc.id == nil, let ev = inc.event {
                if ev == "changed", let p = inc.path, lastChanged[p] != i { continue }
                if ev == "status", lastStatus != i { continue }
            }
            out.append(it)
        }
        return out
    }
}

extension DecodingTransport {
    /// Společné doručení dávky: hotové Incoming, nebo surová data pro starší příjemce.
    func dispatch(_ batch: [MessagePump.Item]) {
        if let cb = onIncoming {
            for it in batch {
                if let inc = it.incoming { cb(inc) } else { onMessage?(it.data) }
            }
        } else {
            for it in batch { onMessage?(it.data) }
        }
    }
}
