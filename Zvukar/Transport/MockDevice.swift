import Foundation

/// Falešné Pi v paměti, implementuje protokol (pro demo režim a testy).
final class MockDevice {
    private(set) var state = DSPState.defaults()
    private var presets: [String: DSPState] = [:]
    private(set) var testTone: String?

    /// Zpracuje jednu zprávu od klienta, vrátí zprávy pro klienta (odpověď + případné eventy).
    func handle(_ data: Data) -> [Data] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [Self.encode(["ok": false, "error": "neplatný json"])]
        }
        let id = obj["id"] as? Int ?? 0
        func ok(_ extra: [String: Any] = [:]) -> Data {
            var d: [String: Any] = ["id": id, "ok": true]
            extra.forEach { d[$0] = $1 }
            return Self.encode(d)
        }
        func fail(_ e: String) -> [Data] { [Self.encode(["id": id, "ok": false, "error": e])] }

        switch obj["cmd"] as? String {
        case "get_state":
            guard let s = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) else { return fail("stav") }
            return [ok(["state": s])]
        case "set":
            guard let path = obj["path"] as? String, let spec = ParamSpec.spec(for: path) else { return fail("neznámá cesta") }
            let value: JSONValue
            if let s = obj["value"] as? String { value = .string(s) }
            else if let b = obj["value"] as? Bool, CFGetTypeID(obj["value"] as CFTypeRef) == CFBooleanGetTypeID() { value = .bool(b) }
            else if let n = obj["value"] as? NSNumber { value = .number(n.doubleValue) }
            else if obj["value"] is NSNull { value = .null }
            else { return fail("neplatná hodnota") }
            guard spec.contains(value), let norm = spec.normalize(value) else { return fail("mimo rozsah") }
            if DSPState.isDeviceSetting(path) {
                // nastavení zařízení: bez vlivu na profil, starší Pi je nezná
                guard state.value(at: path) != nil else { return fail("neznámá cesta") }
                guard state.value(at: path) != norm else { return [ok()] }
                state.apply(path: path, value: norm)
                state.seq += 1
                return [ok(), changed(path, norm.any)]
            }
            state.apply(path: path, value: value)
            state.seq += 1
            if path.hasSuffix(".output") {
                // prohození mění dva kanály: Pi posílá celý stav
                return [ok(), fullState()]
            }
            var out = [ok(), changed(path, value.any)]
            if state.activePreset != nil, path != "global.volume_db", path != "global.mute" {
                state.activePreset = nil
                out.append(changed("active_preset", NSNull()))
            }
            return out
        case "preset_save":
            guard let name = obj["name"] as? String, !name.isEmpty else { return fail("chybí název") }
            if state.isBuiltin(name) { return fail("vestavěný profil nejde přepsat") }
            presets[name] = state
            if !state.presets.contains(name) { state.presets.append(name) }
            state.activePreset = name
            state.seq += 1
            return [ok(), changed("presets", state.presets), changed("active_preset", name)]
        case "preset_load":
            if let name = obj["name"] as? String, state.isBuiltin(name), let p = Profiles.profile(name) {
                state.applyBuiltin(p)
                state.activePreset = name
                state.seq += 1
                return [ok(), fullState()]
            }
            guard let name = obj["name"] as? String, let p = presets[name] else { return fail("preset neexistuje") }
            let names = state.presets
            state = p
            state.presets = names
            state.activePreset = name
            state.seq += 1
            return [ok(), fullState()]
        case "preset_delete":
            if let name = obj["name"] as? String, state.isBuiltin(name) { return fail("vestavěný profil nejde smazat") }
            guard let name = obj["name"] as? String, presets.removeValue(forKey: name) != nil else { return fail("preset neexistuje") }
            state.presets.removeAll { $0 == name }
            if state.activePreset == name { state.activePreset = nil }
            state.seq += 1
            return [ok(), changed("presets", state.presets), changed("active_preset", state.activePreset as Any? ?? NSNull())]
        case "reset_mapping":
            for i in state.channels.indices { state.channels[i].output = DSPState.defaultOutputs[state.channels[i].id] }
            state.seq += 1
            return [ok(), fullState()]
        case "reset_defaults":
            let names = state.presets
            let outputs = state.channels.map(\.output)
            let (options, bt) = (state.options, state.bt)
            state = DSPState.defaults()
            state.presets = names
            // znělky a prioritní telefon nejsou zvuk
            state.options = options
            state.bt = bt
            // zapojení repráků je fyzické, výchozí nastavení ho nemění (na to je reset_mapping)
            for i in state.channels.indices { state.channels[i].output = outputs[i] }
            state.seq += 1
            return [ok(), fullState()]
        case "test_tone":
            if let ch = obj["channel"] as? String {
                guard DSPState.channelIds.contains(ch) else { return fail("neznámý kanál") }
                testTone = ch
            } else {
                testTone = nil
            }
            return [ok()]
        default:
            return fail("neznámý příkaz")
        }
    }

    func statusEvent() -> Data {
        Self.encode(["event": "status", "cards": ["startech": true, "small": false],
                     "bt_audio": "iphone (demo)", "cpu_temp": (Double.random(in: 45...52) * 10).rounded() / 10, "throttled": false])
    }

    private func changed(_ path: String, _ value: Any) -> Data {
        Self.encode(["event": "changed", "path": path, "value": value])
    }

    private func fullState() -> Data {
        let s = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(state))) ?? NSNull()
        return changed("", s)
    }

    static func encode(_ obj: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
    }
}

/// Demo transport: zprávy prochází skutečným rámováním (MTU 23) do MockDevice a zpět.
final class MockTransport: DSPTransport {
    var onMessage: ((Data) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?
    let device = MockDevice()
    private var toDevice = Reassembler()
    private var toClient = Reassembler()
    private var timer: Timer?
    private let maxPacket = 20
    /// Zpoždění odpovědi v sekundách (výchozí jako Pi přes BLE).
    var latency: ClosedRange<Double> = 0.03...0.09
    private var replyAt: TimeInterval = 0

    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            self.onStatus?(.demo)
            self.deliver(self.device.statusEvent())
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.deliver(self.device.statusEvent())
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private var dropped = false

    /// Simulace výpadku: na chvíli "odpojeno", pak znovu připojeno.
    func simulateDrop() {
        dropped = true
        onStatus?(.scanning)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.dropped = false
            self?.onStatus?(.demo)
        }
    }

    func send(_ message: Data) {
        guard !dropped else { return }
        var full: Data?
        for p in Framing.chunk(message, maxPacket: maxPacket) {
            if let m = toDevice.feed(p) { full = m }
        }
        guard let m = full else { return }
        let replies = device.handle(m)
        // latence jako skutečné Pi přes BLE (30 až 90 ms), odpovědi v pořadí
        let delay = Double.random(in: latency)
        replyAt = max(replyAt, ProcessInfo.processInfo.systemUptime) + delay
        DispatchQueue.main.asyncAfter(deadline: .now() + (replyAt - ProcessInfo.processInfo.systemUptime)) { [weak self] in
            replies.forEach { self?.deliver($0) }
        }
    }

    private func deliver(_ message: Data) {
        for p in Framing.chunk(message, maxPacket: maxPacket) {
            if let m = toClient.feed(p) { onMessage?(m) }
        }
    }
}
