import XCTest
@testable import MandarinTutor

final class PINKeypadTests: XCTestCase {
    func testDigitsAreAppendedInOrder() {
        var pin = ""
        for digit in [4, 0, 7, 2] {
            pin = PINRules.applying(.digit(digit), to: pin) ?? pin
        }
        XCTAssertEqual(pin, "4072")
    }

    func testNoMoreThanEightDigitsAreAccepted() {
        var pin = ""
        for _ in 0..<12 { pin = PINRules.applying(.digit(1), to: pin) ?? pin }
        XCTAssertEqual(pin.count, 8)
        XCTAssertNil(PINRules.applying(.digit(2), to: pin))
    }

    func testDeleteRemovesOnlyTheLastDigitAndDoesNothingWhenEmpty() {
        XCTAssertEqual(PINRules.applying(.delete, to: "1234"), "123")
        XCTAssertNil(PINRules.applying(.delete, to: ""))
    }

    func testClearEmptiesTheEntry() {
        XCTAssertEqual(PINRules.applying(.clear, to: "98765"), "")
        XCTAssertNil(PINRules.applying(.clear, to: ""))
    }

    func testOnlyDigitsZeroToNineAreAccepted() {
        XCTAssertNil(PINRules.applying(.digit(10), to: ""))
        XCTAssertNil(PINRules.applying(.digit(-1), to: ""))
        XCTAssertEqual(PINRules.applying(.digit(0), to: ""), "0")
    }

    func testValidLengthsAndCharacters() {
        XCTAssertFalse(PINRules.isValid("123"))
        XCTAssertTrue(PINRules.isValid("1234"))
        XCTAssertTrue(PINRules.isValid("12345678"))
        XCTAssertFalse(PINRules.isValid("123456789"))
        XCTAssertFalse(PINRules.isValid("12a4"))
        XCTAssertFalse(PINRules.isValid("١٢٣٤"), "Only ASCII digits are accepted")
    }

    @MainActor
    func testKeypadRulesMatchWhatTheRepositoryAccepts() throws {
        // The keypad can produce any 4–8 digit PIN, and the repository must accept all of them.
        let controller = try PersistenceController(inMemory: true)
        let repository = AccountRepository(context: controller.viewContext)
        for length in PINRules.minimumLength...PINRules.maximumLength {
            let pin = String(repeating: "7", count: length)
            let account = try repository.createAccount(name: "Learner \(length)", pin: pin)
            XCTAssertTrue(try repository.authenticate(accountID: account.id, pin: pin))
        }
    }
}
