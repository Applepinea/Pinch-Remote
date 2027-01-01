import XCTest

/// Long-presses the home screen, picks an icon appearance and takes pictures. Also picks an icon in the app.
final class HomeTests: XCTestCase {
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func picture(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tap(_ names: [String], _ step: String) -> Bool {
        for name in names {
            let e = home.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch
            if e.waitForExistence(timeout: 6) { e.tap(); sleep(2); return true }
        }
        picture("missing-\(step)")
        let tree = XCTAttachment(string: home.debugDescription)
        tree.name = "tree-\(step)"
        tree.lifetime = .keepAlways
        add(tree)
        return false
    }

    private func appearance(_ name: String) {
        XCUIDevice.shared.press(.home); sleep(2)
        home.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.72)).press(forDuration: 2); sleep(1)
        guard tap(["Edit"], "edit"), tap(["Customize"], "customize"), tap([name], name) else { return XCTFail("could not choose \(name)") }
        picture("sheet-\(name)")
        home.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)).tap(); sleep(1)
        XCUIDevice.shared.press(.home); sleep(2)
        home.swipeLeft(); sleep(3)
        picture("home-\(name)")
    }

    func testHomeScreenDark() { appearance("Dark") }

    func testChosenInApp() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)"]
        for (choice, name) in [("深色", "dark"), ("浅色", "light"), ("自动", "auto")] {
            app.launch()
            for _ in 0..<3 { app.swipeUp() }
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "图标")).firstMatch.tap(); sleep(1)
            app.buttons[choice].firstMatch.tap(); sleep(2)
            let ok = home.alerts.buttons.firstMatch
            if ok.waitForExistence(timeout: 4) { ok.tap() } else if app.alerts.buttons.firstMatch.exists { app.alerts.buttons.firstMatch.tap() }
            picture("app-\(name)")
            XCUIDevice.shared.press(.home); sleep(3)
            picture("chosen-\(name)")
            // The home screen may need a while to draw a new icon.
            sleep(20)
            picture("chosen-\(name)-late")
        }
    }
}
