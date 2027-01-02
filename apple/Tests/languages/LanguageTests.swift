import XCTest

/// Opens the screens in every language but the one the code is written in. Nothing may stay in that
/// one, and no text may run off the sides. Runs on the watch and on the iPhone.
final class LanguageTests: XCTestCase {
    private let app = XCUIApplication()

    /// Characters that only Simplified Chinese has.
    private let simplified = CharacterSet(charactersIn: "设键转电关连动灵显标图缩轮摇类开择还脑两应")
    private let han = CharacterSet(charactersIn: "\u{3000}"..."\u{9FFF}")

    private func texts(_ e: XCUIElementSnapshot) -> [(String, CGRect, Bool)] {
        (e.label.isEmpty ? [] : [(e.label, e.frame, e.elementType == .staticText)]) + e.children.flatMap(texts)
    }

    /// Along the edge, where no slider takes the finger, and held at the end so that the list stops there.
    private func scroll() {
        #if os(watchOS)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.85))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.2)
        #else
        app.swipeUp()
        #endif
    }

    /// Looks at the screen as it is now and keeps a picture.
    private func look(_ language: String, _ page: String, expect: String? = nil) throws {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "\(language)-\(page)"
        picture.lifetime = .keepAlways
        add(picture)
        let all = try texts(app.snapshot()), screen = app.windows.firstMatch.frame
        print("SCREEN \(language) \(page) \(Int(screen.width)) wide:", all.map { "\($0.0) [\(Int($0.1.minX))–\(Int($0.1.maxX))]" }.joined(separator: " | "))
        for (text, frame, written) in all {
            let foreign = language == "en" ? han : simplified
            XCTAssertNil(text.rangeOfCharacter(from: foreign), "\(language) \(page): still Chinese: \(text)")
            // The watch's other page waits right beside the screen.
            guard written, frame.intersects(screen) else { continue }
            XCTAssert(frame.minX >= screen.minX - 1 && frame.maxX <= screen.maxX + 1, "\(language) \(page): off the screen: \(text)")
        }
        if let expect { XCTAssert(all.contains { $0.0.contains(expect) }, "\(language) \(page): no \(expect)") }
    }

    private func open(_ language: String, _ arguments: [String] = []) {
        app.launchArguments = ["-AppleLanguages", "(\(language))"] + arguments
        app.launch()
    }

    func testEveryLanguage() throws {
        for (language, crown, click, add, more, copy) in [
            ("en", "Crown", "Left click", "Add a key", "Show more", "Copy"),
            ("ja", "Digital Crown", "左クリック", "キーを追加", "もっと見る", "コピー"),
            ("zh-Hant", "錶冠", "左鍵", "新增按鍵", "顯示更多", "複製"),
        ] {
            #if os(watchOS)
            for demo in ["pairing", "searching", "gyro"] { open(language, ["-demo", demo]); try look(language, "main-\(demo)") }
            for (name, touch, extra) in [("second-0", "0", []), ("second-6", "6", []), ("edit-3", "3", ["-edit", "YES"])] as [(String, String, [String])] {
                open(language, ["-demo", "ready", "-second", "YES", "-touch", touch] + extra)
                try look(language, name)
            }
            for page in ["settings", "sensitivity", "slot", "keyboard", "gamepad", "gyro", "crown", "pinch", "haptic", "pair", "add"] {
                open(language, ["-demo", "ready", "-page", page])
                try look(language, page, expect: page == "crown" ? crown : nil)
                // A list only has what is on the screen.
                if ["settings", "sensitivity", "gyro"].contains(page) {
                    for i in 1...4 { scroll(); try look(language, "\(page)-\(i)") }
                }
                // The ready combinations come after "show more", below the common keys.
                if page == "keyboard" {
                    let button = app.buttons[more].firstMatch
                    for _ in 0..<8 where !button.isHittable { scroll() }
                    button.tap()
                    let first = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", copy)).firstMatch
                    for _ in 0..<4 where !first.waitForExistence(timeout: 2) { scroll() }
                    try look(language, "combinations", expect: copy)
                    for i in 1...3 { scroll(); try look(language, "combinations-\(i)") }
                }
            }
            #else
            open(language)
            try look(language, "top", expect: add)
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", click)).firstMatch.tap()
            sleep(2)
            try look(language, "keys", expect: click)
            open(language)
            for i in 1...3 { app.swipeUp(); try look(language, "down-\(i)", expect: i == 1 ? crown : nil) }
            open(language)
            app.buttons[add].firstMatch.tap()
            sleep(2)
            try look(language, "add", expect: copy)
            #endif
        }
    }
}
