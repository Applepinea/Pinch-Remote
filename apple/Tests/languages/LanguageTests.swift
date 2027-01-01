import XCTest

/// Opens the screens in every language but the one the code is written in. Nothing may stay in that
/// one, and no text may run off the sides. Runs on the watch and on the iPhone.
final class LanguageTests: XCTestCase {
    private let app = XCUIApplication()

    /// Characters that only Simplified Chinese has.
    private let simplified = CharacterSet(charactersIn: "设键转电关连动灵显标图缩轮摇类开择还脑两应")
    private let han = CharacterSet(charactersIn: "\u{3000}"..."\u{9FFF}")

    private func texts(_ e: XCUIElementSnapshot) -> [(String, CGRect)] {
        (e.label.isEmpty ? [] : [(e.label, e.frame)]) + e.children.flatMap(texts)
    }

    /// Looks at the screen as it is now and keeps a picture.
    private func look(_ language: String, _ page: String, expect: String? = nil) throws {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "\(language)-\(page)"
        picture.lifetime = .keepAlways
        add(picture)
        let all = try texts(app.snapshot()), screen = app.windows.firstMatch.frame
        print("SCREEN \(language) \(page) \(Int(screen.width)) wide:", all.map { "\($0.0) [\(Int($0.1.minX))–\(Int($0.1.maxX))]" }.joined(separator: " | "))
        for (text, frame) in all {
            let foreign = language == "en" ? han : simplified
            XCTAssertNil(text.rangeOfCharacter(from: foreign), "\(language) \(page): still Chinese: \(text)")
            XCTAssert(frame.isEmpty || frame.minX >= screen.minX - 1 && frame.maxX <= screen.maxX + 1, "\(language) \(page): off the screen: \(text)")
        }
        if let expect { XCTAssert(all.contains { $0.0.contains(expect) }, "\(language) \(page): no \(expect)") }
    }

    private func open(_ language: String, _ arguments: [String] = []) {
        app.launchArguments = ["-AppleLanguages", "(\(language))"] + arguments
        app.launch()
    }

    func testEveryLanguage() throws {
        for (language, crown, click) in [("en", "Crown", "Left click"), ("ja", "Digital Crown", "左クリック"), ("zh-Hant", "錶冠", "左鍵")] {
            #if os(watchOS)
            for demo in ["pairing", "searching", "gyro"] { open(language, ["-demo", demo]); try look(language, "main-\(demo)") }
            for page in ["settings", "slot", "keyboard", "gamepad", "gyro", "crown", "pinch", "haptic", "pair"] {
                open(language, ["-demo", "ready", "-page", page])
                try look(language, page, expect: page == "crown" ? crown : nil)
                // A list only has what is on the screen.
                if ["settings", "gyro", "pinch"].contains(page) {
                    for _ in 0..<2 { app.swipeUp() }
                    try look(language, "\(page)-end")
                }
            }
            #else
            open(language)
            try look(language, "top", expect: crown)
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", click)).firstMatch.tap()
            sleep(2)
            try look(language, "keys", expect: click)
            open(language)
            for _ in 0..<3 { app.swipeUp() }
            try look(language, "end")
            #endif
        }
    }
}
