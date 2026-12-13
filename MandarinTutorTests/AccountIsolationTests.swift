import CoreData
import Foundation
import PDFKit
import XCTest
@testable import MandarinTutor

@MainActor
final class AccountIsolationTests: XCTestCase {
    private var persistence: PersistenceController!
    private var repository: AccountRepository!
    private var learning: LearningRepository!

    override func setUpWithError() throws {
        persistence = try PersistenceController(inMemory: true)
        repository = AccountRepository(context: persistence.viewContext)
        learning = LearningRepository(context: persistence.viewContext)
    }

    func testPersistenceControllersReuseTheSharedManagedObjectModel() throws {
        let secondPersistence = try PersistenceController(inMemory: true)
        let firstModel = try XCTUnwrap(persistence.viewContext.persistentStoreCoordinator?.managedObjectModel)
        let secondModel = try XCTUnwrap(secondPersistence.viewContext.persistentStoreCoordinator?.managedObjectModel)

        XCTAssertTrue(firstModel === AccountModel.shared)
        XCTAssertTrue(secondModel === firstModel)
    }

    func testSQLiteStorePersistsLearnerDataAfterControllerRecreation() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("MandarinTutorTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Accounts.sqlite")
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }

        let accountID = try {
            let firstPersistence = try PersistenceController(storeURL: storeURL)
            let firstRepository = AccountRepository(context: firstPersistence.viewContext)
            let account = try firstRepository.createAccount(name: "Mina", pin: "1234")
            _ = try LearningRepository(context: firstPersistence.viewContext).addVocabulary(
                for: account.id,
                simplified: "茶",
                pinyin: "chá",
                meaning: "tea"
            )
            return account.id
        }()

        let reopenedPersistence = try PersistenceController(storeURL: storeURL)
        defer {
            reopenedPersistence.viewContext.reset()
            try? reopenedPersistence.viewContext.persistentStoreCoordinator?
                .destroyPersistentStore(at: storeURL, ofType: NSSQLiteStoreType, options: nil)
        }
        let reopenedRepository = AccountRepository(context: reopenedPersistence.viewContext)
        let reopenedLearning = LearningRepository(context: reopenedPersistence.viewContext)

        XCTAssertEqual(reopenedRepository.accounts.map(\.id), [accountID])
        XCTAssertTrue(try reopenedRepository.authenticate(accountID: accountID, pin: "1234"))
        XCTAssertEqual(try reopenedLearning.vocabulary(for: accountID).map(\.simplified), ["茶"])
    }

    override func tearDownWithError() throws {
        repository = nil
        learning = nil
        persistence = nil
    }

    func testPINAuthenticationPersistsPerAccount() throws {
        let account = try repository.createAccount(name: "Mina", pin: "1234")

        XCTAssertTrue(try repository.authenticate(accountID: account.id, pin: "1234"))
        XCTAssertFalse(try repository.authenticate(accountID: account.id, pin: "4321"))

        try repository.reload()
        XCTAssertTrue(try repository.authenticate(accountID: account.id, pin: "1234"))
    }

    func testUpdatingProfileChangesItsPINWithoutAffectingOtherAccounts() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")

        let updated = try repository.updateAccount(mina.id, name: "Mina Lin", newPIN: "2468")

        XCTAssertEqual(updated.displayName, "Mina Lin")
        XCTAssertFalse(try repository.authenticate(accountID: mina.id, pin: "1234"))
        XCTAssertTrue(try repository.authenticate(accountID: mina.id, pin: "2468"))
        XCTAssertTrue(try repository.authenticate(accountID: leo.id, pin: "5678"))
    }

    func testReminderPreferencesPersistIndependentlyForEachProfile() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")

        try repository.updateReminderSettings(accountID: mina.id, enabled: true, hour: 20, minute: 35)
        try repository.reload()

        let savedMina = try XCTUnwrap(repository.accounts.first(where: { $0.id == mina.id }))
        let savedLeo = try XCTUnwrap(repository.accounts.first(where: { $0.id == leo.id }))
        XCTAssertTrue(savedMina.remindersEnabled)
        XCTAssertEqual(savedMina.reminderHour, 20)
        XCTAssertEqual(savedMina.reminderMinute, 35)
        XCTAssertFalse(savedLeo.remindersEnabled)
        XCTAssertEqual(savedLeo.reminderHour, 19)
        XCTAssertThrowsError(
            try repository.updateReminderSettings(accountID: mina.id, enabled: true, hour: 24, minute: 0)
        )
    }

    func testSessionFetchIsScopedToItsOwner() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let minaSession = try repository.createSession(for: mina.id)
        _ = try repository.createSession(for: leo.id)

        XCTAssertEqual(try repository.sessions(for: mina.id).map(\.id), [minaSession.id])
        XCTAssertEqual(try repository.sessions(for: leo.id).count, 1)
    }

    func testDeletingAccountCascadesToItsSessions() throws {
        let account = try repository.createAccount(name: "Mina", pin: "1234")
        let session = try repository.createSession(for: account.id)
        _ = try repository.createMessage(
            in: session.id,
            for: account.id,
            role: "user",
            content: "How do I say hello?"
        )

        try repository.deleteAccount(account.id)

        let request = NSFetchRequest<TutorSession>(entityName: "TutorSession")
        XCTAssertTrue(try persistence.viewContext.fetch(request).isEmpty)
        let messageRequest = NSFetchRequest<TutorMessage>(entityName: "TutorMessage")
        XCTAssertTrue(try persistence.viewContext.fetch(messageRequest).isEmpty)
        XCTAssertTrue(repository.accounts.isEmpty)
    }

    func testProfileExportContainsOnlyThatAccountsDataAndOmitsCredentials() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let minaWord = try learning.addVocabulary(
            for: mina.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "tea",
            traditional: "茶",
            partOfSpeech: "noun",
            topic: "drinks"
        )
        _ = try learning.addVocabulary(for: leo.id, simplified: "水", pinyin: "shuǐ", meaning: "water")
        let session = try repository.createSession(for: mina.id, title: "First lesson")
        _ = try repository.createMessage(in: session.id, for: mina.id, role: "user", content: "How do I say tea?")
        _ = try repository.createMessage(in: session.id, for: mina.id, role: "assistant", content: "茶")
        _ = try learning.createHomework(
            for: mina.id,
            title: "Tea dictation",
            category: "dictation",
            instructions: "Listen and write.",
            payloadJSON: try JSONEncoder().encode([
                HomeworkVocabularyWord(id: minaWord.id, simplified: "茶", traditional: "茶", pinyin: "chá", meaning: "tea")
            ])
        )
        try learning.reviewVocabulary(itemID: minaWord.id, accountID: mina.id, answer: "tea", wasCorrect: true)
        let drawing = Data([0, 1, 2, 255])
        _ = try learning.saveWritingPractice(
            for: mina.id,
            character: "茶",
            pinyin: "chá",
            meaning: "tea",
            drawingData: drawing
        )

        let fileURL = try repository.exportFile(for: mina.id)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let exportedData = try Data(contentsOf: fileURL)
        let json = try XCTUnwrap(String(data: exportedData, encoding: .utf8))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let export = try decoder.decode(AccountDataExport.self, from: exportedData)

        XCTAssertEqual(export.schemaVersion, 2)
        XCTAssertEqual(export.profile.displayName, "Mina")
        XCTAssertEqual(export.conversations.count, 1)
        XCTAssertEqual(export.conversations.first?.messages.count, 2)
        XCTAssertEqual(export.vocabulary.map(\.simplified), ["茶"])
        XCTAssertEqual(export.vocabulary.first?.traditional, "茶")
        XCTAssertEqual(export.vocabulary.first?.partOfSpeech, "noun")
        XCTAssertEqual(export.vocabulary.first?.topic, "drinks")
        XCTAssertEqual(export.homework.count, 1)
        XCTAssertEqual(export.studyAttempts.count, 1)
        XCTAssertEqual(export.characterPractices.first?.drawingData, drawing)
        XCTAssertFalse(json.contains("pinSalt"))
        XCTAssertFalse(json.contains("pinDigest"))
        XCTAssertFalse(json.contains("apiKey"))
        XCTAssertFalse(json.contains("Leo"))
        XCTAssertFalse(json.contains("水"))
    }

    func testBackupImportMergesIntoOnlyTheSelectedProfileAndIsIdempotent() throws {
        let source = try repository.createAccount(name: "Source learner", pin: "1234")
        let target = try repository.createAccount(name: "Target learner", pin: "5678")
        let sourceWord = try learning.addVocabulary(
            for: source.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "tea"
        )
        _ = try repository.createSession(for: source.id, title: "Tea practice")
        let sourceSession = try XCTUnwrap(repository.sessions(for: source.id).first)
        _ = try repository.createMessage(in: sourceSession.id, for: source.id, role: "user", content: "茶 means what?")
        _ = try repository.createMessage(in: sourceSession.id, for: source.id, role: "assistant", content: "Tea.")
        _ = try learning.createHomework(
            for: source.id,
            title: "Tea review",
            category: "vocabulary",
            instructions: "Review 茶.",
            payloadJSON: Data("[]".utf8)
        )
        try learning.reviewVocabulary(
            itemID: sourceWord.id,
            accountID: source.id,
            answer: "tea",
            wasCorrect: false
        )
        _ = try learning.saveWritingPractice(
            for: source.id,
            character: "茶",
            pinyin: "chá",
            meaning: "tea",
            drawingData: Data([1, 2, 3])
        )
        try repository.updateLearningPreferences(
            accountID: source.id,
            level: "Elementary",
            preferredLanguage: "Bilingual",
            teachingMode: "revision",
            dailyGoalMinutes: 25
        )

        _ = try learning.addVocabulary(for: target.id, simplified: "水", pinyin: "shuǐ", meaning: "water")
        let targetTea = try learning.addVocabulary(
            for: target.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "a tea plant"
        )
        XCTAssertNotEqual(targetTea.id, sourceWord.id)
        let backupURL = try repository.exportFile(for: source.id)
        defer { try? FileManager.default.removeItem(at: backupURL) }
        let backupData = try Data(contentsOf: backupURL)

        let firstImport = try repository.importBackup(backupData, into: target.id)
        XCTAssertEqual(firstImport.conversations, 1)
        XCTAssertEqual(firstImport.vocabulary, 1)
        XCTAssertEqual(firstImport.homework, 1)
        XCTAssertEqual(firstImport.studyAttempts, 1)
        XCTAssertEqual(firstImport.characterPractices, 1)
        XCTAssertEqual(try repository.authenticate(accountID: target.id, pin: "5678"), true)
        XCTAssertEqual(try repository.authenticate(accountID: target.id, pin: "1234"), false)

        let targetExport = try repository.exportSnapshot(for: target.id)
        XCTAssertEqual(targetExport.profile.displayName, "Target learner")
        XCTAssertEqual(targetExport.profile.learningLevel, "Elementary")
        XCTAssertEqual(targetExport.profile.preferredLanguage, "Bilingual")
        XCTAssertEqual(targetExport.vocabulary.map(\.simplified).sorted(), ["水", "茶"])
        XCTAssertEqual(targetExport.vocabulary.filter { $0.simplified == "茶" }.count, 1)
        XCTAssertEqual(targetExport.vocabulary.first { $0.simplified == "茶" }?.id, sourceWord.id)
        XCTAssertEqual(targetExport.conversations.count, 1)
        XCTAssertEqual(targetExport.conversations.first?.messages.count, 2)
        XCTAssertEqual(targetExport.homework.count, 1)
        XCTAssertEqual(targetExport.studyAttempts.count, 1)
        XCTAssertEqual(targetExport.characterPractices.count, 1)
        XCTAssertEqual(try learning.vocabulary(for: source.id).map(\.simplified), ["茶"])

        _ = try repository.importBackup(backupData, into: target.id)
        let repeatedImport = try repository.exportSnapshot(for: target.id)
        XCTAssertEqual(repeatedImport.vocabulary.count, 2)
        XCTAssertEqual(repeatedImport.conversations.count, 1)
        XCTAssertEqual(repeatedImport.homework.count, 1)
        XCTAssertEqual(repeatedImport.studyAttempts.count, 1)
        XCTAssertEqual(repeatedImport.characterPractices.count, 1)
    }

    func testInvalidBackupIsRejectedWithoutChangingTheProfile() throws {
        let learner = try repository.createAccount(name: "Learner", pin: "1234")
        _ = try learning.addVocabulary(for: learner.id, simplified: "你", pinyin: "nǐ", meaning: "you")

        XCTAssertThrowsError(try repository.importBackup(Data("{invalid".utf8), into: learner.id))
        XCTAssertEqual(try learning.vocabulary(for: learner.id).map(\.simplified), ["你"])
        XCTAssertThrowsError(try repository.importBackup(Data(repeating: 0, count: 50 * 1_024 * 1_024 + 1), into: learner.id)) {
            XCTAssertEqual($0 as? AccountBackupError, .tooLarge)
        }
    }

    private final class InMemoryCredentialStorage: OpenRouterCredentialStorage {
        private struct Key: Hashable {
            let service: String
            let accountID: UUID
        }

        private var values: [Key: Data] = [:]

        func save(_ data: Data, service: String, accountID: UUID) {
            values[Key(service: service, accountID: accountID)] = data
        }

        func load(service: String, accountID: UUID) -> Data? {
            values[Key(service: service, accountID: accountID)]
        }

        func delete(service: String, accountID: UUID) {
            values.removeValue(forKey: Key(service: service, accountID: accountID))
        }
    }

    private final class StubbedURLProtocol: URLProtocol {
        private static let lock = NSLock()
        private static var responseStatusCode = 200
        private static var responseData = Data()

        static func configure(statusCode: Int, data: Data) {
            lock.lock()
            defer { lock.unlock() }
            responseStatusCode = statusCode
            responseData = data
        }

        private static var configuredResponse: (Int, Data) {
            lock.lock()
            defer { lock.unlock() }
            return (responseStatusCode, responseData)
        }

        override class func canInit(with request: URLRequest) -> Bool {
            request.url?.host == "openrouter.ai"
        }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            guard let url = request.url else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            let (statusCode, data) = Self.configuredResponse
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            ) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    func testConversationMessagesCannotBeReadByAnotherAccount() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let conversation = try repository.createSession(for: mina.id)
        _ = try repository.createMessage(
            in: conversation.id,
            for: mina.id,
            role: "user",
            content: "What does 你好 mean?"
        )

        XCTAssertEqual(try repository.messages(in: conversation.id, for: mina.id).count, 1)
        XCTAssertThrowsError(try repository.messages(in: conversation.id, for: leo.id))
    }

    func testSpacedVocabularyReviewsAndTutorMemoryStayWithTheirAccount() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let masteredWord = try learning.addVocabulary(
            for: mina.id,
            simplified: "学习",
            pinyin: "xuéxí",
            meaning: "to study",
            traditional: "學習",
            partOfSpeech: "verb",
            topic: "education"
        )
        let difficultWord = try learning.addVocabulary(
            for: mina.id,
            simplified: "谢谢",
            pinyin: "xièxie",
            meaning: "thank you"
        )
        _ = try learning.addVocabulary(
            for: leo.id,
            simplified: "再见",
            pinyin: "zàijiàn",
            meaning: "goodbye"
        )

        let start = Date()
        try learning.reviewVocabulary(itemID: masteredWord.id, accountID: mina.id, answer: "hello", wasCorrect: true, now: start)
        XCTAssertEqual(masteredWord.nextReviewAt, Calendar.current.date(byAdding: .day, value: 1, to: start))
        try learning.reviewVocabulary(itemID: masteredWord.id, accountID: mina.id, answer: "hello", wasCorrect: true, now: start.addingTimeInterval(86_400))
        try learning.reviewVocabulary(itemID: masteredWord.id, accountID: mina.id, answer: "hello", wasCorrect: true, now: start.addingTimeInterval(4 * 86_400))
        try learning.reviewVocabulary(itemID: masteredWord.id, accountID: mina.id, answer: "hello", wasCorrect: true, now: start.addingTimeInterval(11 * 86_400))
        try learning.reviewVocabulary(itemID: difficultWord.id, accountID: mina.id, answer: "thanks", wasCorrect: false, now: start)

        let minaMemory = try learning.tutorContext(for: mina.id)
        let leoMemory = try learning.tutorContext(for: leo.id)
        XCTAssertEqual(masteredWord.status, VocabularyStatus.mastered.rawValue)
        XCTAssertEqual(masteredWord.correctStreak, 4)
        XCTAssertEqual(try learning.vocabulary(for: leo.id).count, 1)
        XCTAssertTrue(minaMemory.contains("vocabulary: 1 recent missed answers"))
        XCTAssertTrue(minaMemory.contains("学习 / 學習 (xuéxí): to study [verb, education]"))
        XCTAssertFalse(minaMemory.contains("hello"))
        XCTAssertFalse(leoMemory.contains("學習"))
        XCTAssertTrue(leoMemory.contains("0 vocabulary items currently marked known"))
        XCTAssertFalse(leoMemory.contains("1 vocabulary: 1 recent missed answers"))
    }

    func testEditingVocabularyPreservesReviewStateAndEnforcesAccountScopedUniqueness() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let tea = try learning.addVocabulary(
            for: mina.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "tea"
        )
        _ = try learning.addVocabulary(
            for: leo.id,
            simplified: "水",
            pinyin: "shuǐ",
            meaning: "water"
        )
        try learning.reviewVocabulary(
            itemID: tea.id,
            accountID: mina.id,
            answer: "tea",
            wasCorrect: true
        )
        let originalReviewDate = tea.nextReviewAt

        try learning.updateVocabulary(
            itemID: tea.id,
            accountID: mina.id,
            simplified: "水",
            pinyin: "shuǐ",
            meaning: "water",
            traditional: "水",
            partOfSpeech: "noun",
            topic: "drinks",
            exampleSentence: "我要水。",
            exampleTranslation: "I would like water.",
            notes: "Common in restaurants."
        )

        XCTAssertEqual(tea.simplified, "水")
        XCTAssertEqual(tea.traditional, "水")
        XCTAssertEqual(tea.meaning, "water")
        XCTAssertEqual(tea.partOfSpeech, "noun")
        XCTAssertEqual(tea.topic, "drinks")
        XCTAssertEqual(tea.exampleSentence, "我要水。")
        XCTAssertEqual(tea.notes, "Common in restaurants.")
        XCTAssertEqual(tea.reviewCount, 1)
        XCTAssertEqual(tea.correctStreak, 1)
        XCTAssertEqual(tea.status, VocabularyStatus.learning.rawValue)
        XCTAssertEqual(tea.nextReviewAt, originalReviewDate)
        XCTAssertEqual(try learning.vocabulary(for: mina.id, search: "drinks").count, 1)
        XCTAssertTrue(try learning.vocabulary(for: leo.id, search: "drinks").isEmpty)

        _ = try learning.addVocabulary(
            for: mina.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "tea"
        )
        XCTAssertThrowsError(
            try learning.updateVocabulary(
                itemID: tea.id,
                accountID: mina.id,
                simplified: "茶",
                pinyin: "chá",
                meaning: "tea"
            )
        )
        XCTAssertThrowsError(
            try learning.updateVocabulary(
                itemID: tea.id,
                accountID: leo.id,
                simplified: "茶水",
                pinyin: "cháshuǐ",
                meaning: "tea"
            )
        )
    }

    func testAIHomeworkParserAcceptsValidStructuredQuestionsAndRejectsBadAnswers() throws {
        let response = """
        ```json
        {
          "title": "At the market",
          "instructions": "Choose the best answer.",
          "questions": [
            {"prompt": "What does 水 mean?", "choices": ["water", "tea"], "correctAnswer": "water", "explanation": "水 means water."},
            {"prompt": "Choose 你好.", "choices": ["hello", "goodbye"], "correctAnswer": "hello", "explanation": "你好 is hello."},
            {"prompt": "Choose 谢谢.", "choices": ["please", "thank you"], "correctAnswer": "thank you", "explanation": "谢谢 means thank you."}
          ]
        }
        ```
        """

        let payload = try AIHomeworkParser.parse(response)
        XCTAssertEqual(payload.title, "At the market")
        XCTAssertEqual(payload.questions.count, 3)
        XCTAssertEqual(payload.questions[0].correctAnswer, "water")

        let invalid = response.replacingOccurrences(of: "\"correctAnswer\": \"water\"", with: "\"correctAnswer\": \"juice\"")
        XCTAssertThrowsError(try AIHomeworkParser.parse(invalid))
        let duplicateChoice = response.replacingOccurrences(of: "\"choices\": [\"water\", \"tea\"]", with: "\"choices\": [\"water\", \"water\"]")
        XCTAssertThrowsError(try AIHomeworkParser.parse(duplicateChoice))
    }

    func testAIHomeworkAssignmentAndMistakesStayWithTheirLearner() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let questions = [
            AIHomeworkQuestion(
                prompt: "What does 水 mean?",
                choices: ["water", "tea"],
                correctAnswer: "water",
                explanation: "水 means water."
            ),
            AIHomeworkQuestion(
                prompt: "Choose 你好.",
                choices: ["hello", "goodbye"],
                correctAnswer: "hello",
                explanation: "你好 is hello."
            ),
            AIHomeworkQuestion(
                prompt: "Choose 谢谢.",
                choices: ["please", "thank you"],
                correctAnswer: "thank you",
                explanation: "谢谢 means thank you."
            )
        ]
        let assignment = try learning.createHomework(
            for: mina.id,
            title: "At the market",
            category: "ai-quiz",
            instructions: "Choose the best answer.",
            payloadJSON: try JSONEncoder().encode(questions)
        )

        try learning.recordLessonAttempt(
            for: mina.id,
            answer: "tea",
            expectedAnswer: "water",
            wasCorrect: false,
            category: "homework"
        )
        try learning.completeHomework(
            assignmentID: assignment.id,
            accountID: mina.id,
            score: 2.0 / 3.0,
            answerSummary: "2/3 questions correct"
        )

        XCTAssertEqual(try learning.homework(for: mina.id).map(\.id), [assignment.id])
        XCTAssertTrue(try learning.homework(for: leo.id).isEmpty)
        XCTAssertTrue(try learning.tutorContext(for: mina.id).contains("homework: 1 recent missed answers"))
        XCTAssertFalse(try learning.tutorContext(for: leo.id).contains("homework: 1 recent missed answers"))
        XCTAssertEqual(try JSONDecoder().decode([AIHomeworkQuestion].self, from: assignment.payloadJSON), questions)
    }

    func testHomeworkDeadlinesAreSavedWithTheOwningLearner() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let dueAt = Date(timeIntervalSince1970: 1_800_000_000)

        let assignment = try learning.createHomework(
            for: mina.id,
            title: "Review",
            category: "vocabulary",
            instructions: "Review your words.",
            dueAt: dueAt
        )
        _ = try learning.createHomework(
            for: leo.id,
            title: "No deadline",
            category: "vocabulary",
            instructions: "Review your words."
        )

        XCTAssertEqual(assignment.dueAt, dueAt)
        XCTAssertEqual(try learning.homework(for: mina.id).map(\.id), [assignment.id])
        XCTAssertNil(try learning.homework(for: leo.id).first?.dueAt)
    }

    func testOpenRouterErrorsExplainRateLimitsAndProviderAvailability() {
        let rateLimitMessage = TutorServiceError.providerRejected(statusCode: 429).localizedDescription
        let missingModelMessage = TutorServiceError.providerRejected(statusCode: 404).localizedDescription
        let providerMessage = TutorServiceError.providerRejected(statusCode: 503).localizedDescription

        XCTAssertTrue(rateLimitMessage.localizedCaseInsensitiveContains("rate limits"))
        XCTAssertTrue(rateLimitMessage.contains("429"))
        XCTAssertTrue(missingModelMessage.localizedCaseInsensitiveContains("model"))
        XCTAssertTrue(missingModelMessage.contains("404"))
        XCTAssertTrue(providerMessage.localizedCaseInsensitiveContains("temporarily unavailable"))
        XCTAssertTrue(providerMessage.contains("503"))
    }

    func testOpenRouterClientSurfacesProviderErrorsAndAcceptsValidReplies() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubbedURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let tutor = OpenRouterTutor(urlSession: session)
        let turns = [ChatTurn(role: "user", content: "你好")]

        for statusCode in [404, 429, 503] {
            StubbedURLProtocol.configure(statusCode: statusCode, data: Data())
            do {
                _ = try await tutor.reply(
                    to: turns,
                    apiKey: "test-key",
                    model: "test/model",
                    temperature: 0.2,
                    maxTokens: 64,
                    tutorContext: "Beginner"
                )
                XCTFail("Expected HTTP \(statusCode) to be rejected")
            } catch let error as TutorServiceError {
                guard case .providerRejected(let actualStatus) = error else {
                    return XCTFail("Unexpected tutor error: \(error)")
                }
                XCTAssertEqual(actualStatus, statusCode)
            }
        }

        StubbedURLProtocol.configure(
            statusCode: 200,
            data: Data(#"{"choices":[{"message":{"content":"你好！"}}]}"#.utf8)
        )
        let reply = try await tutor.reply(
            to: turns,
            apiKey: "test-key",
            model: "test/model",
            temperature: 0.2,
            maxTokens: 64,
            tutorContext: "Beginner"
        )
        XCTAssertEqual(reply, "你好！")
    }

    func testOpenRouterKeyStoreScopesCredentialsPerLearner() throws {
        let store = OpenRouterKeyStore(storage: InMemoryCredentialStorage())
        let firstLearner = UUID()
        let secondLearner = UUID()
        defer {
            try? store.delete(for: firstLearner)
            try? store.delete(for: secondLearner)
        }

        try store.save("first-test-key", for: firstLearner)
        try store.save("second-test-key", for: secondLearner)

        XCTAssertEqual(try store.load(for: firstLearner), "first-test-key")
        XCTAssertEqual(try store.load(for: secondLearner), "second-test-key")
        try store.delete(for: firstLearner)
        XCTAssertNil(try store.load(for: firstLearner))
        XCTAssertEqual(try store.load(for: secondLearner), "second-test-key")
    }

    func testVocabularyWorksheetCreatesRecallPagesAndAnswerKey() throws {
        let entries = (0..<11).map { index in
            VocabularyWorksheetEntry(
                simplified: index == 0 ? "茶" : "水",
                traditional: index == 0 ? "茶" : nil,
                pinyin: index == 0 ? "chá" : "shuǐ",
                meaning: index == 0 ? "tea" : "water",
                topic: "food"
            )
        }

        let data = try VocabularyWorksheetPDFRenderer.makePDF(entries: entries)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let pageText = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        let recallPageText = try XCTUnwrap(document.page(at: 0)?.string)
        let answerPageText = try XCTUnwrap(document.page(at: 2)?.string)

        XCTAssertEqual(document.pageCount, 4)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).width ?? 0, 595, accuracy: 1)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).height ?? 0, 842, accuracy: 1)
        XCTAssertTrue(pageText.contains("Vocabulary recall worksheet"))
        XCTAssertTrue(pageText.contains("Vocabulary answer key"))
        XCTAssertTrue(pageText.contains("茶"))
        XCTAssertFalse(recallPageText.contains("tea"))
        XCTAssertTrue(answerPageText.contains("tea"))
        XCTAssertThrowsError(try VocabularyWorksheetPDFRenderer.makePDF(entries: []))
    }

    func testHomeworkWorksheetKeepsAnswersAndExplanationsOffTheLearnerPages() throws {
        let questions = [
            AIHomeworkQuestion(
                prompt: "Choose the correct greeting for 你好。",
                choices: ["Hello", "Goodbye", "Thank you"],
                correctAnswer: "Hello",
                explanation: "EXPLANATION ONLY: 你好 is a common greeting."
            ),
            AIHomeworkQuestion(
                prompt: "What does 水 mean?",
                choices: ["Water", "Tea", "Rice"],
                correctAnswer: "Water",
                explanation: "EXPLANATION ONLY: 水 means water."
            ),
            AIHomeworkQuestion(
                prompt: "Choose the pinyin for 茶.",
                choices: ["chá", "shuǐ", "mǐfàn"],
                correctAnswer: "chá",
                explanation: "EXPLANATION ONLY: 茶 is pronounced chá."
            )
        ]

        let data = try HomeworkWorksheetPDFRenderer.makePDF(
            title: "Mandarin review",
            instructions: "Circle the best answer.",
            questions: questions
        )
        let document = try XCTUnwrap(PDFDocument(data: data))
        let studentPage = try XCTUnwrap(document.page(at: 0)?.string)
        let answerPage = try XCTUnwrap(document.page(at: 1)?.string)

        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).width ?? 0, 595, accuracy: 1)
        XCTAssertTrue(studentPage.contains("Homework worksheet"))
        XCTAssertTrue(studentPage.contains("Choose the correct greeting"))
        XCTAssertTrue(studentPage.contains("Goodbye"))
        XCTAssertFalse(studentPage.contains("EXPLANATION ONLY"))
        XCTAssertTrue(answerPage.contains("Homework answer key"))
        XCTAssertTrue(answerPage.contains("EXPLANATION ONLY"))
        XCTAssertThrowsError(
            try HomeworkWorksheetPDFRenderer.makePDF(title: "Empty", instructions: "None", questions: [])
        )
        var invalidQuestions = questions
        invalidQuestions[0] = AIHomeworkQuestion(
            prompt: "Choose the correct greeting for 你好。",
            choices: ["Hello", "Goodbye", "Thank you"],
            correctAnswer: "Not an option",
            explanation: "This answer is not present in the choices."
        )
        XCTAssertThrowsError(
            try HomeworkWorksheetPDFRenderer.makePDF(
                title: "Mandarin review",
                instructions: "Circle the best answer.",
                questions: invalidQuestions
            )
        )
    }

    func testHomeworkWorksheetPaginatesBeforeAddingTheSeparateAnswerKey() throws {
        let questions = (1...3).map { index in
            let choices = ["词", "字", "语", "句", "音"].map {
                String($0) + String(repeating: $0, count: 179)
            }
            return AIHomeworkQuestion(
                prompt: "\(index). " + String(repeating: "这是一道关于中文词汇和语法的练习题。", count: 12),
                choices: choices,
                correctAnswer: choices[0],
                explanation: String(repeating: "这个答案的解释帮助学习者理解中文词汇。", count: 20)
            )
        }

        let data = try HomeworkWorksheetPDFRenderer.makePDF(
            title: "Extended Mandarin practice",
            instructions: "Choose the best answer and review the separate answer key.",
            questions: questions
        )
        let document = try XCTUnwrap(PDFDocument(data: data))
        let pageText = try (0..<document.pageCount).map { index in
            try XCTUnwrap(document.page(at: index)?.string)
        }
        let firstAnswerKeyPage = try XCTUnwrap(pageText.firstIndex { $0.contains("Homework answer key") })

        XCTAssertGreaterThan(firstAnswerKeyPage, 1)
        XCTAssertTrue(pageText[..<firstAnswerKeyPage].allSatisfy { $0.contains("Homework worksheet") })
        XCTAssertTrue(pageText[firstAnswerKeyPage...].allSatisfy { $0.contains("Homework answer key") })
        XCTAssertTrue(pageText[..<firstAnswerKeyPage].joined().contains("词词"))
        XCTAssertFalse(pageText[..<firstAnswerKeyPage].joined().contains("这个答案的解释"))
        XCTAssertTrue(pageText[firstAnswerKeyPage...].joined().contains("这个答案的解释"))
    }

    func testDictationWorksheetHidesCharactersUntilTheSeparateAnswerKey() throws {
        let words = [
            HomeworkVocabularyWord(
                id: UUID(),
                simplified: "苹果",
                traditional: "蘋果",
                pinyin: "píngguǒ",
                meaning: "apple"
            )
        ]
        let data = try DictationWorksheetPDFRenderer.makePDF(title: "Food dictation", words: words)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let studentPage = try XCTUnwrap(document.page(at: 0)?.string)
        let answerPage = try XCTUnwrap(document.page(at: 1)?.string)

        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).height ?? 0, 842, accuracy: 1)
        XCTAssertTrue(studentPage.contains("Mandarin dictation"))
        XCTAssertTrue(studentPage.contains("píngguǒ"))
        XCTAssertTrue(studentPage.contains("apple"))
        XCTAssertFalse(studentPage.contains("苹果"))
        XCTAssertFalse(studentPage.contains("蘋果"))
        XCTAssertTrue(answerPage.contains("Dictation answer key"))
        XCTAssertTrue(answerPage.contains("苹果"))
        XCTAssertTrue(answerPage.contains("蘋果"))
        XCTAssertThrowsError(try DictationWorksheetPDFRenderer.makePDF(title: "Empty", words: []))
    }

    func testStrokeOrderRepositoryLoadsBundledOrderedDataOffline() async throws {
        let entry = try await StrokeOrderRepository.shared.characterData(for: "你")
        let unsupported = try await StrokeOrderRepository.shared.characterData(for: "A")

        XCTAssertEqual(entry?.character, "你")
        XCTAssertGreaterThan(entry?.strokes.count ?? 0, 1)
        XCTAssertTrue(entry?.strokes.allSatisfy { !$0.isEmpty } ?? false)
        XCTAssertNil(unsupported)
        XCTAssertNotNil(Bundle.main.url(forResource: "ARPHICPL", withExtension: "TXT"))
    }

    func testManualVocabularyStatusIsScopedAndDoesNotCreateFakeAttempts() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let minaWord = try learning.addVocabulary(
            for: mina.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "tea"
        )
        _ = try learning.addVocabulary(for: leo.id, simplified: "水", pinyin: "shuǐ", meaning: "water")
        let now = Date()

        try learning.setVocabularyStatus(itemID: minaWord.id, accountID: mina.id, status: .mastered, now: now)
        XCTAssertEqual(minaWord.status, VocabularyStatus.mastered.rawValue)
        let learnerMemory = try learning.tutorContext(for: mina.id)
        XCTAssertTrue(learnerMemory.contains("1 vocabulary item currently marked known"))
        XCTAssertFalse(learnerMemory.contains("mastered after repeated spaced reviews"))
        XCTAssertTrue(try learning.dueVocabulary(for: mina.id, now: now).isEmpty)
        XCTAssertEqual(try learning.statistics(for: mina.id).masteredCount, 1)
        XCTAssertThrowsError(
            try learning.setVocabularyStatus(itemID: minaWord.id, accountID: leo.id, status: .difficult, now: now)
        )

        try learning.setVocabularyStatus(itemID: minaWord.id, accountID: mina.id, status: .difficult, now: now)
        XCTAssertEqual(minaWord.status, VocabularyStatus.difficult.rawValue)
        XCTAssertEqual(minaWord.nextReviewAt, now)
        XCTAssertEqual(minaWord.reviewCount, 0)
        XCTAssertEqual(try learning.dueVocabulary(for: mina.id, now: now).map(\.id), [minaWord.id])
        XCTAssertEqual(try learning.statistics(for: mina.id).masteredCount, 0)
        XCTAssertEqual(try learning.vocabulary(for: leo.id).map(\.simplified), ["水"])

        let attempts = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
        XCTAssertTrue(try persistence.viewContext.fetch(attempts).isEmpty)
    }

    func testHomeworkCompletionPersistsScoreAndUpdatesVocabularyReview() throws {
        let account = try repository.createAccount(name: "Mina", pin: "1234")
        let word = try learning.addVocabulary(
            for: account.id,
            simplified: "茶",
            pinyin: "chá",
            meaning: "tea"
        )
        let payload = try JSONEncoder().encode([
            HomeworkVocabularyWord(id: word.id, simplified: word.simplified, traditional: nil, pinyin: word.pinyin, meaning: word.meaning)
        ])
        let assignment = try learning.createHomework(
            for: account.id,
            title: "Tea review",
            category: "vocabulary",
            instructions: "Write the English meaning.",
            payloadJSON: payload
        )

        try learning.completeVocabularyHomework(
            assignmentID: assignment.id,
            accountID: account.id,
            answers: [HomeworkVocabularyAnswer(itemID: word.id, answer: "tea", isCorrect: true)]
        )

        XCTAssertEqual(assignment.status, "completed")
        XCTAssertEqual(assignment.score, 1)
        XCTAssertEqual(word.reviewCount, 1)
        XCTAssertTrue(try learning.homework(for: account.id).first?.status == "completed")
    }

    func testDictationGradesWrittenCharactersAndStoresScopedAttempts() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        let tea = try learning.addVocabulary(for: mina.id, simplified: "茶", pinyin: "chá", meaning: "tea")
        let water = try learning.addVocabulary(for: mina.id, simplified: "水", pinyin: "shuǐ", meaning: "water")
        let payload = try JSONEncoder().encode([
            HomeworkVocabularyWord(id: tea.id, simplified: tea.simplified, traditional: nil, pinyin: tea.pinyin, meaning: tea.meaning),
            HomeworkVocabularyWord(id: water.id, simplified: water.simplified, traditional: nil, pinyin: water.pinyin, meaning: water.meaning)
        ])
        let assignment = try learning.createHomework(
            for: mina.id,
            title: "Mandarin dictation",
            category: "dictation",
            instructions: "Listen and write each word.",
            payloadJSON: payload
        )

        XCTAssertThrowsError(
            try learning.completeDictationHomework(
                assignmentID: assignment.id,
                accountID: leo.id,
                answers: [
                    DictationAnswer(itemID: tea.id, answer: "茶"),
                    DictationAnswer(itemID: water.id, answer: "水")
                ]
            )
        )

        let correctCount = try learning.completeDictationHomework(
            assignmentID: assignment.id,
            accountID: mina.id,
            answers: [
                DictationAnswer(itemID: tea.id, answer: " 茶 "),
                DictationAnswer(itemID: water.id, answer: "河")
            ]
        )

        XCTAssertEqual(correctCount, 1)
        XCTAssertEqual(assignment.score, 0.5)
        XCTAssertEqual(tea.correctStreak, 1)
        XCTAssertEqual(water.status, VocabularyStatus.difficult.rawValue)
        XCTAssertEqual(try learning.statistics(for: mina.id).recentAccuracy, 0.5)
        XCTAssertNil(try learning.statistics(for: leo.id).recentAccuracy)
        XCTAssertThrowsError(
            try learning.completeDictationHomework(
                assignmentID: assignment.id,
                accountID: mina.id,
                answers: [
                    DictationAnswer(itemID: tea.id, answer: "茶"),
                    DictationAnswer(itemID: water.id, answer: "水")
                ]
            )
        )
    }

    func testDictationAcceptsTraditionalVariantAndLegacyHomeworkPayloads() throws {
        let account = try repository.createAccount(name: "Mina", pin: "1234")
        let word = try learning.addVocabulary(
            for: account.id,
            simplified: "学习",
            pinyin: "xuéxí",
            meaning: "to study",
            traditional: "學習"
        )
        let assignment = try learning.createHomework(
            for: account.id,
            title: "Character dictation",
            category: "dictation",
            instructions: "Write the word you hear.",
            payloadJSON: try JSONEncoder().encode([
                HomeworkVocabularyWord(
                    id: word.id,
                    simplified: word.simplified,
                    traditional: word.traditional,
                    pinyin: word.pinyin,
                    meaning: word.meaning
                )
            ])
        )

        let score = try learning.completeDictationHomework(
            assignmentID: assignment.id,
            accountID: account.id,
            answers: [DictationAnswer(itemID: word.id, answer: " 學習 ")]
        )

        XCTAssertEqual(score, 1)
        XCTAssertEqual(assignment.score, 1)

        let legacyPayload = """
        [{"id":"\(word.id.uuidString)","simplified":"学习","pinyin":"xuéxí","meaning":"to study"}]
        """
        let legacyWords = try JSONDecoder().decode([HomeworkVocabularyWord].self, from: Data(legacyPayload.utf8))
        XCTAssertNil(legacyWords.first?.traditional)
    }

    func testProgressReflectsOnlyRecordedActivityForThatAccount() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        try learning.recordLessonAttempt(
            for: mina.id,
            answer: "Hello",
            expectedAnswer: "Hello",
            wasCorrect: true
        )
        try learning.recordLessonAttempt(
            for: mina.id,
            answer: "Thanks",
            expectedAnswer: "Goodbye",
            wasCorrect: false
        )

        let minaStats = try learning.statistics(for: mina.id)
        let leoStats = try learning.statistics(for: leo.id)
        let minaActivity = try learning.activity(for: mina.id, days: 7)
        let leoActivity = try learning.activity(for: leo.id, days: 7)

        XCTAssertEqual(minaStats.recentAccuracy, 0.5)
        XCTAssertEqual(minaActivity.reduce(0) { $0 + $1.activityCount }, 2)
        XCTAssertNil(leoStats.recentAccuracy)
        XCTAssertTrue(leoActivity.allSatisfy { $0.activityCount == 0 })
    }

    func testReadingAndListeningMistakesAreIncludedInOnlyTheirOwnersTutorMemory() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")

        try learning.recordLessonAttempt(
            for: mina.id,
            answer: "At night",
            expectedAnswer: "In the afternoon",
            wasCorrect: false,
            category: "reading"
        )
        try learning.recordLessonAttempt(
            for: mina.id,
            answer: "Eighteen yuan",
            expectedAnswer: "Eighteen yuan",
            wasCorrect: true,
            category: "listening"
        )
        try learning.recordLessonAttempt(
            for: leo.id,
            answer: "A cat",
            expectedAnswer: "A little dog",
            wasCorrect: false,
            category: "reading"
        )

        let minaMemory = try learning.tutorContext(for: mina.id)
        let leoMemory = try learning.tutorContext(for: leo.id)

        XCTAssertTrue(minaMemory.contains("reading: 1 recent missed answers"))
        XCTAssertFalse(minaMemory.contains("listening:"))
        XCTAssertTrue(leoMemory.contains("reading: 1 recent missed answers"))
        XCTAssertFalse(leoMemory.contains("listening:"))
        XCTAssertFalse(minaMemory.contains("A cat"))
        XCTAssertFalse(leoMemory.contains("At night"))
    }

    func testDeletingAccountCascadesVocabularyHomeworkAndAttempts() throws {
        let account = try repository.createAccount(name: "Mina", pin: "1234")
        let word = try learning.addVocabulary(
            for: account.id,
            simplified: "水",
            pinyin: "shuǐ",
            meaning: "water"
        )
        try learning.reviewVocabulary(itemID: word.id, accountID: account.id, answer: "", wasCorrect: false)
        _ = try learning.createHomework(
            for: account.id,
            title: "Water review",
            category: "vocabulary",
            instructions: "Recall the meaning."
        )
        _ = try learning.saveWritingPractice(
            for: account.id,
            character: "水",
            pinyin: "shuǐ",
            meaning: "water",
            drawingData: Data([1])
        )

        try repository.deleteAccount(account.id)

        for entity in ["VocabularyItem", "HomeworkAssignment", "StudyAttempt", "CharacterPractice"] {
            let request = NSFetchRequest<NSFetchRequestResult>(entityName: entity)
            XCTAssertEqual(try persistence.viewContext.count(for: request), 0, "Expected \(entity) to cascade on account deletion.")
        }
    }

    func testLearningPreferencesPersistAndRejectUnsupportedModes() throws {
        let account = try repository.createAccount(name: "Mina", pin: "1234")

        try repository.updateLearningPreferences(
            accountID: account.id,
            level: "Intermediate",
            preferredLanguage: "Bilingual",
            teachingMode: "immersion",
            dailyGoalMinutes: 30
        )

        XCTAssertEqual(account.learningLevel, "Intermediate")
        XCTAssertEqual(account.preferredLanguage, "Bilingual")
        XCTAssertEqual(account.teachingMode, "immersion")
        XCTAssertEqual(account.dailyGoalMinutes, 30)
        XCTAssertThrowsError(
            try repository.updateLearningPreferences(
                accountID: account.id,
                level: "Intermediate",
                preferredLanguage: "Bilingual",
                teachingMode: "unsupported",
                dailyGoalMinutes: 30
            )
        )
    }

    func testVoicePreferencesPersistAndVoiceHistoryIsAccountScoped() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")
        try repository.updateVoiceSettings(
            accountID: mina.id,
            inputLanguage: "english",
            speechRate: 0.38,
            voiceIdentifier: "com.apple.voice.compact.zh-CN.Tingting"
        )
        let voiceSession = try repository.createSession(for: mina.id, title: "你好", mode: "voice")
        _ = try repository.createMessage(
            in: voiceSession.id,
            for: mina.id,
            role: "user",
            content: "你好"
        )

        XCTAssertEqual(mina.voiceInputLanguage, "english")
        XCTAssertEqual(mina.speechRate, 0.38)
        XCTAssertEqual(mina.mandarinVoiceIdentifier, "com.apple.voice.compact.zh-CN.Tingting")
        XCTAssertEqual(try repository.sessions(for: leo.id).count, 0)
        XCTAssertThrowsError(try repository.messages(in: voiceSession.id, for: leo.id))
        XCTAssertThrowsError(
            try repository.updateVoiceSettings(
                accountID: mina.id,
                inputLanguage: "japanese",
                speechRate: 0.38,
                voiceIdentifier: ""
            )
        )
    }

    func testCharacterWritingHistoryIsAccountScoped() throws {
        let mina = try repository.createAccount(name: "Mina", pin: "1234")
        let leo = try repository.createAccount(name: "Leo", pin: "5678")

        _ = try learning.saveWritingPractice(
            for: mina.id,
            character: "學",
            pinyin: "xué",
            meaning: "to learn",
            drawingData: Data([1, 2, 3])
        )

        XCTAssertEqual(try learning.writingHistory(for: mina.id).map(\.character), ["學"])
        XCTAssertTrue(try learning.writingHistory(for: leo.id).isEmpty)
        XCTAssertEqual(try learning.statistics(for: mina.id).writingPracticeCount, 1)
        XCTAssertEqual(try learning.statistics(for: leo.id).writingPracticeCount, 0)
        XCTAssertEqual(try learning.activity(for: mina.id).reduce(0) { $0 + $1.activityCount }, 1)
    }

    func testSwitchClearsAccountStateAndCancelsPendingWork() throws {
        let coordinator = AccountSessionCoordinator()
        let originalAccount = UUID()
        let nextAccount = UUID()
        let requestID = UUID()
        let task = Task<Void, Never> {
            try? await Task.sleep(for: .seconds(60))
        }

        let originalScope = try XCTUnwrap(coordinator.activate(accountID: originalAccount))
        coordinator.storeDraft("unsent exercise", scope: originalScope)
        coordinator.cacheResponse("private answer", for: "prompt", scope: originalScope)
        coordinator.recordVoiceTranscript("private transcript", scope: originalScope)
        coordinator.setTemporaryAudio(Data([1, 2, 3]), scope: originalScope)
        coordinator.registerPendingRequest(requestID, task: task, scope: originalScope)

        coordinator.activate(accountID: nextAccount)
        coordinator.cacheResponse("late private answer", for: "late", scope: originalScope)

        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(coordinator.activeAccountID, nextAccount)
        XCTAssertNil(coordinator.draftText)
        XCTAssertTrue(coordinator.cachedResponses.isEmpty)
        XCTAssertTrue(coordinator.voiceTranscripts.isEmpty)
        XCTAssertTrue(coordinator.pendingRequestIDs.isEmpty)
        XCTAssertNil(coordinator.temporaryAudio)
        XCTAssertNotEqual(coordinator.activeScope, originalScope)
    }
}
