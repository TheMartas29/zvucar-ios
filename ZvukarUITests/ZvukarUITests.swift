import XCTest

/// Prohlídka všech obrazovek v demo režimu se snímky (ZVUKAR_SHOTS = složka na Macu, předává se přes TEST_RUNNER_ZVUKAR_SHOTS).
/// Běžné UI testy Owner nechce, tohle slouží jen ke kontrole vzhledu.
final class ZvukarTourTests: XCTestCase {
    var app: XCUIApplication!
    var n = 0

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchEnvironment["ZVUKAR_MOCK"] = "1"
        app.launch()
    }

    private func shot(_ name: String) {
        n += 1
        let png = XCUIScreen.main.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["ZVUKAR_SHOTS"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%02d_%@.png", n, name)))
        }
    }

    private func drag(up: Bool) {
        let w = app.windows.firstMatch
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: up ? 0.75 : 0.3))
            .press(forDuration: 0.05, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: up ? 0.3 : 0.75)))
    }

    private func tapEl(_ el: XCUIElement) {
        var i = 0
        while !(el.exists && el.isHittable) && i < 12 { drag(up: true); i += 1 }
        el.tap()
    }

    func testTour() {
        XCTAssertTrue(app.staticTexts["link-status"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        shot("zvuk_nahore")
        app.buttons["basy"].firstMatch.tap()
        sleep(1)
        shot("zvuk_profil_basy")
        drag(up: true)
        shot("zvuk_auto")
        app.buttons["řidiče"].firstMatch.tap()
        sleep(1)
        drag(up: true); drag(up: true)
        shot("zvuk_ton")
        app.tabBars.buttons["eq"].tap()
        sleep(1)
        shot("eq")
        drag(up: true)
        shot("eq_sub")
        app.tabBars.buttons["víc"].tap()
        sleep(1)
        shot("vic")
        let pro = app.switches["toggle-pro"].firstMatch
        if (pro.value as? String) != "1" {
            pro.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        sleep(1)
        shot("vic_pro")
        // tab bar nesmí zakrýt poslední řádky: sjet na konec a zpět nahoru
        for _ in 0..<3 { drag(up: true) }
        shot("vic_konec")
        for _ in 0..<3 { drag(up: false) }
        app.buttons["link-channels"].firstMatch.tap()
        sleep(1)
        shot("kanaly")
        let row = app.buttons["channel.dash_l"].firstMatch.exists ? app.buttons["channel.dash_l"].firstMatch : app.cells["channel.dash_l"].firstMatch
        row.tap()
        sleep(1)
        shot("kanal_detail")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        drag(up: true); drag(up: true)
        shot("kanaly_prirazeni")
        drag(down: true)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        app.buttons["link-timealign"].firstMatch.tap()
        sleep(1)
        shot("casove_sladeni")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(1)
        tapEl(app.buttons["link-presets"].firstMatch)
        sleep(1)
        shot("moje_profily")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["zvuk"].tap()
        sleep(1)
        drag(up: false); drag(up: false)
        drag(up: true)
        let car = app.otherElements.matching(identifier: "car-top").firstMatch
        _ = car
        shot("zvuk_po_prohlidce")
    }

    private func drag(down: Bool) { for _ in 0..<3 { drag(up: false) } }
}
