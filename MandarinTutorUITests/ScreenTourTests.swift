import XCTest

/// Opens every main screen of the app in portrait and landscape, takes a screenshot of each,
/// and fails if a screen does not open or cannot be closed. The app starts from an empty
/// in-memory store (`-uiTesting`), so nothing is saved and no real data is involved.
final class ScreenTourTests: XCTestCase {
    private var app: XCUIApplication!
    private let pin = "2468"

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
    }

    override func tearDownWithError() throws {
        app.terminate()  // each test must start a fresh process, or learners from earlier tests would still exist
        XCUIDevice.shared.orientation = .portrait
    }

    /// Scrolls the main page until the element is on screen (lazy grids only load what is visible).
    private func scrollTo(_ target: XCUIElement, maxSwipes: Int = 8) -> Bool {
        let page = app.scrollViews.firstMatch
        var swipes = 0
        while !(target.exists && target.isHittable) && swipes < maxSwipes {
            page.swipeUp(velocity: .slow)
            swipes += 1
        }
        return target.exists && target.isHittable
    }

    // MARK: helpers

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    @discardableResult
    private func closeSheet(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        for label in ["Done", "Close", "Cancel"] {
            let candidate = app.navigationBars.buttons[label].firstMatch
            if candidate.exists && candidate.isHittable {
                candidate.tap()
                return true
            }
        }
        for label in ["Done", "Close", "Cancel"] {
            let candidate = app.buttons[label].firstMatch
            if candidate.exists && candidate.isHittable {
                candidate.tap()
                return true
            }
        }
        XCTFail("No Done, Close or Cancel button to leave the screen", file: file, line: line)
        return false
    }

    private func createLearner(name: String) {
        let add = button(containing: "Add a learner")
        XCTAssertTrue(add.waitForExistence(timeout: 15), "The welcome screen has no “Add a learner” button")
        add.tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name + "\n")
        enterPIN(pin)
        let confirmRow = app.buttons["pin.confirm"]
        XCTAssertTrue(confirmRow.waitForExistence(timeout: 5), "The built-in PIN keypad is missing")
        confirmRow.tap()
        enterPIN(pin)
        shot("create-learner")
        let save = app.buttons["Save"]
        XCTAssertTrue(save.isHittable, "Save is not tappable (is it covered by the keyboard?)")
        save.tap()
        let sheet = app.navigationBars["New profile"]
        let gone = NSPredicate(format: "exists == false")
        let closed = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: gone, object: sheet)], timeout: 10)
        if closed != .completed {
            XCTFail("The New profile sheet stayed open after Save")
            dumpScreen("after-save")
        }
    }

    /// Types digits on the app's own keypad (there is no system keyboard for PINs).
    private func enterPIN(_ digits: String, file: StaticString = #filePath, line: UInt = #line) {
        for digit in digits {
            let key = app.buttons["keypad.\(digit)"]
            XCTAssertTrue(key.waitForExistence(timeout: 5), "Keypad key \(digit) is missing", file: file, line: line)
            key.tap()
        }
    }

    private func clearPIN(file: StaticString = #filePath, line: UInt = #line) {
        let clear = app.buttons["keypad.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "Keypad Clear key is missing", file: file, line: line)
        clear.tap()
    }

    /// Prints what is on screen so a failing CI run can be understood without the screenshots.
    private func dumpScreen(_ label: String) {
        let texts = app.staticTexts.allElementsBoundByIndex.prefix(40).map { $0.label }
        let buttons = app.buttons.allElementsBoundByIndex.prefix(40).map { $0.label }
        print("SCREEN-DUMP[\(label)] texts=\(texts) buttons=\(buttons)")
        print("SCREEN-TREE[\(label)] \(String(app.debugDescription.prefix(6000)))")
    }

    private func visit(_ title: String) {
        XCTContext.runActivity(named: "Open \(title)") { _ in
            let tile = element("dashboard.\(title)")
            guard scrollTo(tile) else {
                XCTFail("Dashboard tile “\(title)” is missing or cannot be reached")
                dumpScreen("missing-\(title)")
                return
            }
            tile.tap()
            Thread.sleep(forTimeInterval: 1.5)
            shot(title.lowercased().replacingOccurrences(of: " ", with: "-"))
            XCTAssertTrue(app.state == .runningForeground, "\(title) crashed the app")
            closeSheet()
            XCTAssertTrue(tile.waitForExistence(timeout: 5), "Could not return to the dashboard from \(title)")
        }
    }

    private func tour(orientation: UIDeviceOrientation, label: String) {
        XCUIDevice.shared.orientation = orientation
        app.launch()
        shot("\(label)-welcome")
        createLearner(name: "Mina")
        XCTAssertTrue(app.staticTexts["Welcome,"].waitForExistence(timeout: 15), "The learner's page did not open after saving")
        shot("\(label)-dashboard")
        for title in ["Dictionary", "Voice", "Say it", "Vocabulary", "Homework", "Progress", "Reading", "Listening", "Course", "Milestones", "Writing sheets"] {
            visit(title)
        }
    }

    // MARK: tests

    func testTourInPortrait() {
        tour(orientation: .portrait, label: "portrait")
    }

    func testTourInLandscape() {
        tour(orientation: .landscapeLeft, label: "landscape")
    }

    func testLockAndWrongPinThenUnlock() {
        app.launch()
        createLearner(name: "Mina")
        XCTAssertTrue(app.staticTexts["Welcome,"].waitForExistence(timeout: 15))
        XCTAssertTrue(scrollTo(element("dashboard.Dictionary")), "The study tiles are not reachable")
        let lock = button(containing: "Lock Mina")
        XCTAssertTrue(lock.waitForExistence(timeout: 5), "No lock button for the active learner")
        lock.tap()

        let unlockButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Unlock profile"))
        XCTAssertTrue(unlockButtons.firstMatch.waitForExistence(timeout: 5))
        unlockButtons.firstMatch.tap()
        enterPIN("9999")
        // While the PIN sheet is open there are two buttons with this label; the sheet's is the last.
        app.buttons["pin.unlock"].firstMatch.tap()
        shot("wrong-pin")
        XCTAssertFalse(element("dashboard.Dictionary").exists, "A wrong PIN must not unlock the profile")

        clearPIN()
        enterPIN(pin)
        app.buttons["pin.unlock"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Welcome,"].waitForExistence(timeout: 10))
        XCTAssertTrue(scrollTo(element("dashboard.Dictionary")), "The right PIN did not unlock the profile")
    }

    func testLearnerWithoutPinOpensWithOneTapAndCanBeDeleted() {
        app.launch()
        let add = button(containing: "Add a learner")
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        let nameField = app.textFields["Name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText("Open" + "\n")
        let toggle = app.switches["profile.usesPIN"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "No switch to turn the PIN off")
        // Tap the switch itself (right-hand end of the row), not the middle of the label.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: app.buttons["keypad.1"])], timeout: 5) == .completed,
            "The keypad should disappear when the PIN is off"
        )
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Welcome,"].waitForExistence(timeout: 15), "A profile without a PIN did not open")

        // Lock it, then open it again with one tap and no PIN.
        let lock = button(containing: "Lock Open")
        XCTAssertTrue(lock.waitForExistence(timeout: 5))
        lock.tap()
        let open = app.buttons.matching(NSPredicate(format: "label == %@", "Open profile")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "A profile without a PIN should say “Open profile”")
        open.tap()
        XCTAssertTrue(app.staticTexts["Welcome,"].waitForExistence(timeout: 10))

        // Delete it: the profile list asks first, then removes the learner.
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(scrollTo(delete), "The profile list has no Delete button for the open learner")
        delete.tap()
        let confirm = app.alerts.buttons["Delete profile and its data"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Deleting did not ask for confirmation")
        confirm.tap()
        XCTAssertTrue(button(containing: "Add a learner").waitForExistence(timeout: 10), "The learner was not deleted")
        let remaining = app.buttons.matching(NSPredicate(format: "label == %@", "Open profile")).firstMatch
        XCTAssertTrue(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: remaining)], timeout: 10) == .completed,
            "The deleted learner is still listed"
        )
    }

    func testNewLearnerStartsWithNoHomework() {
        app.launch()
        createLearner(name: "Mina")
        XCTAssertTrue(scrollTo(element("dashboard.Homework")), "The Homework tile is not reachable")
        element("dashboard.Homework").tap()
        // The assignments list is below the creation form inside the sheet, and lists load lazily.
        let empty = app.staticTexts["No homework yet"]
        var swipes = 0
        while !empty.exists && swipes < 8 {
            app.windows.firstMatch.swipeUp(velocity: .slow)
            swipes += 1
        }
        XCTAssertTrue(empty.exists, "A new learner should have no homework")
        shot("homework-empty")
        closeSheet()
    }

    func testWritingLabOpensAndAcceptsAStroke() {
        app.launch()
        createLearner(name: "Mina")
        let open = button(containing: "Writing lab")
        XCTAssertTrue(scrollTo(open), "The Writing lab button is not reachable")
        open.tap()
        let canvas = element("writing-canvas")
        XCTAssertTrue(canvas.waitForExistence(timeout: 15) || scrollTo(canvas), "The writing canvas did not appear")
        XCTAssertTrue(scrollToInSheet(canvas), "The writing canvas is not reachable")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.75))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertEqual(app.state, .runningForeground, "The app quit while drawing")
        shot("writing-lab-after-stroke")
        let clear = app.buttons["Clear"]
        if clear.exists { clear.tap() }
        XCTAssertEqual(app.state, .runningForeground)
        closeSheet()
    }

    private func scrollToInSheet(_ target: XCUIElement, maxSwipes: Int = 8) -> Bool {
        var swipes = 0
        while !(target.exists && target.isHittable) && swipes < maxSwipes {
            app.windows.firstMatch.swipeUp(velocity: .slow)
            swipes += 1
        }
        return target.exists && target.isHittable
    }
}
