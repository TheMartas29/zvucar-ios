import Foundation
import Combine
import os

/// Stav Pi (status event chodí každých 10 s). Samostatný ObservableObject, aby status
/// nepřekresloval ovládání; sleduje ho jen obrazovka víc.
final class DeviceInfo: ObservableObject {
    @Published fileprivate(set) var status = DeviceStatus()
}

/// Stav appky a komunikace s Pi. Vše běží na hlavním vlákně; zpráva z transportu na jiném vlákně
/// se dekóduje tam a na main jde až hotový výsledek.
///
/// Plynulost na iPhonu SE: UI nikdy nečeká na Pi. `set` mění stav hned (optimisticky), odesílání je
/// throttlované (posílá se vždy poslední hodnota). Při tažení posuvníku (`drag`) se stav vůbec
/// nepublikuje (posuvník drží vlastní lokální hodnotu), ozvěny "changed" taženého parametru se
/// ignorují a stav se zapíše jednou na konci (`endDrag`). Stav se publikuje jen při skutečné změně.
final class DSPStore: ObservableObject {
    @Published private(set) var link: LinkStatus = .scanning
    @Published private(set) var state: DSPState?
    let deviceInfo = DeviceInfo()
    var device: DeviceStatus { deviceInfo.status }
    @Published private(set) var lastError: String?
    @Published private(set) var testToneChannel: String?
    @Published private(set) var demo: Bool

    private var transport: DSPTransport
    private let throttler: Throttler
    private let scheduler: Scheduler
    private var nextId = 1
    private var lastSent: [String: JSONValue] = [:]
    private var pending: [Int: (Incoming) -> Void] = [:]
    private var localEdits: [String: TimeInterval] = [:]
    /// Právě tažené parametry a jejich živá hodnota (nepublikuje se).
    private var liveValues: [String: JSONValue] = [:]
    private var dragCommit: [String: DispatchWorkItem] = [:]
    static let log = OSLog(subsystem: "com.example.zvukar", category: .pointsOfInterest)
    /// Jak dlouho po vlastní změně ignorovat ozvěnu "changed" stejné cesty (slider by jinak skákal).
    let echoWindow: TimeInterval = 1.0
    private static let demoKey = "zvukar.demo"

    init(transport: DSPTransport? = nil, scheduler: Scheduler = MainScheduler(), demo: Bool? = nil) {
        #if targetEnvironment(simulator)
        let defaultDemo = true
        #else
        let defaultDemo = UserDefaults.standard.bool(forKey: Self.demoKey)
        #endif
        var isDemo = demo ?? defaultDemo
        let env = ProcessInfo.processInfo.environment
        if demo == nil, env["ZVUKAR_MOCK"] == "1" { isDemo = true }
        #if DEBUG
        if demo == nil, transport == nil, env["ZVUKAR_TCP"] != nil { isDemo = false }
        #endif
        self.demo = isDemo
        self.scheduler = scheduler
        self.throttler = Throttler(scheduler: scheduler)
        self.transport = transport ?? Self.makeTransport(demo: isDemo)
        wire()
    }

    static func makeTransport(demo: Bool) -> DSPTransport {
        #if DEBUG
        // ladění z Macu proti skutečnému Pi: ZVUKAR_TCP=1 nebo host:port (výchozí 127.0.0.1:7878)
        if !demo, let spec = ProcessInfo.processInfo.environment["ZVUKAR_TCP"] { return TCPTransport(spec: spec) }
        #endif
        return demo ? MockTransport() : BLETransport()
    }

    #if DEBUG
    /// Simulace výpadku spojení (demo a TCP), pro UI testy.
    func simulateDrop() {
        if let m = transport as? MockTransport { m.simulateDrop() }
        if let t = transport as? TCPTransport { t.simulateDrop() }
    }
    #endif

    private func wire() {
        transport.onStatus = { [weak self] s in self?.linkChanged(s) }
        transport.onMessage = { [weak self] d in self?.receive(d) }
        // transport, který umí dekódovat na své frontě, posílá na main hotové Incoming
        if let d = transport as? DecodingTransport { d.onIncoming = { [weak self] m in self?.handle(m) } }
    }

    func start() { transport.start() }

    func setDemo(_ on: Bool) {
        guard on != demo else { return }
        UserDefaults.standard.set(on, forKey: Self.demoKey)
        transport.stop()
        transport.onStatus = nil
        transport.onMessage = nil
        (transport as? DecodingTransport)?.onIncoming = nil
        demo = on
        state = nil
        deviceInfo.status = DeviceStatus()
        pending.removeAll()
        throttler.cancelAll()
        transport = Self.makeTransport(demo: on)
        link = on ? .demo : .scanning
        wire()
        transport.start()
    }

    // MARK: příchozí

    private func linkChanged(_ s: LinkStatus) {
        let was = link
        link = s
        if s.isUsable && !was.isUsable { Haptics.success() }
        if s.isUsable {
            refresh()
        } else {
            pending.removeAll()
            throttler.cancelAll()
            testToneChannel = nil
        }
    }

    /// Smí se volat z libovolného vlákna. Mimo main se dekóduje na místě a na main jde hotová zpráva.
    func receive(_ data: Data) {
        if Thread.isMainThread {
            handle(Self.decode(data))
        } else {
            let msg = Self.decode(data)
            DispatchQueue.main.async { [weak self] in self?.handle(msg) }
        }
    }

    private static func decode(_ data: Data) -> Incoming? {
        os_signpost(.begin, log: log, name: "decode")
        defer { os_signpost(.end, log: log, name: "decode") }
        return try? Incoming.decode(data)
    }

    private func handle(_ decoded: Incoming?) {
        guard let msg = decoded else {
            showError("nečitelná zpráva z pi")
            return
        }
        if let ev = msg.event {
            switch ev {
            case "changed":
                applyChanged(msg)
            case "status":
                let d = device
                let n = DeviceStatus(cards: msg.cards ?? d.cards, btAudio: msg.btAudio,
                                     cpuTemp: msg.cpuTemp ?? d.cpuTemp, throttled: msg.throttled ?? d.throttled)
                if n != d { deviceInfo.status = n }
            default:
                break
            }
            return
        }
        if let s = msg.state { replaceState(s) }
        if let id = msg.id, let cb = pending.removeValue(forKey: id) { cb(msg) }
        if msg.ok == false { showError(msg.error ?? "pi odmítlo příkaz") }
    }

    /// Celý stav z Pi: publikovat jen při skutečné změně a nepřepsat právě tažené hodnoty.
    private func replaceState(_ incoming: DSPState) {
        var s = incoming
        for (path, v) in liveValues { s.apply(path: path, value: v) }
        if s != state { state = s }
    }

    private func applyChanged(_ msg: Incoming) {
        guard let path = msg.path else { return }
        if path.isEmpty {
            // preset_load, reset_defaults: celý stav
            if let s = msg.fullState { replaceState(s) } else { refresh() }
            return
        }
        guard var s = state else { return }
        switch path {
        case "presets":
            if let l = msg.stringList { s.presets = l; state = s } else { refresh() }
        case "global.eq10":
            if let l = msg.numberList, l.count == 10 { s.global.eq10 = l; state = s } else { refresh() }
        case "builtin_presets":
            refresh()
        case "active_preset":
            switch msg.value {
            case .string(let n)?: s.activePreset = n
            case .null?, nil: s.activePreset = nil
            default: break
            }
            state = s
        default:
            if liveValues[path] != nil { return }
            if let t = localEdits[path], scheduler.now - t < echoWindow { return }
            if throttler.hasPending(path) { return }
            if let v = msg.value, s.apply(path: path, value: v) { state = s } else { refresh() }
        }
    }

    private func showError(_ text: String) {
        Haptics.warning()
        lastError = text
        scheduler.after(4) { [weak self] in
            if self?.lastError == text { self?.lastError = nil }
        }
    }

    // MARK: odchozí

    @discardableResult
    func request(_ cmd: String, _ params: [String: Any] = [:], completion: ((Incoming) -> Void)? = nil) -> Int {
        let id = nextId
        nextId += 1
        var obj: [String: Any] = ["id": id, "cmd": cmd]
        params.forEach { obj[$0] = $1 }
        guard link.isUsable, let data = try? JSONSerialization.data(withJSONObject: obj) else { return id }
        if let c = completion { pending[id] = c }
        if cmd == "set", let p = params["path"] as? String, let v = params["value"] {
            lastSent[p] = (v as? Bool).map { JSONValue.bool($0) } ?? (v as? Double).map { JSONValue.number($0) }
        }
        transport.send(data)
        return id
    }

    func refresh() { request("get_state") }

    /// Pro pull to refresh: počká na odpověď (max 3 s).
    func refreshAsync() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                var done = false
                let finish = { if !done { done = true; cont.resume() } }
                guard self.link.isUsable else { finish(); return }
                self.request("get_state") { _ in finish() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish() }
            }
        }
    }

    /// Změna parametru: oříznout do rozsahu, hned ukázat (optimisticky) a poslat throttlovaně.
    func set(_ path: String, _ raw: JSONValue) {
        setMany([(path, raw)])
    }

    /// Víc změn naráz: jedna publikace stavu, každá cesta se odešle throttlovaně.
    func setMany(_ changes: [(String, JSONValue)]) {
        os_signpost(.begin, log: Self.log, name: "set")
        defer { os_signpost(.end, log: Self.log, name: "set") }
        guard var s = state else { return }
        var send: [String] = []
        for (path, raw) in changes {
            guard let spec = ParamSpec.spec(for: path), let value = spec.normalize(raw) else { continue }
            liveValues[path] = nil
            if s.value(at: path) == value && !throttler.hasPending(path) { continue }
            s.apply(path: path, value: value)
            send.append(path)
        }
        guard !send.isEmpty else { return }
        if send.contains(where: Self.clearsPreset) { s.activePreset = nil }
        if s != state { state = s }
        send.forEach(scheduleSend)
    }

    /// Hlasitost a mute aktivní profil nemění (stejně jako Pi).
    /// Nastavení zařízení (znělky, prioritní telefon) ho nemění také.
    private static func clearsPreset(_ path: String) -> Bool {
        path != "global.volume_db" && path != "global.mute" && !DSPState.isDeviceSetting(path)
    }

    private func scheduleSend(_ path: String) {
        localEdits[path] = scheduler.now
        throttler.submit(path) { [weak self] in
            guard let self = self else { return }
            self.localEdits[path] = self.scheduler.now
            // posílá se aktuální hodnota (poslední): živá při tažení, jinak ze stavu
            guard let current = self.liveValues[path] ?? self.state?.value(at: path) else { return }
            self.request("set", ["path": path, "value": current.any]) { [weak self] r in
                if r.ok == false { self?.refresh() }
            }
        }
    }

    // MARK: tažení posuvníků (bez publikace stavu)

    /// Průběžná hodnota při tažení: jen odeslat (throttle, poslední hodnota), stav nepublikovat.
    /// Když nepřijde endDrag (např. tažení v pohledu na auto), zapíše se stav sám 0,4 s po poslední změně.
    func drag(_ path: String, _ raw: JSONValue) {
        guard let spec = ParamSpec.spec(for: path), let value = spec.normalize(raw), state != nil else { return }
        if (liveValues[path] ?? state?.value(at: path)) == value { return }
        liveValues[path] = value
        scheduleSend(path)
        dragCommit[path]?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.endDrag(path) }
        dragCommit[path] = item
        scheduler.after(0.4) { [weak item] in
            guard let item = item, !item.isCancelled else { return }
            item.perform()
        }
    }

    func drag(_ path: String, _ d: Double) { drag(path, .number(d)) }

    /// Konec tažení: jednou zapsat do stavu (jedna publikace). Odeslání poslední hodnoty zajistí throttle.
    func endDrag(_ path: String) {
        dragCommit.removeValue(forKey: path)?.cancel()
        guard let v = liveValues.removeValue(forKey: path), var s = state else { return }
        localEdits[path] = scheduler.now
        if s.value(at: path) != v {
            s.apply(path: path, value: v)
            if Self.clearsPreset(path) { s.activePreset = nil }
            state = s
        }
        if !throttler.hasPending(path), let last = lastSent[path], last == v { return }
        scheduleSend(path)
    }

    func isDragging(_ path: String) -> Bool { liveValues[path] != nil }
    func liveDouble(_ path: String) -> Double { liveValues[path]?.double ?? double(path) }

    func set(_ path: String, _ d: Double) { set(path, .number(d)) }
    func set(_ path: String, _ b: Bool) { set(path, .bool(b)) }

    func double(_ path: String) -> Double { state?.value(at: path)?.double ?? 0 }
    func bool(_ path: String) -> Bool { state?.value(at: path)?.bool ?? false }

    /// Naposledy načtený vestavěný profil (pro "zpět na profil" v ekvalizéru).
    @Published private(set) var lastBuiltin: String?

    /// Poslechová pozice: nastaví úrovně a zpoždění kanálů z profilu vsichni/ridic, EQ nechá.
    func setPosition(_ id: String) {
        guard let p = Profiles.profile(id), let s = state else { return }
        Haptics.selection()
        var changes: [(String, JSONValue)] = []
        for ch in s.channels where ch.isAvailable {
            guard let c = p.channels?[ch.id] else { continue }
            changes.append(("channels.\(ch.id).gain_db", .number(c.gainDb)))
            changes.append(("channels.\(ch.id).delay_ms", .number(c.delayMs)))
        }
        setMany(changes)
    }

    /// Která poslechová pozice odpovídá aktuálním zpožděním a úrovním (nil = vlastní).
    var currentPosition: String? {
        guard let s = state else { return nil }
        return Profiles.positionIds.first { id in
            guard let p = Profiles.profile(id) else { return false }
            return s.channels.filter(\.isAvailable).allSatisfy { ch in
                guard let c = p.channels?[ch.id] else { return true }
                return abs(c.delayMs - ch.delayMs) < 0.06 && abs(c.gainDb - ch.gainDb) < 0.26
            }
        }
    }

    /// Zesílení před EQ proti přebuzení: minus největší kladné pásmo (jako na Pi).
    var preampDb: Double {
        -(state?.global.eq10?.max().map { max($0, 0) } ?? 0)
    }

    func loadPreset(_ name: String) {
        if state?.isBuiltin(name) == true {
            lastBuiltin = name
            // okamžitě ukázat profil (stejný výpočet jako Pi), celý stav od Pi pak jen doladí rozdíly
            if var s = state, let p = Profiles.profile(name) {
                s.applyBuiltin(p)
                if s != state { state = s }
            }
        } else if state?.presets.contains(name) == true, var s = state {
            s.activePreset = name
            state = s
        }
        request("preset_load", ["name": name])
    }

    func savePreset(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if state?.isBuiltin(n) == true || state?.builtinPresets?.contains(where: { $0.name == n }) == true {
            showError("tak se jmenuje vestavěný profil, zvol jiný název")
            return
        }
        request("preset_save", ["name": n])
    }

    func deletePreset(_ name: String) {
        request("preset_delete", ["name": name])
    }

    /// Znělky Pi (start, připojení a odpojení telefonu).
    func setChimes(_ on: Bool) {
        Haptics.selection()
        set("options.chimes", .bool(on))
    }

    /// Zrušit prioritní telefon: prioritní bude první, který se připojí.
    func clearPriorityDevice() {
        set("bt.priority_device", .null)
    }

    func setOutput(channel: String, to output: String) {
        set("channels.\(channel).output", .string(output))
    }

    /// Pošle zpoždění z pomocníka časového sladění (ms podle kanálu).
    func applyDelays(_ delays: [String: Double]) {
        setMany(delays.sorted(by: { $0.key < $1.key }).map { ("channels.\($0.key).delay_ms", .number($0.value)) })
    }

    /// Ztlumit nebo zapnout jeden repro (klepnutí v pohledu na auto).
    func toggleSpeaker(_ id: String) {
        guard let ch = state?.channels.first(where: { $0.id == id }), ch.isAvailable else { return }
        Haptics.selection()
        set("channels.\(id).mute", !ch.mute)
    }

    /// Vrátí EQ na křivku naposledy načteného vestavěného profilu, jinak na nulu.
    func resetEQToProfile() {
        guard let eq = state?.global.eq10 else { return }
        let target = lastBuiltin.flatMap { Profiles.profile($0)?.eq10 } ?? Array(repeating: 0, count: 10)
        setMany(eq.indices.filter { $0 < target.count && eq[$0] != target[$0] }.map { ("global.eq10.\($0)", .number(target[$0])) })
    }

    func resetEQ() {
        guard let eq = state?.global.eq10 else { return }
        setMany(eq.indices.filter { eq[$0] != 0 }.map { ("global.eq10.\($0)", .number(0)) })
    }

    func resetMapping() {
        guard var s = state else { return }
        for i in s.channels.indices where s.channels[i].output != nil {
            s.channels[i].output = DSPState.defaultOutputs[s.channels[i].id]
        }
        state = s
        request("reset_mapping")
    }

    func resetDefaults() {
        request("reset_defaults")
    }

    func testTone(channel: String?, kind: String = "pink", freq: Double = 1000) {
        var p: [String: Any] = ["channel": channel as Any? ?? NSNull(), "kind": kind]
        if kind == "sine" { p["freq"] = freq.rounded() }
        request("test_tone", p) { [weak self] r in
            if r.ok == true { self?.testToneChannel = channel }
        }
        if channel != nil {
            // Pi tón samo vypne po 30 s
            scheduler.after(30) { [weak self] in
                if self?.testToneChannel == channel { self?.testToneChannel = nil }
            }
        }
    }
}
