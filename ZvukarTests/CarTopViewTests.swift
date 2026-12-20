import XCTest
import SwiftUI
@testable import Zvukar

final class CarTopViewTests: XCTestCase {

    // MARK: geometrie a výpočty

    func testListenPointRoundTrip() {
        for (b, f) in [(0.5, -0.3), (-1.0, 1.0), (1.0, -1.0), (0.25, 0.8)] {
            let p = CarGeometry.listenPoint(balance: b, fader: f)
            let v = CarGeometry.values(at: p)
            XCTAssertEqual(v.balance, b, accuracy: 0.011)
            XCTAssertEqual(v.fader, f, accuracy: 0.011)
            XCTAssertFalse(v.snapped)
        }
    }

    func testFaderPlusIsFront() {
        let front = CarGeometry.listenPoint(balance: 0, fader: 1)
        let rear = CarGeometry.listenPoint(balance: 0, fader: -1)
        XCTAssertLessThan(front.y, rear.y, "fader +1 = vpředu = výš na obrazovce")
        let left = CarGeometry.listenPoint(balance: -1, fader: 0)
        XCTAssertLessThan(left.x, 0.5)
    }

    func testSnapToCenter() {
        let v = CarGeometry.values(at: CarGeometry.listenPoint(balance: 0.03, fader: -0.04))
        XCTAssertTrue(v.snapped)
        XCTAssertEqual(v.balance, 0)
        XCTAssertEqual(v.fader, 0)
    }

    func testValuesClampedOutsideCabin() {
        let v = CarGeometry.values(at: CGPoint(x: -5, y: 9))
        XCTAssertEqual(v.balance, -1)
        XCTAssertEqual(v.fader, -1)
        let n = CarGeometry.values(at: CGPoint(x: CGFloat.nan, y: 0.5))
        XCTAssertEqual(n.balance, 0)
    }

    func testEffectiveLevelMatchesPiLogic() {
        func lvl(_ id: String, _ b: Double, _ f: Double, on: Bool = true, avail: Bool = true) -> Double {
            CarGeometry.effectiveLevel(id: id, base: 1, isOn: on, isAvailable: avail, balance: b, fader: f)
        }
        XCTAssertEqual(lvl("dash_l", 0, 0), 1)
        XCTAssertEqual(lvl("dash_l", 1, 0), 0)            // balance úplně vpravo ztlumí levé
        XCTAssertEqual(lvl("dash_r", 1, 0), 1)
        XCTAssertEqual(lvl("pillar_r", -0.5, 0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(lvl("front_door_l", 0, -1), 0)     // fader dozadu ztlumí předek
        XCTAssertEqual(lvl("rear_door_l", 0, -1), 1)
        XCTAssertEqual(lvl("pillar_l", 0, 0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(lvl("sub_center", 1, 1), 1)        // sub a centr nezávisí na balance/fader
        XCTAssertEqual(lvl("dash_l", 0, 0, on: false), 0)
        XCTAssertEqual(lvl("sub_center", 0, 0, avail: false), 0)
    }

    func testAllChannelsHaveSpotsAndSubHasTwo() {
        let ids = ["dash_l", "dash_r", "front_door_l", "front_door_r", "rear_door_l", "rear_door_r",
                   "pillar_l", "pillar_r", "sub_center"]
        for id in ids { XCTAssertTrue(CarGeometry.spots.contains { $0.id == id }, id) }
        XCTAssertEqual(CarGeometry.spots.filter { $0.id == "sub_center" }.count, 2)
        for s in CarGeometry.spots {
            XCTAssertTrue((0...1).contains(s.point.x) && (0...1).contains(s.point.y), s.symbolKey)
            // levé repráky vlevo, pravé vpravo
            if s.id.hasSuffix("_l") { XCTAssertLessThan(s.point.x, 0.5) }
            if s.id.hasSuffix("_r") { XCTAssertGreaterThan(s.point.x, 0.5) }
        }
    }

    func testAccessibilityDescription() {
        XCTAssertEqual(CarGeometry.listenDescription(balance: 0, fader: 0), "do stran střed, předek zadek střed")
        XCTAssertTrue(CarGeometry.listenDescription(balance: -0.4, fader: 0.2).contains("vlevo 40"))
    }

    // MARK: výkon (iPhone SE 1. gen): změna balance nesmí překreslovat auto ani všechny repráky

    final class Holder: ObservableObject {
        @Published var balance = 0.0
        @Published var fader = 0.0
    }

    struct Host: View {
        @ObservedObject var h: Holder
        var body: some View {
            CarTopView(balance: $h.balance, fader: $h.fader, speakers: CarTopView_Previews.sample,
                       onToggleSpeaker: { _ in }, onOpenSpeaker: { _ in })
        }
    }

    func testBalanceChangesDoNotRedrawCarAndRarelyRedrawSpeakers() throws {
        let h = Holder()
        let vc = UIHostingController(rootView: Host(h: h))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 560)
        window.rootViewController = vc
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        CarDrawing.debugBodyCount = 0
        SpeakerBadge.debugBodyCount = 0
        CarTopView.debugBodyCount = 0
        let start = Date()
        for i in 0..<200 {
            h.balance = -1 + Double(i) / 100.0          // jemné kroky 0,01 jako při tažení
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertGreaterThan(CarTopView.debugBodyCount, 0, "pohled se má aktualizovat")
        XCTAssertEqual(CarDrawing.debugBodyCount, 0, "statická kresba auta se při změně balance nepřekresluje")
        // 8 repráků závislých na balance, kvantizace 5 % → nejvýš ~ 8 × 40 změn, ne 200 × 9
        XCTAssertLessThan(SpeakerBadge.debugBodyCount, 8 * 45, "repráky se překreslují jen při viditelné změně úrovně")
        XCTAssertLessThan(elapsed, 5.0)
        print("perf: CarTopView body \(CarTopView.debugBodyCount)×, SpeakerBadge \(SpeakerBadge.debugBodyCount)×, CarDrawing \(CarDrawing.debugBodyCount)×, \(String(format: "%.2f", elapsed)) s")
        window.isHidden = true
    }

    func testSpeakerBadgeEquatableIgnoresIdenticalInputs() {
        let s = CarTopView_Previews.sample[0]
        let a = SpeakerBadge(speaker: s, isSub: false, symbolKey: "dash", level: 0.5, diameter: 30, showsCaption: false, accent: CarTopView.accent)
        let b = SpeakerBadge(speaker: s, isSub: false, symbolKey: "dash", level: 0.5, diameter: 30, showsCaption: false, accent: CarTopView.accent)
        XCTAssertEqual(a, b)
        let c = SpeakerBadge(speaker: s, isSub: false, symbolKey: "dash", level: 0.55, diameter: 30, showsCaption: false, accent: CarTopView.accent)
        XCTAssertNotEqual(a, c)
    }

    // MARK: snímek 320 pt (iOS 15: UIHostingController + render vrstvy)

    private func renderCar(_ scheme: ColorScheme, name: String) throws {
        let speakers = CarTopView_Previews.sample
        let view = CarTopView(balance: .constant(-0.25), fader: .constant(0.3), speakers: speakers,
                              onToggleSpeaker: { _ in }, onOpenSpeaker: { _ in })
            .padding(8)
            .background(Color(.systemBackground))
            .environment(\.colorScheme, scheme)
        let vc = UIHostingController(rootView: view)
        vc.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 560)
        window.overrideUserInterfaceStyle = vc.overrideUserInterfaceStyle
        window.rootViewController = vc
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 2
        let img = UIGraphicsImageRenderer(bounds: window.bounds, format: fmt).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(img.pngData())
        let att = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        att.name = name
        att.lifetime = .keepAlways
        add(att)
        if let dir = ProcessInfo.processInfo.environment["ZVUKAR_SNAPSHOT_DIR"] {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        XCTAssertEqual(img.size.width, 320)
        window.isHidden = true
    }

    func testSnapshotLight() throws { try renderCar(.light, name: "car_preview") }
    func testSnapshotDark() throws { try renderCar(.dark, name: "car_preview_dark") }
}
