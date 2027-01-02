import XCTest

/// PrintDeck on a phone from its first start: the A1 chosen, a model on the plate, a recipe
/// saved, the plate sliced and kept for the queue. Pictures of each step.
final class PhoneLayoutTests: XCTestCase {
    @MainActor
    func testTabs() {
        // Every picture counts, whatever a tap before it met.
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launch()
        func picture(_ name: String) {
            Thread.sleep(forTimeInterval: 1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.drawnScreenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        // The buttons over the 3D view do not call themselves hittable.
        func press(_ button: XCUIElement, _ wait: TimeInterval = 10) {
            guard button.waitForExistence(timeout: wait) else { return XCTFail("\(button) is missing") }
            // While the page settles, a button may give the whole screen for its place.
            for _ in 0..<20 where button.frame.height > 300 { Thread.sleep(forTimeInterval: 0.5) }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        app.splashScreenGone()
        chooseA1(app, picture)
        app.ready()
        picture("1-start")
        press(app.buttons["Prepare"].firstMatch)
        press(app.buttons["Add a 20 mm test cube"])
        Thread.sleep(forTimeInterval: 3)
        picture("2-prepare")
        // Its place is now and then told as the whole screen: tapped where one sees it.
        let expand = app.buttons["Expand sidebar"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 32, dy: 94)).tap()
        XCTAssertTrue(app.buttons["Recipe"].waitForExistence(timeout: 10), "The sidebar opens: \(expand.frame)")
        picture("3-print-settings")
        press(app.buttons["Recipe"].firstMatch)
        let field = app.alerts.textFields.firstMatch
        if field.waitForExistence(timeout: 5) { field.typeText("My recipe") }
        picture("4-recipe-name")
        app.alerts.buttons["Save"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 5)
        picture("5-recipe-saved")
        XCTAssertTrue(app.buttons["My recipe"].exists, "The recipe has its button")
        // The row of recipes runs on past the edge.
        app.buttons["Standard"].firstMatch.swipeLeft()
        press(app.buttons["Strong"].firstMatch)
        Thread.sleep(forTimeInterval: 4)
        picture("6-strong")
        app.buttons["Strong"].firstMatch.swipeRight()
        press(app.buttons["My recipe"].firstMatch)
        Thread.sleep(forTimeInterval: 4)
        picture("7-recipe-again")
        // Beside the drawer.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.6)).tap()
        press(app.buttons["Slice plate"].firstMatch)
        let save = app.buttons["Save to Prints"].firstMatch
        _ = save.waitForExistence(timeout: 90)
        Thread.sleep(forTimeInterval: 15)
        picture("8-preview")
        press(save)
        Thread.sleep(forTimeInterval: 6)
        picture("9-saved")
        press(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Prints' AND NOT (label CONTAINS 'Save')")).firstMatch)
        picture("a-prints")
        XCTAssertTrue(app.buttons["More for calibration-cube-20mm"].waitForExistence(timeout: 10), "The plate is in the queue")
        press(app.buttons["Device"].firstMatch)
        picture("b-device")
        press(app.buttons["Settings"].firstMatch)
        picture("c-settings")

        // Each page of the app opened from a page of the settings, and back.
        func opens(_ row: String, _ name: String) {
            press(app.buttons[row].firstMatch)
            Thread.sleep(forTimeInterval: 3)
            picture(name)
            XCTAssertEqual(app.state, .runningForeground, "\(row) keeps the app open")
            XCTAssertFalse(app.buttons[row].firstMatch.isHittable, "\(row) opens a page")
        }
        func slicerPage() {
            press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Slicer, '")).firstMatch)
        }
        slicerPage()
        picture("d-slicer")
        opens("Slicer preferences", "e-preferences")
        app.navigationBars.buttons.firstMatch.tap()
        opens("Printers and filaments to slice for", "f-printers")
        app.navigationBars.buttons.firstMatch.tap()
        opens("Project details", "g-project")
        press(app.buttons["Settings"].firstMatch)
        press(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'About, '")).firstMatch)
        opens("About the slicer", "h-about")
    }

    /// An archive opened with the app: saved as a project, and its first part prepared.
    @MainActor
    func testZip() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-OrcinusOpen", Fixtures.path("tests/project/Window_vent-9.zip")]
        app.launch()
        func picture(_ name: String) {
            Thread.sleep(forTimeInterval: 1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.drawnScreenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let title = app.staticTexts["Archive preview"]
        // The question about the work of a run that ended comes first.
        for _ in 0..<30 where !title.exists {
            if app.alerts.buttons["No"].exists { app.alerts.buttons["No"].tap() }
            _ = title.waitForExistence(timeout: 3)
        }
        if !title.exists { picture("i-no-archive") }
        XCTAssertTrue(title.exists)
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved in Prints as “Window vent PETG”'")).firstMatch.waitForExistence(timeout: 20))
        picture("i-archive-saved")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved in Prints'")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
        picture("j-project")
        func touch(_ button: XCUIElement) {
            // Rows out of sight are not there: down the list first, and then up it.
            _ = button.waitForExistence(timeout: 2)
            func seen() -> Bool { button.exists && button.frame.minY > 110 && button.frame.maxY < app.frame.height - 170 }
            for step in 0..<8 where !seen() { if step < 3 { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) } }
            guard button.exists else { return XCTFail("\(button) is missing") }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        // Each part is sliced by itself for its time, and the total follows.
        let total = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'All 6 parts: '")).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 400), "The time of all parts")
        picture("j-times")
        XCTAssertTrue(app.staticTexts["6 parts on 2 plates"].exists, "The plates")
        XCTAssertTrue(app.staticTexts["Same colour prints together. Tap a colour to select it."].waitForExistence(timeout: 60), "The slicer agrees")
        // The two large parts, which do not go together, and then one of them alone with a small one.
        touch(app.buttons["Select P4 frame"].firstMatch)
        touch(app.buttons["Select P5 cover"].firstMatch)
        Thread.sleep(forTimeInterval: 8)
        picture("j-toomany")
        XCTAssertFalse(app.buttons["Slice 2 together"].exists, "Two large parts do not go together")
        touch(app.buttons["Select P4 frame"].firstMatch)
        touch(app.buttons["Select P6 plate"].firstMatch)
        Thread.sleep(forTimeInterval: 8)
        picture("j-recoloured")
        touch(app.buttons["Select P5 cover"].firstMatch)
        touch(app.buttons["Select P6 plate"].firstMatch)
        // Two parts together, sliced as they are.
        touch(app.buttons["Select P1 port tile"].firstMatch)
        touch(app.buttons["Select P3 slide"].firstMatch)
        picture("k-chosen")
        let slice = app.buttons["Slice 2 together"].firstMatch
        XCTAssertLessThan(slice.frame.maxY, app.buttons["Home"].firstMatch.frame.minY + 4, "The button stands over the tab bar")
        slice.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let save = app.buttons["Save to Prints"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 90))
        Thread.sleep(forTimeInterval: 12)
        picture("l-sliced")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Conflicts'")).firstMatch.exists, "The parts lie apart")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Layer by layer'")).firstMatch.exists, "The filament and order")
        XCTAssertTrue(app.buttons["Print"].exists, "Print it")
        // Without a printer it tells so, and nothing else happens.
        app.buttons["Send to SD card"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Try again"].firstMatch.waitForExistence(timeout: 40), "The banner")
        picture("l-sdcard")
        app.buttons["Close SD card message"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        picture("l-sdcard-closed")
        XCTAssertTrue(save.exists, "The banner goes, the page stays")
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        Thread.sleep(forTimeInterval: 6)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Prints' AND NOT (label CONTAINS 'Save')")).firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        picture("m-project-sliced")
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Names changed and things deleted, by every way there is, while the times are still being worked out.
    @MainActor
    func testEdit() {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-OrcinusOpen", Fixtures.path("tests/project/Window_vent-9.zip")]
        app.launch()
        func picture(_ name: String) {
            Thread.sleep(forTimeInterval: 1)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.drawnScreenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        let title = app.staticTexts["Archive preview"]
        for _ in 0..<40 where !title.exists {
            if app.alerts.buttons["No"].exists { app.alerts.buttons["No"].tap() }
            chooseA1(app, { _ in })
            _ = title.waitForExistence(timeout: 3)
        }
        app.buttons["Save"].firstMatch.tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Saved in Prints'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 20))
        saved.tap()
        Thread.sleep(forTimeInterval: 3)
        func tap(_ element: XCUIElement, _ what: String) {
            guard element.waitForExistence(timeout: 6) else {
                picture("missing-" + what)
                return XCTFail("\(what) is missing")
            }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1.2)
        }
        func type(_ text: String, _ shot: String) {
            let field = app.textFields.firstMatch
            guard field.waitForExistence(timeout: 6) else {
                picture("missing-field-" + shot)
                return XCTFail("No field: \(shot)")
            }
            XCTAssertNotEqual(field.value as? String, "Name", "It starts with the name it has: \(shot)")
            picture(shot)
            tap(app.buttons["Clear the name"].firstMatch, "clear " + shot)
            field.typeText(text)
            picture(shot + "-typed")
            tap(app.buttons["Save"].firstMatch, "save " + shot)
        }
        func gone(_ name: String) {
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertFalse(app.buttons["Select " + name].exists, "\(name) is gone")
        }
        tap(app.buttons["More for P1 port tile"].firstMatch, "menu")
        picture("n-menu")
        tap(app.buttons["Rename"].firstMatch, "rename")
        type("Left tile", "n-rename")
        XCTAssertTrue(app.buttons["Select Left tile"].waitForExistence(timeout: 5), "The part has its new name")
        // By a long press.
        app.staticTexts["Left tile"].firstMatch.press(forDuration: 1.2)
        tap(app.buttons["Rename"].firstMatch, "rename by a long press")
        type("Right tile", "n-long")
        XCTAssertTrue(app.buttons["Select Right tile"].waitForExistence(timeout: 5), "And another")
        picture("n-renamed")
        tap(app.buttons["More for P2 tile 200"].firstMatch, "menu of the second")
        tap(app.buttons["Delete"].firstMatch, "delete")
        picture("n-delete")
        tap(app.alerts.buttons["Delete"].firstMatch, "delete, sure")
        gone("P2 tile 200")
        picture("n-deleted")
        // A list of what comes next, from the ticks and from the menu.
        tap(app.buttons["Select Right tile"].firstMatch, "tick")
        tap(app.buttons["Select P3 slide"].firstMatch, "tick another")
        picture("n-ticked")
        tap(app.buttons["Add to Up next"].firstMatch, "to the list")
        tap(app.buttons["More for P6 plate"].firstMatch, "menu of the sixth")
        tap(app.buttons["Add to Up next"].firstMatch, "to the list by the menu")
        picture("n-listed")
        func page(_ name: String) { tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch, "page " + name) }
        page("Up next")
        picture("o-list")
        XCTAssertTrue(app.staticTexts["1. Right tile"].exists && app.staticTexts["3. P6 plate"].exists, "The list in its order")
        let handles = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        let buttons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        let grips = buttons.count > 0 ? buttons : handles
        if grips.count >= 3 {
            grips.element(boundBy: 2).press(forDuration: 0.6, thenDragTo: grips.element(boundBy: 0))
            Thread.sleep(forTimeInterval: 1.5)
        } else { XCTFail("No handles to drag by") }
        picture("o-moved")
        XCTAssertTrue(app.staticTexts["1. P6 plate"].exists, "Dragged to the top")
        tap(app.buttons["Take P3 slide off the list"].firstMatch, "off the list")
        picture("o-removed")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'P3 slide'")).firstMatch.exists, "Off the list")
        // A swipe goes to the next page, and back.
        app.staticTexts["1. P6 plate"].firstMatch.swipeLeft()
        Thread.sleep(forTimeInterval: 1.5)
        picture("o-swiped")
        XCTAssertTrue(app.buttons["Select P3 slide"].exists, "All parts, by a swipe")
        page("Window vent PETG")
        tap(app.buttons["More for Right tile"].firstMatch, "menu of the first")
        tap(app.buttons["Mark as printed"].firstMatch, "mark as printed")
        picture("o-done")
        XCTAssertTrue(app.staticTexts["1 printed · 4 left"].exists, "What is printed and what is left")
        page("Printed")
        picture("o-printed")
        tap(app.buttons["Print Right tile again"].firstMatch, "again")
        page("Up next")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Right tile'")).firstMatch.waitForExistence(timeout: 5), "Once more on the list")
        picture("o-again")
        page("Window vent PETG")
        tap(app.buttons["More for Window vent PETG"].firstMatch, "menu of the folder")
        tap(app.buttons["Rename folder"].firstMatch, "rename the folder")
        type("Avalon vent", "n-folder")
        XCTAssertTrue(app.buttons["More for Avalon vent"].waitForExistence(timeout: 5), "The folder has its new name")
        picture("n-folder-renamed")
        tap(app.buttons["More for Avalon vent"].firstMatch, "menu of the folder again")
        tap(app.buttons["Delete folder"].firstMatch, "delete the folder")
        picture("n-folder-delete")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'everything in it'")).firstMatch, "with all in it")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Avalon vent'")).firstMatch.exists, "No folder any more")
        gone("P4 frame")
        picture("n-folder-deleted")
    }

    @MainActor
    private func chooseA1(_ app: XCUIApplication, _ picture: (String) -> Void) {
        guard app.navigationBars["Printer Selection"].waitForExistence(timeout: 30) else { return }
        UITestRun.setupChecked = true
        // The profiles are read first, which draws the page anew.
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'A1' AND NOT (label CONTAINS 'mini')")).firstMatch
        let search = app.textFields.firstMatch
        for _ in 0..<8 where !card.exists {
            Thread.sleep(forTimeInterval: 5)
            search.tap()
            guard app.keyboards.firstMatch.waitForExistence(timeout: 8) else { continue }
            search.typeText("Lab A1")
            _ = card.waitForExistence(timeout: 8)
        }
        picture("0-setup")
        XCTAssertTrue(card.waitForExistence(timeout: 20), "The A1 is offered")
        card.tap()
        app.buttons["Next"].tap()
        XCTAssertTrue(app.navigationBars["Filament Selection"].waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 2)
        let finish = app.buttons["Finish"]
        for _ in 0..<5 where !finish.exists {
            app.buttons["Next"].tap()
            _ = finish.waitForExistence(timeout: 5)
        }
        finish.tap()
        XCTAssertTrue(app.buttons["Home"].waitForExistence(timeout: 60))
    }
}
