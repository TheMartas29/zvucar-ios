import XCTest
import SwiftUI
@testable import Zvukar

/// Kontrola rozvržení na šířce iPhonu SE 1. gen (320 × 568 pt). Snímky se uloží jako příloha testu
/// a když je nastavené ZVUKAR_SNAPSHOT_DIR (TEST_RUNNER_ZVUKAR_SNAPSHOT_DIR), i do té složky.
final class SnapshotTests: XCTestCase {
    private func render<V: View>(_ name: String, _ view: V, height: CGFloat = 568) throws {
        let store = DSPStore(transport: LoopbackTransport(), scheduler: ManualScheduler(), demo: false)
        store.start()
        let vc = UIHostingController(rootView: view.environmentObject(store))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: height)
        window.rootViewController = vc
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        vc.view.setNeedsLayout(); vc.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 2
        let img = UIGraphicsImageRenderer(bounds: window.bounds, format: fmt).image { ctx in
            window.layer.render(in: ctx.cgContext)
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

    func testMain320() throws { try render("hlavni", MainView(), height: 1300) }
    func testChannels320() throws { try render("kanaly", NavigationView { ChannelsView() }.navigationViewStyle(.stack), height: 1500) }
    func testChannelDetail320() throws {
        try render("detail", NavigationView { ChannelDetailView(channelId: "front_door_l") }.navigationViewStyle(.stack), height: 1900)
    }
    func testStatus320() throws { try render("vic", StatusView(), height: 1200) }
    func testSound320() throws { try render("zvuk", SoundView(), height: 900) }
    func testTimeAlign320() throws {
        try render("slad", NavigationView { TimeAlignView() }.navigationViewStyle(.stack), height: 1100)
    }
    func testSpeakerSheet320() throws { try render("repro", SpeakerSheet(channelId: "dash_l")) }
}
