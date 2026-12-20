import Foundation

/// Rozsahy a kroky parametrů podle protokolu. Mimo rozsah Pi vrací ok:false, appka proto hodnoty ořízne sama.
enum ParamSpec: Equatable {
    case bool
    case number(range: ClosedRange<Double>, step: Double)
    case choice([String])
    /// Bluetooth MAC ("AA:BB:CC:DD:EE:FF", ukládá se velkými) nebo null.
    case macOrNull

    static func spec(for path: String) -> ParamSpec? {
        if path == "options.chimes" { return .bool }
        if path == "bt.priority_device" { return .macOrNull }
        let p = path.split(separator: ".").map(String.init)
        if p.count == 2, p[0] == "global" {
            switch p[1] {
            case "volume_db": return .number(range: -60...0, step: 0.5)
            case "mute": return .bool
            case "balance", "fader": return .number(range: -1...1, step: 0.05)
            case "sub_db": return .number(range: -20...10, step: 0.5)
            case "bass_db", "treble_db": return .number(range: -12...12, step: 0.5)
            case "loudness": return .bool
            default: return nil
            }
        }
        if p.count == 3, p[0] == "global", p[1] == "eq10" {
            guard let i = Int(p[2]), (0..<10).contains(i) else { return nil }
            return .number(range: -12...12, step: 0.5)
        }
        guard p.count >= 3, p[0] == "channels", DSPState.channelIds.contains(p[1]) else { return nil }
        switch p.count {
        case 3:
            switch p[2] {
            case "gain_db": return .number(range: -30...6, step: 0.5)
            case "mute", "invert": return .bool
            case "delay_ms": return .number(range: 0...20, step: 0.05)
            case "output": return p[1] == "sub_center" ? nil : .choice(CardOutput.all)
            case "available": return .bool
            default: return nil
            }
        case 4 where p[2] == "hpf":
            switch p[3] {
            case "on": return .bool
            case "freq": return .number(range: 20...2000, step: 1)
            default: return nil
            }
        case 4 where p[2] == "lpf":
            switch p[3] {
            case "on": return .bool
            case "freq": return .number(range: 20...20000, step: 1)
            default: return nil
            }
        case 5 where p[2] == "peq":
            guard let i = Int(p[3]), (0...2).contains(i) else { return nil }
            switch p[4] {
            case "freq": return .number(range: 20...20000, step: 1)
            case "gain_db": return .number(range: -12...12, step: 0.5)
            case "q": return .number(range: 0.3...10, step: 0.01)
            default: return nil
            }
        default: return nil
        }
    }

    /// Ořízne do rozsahu a zaokrouhlí na krok. Vrací nil, když hodnota nesedí s typem.
    func normalize(_ value: JSONValue) -> JSONValue? {
        switch (self, value) {
        case (.bool, .bool): return value
        case (.choice(let opts), .string(let s)): return opts.contains(s) ? value : nil
        case (.macOrNull, .null): return value
        case (.macOrNull, .string(let s)):
            let m = s.trimmingCharacters(in: .whitespaces).uppercased()
            return Self.isMac(m) ? .string(m) : nil
        case (.number(let r, let step), .number(let d)):
            guard d.isFinite else { return nil }
            let clamped = min(max(d, r.lowerBound), r.upperBound)
            var q = (clamped / step).rounded() * step
            q = min(max(q, r.lowerBound), r.upperBound)
            // odstranit binární šum (0.30000000000000004)
            q = (q * 1000).rounded() / 1000
            return .number(q)
        default: return nil
        }
    }

    func contains(_ value: JSONValue) -> Bool {
        switch (self, value) {
        case (.bool, .bool): return true
        case (.choice(let opts), .string(let s)): return opts.contains(s)
        case (.macOrNull, .null): return true
        case (.macOrNull, .string(let s)): return Self.isMac(s.uppercased())
        case (.number(let r, _), .number(let d)): return d.isFinite && r.contains(d)
        default: return false
        }
    }

    static func isMac(_ s: String) -> Bool {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 6 && parts.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isHexDigit) }
    }
}

/// Mapování frekvence na posuvník s logaritmickou škálou.
enum LogScale {
    static func position(of value: Double, in range: ClosedRange<Double>) -> Double {
        let v = min(max(value, range.lowerBound), range.upperBound)
        return log(v / range.lowerBound) / log(range.upperBound / range.lowerBound)
    }

    static func value(at position: Double, in range: ClosedRange<Double>) -> Double {
        let p = min(max(position, 0), 1)
        return range.lowerBound * pow(range.upperBound / range.lowerBound, p)
    }
}
