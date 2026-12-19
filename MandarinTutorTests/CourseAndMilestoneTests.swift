import CoreData
import XCTest
@testable import MandarinTutor

private struct ListSource: CourseSource {
    let words: [String]
    let characters: [String]

    func nextItems(_ track: CourseTrack, from offset: Int, count: Int, excluding: Set<String>) async throws -> (headwords: [String], next: Int) {
        let list = track == .words ? words : characters
        var out: [String] = []
        var position = offset
        while position < list.count && out.count < count {
            if !excluding.contains(list[position]) { out.append(list[position]) }
            position += 1
        }
        return (out, position)
    }
}

final class CourseAndMilestoneTests: XCTestCase {
    private let source = ListSource(
        words: (0..<122_000).map { "w\($0)" },
        characters: (0..<10_985).map { "c\($0)" }
    )

    func testThirteenYearsOfDailyLessonsNeverRepeatAnything() async throws {
        var state = try CourseState.start(
            settings: CourseSettings(startLevel: "advanced", wordsPerDay: 10, charactersPerDay: 2),
            wordStart: 8_000,
            characterStart: 2_500
        )
        let known = Set((8_000..<8_300).map { "w\($0)" })
        var seen = Set<String>()
        for day in 1...(13 * 365) {
            let lesson = try await state.startNextDay(dayKey: "day-\(day)", known: known, source: source)
            for headword in lesson.headwords {
                XCTAssertTrue(seen.insert(headword).inserted, "\(headword) was handed out twice")
                XCTAssertFalse(known.contains(headword), "\(headword) was already known")
            }
            state.completeOpenDay(at: Date(timeIntervalSince1970: 1_800_000_000))
        }
        XCTAssertEqual(state.completedDays, 13 * 365)
        XCTAssertLessThanOrEqual(state.days.count, CourseState.lessonsKept)
        let data = try JSONEncoder.learner.encode(state)
        XCTAssertLessThan(data.count, 50_000, "Years of progress must stay small")
        XCTAssertEqual(try JSONDecoder.learner.decode(CourseState.self, from: data), state)
    }

    func testTheNextLessonWaitsForTheOpenOne() async throws {
        var state = try CourseState.start(
            settings: CourseSettings(startLevel: "starter", wordsPerDay: 5, charactersPerDay: 0),
            wordStart: 0,
            characterStart: 0
        )
        _ = try await state.startNextDay(dayKey: "a", known: [], source: source)
        do {
            _ = try await state.startNextDay(dayKey: "a", known: [], source: source)
            XCTFail("A second lesson was handed out before the first was finished")
        } catch {
            XCTAssertEqual(error as? CourseError, .previousDayUnfinished)
        }
    }

    func testInvalidPaceIsRejected() {
        XCTAssertThrowsError(try CourseState.start(
            settings: CourseSettings(startLevel: "starter", wordsPerDay: 0, charactersPerDay: 0),
            wordStart: 0,
            characterStart: 0
        ))
    }

    func testRunningOutOfMaterialIsReported() async throws {
        var state = try CourseState.start(
            settings: CourseSettings(startLevel: "everything", wordsPerDay: 50, charactersPerDay: 0),
            wordStart: 121_990,
            characterStart: 0
        )
        _ = try await state.startNextDay(dayKey: "a", known: [], source: source)
        state.completeOpenDay(at: Date())
        do {
            _ = try await state.startNextDay(dayKey: "b", known: [], source: source)
            XCTFail("There should be nothing left")
        } catch {
            XCTAssertEqual(error as? CourseError, .exhausted)
        }
    }

    /// The real bundled dictionary has enough for thirteen years at the default pace, starting anywhere
    /// up to the advanced level, and course lessons come out of it in a stable order.
    func testBundledDictionaryCoversThirteenYears() async throws {
        let store = DictionaryStore.shared
        let words = try await store.studyCount(.words)
        let characters = try await store.studyCount(.characters)
        let days = 13 * 365
        for band in [PracticeBand.starter, .elementary, .intermediate, .advanced] {
            XCTAssertGreaterThan(words - band.positions(for: .words).lowerBound, days * 10, "\(band) runs out of words")
        }
        XCTAssertGreaterThan(characters, 5_000)

        let dictionarySource = DictionaryCourseSource(store: store)
        let first = try await dictionarySource.nextItems(.words, from: 8_000, count: 10, excluding: [])
        let again = try await dictionarySource.nextItems(.words, from: 8_000, count: 10, excluding: [])
        XCTAssertEqual(first.headwords, again.headwords)
        XCTAssertEqual(first.headwords.count, 10)
        XCTAssertGreaterThan(first.next, 8_000)
        let following = try await dictionarySource.nextItems(.words, from: first.next, count: 10, excluding: [])
        XCTAssertTrue(Set(first.headwords).isDisjoint(with: following.headwords))
    }

    func testMilestonesAreEarnedOnceAndKeepTheirDate() {
        var ledger = MilestoneLedger()
        var snapshot = LearningSnapshot()
        snapshot.words = 120
        snapshot.streak = 8
        let first = Date(timeIntervalSince1970: 1_000)
        let earned = ledger.update(with: snapshot, now: first)
        XCTAssertEqual(Set(earned.map(\.id)), ["words.1", "words.10", "words.50", "words.100", "streak.3", "streak.7"])
        XCTAssertTrue(ledger.update(with: snapshot, now: Date(timeIntervalSince1970: 2_000)).isEmpty)
        XCTAssertEqual(ledger.earnedAt["words.100"], first)
        snapshot.words = 250
        XCTAssertEqual(ledger.update(with: snapshot, now: Date(timeIntervalSince1970: 3_000)).map(\.id), ["words.250"])
    }

    func testMilestoneCatalogueIsConsistent() {
        let ids = MilestoneCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertGreaterThanOrEqual(ids.count, 50)
        XCTAssertNotNil(MilestoneCatalog.milestone(id: "course.4745"))
    }

    func testStudyTimeOnlyCountsRealActivity() {
        var meter = ActivityMeter()
        let start = Date(timeIntervalSince1970: 10_000)
        XCTAssertEqual(meter.credit(at: start), ActivityMeter.firstEventCredit)
        XCTAssertEqual(meter.credit(at: start.addingTimeInterval(30)), 30)
        // A screen left open for an hour earns one pause credit, not an hour.
        XCTAssertEqual(meter.credit(at: start.addingTimeInterval(30 + 3_600)), ActivityMeter.firstEventCredit)
    }

    func testLearnerLocalDataIsPerLearnerAndErasable() throws {
        let suite = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let store = LearnerLocalStore(defaults: suite)
        let a = UUID()
        let b = UUID()
        try store.save(MilestoneLedger(earnedAt: ["words.1": Date(timeIntervalSince1970: 5)]), "milestones", for: a)
        try store.save(MilestoneLedger(), "milestones", for: b)
        XCTAssertEqual(store.removeAll(for: a), 1)
        XCTAssertNil(store.load(MilestoneLedger.self, "milestones", for: a))
        XCTAssertNotNil(store.load(MilestoneLedger.self, "milestones", for: b))
    }

    @MainActor
    func testProfilesCanHaveNoPin() throws {
        let controller = try PersistenceController(inMemory: true)
        let repository = AccountRepository(context: controller.viewContext)
        let open = try repository.createAccount(name: "No PIN")
        XCTAssertFalse(open.hasPIN)
        XCTAssertTrue(try repository.authenticate(accountID: open.id, pin: ""))
        let locked = try repository.createAccount(name: "With PIN", pin: "4321")
        XCTAssertTrue(locked.hasPIN)
        XCTAssertFalse(try repository.authenticate(accountID: locked.id, pin: "1111"))
        // A PIN can be added later and removed again.
        _ = try repository.updateAccount(open.id, name: "No PIN", newPIN: "2468")
        XCTAssertTrue(open.hasPIN)
        XCTAssertFalse(try repository.authenticate(accountID: open.id, pin: "0000"))
        _ = try repository.updateAccount(open.id, name: "No PIN", newPIN: nil, removePIN: true)
        XCTAssertFalse(open.hasPIN)
        XCTAssertTrue(try repository.authenticate(accountID: open.id, pin: ""))
    }
}
