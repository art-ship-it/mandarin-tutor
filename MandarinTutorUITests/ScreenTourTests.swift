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
        nameField.typeText(name)
        let pinField = app.secureTextFields["4–8 digits"]
        pinField.tap()
        pinField.typeText(pin)
        let confirm = app.secureTextFields["Confirm PIN"]
        confirm.tap()
        confirm.typeText(pin)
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
        for title in ["Dictionary", "Voice", "Say it", "Vocabulary", "Homework", "Progress", "Reading", "Listening"] {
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
        let field = app.secureTextFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("9999")
        // While the PIN sheet is open there are two buttons with this label; the sheet's is the last.
        unlockButtons.element(boundBy: unlockButtons.count - 1).tap()
        shot("wrong-pin")
        XCTAssertFalse(element("dashboard.Dictionary").exists, "A wrong PIN must not unlock the profile")

        field.tap()
        field.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 1) { app.menuItems["Select All"].tap() }
        field.typeText(pin)
        unlockButtons.element(boundBy: unlockButtons.count - 1).tap()
        XCTAssertTrue(app.staticTexts["Welcome,"].waitForExistence(timeout: 10))
        XCTAssertTrue(scrollTo(element("dashboard.Dictionary")), "The right PIN did not unlock the profile")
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
}
