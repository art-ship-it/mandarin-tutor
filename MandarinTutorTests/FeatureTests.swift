import CoreData
import Foundation
import PDFKit
import XCTest
@testable import MandarinTutor

@MainActor
final class FeatureTests: XCTestCase {
    private var persistence: PersistenceController!
    private var repository: AccountRepository!
    private var learning: LearningRepository!

    override func setUpWithError() throws {
        persistence = try PersistenceController(inMemory: true)
        repository = AccountRepository(context: persistence.viewContext)
        learning = LearningRepository(context: persistence.viewContext)
    }

    override func tearDownWithError() throws {
        learning = nil
        repository = nil
        persistence = nil
    }

    // MARK: - Chat

    func testOnlyTheLatestTurnsAreSentAndTheyStartWithTheLearner() {
        let turns = (0..<31).map { ChatTurn(role: $0.isMultiple(of: 2) ? "user" : "assistant", content: "\($0)") }

        let prompt = ChatHistory.prompt(from: turns)

        XCTAssertEqual(prompt.first?.role, "user")
        XCTAssertEqual(prompt.last?.content, "30")
        XCTAssertLessThanOrEqual(prompt.count, ChatHistory.sentTurnLimit)
        XCTAssertEqual(turns.count, 31, "The screen keeps the whole conversation")
        XCTAssertTrue(ChatHistory.awaitsReply(turns))
        XCTAssertFalse(ChatHistory.awaitsReply(Array(turns.dropLast())))
    }

    func testMemoryTagsAreRemovedFromRepliesAndSensitiveDetailsAreNotKept() {
        let reply = TutorReply.parse(
            """
            好的！

            [[remember: goal: wants to order food]]
            [[remember: difficulty: third tones]]
            [[remember: note: phone is 07700900123]]
            """
        )

        XCTAssertEqual(reply.text, "好的！")
        XCTAssertEqual(reply.memories, [
            TutorReply.Memory(kind: .goal, content: "wants to order food"),
            TutorReply.Memory(kind: .weakness, content: "third tones")
        ])
        XCTAssertEqual(TutorReply.parse("你好 [[remember: goal: cut off").text, "你好")
    }

    func testModelMarkdownIsReadableAndLinksAreNotTappable() {
        let text = TutorMarkdown.attributed("## Tones\n- **mā** is level\n[more](https://example.com)")

        XCTAssertEqual(String(text.characters), "Tones\n• mā is level\nmore")
        XCTAssertFalse(text.runs.contains { $0.link != nil })
    }

    func testDeletingAConversationIsLimitedToItsOwner() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let session = try repository.createSession(for: mina.id, title: "Tea")
        _ = try repository.createMessage(in: session.id, for: mina.id, role: "user", content: "茶")

        XCTAssertThrowsError(try repository.deleteSession(session.id, accountID: leo.id))
        XCTAssertEqual(try repository.sessions(for: mina.id).count, 1)

        try repository.deleteSession(session.id, accountID: mina.id)
        XCTAssertTrue(try repository.sessions(for: mina.id).isEmpty)
        let messages = NSFetchRequest<NSManagedObject>(entityName: "TutorMessage")
        XCTAssertEqual(try persistence.viewContext.count(for: messages), 0)
    }

    // MARK: - Memory, study time and locking

    func testTutorMemoryIsPrivateToEachLearner() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let saved = try XCTUnwrap(learning.addMemory(for: mina.id, kind: .interest, content: "Cooking"))

        XCTAssertNil(try learning.addMemory(for: mina.id, kind: .note, content: "cooking"))
        XCTAssertTrue(try learning.tutorContext(for: mina.id).contains("Cooking"))
        XCTAssertFalse(try learning.tutorContext(for: leo.id).contains("Cooking"))

        try learning.deleteMemory(memoryID: saved.id, accountID: leo.id)
        XCTAssertEqual(try learning.memories(for: mina.id).count, 1)
        try learning.deleteMemory(memoryID: saved.id, accountID: mina.id)
        XCTAssertTrue(try learning.memories(for: mina.id).isEmpty)
    }

    func testStudyTimeAddsUpPerLearnerAndIgnoresGlances() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = StudyClock()

        clock.start(at: start)
        XCTAssertEqual(clock.stop(at: start.addingTimeInterval(2)), 0)
        clock.start(at: start)
        XCTAssertEqual(clock.stop(at: start.addingTimeInterval(90)), 90)
        XCTAssertEqual(clock.stop(at: start.addingTimeInterval(500)), 0)
        clock.start(at: start)
        XCTAssertEqual(clock.stop(at: start.addingTimeInterval(86_400)), Int(StudyClock.longestStretch))

        try learning.recordStudyTime(for: mina.id, seconds: 90, now: start)
        try learning.recordStudyTime(for: mina.id, seconds: 30, now: start)
        XCTAssertEqual(try learning.studySeconds(for: mina.id, on: start), 120)
        XCTAssertEqual(try learning.studySeconds(for: leo.id, on: start), 0)
    }

    func testRepeatedWrongPINsLockTheProfileForAWhile() throws {
        let learner = try repository.createAccount(name: "Mina", pin: "1234")
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        for _ in 0..<5 {
            XCTAssertFalse(try repository.authenticate(accountID: learner.id, pin: "0000", now: now))
        }
        XCTAssertThrowsError(try repository.authenticate(accountID: learner.id, pin: "1234", now: now))
        XCTAssertTrue(
            try repository.authenticate(accountID: learner.id, pin: "1234", now: now.addingTimeInterval(31))
        )
    }

    func testTheProfileLocksOnlyAfterALongTimeInTheBackground() {
        let now = Date()

        XCTAssertFalse(AccountHomeView.shouldLock(backgroundedAt: nil, now: now))
        XCTAssertFalse(AccountHomeView.shouldLock(backgroundedAt: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(AccountHomeView.shouldLock(backgroundedAt: now.addingTimeInterval(-301), now: now))
    }

    func testOnlyFilesMadeForSharingAreRemovedOnLock() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["MandarinTutor-Homework-1.pdf", "mandarin-tutor-export-1.json", "keep.txt"] {
            try Data([1]).write(to: directory.appendingPathComponent(name))
        }

        TemporaryExports.removeAll(in: directory)

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["keep.txt"])
    }

    // MARK: - Voice

    func testRepliesAreSplitByLanguageAndPinyinIsNotReadAloud() {
        let segments = SpeechSegmenter.segments(
            from: "**你好！** (Nǐ hǎo!) That means hello.",
            includeEnglish: true
        )

        XCTAssertEqual(segments, [
            SpeechSegment(language: .mandarin, text: "你好！"),
            SpeechSegment(language: .english, text: "That means hello.")
        ])
        XCTAssertEqual(
            SpeechSegmenter.segments(from: "你好！ Hello", includeEnglish: false),
            [SpeechSegment(language: .mandarin, text: "你好！")]
        )
    }

    func testPronunciationCheckMarksOnlyTheMissedCharacters() {
        let result = PronunciationCheck.compare(target: "我喜欢喝茶", heard: "我喜喝茶。")

        XCTAssertEqual(result.map(\.recognised), [true, true, false, true, true])
        XCTAssertEqual(ToneAdvice.syllables(in: "nǐ hǎo ma").map(\.tone), [3, 3, 5])
        XCTAssertNotNil(ToneAdvice.sandhiNote(for: ToneAdvice.syllables(in: "nǐ hǎo")))
    }

    func testOnlyTheLatestSpokenWordsAreMarkedAsVoicePractice() {
        let prompt = VoicePracticeView.voicePrompt(from: [
            ChatTurn(role: "user", content: "你好"),
            ChatTurn(role: "assistant", content: "你好！"),
            ChatTurn(role: "user", content: "我喝茶")
        ])

        XCTAssertEqual(prompt.first?.content, "你好")
        XCTAssertTrue(prompt.last?.content.hasPrefix("Voice practice:") == true)
        XCTAssertTrue(prompt.last?.content.hasSuffix("我喝茶") == true)
    }

    func testDeniedPermissionExplainsWhatToChange() async {
        let speech = MandarinSpeechController(requestPermission: { .microphoneDenied })

        await speech.startListening(localeIdentifier: "zh-CN")

        XCTAssertFalse(speech.isListening)
        XCTAssertTrue(speech.needsPermissionSettings)
        XCTAssertEqual(speech.errorMessage, VoicePermission.microphoneDenied.message)
    }

    func testClosingWhilePermissionIsBeingAskedDoesNotStartTheMicrophone() async {
        let asked = expectation(description: "permission requested")
        let gate = PermissionGate()
        let speech = MandarinSpeechController(requestPermission: {
            asked.fulfill()
            return await gate.wait()
        })

        let start = Task { await speech.startListening(localeIdentifier: "en-GB") }
        await fulfillment(of: [asked], timeout: 5)
        speech.stopAndReset()
        await gate.open(.granted)
        await start.value

        XCTAssertFalse(speech.isListening)
        XCTAssertNil(speech.errorMessage)
    }

    private actor PermissionGate {
        private var continuation: CheckedContinuation<VoicePermission, Never>?
        private var decided: VoicePermission?

        func wait() async -> VoicePermission {
            if let decided { return decided }
            return await withCheckedContinuation { continuation = $0 }
        }

        func open(_ permission: VoicePermission) {
            decided = permission
            continuation?.resume(returning: permission)
            continuation = nil
        }
    }

    // MARK: - Offline dictionary, homework and worksheets

    func testTheBundledDictionaryIsSearchableOffline() async throws {
        let store = DictionaryStore.shared

        let byCharacters = try await store.search("你好")
        let byPinyin = try await store.search("ni hao")
        let byEnglish = try await store.search("tea")
        let characterCount = try await store.studyCount(.characters)

        XCTAssertEqual(byCharacters.first?.simplified, "你好")
        XCTAssertTrue(byPinyin.contains { $0.simplified == "你好" })
        XCTAssertTrue(byEnglish.prefix(10).contains { $0.simplified == "茶" })
        XCTAssertGreaterThan(characterCount, 8_000)
    }

    func testEveryKindOfDictionaryHomeworkCanBeCreatedForOneLearner() async throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let store = DictionaryStore.shared
        let entries = try await store.nextStudyItems(.words, band: .starter, count: 10, excluding: [])
        let pool = try await store.randomStudyItems(.words, band: .starter, count: 30)
        XCTAssertEqual(entries.count, 10)

        for kind in DictionaryHomeworkKind.allCases {
            let assignment = try learning.createDictionaryHomework(
                for: mina.id,
                kind: kind,
                content: .words,
                entries: entries,
                distractorPool: pool
            )
            XCTAssertEqual(assignment.category, kind.category)
            if assignment.category == "quiz" {
                let questions = try JSONDecoder().decode([AIHomeworkQuestion].self, from: assignment.payloadJSON)
                XCTAssertEqual(questions.count, 10)
                for question in questions {
                    XCTAssertEqual(question.choices.filter { $0 == question.correctAnswer }.count, 1)
                    XCTAssertNotNil(question.vocabularyItemID)
                }
                let pdf = try HomeworkWorksheetPDFRenderer.makePDF(
                    title: assignment.title,
                    instructions: assignment.instructions,
                    questions: questions
                )
                let document = try XCTUnwrap(PDFDocument(data: pdf))
                XCTAssertGreaterThanOrEqual(document.pageCount, 2)
                let first = try XCTUnwrap(document.page(at: 0))
                XCTAssertEqual(first.bounds(for: .mediaBox).size, CGSize(width: 595, height: 842))
                XCTAssertFalse(first.string?.contains("Answer:") == true)
                XCTAssertTrue(document.string?.contains("Answer:") == true)
            } else {
                let words = try JSONDecoder().decode([HomeworkVocabularyWord].self, from: assignment.payloadJSON)
                XCTAssertEqual(words.map(\.simplified), entries.map(\.simplified))
            }
        }

        XCTAssertEqual(try learning.homework(for: mina.id).count, DictionaryHomeworkKind.allCases.count)
        XCTAssertEqual(try learning.vocabulary(for: mina.id).count, 10)
        XCTAssertTrue(try learning.homework(for: leo.id).isEmpty)
        XCTAssertTrue(try learning.vocabulary(for: leo.id).isEmpty)
    }

    func testChineseTextSurvivesIntoTheDictationAnswerKey() throws {
        let words = (0..<17).map { _ in
            HomeworkVocabularyWord(id: UUID(), simplified: "学习", traditional: "學習", pinyin: "xué xí", meaning: "to study")
        }

        let document = try XCTUnwrap(PDFDocument(data: DictationWorksheetPDFRenderer.makePDF(title: "学习", words: words)))

        XCTAssertEqual(document.pageCount, 6)
        let answerPage = try XCTUnwrap(document.page(at: 3)?.string)
        XCTAssertTrue(answerPage.contains("学习"))
    }

    func testSavedResultsStayWithTheirAssignmentAndLearner() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let assignment = try learning.createHomework(
            for: mina.id,
            title: "Quiz",
            category: "quiz",
            instructions: "Choose."
        )
        let line = HomeworkResultLine(
            prompt: "茶?",
            yourAnswer: "tea",
            correctAnswer: "tea",
            explanation: "茶 is tea.",
            isCorrect: true
        )

        XCTAssertThrowsError(
            try learning.saveHomeworkResult([line], assignmentID: assignment.id, accountID: leo.id)
        )
        try learning.saveHomeworkResult([line], assignmentID: assignment.id, accountID: mina.id)

        XCTAssertEqual(try JSONDecoder().decode([HomeworkResultLine].self, from: assignment.resultJSON), [line])
    }

    func testTypedMeaningsAcceptAnyListedSense() {
        XCTAssertTrue(AnswerMatcher.matchesMeaning("Study", "to learn; to study"))
        XCTAssertTrue(AnswerMatcher.matchesMeaning("a tea", "tea (drink); tea plant"))
        XCTAssertFalse(AnswerMatcher.matchesMeaning("coffee", "tea"))
        XCTAssertFalse(AnswerMatcher.matchesMeaning("", "tea"))
    }

    // MARK: - Handwriting

    func testStrokeCheckingUsesTheBundledStrokeData() async throws {
        let loaded = try await StrokeOrderRepository.shared.characterData(for: "你")
        let medians = try XCTUnwrap(loaded?.medians)
        // The data has y pointing up; drawing on screen has y pointing down.
        let traced = medians.map { stroke in stroke.map { CGPoint(x: $0[0], y: 900 - $0[1]) } }

        let exact = StrokeComparison.compare(drawn: traced, medians: medians)
        let reversed = StrokeComparison.compare(drawn: traced.reversed(), medians: medians)
        let unfinished = StrokeComparison.compare(drawn: Array(traced.dropLast()), medians: medians)

        XCTAssertEqual(exact.score, 1, accuracy: 0.001)
        XCTAssertLessThan(reversed.score, exact.score)
        XCTAssertEqual(unfinished.missingCount, 1)
        XCTAssertTrue(loaded?.strokes.allSatisfy { !StrokePathCommand.parse($0).isEmpty } == true)
    }

    // MARK: - Backups and upgrades

    func testBackupsCarryTheNewRecordsAndOlderBackupsStillImport() throws {
        let source = try repository.createAccount(name: "Source", pin: "1234")
        let target = try repository.createAccount(name: "Target", pin: "5678")
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        try learning.addMemory(for: source.id, kind: .goal, content: "Travel to Chengdu")
        try learning.recordStudyTime(for: source.id, seconds: 300, now: day)
        let assignment = try learning.createHomework(
            for: source.id,
            title: "Quiz",
            category: "quiz",
            instructions: "Choose."
        )
        try learning.saveHomeworkResult(
            [HomeworkResultLine(prompt: "p", yourAnswer: "a", correctAnswer: "a", explanation: "e", isCorrect: true)],
            assignmentID: assignment.id,
            accountID: source.id
        )
        _ = try learning.saveWritingPractice(
            for: source.id,
            character: "茶",
            pinyin: "chá",
            meaning: "tea",
            drawingData: Data([1]),
            score: 0.75
        )
        let url = try repository.exportFile(for: source.id)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try Data(contentsOf: url)

        _ = try repository.importBackup(data, into: target.id)

        let restored = try repository.exportSnapshot(for: target.id)
        XCTAssertEqual(restored.memories?.map(\.content), ["Travel to Chengdu"])
        XCTAssertTrue(restored.studyDays?.map(\.seconds).contains(300) == true, "The 300 recorded seconds must come back (practice may add its own credit)")
        XCTAssertEqual(restored.characterPractices.map(\.score), [0.75])
        XCTAssertNotNil(restored.homework.first?.resultJSON)

        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        older.removeValue(forKey: "memories")
        older.removeValue(forKey: "studyDays")
        for key in ["homework", "characterPractices"] {
            let items = try XCTUnwrap(older[key] as? [[String: Any]])
            older[key] = items.map { item in
                item.filter { $0.key != "resultJSON" && $0.key != "score" || key == "homework" && $0.key == "score" }
            }
        }
        let olderTarget = try repository.createAccount(name: "Older", pin: "2468")
        XCTAssertNoThrow(
            try repository.importBackup(JSONSerialization.data(withJSONObject: older), into: olderTarget.id)
        )
    }

    func testDataFromTheFirstVersionOpensAfterUpgrading() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("upgrade-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Left for the system to remove: the store is still open when the test ends.
        let storeURL = directory.appendingPathComponent("Accounts.sqlite")
        let accountID = UUID()
        try writeFirstVersionStore(at: storeURL, accountID: accountID)

        let upgraded = try PersistenceController(storeURL: storeURL)
        let upgradedRepository = AccountRepository(context: upgraded.viewContext)
        let upgradedLearning = LearningRepository(context: upgraded.viewContext)

        let account = try XCTUnwrap(upgradedRepository.accounts.first)
        XCTAssertEqual(account.id, accountID)
        XCTAssertEqual(account.displayName, "Before")
        XCTAssertEqual(account.failedPINAttempts, 0)
        XCTAssertTrue(try upgradedLearning.memories(for: accountID).isEmpty)
        XCTAssertNoThrow(try upgradedLearning.recordStudyTime(for: accountID, seconds: 60))
    }

    private func writeFirstVersionStore(at url: URL, accountID: UUID) throws {
        let model = AccountModel.make()
        let addedAttributes = [
            "Account": ["failedPINAttempts", "pinLockedUntil"],
            "HomeworkAssignment": ["resultJSON"],
            "CharacterPractice": ["score"]
        ]
        model.entities = model.entities.filter { $0.name != "StudyDay" && $0.name != "TutorMemory" }
        for entity in model.entities {
            // Plain objects, so the app's classes stay tied to the current model only.
            entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
            entity.properties = entity.properties.filter { property in
                if property is NSRelationshipDescription {
                    return property.name != "studyDays" && property.name != "memories"
                }
                return !(addedAttributes[entity.name ?? ""] ?? []).contains(property.name)
            }
        }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: url,
            options: nil
        )
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        let account = NSEntityDescription.insertNewObject(forEntityName: "Account", into: context)
        account.setValue(accountID, forKey: "id")
        account.setValue("Before", forKey: "displayName")
        account.setValue(Data([1]), forKey: "pinSalt")
        account.setValue(Data([2]), forKey: "pinDigest")
        account.setValue(Date(), forKey: "createdAt")
        try context.save()
        context.reset()
        try coordinator.remove(store)
    }
}
