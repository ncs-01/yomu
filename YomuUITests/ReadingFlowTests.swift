import XCTest

/// Walks the whole loop. In the Simulator the shutter captures a rendered sample page.
final class ReadingFlowTests: XCTestCase {
    @MainActor func testCaptureTapStudyKnow() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-readingMode", "learning", "-kanjiLevel", "0", "-inMemory", "YES"]
        app.resetAuthorizationStatus(for: .camera)
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }

        let shutter = app.buttons["Capture page"]
        XCTAssertTrue(shutter.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        shutter.tap()
        XCTAssertTrue(app.buttons["Close page"].waitForExistence(timeout: 5))

        // 人間 in the fourth column; retry while the page is still being read.
        let word = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.455))
        let title = app.staticTexts["人間"]
        for _ in 0..<8 where !title.exists {
            word.tap()
            _ = title.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(title.exists)

        XCTAssertTrue(app.staticTexts["にんげん"].exists)
        attach(app, "card")
        XCTAssertTrue(app.buttons["Hide meaning"].exists)   // open by default
        let japanese = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '立って歩き'")).firstMatch
        if app.buttons["Hide Japanese definition"].exists { app.buttons["Hide Japanese definition"].tap() }
        XCTAssertTrue(app.buttons["Show Japanese definition"].waitForExistence(timeout: 3))
        app.buttons["Show Japanese definition"].tap()
        XCTAssertTrue(japanese.waitForExistence(timeout: 3))
        attach(app, "japanese")
        app.buttons["Hide Japanese definition"].tap()

        // The setting is remembered between runs, so start from off.
        let translate = app.buttons["Translate sentence"], hide = app.buttons["Hide sentence translation"]
        if hide.exists { hide.tap() }
        XCTAssertTrue(translate.waitForExistence(timeout: 3))
        translate.tap()
        XCTAssertTrue(app.staticTexts["吾輩はここで始めて人間というものを見た。"].waitForExistence(timeout: 3))
        // The Simulator can't translate, so the fallback message is the expected result here.
        XCTAssertTrue(app.staticTexts["Translation isn’t available right now."].waitForExistence(timeout: 5))
        hide.tap()
        XCTAssertTrue(translate.waitForExistence(timeout: 3))

        app.buttons["Furigana options"].tap()
        let slider = app.sliders.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 3))
        slider.adjust(toNormalizedSliderPosition: 1)
        attach(app, "size")
        let overlap = app.switches["Allow overlap"]
        XCTAssertEqual(overlap.value as? String, "0")
        overlap.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Large furigana may cover the next line."].waitForExistence(timeout: 3))
        attach(app, "overlap")
        app.buttons["Reset"].tap()
        XCTAssertEqual(overlap.value as? String, "0")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.55)).tap()   // closes the popover

        // The card swipes away by its header, or by the definitions; a nudge springs back.
        func dragCard(from y: Double, by dy: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: y))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: y + dy)),
                       withVelocity: 300, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(title.waitForExistence(timeout: 2))
        dragCard(from: 0.7, by: 0.04)
        sleep(1)
        XCTAssertTrue(title.exists)
        dragCard(from: 0.7, by: 0.2)
        XCTAssertTrue(title.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Close page"].exists)
        word.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        attach(app, "card2")
        dragCard(from: 0.79, by: 0.17)
        XCTAssertTrue(title.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Close page"].exists)

        // A short drag springs back; a long one leaves the page.
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.25))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.32)),
                  withVelocity: 100, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["Close page"].waitForExistence(timeout: 2))
        top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.7)))
        XCTAssertTrue(app.buttons["Close page"].waitForNonExistence(timeout: 3))
        app.buttons["Vocabulary"].tap()
        XCTAssertTrue(app.navigationBars["Vocabulary"].waitForExistence(timeout: 3))
        attach(app, "vocabulary")
        XCTAssertTrue(app.staticTexts["人間"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["吾輩はここで始めて人間というものを見た。"].exists)


        // Known words move to their own list, which can be cleared.
        app.buttons["Mark 人間 as known"].tap()
        XCTAssertTrue(app.staticTexts["人間"].waitForNonExistence(timeout: 3))
        app.buttons["Known"].tap()
        XCTAssertTrue(app.staticTexts["人間"].waitForExistence(timeout: 3))
        attach(app, "known")
        app.buttons["Clear"].tap()
        let confirm = app.buttons["Clear 1 word"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        attach(app, "clear")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["No known words"].waitForExistence(timeout: 3))
    }

    @MainActor func testKnownWords() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-readingMode", "reading", "-inMemory", "YES", "-kanjiLevel", "0"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let shutter = app.buttons["Capture page"], options = app.buttons["Furigana options"]
        let word = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.455))
        XCTAssertTrue(shutter.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        let known = app.buttons["Move back to study list"], unknown = app.buttons["Mark as known"]
        func tapWord(until button: XCUIElement) {
            for _ in 0..<8 where !button.exists {
                word.tap()
                _ = button.waitForExistence(timeout: 2)
            }
            XCTAssertTrue(button.exists)
        }

        shutter.tap()
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        tapWord(until: unknown)
        unknown.tap()
        XCTAssertTrue(known.waitForExistence(timeout: 3))
        attach(app, "known")
        app.buttons["Close page"].tap()

        // It stays known on the next page, and moves back with another tap.
        shutter.tap()
        XCTAssertTrue(options.waitForExistence(timeout: 10))
        attach(app, "bare")
        tapWord(until: known)
        known.tap()
        XCTAssertTrue(unknown.waitForExistence(timeout: 3))
        app.buttons["Close page"].tap()
        app.buttons["Vocabulary"].tap()
        XCTAssertTrue(app.staticTexts["人間"].waitForExistence(timeout: 3))
    }

    /// With a kanji level set, easy words are bare until looked up; a reading can be fixed with one tap.
    @MainActor func testLevelAndFixedReading() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-readingMode", "reading", "-inMemory", "YES", "-kanjiLevel", "2", "-samplePage", "vertical", "-selectWord", "所"]
        app.launch()
        let fix = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Read as'")).firstMatch
        XCTAssertTrue(fix.waitForExistence(timeout: 15))
        attach(app, "level")
        let reading = fix.label.replacingOccurrences(of: "Read as ", with: "")
        fix.tap()
        XCTAssertTrue(app.staticTexts[reading].waitForExistence(timeout: 5))
        attach(app, "fixed")
        app.buttons["Furigana options"].tap()
        XCTAssertTrue(app.staticTexts["Kanji I can already read"].firstMatch.waitForExistence(timeout: 3))
        attach(app, "options")
    }

    /// Live mode finds words, survives a capture, and turns off.
    @MainActor func testLiveMode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-readingMode", "reading", "-inMemory", "YES"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let live = app.buttons["Live furigana"]
        XCTAssertTrue(live.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        if live.value as? String != "Off" { live.tap() }
        live.tap()
        let reading = NSPredicate(format: "value BEGINSWITH 'On, ' AND value != 'On, 0 words'")
        func waitForWords() {
            let found = XCTNSPredicateExpectation(predicate: reading, object: live)
            XCTAssertEqual(XCTWaiter().wait(for: [found], timeout: 15), .completed)
        }
        waitForWords()
        sleep(1)
        attach(app, "live1")
        sleep(1)
        attach(app, "live2")
        app.buttons["Capture page"].tap()
        XCTAssertTrue(app.buttons["Furigana options"].waitForExistence(timeout: 10))
        app.buttons["Close page"].tap()
        waitForWords()
        live.tap()
        XCTAssertEqual(live.value as? String, "Off")
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
