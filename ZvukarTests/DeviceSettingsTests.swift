import XCTest
@testable import Zvukar

/// Znělky (`options.chimes`) a prioritní telefon (`bt.priority_device`), zpětná kompatibilita se starším Pi.
final class DeviceSettingsTests: XCTestCase {
    static let oldPiState = """
    {"v":1,"seq":3,"global":{"volume_db":-20,"mute":false,"balance":0,"fader":0,"sub_db":0,"bass_db":0,"treble_db":0},
     "channels":[],"presets":[],"active_preset":null}
    """

    func newPiState(chimes: Bool, priority: String?) -> String {
        let p = priority.map { "\"\($0)\"" } ?? "null"
        return """
        {"v":1,"seq":3,"global":{"volume_db":-20,"mute":false,"balance":0,"fader":0,"sub_db":0,"bass_db":0,"treble_db":0},
         "channels":[],"presets":[],"active_preset":null,"options":{"chimes":\(chimes)},"bt":{"priority_device":\(p)}}
        """
    }

    // MARK: dekódování

    func testDecodeWithoutKeys() throws {
        let s = try JSONDecoder().decode(DSPState.self, from: Data(Self.oldPiState.utf8))
        XCTAssertNil(s.options)
        XCTAssertNil(s.bt)
        XCTAssertFalse(s.hasChimes)
        XCTAssertFalse(s.hasPriorityDevice)
        XCTAssertNil(s.value(at: "options.chimes"))
        XCTAssertNil(s.value(at: "bt.priority_device"))
    }

    func testDecodeWithKeysNullPriority() throws {
        let s = try JSONDecoder().decode(DSPState.self, from: Data(newPiState(chimes: false, priority: nil).utf8))
        XCTAssertEqual(s.options?.chimes, false)
        XCTAssertTrue(s.hasChimes)
        XCTAssertTrue(s.hasPriorityDevice)
        XCTAssertNil(s.bt?.priorityDevice)
        XCTAssertEqual(s.value(at: "options.chimes"), .bool(false))
        XCTAssertEqual(s.value(at: "bt.priority_device"), .null)
    }

    func testDecodeWithKeysMacPriority() throws {
        let s = try JSONDecoder().decode(DSPState.self, from: Data(newPiState(chimes: true, priority: "AA:BB:CC:DD:EE:FF").utf8))
        XCTAssertEqual(s.options?.chimes, true)
        XCTAssertEqual(s.bt?.priorityDevice, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(s.value(at: "bt.priority_device"), .string("AA:BB:CC:DD:EE:FF"))
    }

    func testDecodeChangedEvents() throws {
        let c = try Incoming.decode(Data(#"{"event":"changed","path":"options.chimes","value":false}"#.utf8))
        XCTAssertEqual(c.value, .bool(false))
        let m = try Incoming.decode(Data(#"{"event":"changed","path":"bt.priority_device","value":"11:22:33:44:55:66"}"#.utf8))
        XCTAssertEqual(m.value, .string("11:22:33:44:55:66"))
        let n = try Incoming.decode(Data(#"{"event":"changed","path":"bt.priority_device","value":null}"#.utf8))
        XCTAssertEqual(n.value, .null)
    }

    func testApplyOnOldStateFails() throws {
        var s = try JSONDecoder().decode(DSPState.self, from: Data(Self.oldPiState.utf8))
        XCTAssertFalse(s.apply(path: "options.chimes", value: .bool(false)))
        XCTAssertFalse(s.apply(path: "bt.priority_device", value: .null))
        XCTAssertNil(s.options)
        XCTAssertNil(s.bt)
    }

    func testSpec() {
        let mac = ParamSpec.spec(for: "bt.priority_device")
        XCTAssertEqual(mac, .macOrNull)
        XCTAssertEqual(mac?.normalize(.string(" aa:bb:cc:dd:ee:0f ")), .string("AA:BB:CC:DD:EE:0F"))
        XCTAssertEqual(mac?.normalize(.null), .null)
        XCTAssertNil(mac?.normalize(.string("AA:BB:CC")))
        XCTAssertNil(mac?.normalize(.bool(true)))
        XCTAssertEqual(ParamSpec.spec(for: "options.chimes"), .bool)
        XCTAssertNil(ParamSpec.spec(for: "options.other"))
    }

    // MARK: store a příkazy set

    var sched: ManualScheduler!
    var tr: LoopbackTransport!
    var store: DSPStore!

    func startStore() {
        sched = ManualScheduler()
        tr = LoopbackTransport()
        store = DSPStore(transport: tr, scheduler: sched, demo: false)
        store.start()
    }

    func testSetChimesSendsCommandKeepsPreset() {
        startStore()
        store.loadPreset("bose")
        XCTAssertEqual(store.state?.activePreset, "bose")
        store.setChimes(false)
        XCTAssertEqual(store.state?.options?.chimes, false)
        XCTAssertEqual(tr.sets.last?["path"] as? String, "options.chimes")
        XCTAssertEqual(tr.sets.last?["value"] as? Bool, false)
        XCTAssertEqual(tr.device.state.options?.chimes, false)
        XCTAssertEqual(store.state?.activePreset, "bose")
        XCTAssertEqual(tr.device.state.activePreset, "bose")
        XCTAssertNil(store.lastError)
    }

    func testRemotePriorityChangeAndClear() {
        startStore()
        tr.push(MockDevice.encode(["event": "changed", "path": "bt.priority_device", "value": "AA:BB:CC:DD:EE:FF"]))
        XCTAssertEqual(store.state?.bt?.priorityDevice, "AA:BB:CC:DD:EE:FF")
        sched.advance(2)
        store.clearPriorityDevice()
        XCTAssertNil(store.state?.bt?.priorityDevice)
        XCTAssertEqual(tr.sets.last?["path"] as? String, "bt.priority_device")
        XCTAssertTrue(tr.sets.last?["value"] is NSNull)
        XCTAssertNil(tr.device.state.bt?.priorityDevice)
        XCTAssertNil(store.lastError)
    }

    func testRemoteChimesChange() {
        startStore()
        tr.push(MockDevice.encode(["event": "changed", "path": "options.chimes", "value": false]))
        XCTAssertEqual(store.state?.options?.chimes, false)
    }

    func testOldPiStateHidesSettings() throws {
        startStore()
        let obj = try JSONSerialization.jsonObject(with: Data(Self.oldPiState.utf8))
        tr.push(MockDevice.encode(["event": "changed", "path": "", "value": obj]))
        XCTAssertNotNil(store.state)
        XCTAssertFalse(store.state!.hasChimes)
        XCTAssertFalse(store.state!.hasPriorityDevice)
    }

    func testResetDefaultsKeepsDeviceSettings() {
        startStore()
        store.setChimes(false)
        sched.advance(2)
        store.resetDefaults()
        XCTAssertEqual(store.state?.options?.chimes, false)
    }
}
