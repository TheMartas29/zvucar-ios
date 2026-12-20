import XCTest
@testable import Zvukar

final class SoundFeatureTests: XCTestCase {
    var sched: ManualScheduler!
    var tr: LoopbackTransport!
    var store: DSPStore!

    override func setUp() {
        Haptics.enabled = false
        sched = ManualScheduler()
        tr = LoopbackTransport()
        store = DSPStore(transport: tr, scheduler: sched, demo: false)
        store.start()
    }

    // MARK: model a protokol

    func testOldPiStateHidesNewFeatures() throws {
        let json = """
        {"v":1,"seq":1,"global":{"volume_db":-20,"mute":false,"balance":0,"fader":0,"sub_db":0,"bass_db":0,"treble_db":0},
         "channels":[{"id":"dash_l","name":"palubka l","gain_db":0,"mute":false,"invert":false,"delay_ms":0,
           "hpf":{"on":true,"freq":80},"lpf":{"on":false,"freq":20000},"peq":[]}],
         "presets":[],"active_preset":null}
        """
        let s = try JSONDecoder().decode(DSPState.self, from: Data(json.utf8))
        XCTAssertFalse(s.hasEQ)
        XCTAssertFalse(s.hasLoudness)
        XCTAssertNil(s.builtinPresets)
        XCTAssertTrue(s.channels[0].isAvailable, "chybějící available = repro hraje")
        XCTAssertNil(s.value(at: "global.eq10.0"))
        var m = s
        XCTAssertFalse(m.apply(path: "global.eq10.0", value: .number(3)))
    }

    func testNewStateDecodes() throws {
        let json = """
        {"v":1,"seq":1,"global":{"volume_db":-20,"mute":false,"balance":0,"fader":0,"sub_db":0,"bass_db":0,"treble_db":0,
           "eq10":[1,2,3,4,5,6,7,8,9,10],"loudness":true},
         "channels":[{"id":"sub_center","name":"sub a centr","gain_db":0,"mute":false,"invert":false,"delay_ms":0,
           "hpf":{"on":false,"freq":20},"lpf":{"on":true,"freq":120},"peq":[],"available":false}],
         "presets":["můj"],"active_preset":"bose","builtin_presets":[{"id":"bose","name":"bose"},{"id":"neutral","name":"neutrální"}]}
        """
        let s = try JSONDecoder().decode(DSPState.self, from: Data(json.utf8))
        XCTAssertTrue(s.hasEQ)
        XCTAssertEqual(s.global.eq10?[9], 10)
        XCTAssertEqual(s.global.loudness, true)
        XCTAssertFalse(s.channels[0].isAvailable)
        XCTAssertTrue(s.isBuiltin("bose"))
        XCTAssertFalse(s.isBuiltin("můj"))
        XCTAssertEqual(s.value(at: "global.eq10.4"), .number(5))
        XCTAssertEqual(s.value(at: "channels.sub_center.available"), .bool(false))
    }

    func testSpecs() {
        XCTAssertEqual(ParamSpec.spec(for: "global.eq10.0"), .number(range: -12...12, step: 0.5))
        XCTAssertEqual(ParamSpec.spec(for: "global.eq10.9"), .number(range: -12...12, step: 0.5))
        XCTAssertNil(ParamSpec.spec(for: "global.eq10.10"))
        XCTAssertNil(ParamSpec.spec(for: "global.eq10"))
        XCTAssertEqual(ParamSpec.spec(for: "global.loudness"), .bool)
        XCTAssertEqual(ParamSpec.spec(for: "channels.sub_center.available"), .bool)
        XCTAssertEqual(ParamSpec.spec(for: "global.eq10.3")?.normalize(.number(20)), .number(12))
    }

    func testChangedWholeEQArray() throws {
        tr.push(MockDevice.encode(["event": "changed", "path": "global.eq10", "value": [1, 1, 1, 1, 1, 1, 1, 1, 1, 2]]))
        XCTAssertEqual(store.state?.global.eq10?.last, 2)
    }

    // MARK: store

    func testEQSetSendsPathAndClearsActivePreset() {
        store.loadPreset("bose")
        XCTAssertEqual(store.state?.activePreset, "bose")
        sched.advance(2)
        store.set("global.eq10.2", -3.2)
        XCTAssertEqual(tr.sets.last?["path"] as? String, "global.eq10.2")
        XCTAssertEqual(tr.sets.last?["value"] as? Double, -3)
        XCTAssertEqual(tr.device.state.global.eq10?[2], -3)
        XCTAssertNil(store.state?.activePreset)
    }

    func testBuiltinPresetLoadAppliesCurve() {
        store.set("global.volume_db", -25.0)
        store.loadPreset("basy")
        XCTAssertEqual(store.state?.global.eq10, Profiles.profile("basy")?.eq10)
        XCTAssertEqual(store.lastBuiltin, "basy")
        XCTAssertEqual(store.state?.activePreset, "basy")
        XCTAssertEqual(store.double("global.volume_db"), -25, "profil nemění hlasitost")
    }

    func testBuiltinCannotBeSavedOrDeleted() {
        store.savePreset("bose")
        XCTAssertNotNil(store.lastError)
        XCTAssertFalse(tr.sent.contains { $0["cmd"] as? String == "preset_save" }, "uložení se vůbec nepošle")
        store.savePreset("neutralni")
        XCTAssertFalse(tr.sent.contains { $0["cmd"] as? String == "preset_save" })
        store.deletePreset("bose")
        XCTAssertEqual(store.lastError, "vestavěný profil nejde smazat")
        XCTAssertEqual(store.state?.builtinPresets?.map(\.id), ["bose", "neutralni", "basy", "hlas", "ridic", "vsichni"])
    }

    func testCustomPresetKeepsEQ() {
        store.set("global.eq10.0", 6.0)
        store.savePreset("můj")
        sched.advance(2)
        store.loadPreset("hlas")
        XCTAssertEqual(store.state?.global.eq10?[0], -6)
        store.loadPreset("můj")
        XCTAssertEqual(store.state?.global.eq10?[0], 6)
        XCTAssertEqual(store.state?.activePreset, "můj")
    }

    func testResetEQ() {
        store.set("global.eq10.0", 6.0)
        store.set("global.eq10.5", -3.0)
        sched.advance(2)
        store.resetEQ()
        sched.advance(2)
        XCTAssertEqual(tr.device.state.global.eq10, Array(repeating: 0, count: 10))
    }

    func testLoudnessToggle() {
        store.set("global.loudness", true)
        XCTAssertEqual(tr.device.state.global.loudness, true)
    }

    func testToggleSpeakerRespectsAvailability() {
        store.toggleSpeaker("dash_l")
        XCTAssertEqual(tr.device.state.channels[0].mute, true)
        let before = tr.sent.count
        store.toggleSpeaker("sub_center")
        XCTAssertEqual(tr.sent.count, before, "nezapojený sub se nepřepíná")
    }

    func testCarSpeakersMapping() {
        let sp = CarSection.speakers(store.state)
        XCTAssertEqual(sp.count, 9)
        XCTAssertEqual(sp.first { $0.id == "sub_center" }?.isAvailable, false)
        XCTAssertEqual(sp.first { $0.id == "dash_l" }?.level ?? -1, 24.0 / 36.0, accuracy: 1e-9)
    }

    func testApplyDelays() {
        store.applyDelays(["dash_l": 3.2, "pillar_r": 0])
        XCTAssertEqual(tr.device.state.channels[0].delayMs, 3.2, accuracy: 1e-9)
        XCTAssertEqual(tr.device.state.channels[7].delayMs, 0)
    }

    func testRefreshAsyncCompletes() async {
        await store.refreshAsync()
        XCTAssertNotNil(store.state)
    }

    // MARK: profily z rešerše, poslechová pozice, předzesílení

    func testProfilesBundled() {
        XCTAssertEqual(Profiles.all.map(\.id), ["bose", "neutralni", "basy", "hlas", "ridic", "vsichni"])
        for p in Profiles.all {
            XCTAssertEqual(p.eq10.count, 10, p.id)
            for v in p.eq10 { XCTAssertTrue((-12...12).contains(v), p.id) }
            for (id, c) in p.channels ?? [:] {
                XCTAssertTrue(DSPState.channelIds.contains(id), id)
                XCTAssertTrue(ParamSpec.spec(for: "channels.\(id).gain_db")!.contains(.number(c.gainDb)), "\(p.id) \(id)")
                XCTAssertTrue(ParamSpec.spec(for: "channels.\(id).delay_ms")!.contains(.number(c.delayMs)), "\(p.id) \(id)")
            }
        }
        XCTAssertEqual(TimeAlign.defaultDistancesCm, Profiles.file?.meta.distancesCmDriver)
    }

    func testBuiltinDisplayNames() {
        XCTAssertEqual(BuiltinPreset(id: "neutralni", name: "neutralni").displayName, "neutrální")
        XCTAssertEqual(BuiltinPreset(id: "ridic", name: "ridic").displayName, "řidič")
        XCTAssertEqual(BuiltinPreset(id: "vsichni", name: "").displayName, "všichni")
        XCTAssertEqual(BuiltinPreset(id: "ridic", name: "řidič").displayName, "řidič", "jméno z Pi má přednost")
        XCTAssertEqual(BuiltinPreset(id: "novy", name: "novy").displayName, "novy")
    }

    func testListeningPosition() {
        store.setPosition("ridic")
        sched.advance(2)
        XCTAssertEqual(store.currentPosition, "ridic")
        let ridic = Profiles.profile("ridic")!
        XCTAssertEqual(tr.device.state.channels[0].delayMs, ridic.channels!["dash_l"]!.delayMs, accuracy: 0.03)
        let eqBefore = store.state?.global.eq10
        store.setPosition("vsichni")
        sched.advance(2)
        XCTAssertEqual(store.currentPosition, "vsichni")
        XCTAssertEqual(store.state?.global.eq10, eqBefore, "pozice nemění ekvalizér")
        XCTAssertEqual(store.state?.channels.first { $0.id == "sub_center" }?.delayMs, 0, "nezapojený sub se nemění")
    }

    func testPreampAndResetToProfile() {
        store.loadPreset("basy")
        XCTAssertEqual(store.preampDb, -7)
        sched.advance(2)
        store.set("global.eq10.0", -5.0)
        sched.advance(2)
        store.resetEQToProfile()
        sched.advance(2)
        XCTAssertEqual(tr.device.state.global.eq10, Profiles.profile("basy")?.eq10)
        XCTAssertEqual(DSPStore(transport: LoopbackTransport(), scheduler: sched, demo: false).preampDb, 0)
    }

    // MARK: časové sladění

    func testTimeAlignDelays() {
        let d = TimeAlign.delays(distancesCm: ["a": 100, "b": 134.3, "c": 300])
        XCTAssertEqual(d["c"], 0)
        XCTAssertEqual(d["a"] ?? -1, 200 / 34.3, accuracy: 0.03)
        XCTAssertEqual(d["b"] ?? -1, (300 - 134.3) / 34.3, accuracy: 0.03)
        // zaokrouhlení na 0,05 ms
        for v in d.values { XCTAssertEqual((v / 0.05).rounded() * 0.05, v, accuracy: 1e-9) }
    }

    func testTimeAlignClampsAndIgnoresInvalid() {
        let d = TimeAlign.delays(distancesCm: ["near": 0, "far": 2000, "bad": .nan, "neg": -5])
        XCTAssertEqual(d["near"], 20)
        XCTAssertNil(d["bad"]); XCTAssertNil(d["neg"])
        XCTAssertTrue(TimeAlign.delays(distancesCm: [:]).isEmpty)
    }

    func testTimeAlignDefaultsAreInRange() {
        let d = TimeAlign.delays(distancesCm: TimeAlign.defaultDistancesCm)
        XCTAssertEqual(Set(d.keys), Set(DSPState.channelIds))
        for (id, ms) in d {
            XCTAssertTrue(ParamSpec.spec(for: "channels.\(id).delay_ms")!.contains(.number(ms)), id)
        }
        XCTAssertGreaterThan(d["front_door_l"]!, d["pillar_l"]!, "nejbližší repro má největší zpoždění")
    }

    func testTimeAlignStorage() {
        let ud = UserDefaults(suiteName: "zvukar.test.\(UUID().uuidString)")!
        XCTAssertEqual(TimeAlignStorage.load(ud), TimeAlign.defaultDistancesCm)
        TimeAlignStorage.save(["dash_l": 90], ud)
        XCTAssertEqual(TimeAlignStorage.load(ud)["dash_l"], 90)
        XCTAssertEqual(TimeAlignStorage.load(ud)["pillar_r"], TimeAlign.defaultDistancesCm["pillar_r"])
    }

    // MARK: svislý posuvník

    func testVerticalSliderMath() {
        let r = -12.0...12.0
        XCTAssertEqual(VerticalSliderMath.value(y: 0, height: 170, range: r, step: 0.5), 12)
        XCTAssertEqual(VerticalSliderMath.value(y: 170, height: 170, range: r, step: 0.5), -12)
        XCTAssertEqual(VerticalSliderMath.value(y: 85, height: 170, range: r, step: 0.5), 0)
        XCTAssertEqual(VerticalSliderMath.value(y: -50, height: 170, range: r, step: 0.5), 12)
        XCTAssertEqual(VerticalSliderMath.value(y: 500, height: 170, range: r, step: 0.5), -12)
        XCTAssertEqual(VerticalSliderMath.value(y: 10, height: 0, range: r, step: 0.5), -12)
        for v in stride(from: -12.0, through: 12.0, by: 0.5) {
            let y = VerticalSliderMath.y(of: v, height: 170, range: r)
            XCTAssertEqual(VerticalSliderMath.value(y: y, height: 170, range: r, step: 0.5), v, accuracy: 1e-9)
        }
    }
}
