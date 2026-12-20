import Foundation

protocol Scheduler: AnyObject {
    var now: TimeInterval { get }
    func after(_ delay: TimeInterval, _ block: @escaping () -> Void)
}

final class MainScheduler: Scheduler {
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func after(_ delay: TimeInterval, _ block: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
    }
}

/// Omezí odesílání na jeden klíč (cestu parametru) na nejvýš 1 za `interval`.
/// První změna jde hned, další v intervalu se slučují a po jeho uplynutí se vždy pošle poslední hodnota.
final class Throttler {
    let interval: TimeInterval
    private let scheduler: Scheduler
    private var lastFire: [String: TimeInterval] = [:]
    private var pending: [String: () -> Void] = [:]
    private var scheduled: Set<String> = []

    init(interval: TimeInterval = 1.0 / 15.0, scheduler: Scheduler = MainScheduler()) {
        self.interval = interval
        self.scheduler = scheduler
    }

    func submit(_ key: String, _ action: @escaping () -> Void) {
        let now = scheduler.now
        if scheduled.contains(key) {
            pending[key] = action
            return
        }
        if let last = lastFire[key], now - last < interval {
            pending[key] = action
            scheduled.insert(key)
            scheduler.after(interval - (now - last)) { [weak self] in self?.flush(key) }
            return
        }
        lastFire[key] = now
        action()
    }

    func hasPending(_ key: String) -> Bool { scheduled.contains(key) }

    func cancelAll() {
        pending.removeAll()
        scheduled.removeAll()
    }

    private func flush(_ key: String) {
        guard scheduled.remove(key) != nil else { return }
        if let action = pending.removeValue(forKey: key) {
            lastFire[key] = scheduler.now
            action()
        }
    }
}
