import Foundation

enum JSONValue: Codable, Equatable {
    case number(Double)
    case bool(Bool)
    case string(String)
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else { self = .string(try c.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .string(let s): try c.encode(s)
        case .null: try c.encodeNil()
        }
    }

    var double: Double? { if case .number(let d) = self { return d }; return nil }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }

    var any: Any {
        switch self {
        case .number(let d): return d
        case .bool(let b): return b
        case .string(let s): return s
        case .null: return NSNull()
        }
    }
}

struct GlobalParams: Codable, Equatable {
    var volumeDb: Double
    var mute: Bool
    var balance: Double
    var fader: Double
    var subDb: Double
    var bassDb: Double
    var trebleDb: Double
    /// 10pásmový grafický EQ (31 Hz až 16 kHz). Starší Pi pole neposílá.
    var eq10: [Double]?
    var loudness: Bool?

    enum CodingKeys: String, CodingKey {
        case volumeDb = "volume_db", mute, balance, fader
        case subDb = "sub_db", bassDb = "bass_db", trebleDb = "treble_db", eq10, loudness
    }

    static let eqBands: [Double] = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let eqLabels = ["31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
}

struct BuiltinPreset: Codable, Equatable, Identifiable {
    var id: String
    var name: String

    /// Název k zobrazení: jméno z Pi, a když je jen kopií id bez diakritiky, hezký český název.
    var displayName: String { Self.prettyName(id: id, name: name) }

    static let pretty = ["bose": "bose", "neutralni": "neutrální", "basy": "basy", "hlas": "hlas",
                         "ridic": "řidič", "vsichni": "všichni"]

    static func prettyName(id: String, name: String?) -> String {
        if let n = name, !n.isEmpty, n != id { return n }
        return pretty[id] ?? name ?? id
    }
}

struct Filter: Codable, Equatable {
    var on: Bool
    var freq: Double
}

struct PEQBand: Codable, Equatable {
    var freq: Double
    var gainDb: Double
    var q: Double

    enum CodingKeys: String, CodingKey { case freq, gainDb = "gain_db", q }
}

struct ChannelParams: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var gainDb: Double
    var mute: Bool
    var invert: Bool
    var delayMs: Double
    var hpf: Filter
    var lpf: Filter
    var peq: [PEQBand]
    /// Výstup zvukovky ("FL".."SR", u sub_center "small"). Starší Pi pole neposílá.
    var output: String?
    /// Je repro zapojené a hraje (sub_center zatím ne). Starší Pi pole neposílá = bráno jako ano.
    var available: Bool?

    var isAvailable: Bool { available ?? true }

    enum CodingKeys: String, CodingKey {
        case id, name, gainDb = "gain_db", mute, invert, delayMs = "delay_ms", hpf, lpf, peq, output, available
    }
}

/// Nastavení zařízení mimo zvuk (`options`). Starší Pi pole neposílá.
struct DeviceOptions: Codable, Equatable {
    /// Znělky při startu, připojení a odpojení telefonu.
    var chimes: Bool?
}

/// Bluetooth nastavení (`bt`). Starší Pi pole neposílá.
struct BTSettings: Codable, Equatable {
    /// MAC prioritního telefonu, nil = prioritní bude první připojený.
    var priorityDevice: String?

    enum CodingKeys: String, CodingKey { case priorityDevice = "priority_device" }
}

/// Výstupy StarTech/AXAGON 7.1 a jejich popisky podle jacků.
enum CardOutput {
    static let all = ["FL", "FR", "SL", "SR", "FC", "LFE", "RL", "RR"]

    static func label(_ o: String) -> String {
        switch o {
        case "FL": return "front l"
        case "FR": return "front r"
        case "SL": return "side l"
        case "SR": return "side r"
        case "FC": return "c/sub bílý (c)"
        case "LFE": return "c/sub červený (sub)"
        case "RL": return "rear l"
        case "RR": return "rear r"
        case "small": return "malá zvukovka"
        default: return o.lowercased()
        }
    }
}

struct DSPState: Codable, Equatable {
    var v: Int
    var seq: Int
    var global: GlobalParams
    var channels: [ChannelParams]
    var presets: [String]
    var activePreset: String?
    /// Vestavěné profily (jen pro čtení). Starší Pi pole neposílá.
    var builtinPresets: [BuiltinPreset]?
    /// Nastavení zařízení (znělky). Starší Pi pole neposílá.
    var options: DeviceOptions? = nil
    /// Bluetooth (prioritní telefon). Starší Pi pole neposílá.
    var bt: BTSettings? = nil

    enum CodingKeys: String, CodingKey {
        case v, seq, global, channels, presets, activePreset = "active_preset", builtinPresets = "builtin_presets"
        case options, bt
    }

    /// Pi umí znělky (novější protokol).
    var hasChimes: Bool { options?.chimes != nil }
    /// Pi umí prioritní telefon (novější protokol).
    var hasPriorityDevice: Bool { bt != nil }

    /// Vestavěný profil jako na Pi: EQ, loudness, tón a kanály; hlasitost a zapojení zůstávají.
    mutating func applyBuiltin(_ p: ProfileFile.Profile) {
        if global.eq10 != nil { global.eq10 = p.eq10 }
        if global.loudness != nil { global.loudness = p.loudness }
        if let g = p.global {
            global.balance = g.balance; global.fader = g.fader
            global.subDb = g.subDb; global.bassDb = g.bassDb; global.trebleDb = g.trebleDb
        }
        for i in channels.indices {
            guard let c = p.channels?[channels[i].id] else { continue }
            channels[i].gainDb = c.gainDb
            channels[i].delayMs = c.delayMs
            if let h = c.hpf { channels[i].hpf = h }
            if let l = c.lpf { channels[i].lpf = l }
            if let m = c.mute { channels[i].mute = m }
        }
        activePreset = p.id
    }

    var hasEQ: Bool { global.eq10?.count == 10 }
    var hasLoudness: Bool { global.loudness != nil }
    func isBuiltin(_ name: String) -> Bool { builtinPresets?.contains { $0.id == name } ?? false }

    static let channelIds = ["dash_l", "dash_r", "front_door_l", "front_door_r",
                             "rear_door_l", "rear_door_r", "pillar_l", "pillar_r", "sub_center"]
    static let channelNames = ["palubka l", "palubka p", "přední dveře l", "přední dveře p",
                               "zadní dveře l", "zadní dveře p", "d sloupek l", "d sloupek p", "sub a centr"]

    /// Výchozí bezpečný stav (stejný jako výchozí na Pi; používá ho demo režim).
    static let defaultOutputs = ["dash_l": "FL", "dash_r": "FR", "front_door_l": "SL", "front_door_r": "SR",
                                 "rear_door_l": "FC", "rear_door_r": "LFE", "pillar_l": "RL", "pillar_r": "RR", "sub_center": "small"]

    /// Pi posílá přiřazení výstupů (novější protokol).
    var hasMapping: Bool { channels.contains { $0.output != nil } }

    static func defaults() -> DSPState {
        let peq = [PEQBand(freq: 100, gainDb: 0, q: 1), PEQBand(freq: 1000, gainDb: 0, q: 1), PEQBand(freq: 8000, gainDb: 0, q: 1)]
        let chans = zip(channelIds, channelNames).map { id, name -> ChannelParams in
            let sub = id == "sub_center"
            return ChannelParams(id: id, name: name, gainDb: -6, mute: false, invert: false, delayMs: 0,
                                 hpf: Filter(on: !sub, freq: sub ? 20 : 80),
                                 lpf: Filter(on: sub, freq: sub ? 120 : 20000),
                                 peq: peq, output: defaultOutputs[id], available: !sub)
        }
        return DSPState(v: 1, seq: 0,
                        global: GlobalParams(volumeDb: -30, mute: false, balance: 0, fader: 0, subDb: 0, bassDb: 0, trebleDb: 0,
                                             eq10: Array(repeating: 0, count: 10), loudness: false),
                        channels: chans, presets: [], activePreset: nil,
                        builtinPresets: Profiles.builtinPresets,
                        options: DeviceOptions(chimes: true), bt: BTSettings(priorityDevice: nil))
    }

    /// Nastavení zařízení (`options.*`, `bt.*`) nejsou zvuk: nejsou v profilech a nemění aktivní profil.
    static func isDeviceSetting(_ path: String) -> Bool {
        path.hasPrefix("options.") || path.hasPrefix("bt.")
    }

    // MARK: cesty "global.x", "channels.<chid>.x", "channels.<chid>.hpf.on", "channels.<chid>.peq.<i>.q"

    func value(at path: String) -> JSONValue? {
        let p = path.split(separator: ".").map(String.init)
        if p.count == 2, p[0] == "global" {
            let g = global
            switch p[1] {
            case "volume_db": return .number(g.volumeDb)
            case "mute": return .bool(g.mute)
            case "balance": return .number(g.balance)
            case "fader": return .number(g.fader)
            case "sub_db": return .number(g.subDb)
            case "bass_db": return .number(g.bassDb)
            case "treble_db": return .number(g.trebleDb)
            case "loudness": return g.loudness.map { .bool($0) }
            default: return nil
            }
        }
        if p.count == 3, p[0] == "global", p[1] == "eq10", let i = Int(p[2]), let eq = global.eq10, eq.indices.contains(i) {
            return .number(eq[i])
        }
        if path == "options.chimes" { return options?.chimes.map { .bool($0) } }
        if path == "bt.priority_device" {
            guard let b = bt else { return nil }
            return b.priorityDevice.map { .string($0) } ?? .null
        }
        guard p.count >= 3, p[0] == "channels", let ch = channels.first(where: { $0.id == p[1] }) else { return nil }
        switch p.count {
        case 3:
            switch p[2] {
            case "gain_db": return .number(ch.gainDb)
            case "mute": return .bool(ch.mute)
            case "invert": return .bool(ch.invert)
            case "delay_ms": return .number(ch.delayMs)
            case "output": return ch.output.map { .string($0) }
            case "available": return ch.available.map { .bool($0) }
            default: return nil
            }
        case 4 where p[2] == "hpf" || p[2] == "lpf":
            let f = p[2] == "hpf" ? ch.hpf : ch.lpf
            switch p[3] {
            case "on": return .bool(f.on)
            case "freq": return .number(f.freq)
            default: return nil
            }
        case 5 where p[2] == "peq":
            guard let i = Int(p[3]), ch.peq.indices.contains(i) else { return nil }
            let b = ch.peq[i]
            switch p[4] {
            case "freq": return .number(b.freq)
            case "gain_db": return .number(b.gainDb)
            case "q": return .number(b.q)
            default: return nil
            }
        default: return nil
        }
    }

    /// Nastaví hodnotu na cestě. Vrací false, když cesta nebo typ hodnoty nesedí.
    @discardableResult
    mutating func apply(path: String, value: JSONValue) -> Bool {
        let p = path.split(separator: ".").map(String.init)
        if p.count == 2, p[0] == "global" {
            switch (p[1], value) {
            case ("volume_db", .number(let d)): global.volumeDb = d
            case ("mute", .bool(let b)): global.mute = b
            case ("balance", .number(let d)): global.balance = d
            case ("fader", .number(let d)): global.fader = d
            case ("sub_db", .number(let d)): global.subDb = d
            case ("bass_db", .number(let d)): global.bassDb = d
            case ("treble_db", .number(let d)): global.trebleDb = d
            case ("loudness", .bool(let b)): global.loudness = b
            default: return false
            }
            return true
        }
        if p.count == 3, p[0] == "global", p[1] == "eq10" {
            guard let i = Int(p[2]), case .number(let d) = value, var eq = global.eq10, eq.indices.contains(i) else { return false }
            eq[i] = d
            global.eq10 = eq
            return true
        }
        if path == "options.chimes" {
            guard case .bool(let b) = value, options != nil else { return false }
            options?.chimes = b
            return true
        }
        if path == "bt.priority_device" {
            guard bt != nil else { return false }
            switch value {
            case .string(let m): bt?.priorityDevice = m
            case .null: bt?.priorityDevice = nil
            default: return false
            }
            return true
        }
        guard p.count >= 3, p[0] == "channels", let ci = channels.firstIndex(where: { $0.id == p[1] }) else { return false }
        switch p.count {
        case 3:
            switch (p[2], value) {
            case ("gain_db", .number(let d)): channels[ci].gainDb = d
            case ("mute", .bool(let b)): channels[ci].mute = b
            case ("invert", .bool(let b)): channels[ci].invert = b
            case ("delay_ms", .number(let d)): channels[ci].delayMs = d
            case ("available", .bool(let b)): channels[ci].available = b
            case ("output", .string(let o)):
                // prohození: kanál, který výstup měl, dostane starý výstup tohoto kanálu
                let old = channels[ci].output
                if let other = channels.firstIndex(where: { $0.output == o }), other != ci { channels[other].output = old }
                channels[ci].output = o
            default: return false
            }
        case 4 where p[2] == "hpf" || p[2] == "lpf":
            var f = p[2] == "hpf" ? channels[ci].hpf : channels[ci].lpf
            switch (p[3], value) {
            case ("on", .bool(let b)): f.on = b
            case ("freq", .number(let d)): f.freq = d
            default: return false
            }
            if p[2] == "hpf" { channels[ci].hpf = f } else { channels[ci].lpf = f }
        case 5 where p[2] == "peq":
            guard let i = Int(p[3]), channels[ci].peq.indices.contains(i) else { return false }
            switch (p[4], value) {
            case ("freq", .number(let d)): channels[ci].peq[i].freq = d
            case ("gain_db", .number(let d)): channels[ci].peq[i].gainDb = d
            case ("q", .number(let d)): channels[ci].peq[i].q = d
            default: return false
            }
        default: return false
        }
        return true
    }
}

struct Cards: Codable, Equatable {
    var startech: Bool
    var small: Bool
}

struct DeviceStatus: Equatable {
    var cards: Cards?
    var btAudio: String?
    var cpuTemp: Double?
    var throttled: Bool?
}

/// Libovolná zpráva z Pi (odpověď na příkaz nebo event).
struct Incoming: Decodable {
    var id: Int?
    var ok: Bool?
    var error: String?
    var state: DSPState?
    var event: String?
    var path: String?
    var value: JSONValue?
    var cards: Cards?
    var btAudio: String?
    var cpuTemp: Double?
    var throttled: Bool?

    /// U eventu "changed" s prázdnou cestou je ve value celý stav.
    var fullState: DSPState?
    /// U eventu "changed" s cestou "presets" je ve value seznam názvů.
    var stringList: [String]?
    /// Pole čísel (např. celé "global.eq10").
    var numberList: [Double]?

    enum CodingKeys: String, CodingKey {
        case id, ok, error, state, event, path, value, cards
        case btAudio = "bt_audio", cpuTemp = "cpu_temp", throttled
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        state = try c.decodeIfPresent(DSPState.self, forKey: .state)
        event = try c.decodeIfPresent(String.self, forKey: .event)
        path = try c.decodeIfPresent(String.self, forKey: .path)
        cards = try c.decodeIfPresent(Cards.self, forKey: .cards)
        btAudio = try c.decodeIfPresent(String.self, forKey: .btAudio)
        cpuTemp = try c.decodeIfPresent(Double.self, forKey: .cpuTemp)
        throttled = try c.decodeIfPresent(Bool.self, forKey: .throttled)
        if c.contains(.value) {
            if let s = try? c.decode(DSPState.self, forKey: .value) { fullState = s }
            else if let l = try? c.decode([String].self, forKey: .value) { stringList = l }
            else if let l = try? c.decode([Double].self, forKey: .value) { numberList = l }
            else { value = try? c.decode(JSONValue.self, forKey: .value) }
        }
    }

    static func decode(_ data: Data) throws -> Incoming {
        try JSONDecoder().decode(Incoming.self, from: data)
    }
}
