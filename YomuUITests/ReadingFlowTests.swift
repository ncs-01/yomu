import XCTest

/// Walks the whole loop. In the Simulator the shutter captures a rendered sample page.
final class ReadingFlowTests: XCTestCase {
    @MainActor func testCaptureTapSaveReview() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-readingMode", "learning"]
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

        // Leftovers from an earlier run would turn "save" into "remove".
        if app.buttons["Remove saved word"].exists { app.buttons["Remove saved word"].tap() }
        let save = app.buttons["Save word"]
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        save.tap()
        XCTAssertTrue(app.buttons["Remove saved word"].waitForExistence(timeout: 3))
        attach(app, "card")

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

        app.buttons["Furigana size"].tap()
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
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()   // closes the popover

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

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Review'")).firstMatch.tap()
        app.buttons["Show answer"].tap()
        attach(app, "flashcard")
        app.buttons["Got it"].tap()
        XCTAssertTrue(app.staticTexts["All done"].waitForExistence(timeout: 3))
    }

    @MainActor func testKnownWords() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-readingMode", "reading", "-inMemory", "YES"]
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let shutter = app.buttons["Capture page"], list = app.buttons["Kanji on this page"]
        let word = app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.455))
        XCTAssertTrue(shutter.wait(for: \.isEnabled, toEqual: true, timeout: 10))

        // Check one word off from its card and one from the page's list.
        shutter.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        word.tap()
        XCTAssertTrue(app.buttons["Mark as known"].waitForExistence(timeout: 3))
        app.buttons["Mark as known"].tap()
        XCTAssertTrue(app.buttons["Unmark as known"].waitForExistence(timeout: 3))
        list.tap()
        let cat = app.buttons["猫, ねこ"]
        XCTAssertTrue(cat.waitForExistence(timeout: 3))
        cat.tap()
        XCTAssertTrue(cat.wait(for: \.isSelected, toEqual: true, timeout: 3))
        attach(app, "list")
        app.buttons["Done"].tap()
        app.buttons["Close page"].tap()

        // The next page tests it: no reading until asked.
        shutter.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        attach(app, "dots")
        word.tap()
        XCTAssertTrue(app.buttons["Show answer"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["にんげん"].exists)
        attach(app, "question")
        app.buttons["Show answer"].tap()
        XCTAssertTrue(app.staticTexts["にんげん"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1. human being; human; person; man; mankind; humankind"].waitForExistence(timeout: 3))
        attach(app, "verdict")
        app.buttons["Forgot"].tap()
        XCTAssertTrue(app.buttons["Mark as known"].waitForExistence(timeout: 3))
        app.buttons["Close page"].tap()

        app.buttons["Vocabulary"].tap()
        app.buttons["Known"].tap()
        XCTAssertTrue(app.staticTexts["猫"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["人間"].exists)
        attach(app, "known")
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
        XCTAssertTrue(app.buttons["Kanji on this page"].waitForExistence(timeout: 10))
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
