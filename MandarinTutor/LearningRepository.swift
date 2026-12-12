import Combine
import CoreData
import Foundation

enum VocabularyStatus: String, CaseIterable, Identifiable {
    case new
    case learning
    case difficult
    case mastered

    var id: String { rawValue }
}

struct LearningStatistics {
    let vocabularyCount: Int
    let masteredCount: Int
    let dueCount: Int
    let homeworkCompleted: Int
    let homeworkTotal: Int
    let writingPracticeCount: Int
    let recentAccuracy: Double?
    let learningStreak: Int
}

struct DailyActivity: Identifiable {
    let date: Date
    let activityCount: Int

    var id: Date { date }
}

struct HomeworkVocabularyWord: Codable {
    let id: UUID
    let simplified: String
    let traditional: String?
    let pinyin: String
    let meaning: String
}

struct HomeworkVocabularyAnswer {
    let itemID: UUID
    let answer: String
    let isCorrect: Bool
}

struct DictationAnswer {
    let itemID: UUID
    let answer: String
}

@MainActor
final class LearningRepository: ObservableObject {
    @Published private(set) var changeID = UUID()

    private let context: NSManagedObjectContext

    init(context: NSManagedObjectContext) {
        self.context = context
    }

    func vocabulary(for accountID: UUID, status: VocabularyStatus? = nil, search: String = "") throws -> [VocabularyItem] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        var predicates = [NSPredicate(format: "account == %@", account)]
        if let status {
            predicates.append(NSPredicate(format: "status == %@", status.rawValue))
        }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            predicates.append(NSPredicate(
                format: "simplified CONTAINS[cd] %@ OR traditional CONTAINS[cd] %@ OR pinyin CONTAINS[cd] %@ OR meaning CONTAINS[cd] %@ OR partOfSpeech CONTAINS[cd] %@ OR topic CONTAINS[cd] %@",
                query,
                query,
                query,
                query,
                query,
                query
            ))
        }
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        request.sortDescriptors = [
            NSSortDescriptor(key: "nextReviewAt", ascending: true),
            NSSortDescriptor(key: "simplified", ascending: true)
        ]
        request.fetchBatchSize = 50
        return try context.fetch(request)
    }

    func dueVocabulary(for accountID: UUID, now: Date = Date()) throws -> [VocabularyItem] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "account == %@", account),
            NSPredicate(format: "status != %@", VocabularyStatus.mastered.rawValue),
            NSPredicate(format: "nextReviewAt <= %@", now as NSDate)
        ])
        request.sortDescriptors = [NSSortDescriptor(key: "nextReviewAt", ascending: true)]
        request.fetchBatchSize = 50
        return try context.fetch(request)
    }

    @discardableResult
    func addVocabulary(
        for accountID: UUID,
        simplified: String,
        pinyin: String,
        meaning: String,
        traditional: String = "",
        partOfSpeech: String = "",
        topic: String = "",
        exampleSentence: String = "",
        exampleTranslation: String = "",
        notes: String = ""
    ) throws -> VocabularyItem {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let characters = simplified.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPinyin = pinyin.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMeaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !characters.isEmpty, !cleanPinyin.isEmpty, !cleanMeaning.isEmpty else {
            throw LearningError.incompleteVocabulary
        }
        let duplicateRequest = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        duplicateRequest.fetchLimit = 1
        duplicateRequest.predicate = NSPredicate(format: "account == %@ AND simplified ==[cd] %@", account, characters)
        guard try context.fetch(duplicateRequest).isEmpty else { throw LearningError.duplicateVocabulary }

        let item = VocabularyItem(context: context)
        item.id = UUID()
        item.simplified = characters
        item.traditional = traditional.trimmingCharacters(in: .whitespacesAndNewlines)
        item.pinyin = cleanPinyin
        item.meaning = cleanMeaning
        item.partOfSpeech = partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines)
        item.topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        item.exampleSentence = exampleSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        item.exampleTranslation = exampleTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
        item.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        item.status = VocabularyStatus.new.rawValue
        item.createdAt = Date()
        item.nextReviewAt = Date()
        item.reviewCount = 0
        item.correctStreak = 0
        item.account = account
        try save()
        return item
    }

    @discardableResult
    func updateVocabulary(
        itemID: UUID,
        accountID: UUID,
        simplified: String,
        pinyin: String,
        meaning: String,
        traditional: String = "",
        partOfSpeech: String = "",
        topic: String = "",
        exampleSentence: String = "",
        exampleTranslation: String = "",
        notes: String = ""
    ) throws -> VocabularyItem {
        guard let account = try findAccount(accountID),
              let item = try findVocabulary(itemID, account: account) else {
            throw LearningError.vocabularyNotFound
        }
        let characters = simplified.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPinyin = pinyin.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMeaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !characters.isEmpty, !cleanPinyin.isEmpty, !cleanMeaning.isEmpty else {
            throw LearningError.incompleteVocabulary
        }

        let duplicateRequest = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        duplicateRequest.fetchLimit = 1
        duplicateRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "account == %@", account),
            NSPredicate(format: "simplified ==[cd] %@", characters),
            NSPredicate(format: "id != %@", itemID as NSUUID)
        ])
        guard try context.fetch(duplicateRequest).isEmpty else { throw LearningError.duplicateVocabulary }

        item.simplified = characters
        item.traditional = traditional.trimmingCharacters(in: .whitespacesAndNewlines)
        item.pinyin = cleanPinyin
        item.meaning = cleanMeaning
        item.partOfSpeech = partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines)
        item.topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        item.exampleSentence = exampleSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        item.exampleTranslation = exampleTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
        item.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        try save()
        return item
    }

    func setVocabularyStatus(
        itemID: UUID,
        accountID: UUID,
        status: VocabularyStatus,
        now: Date = Date()
    ) throws {
        guard let account = try findAccount(accountID),
              let item = try findVocabulary(itemID, account: account) else {
            throw LearningError.vocabularyNotFound
        }
        item.status = status.rawValue
        if status != .mastered {
            item.correctStreak = 0
            item.nextReviewAt = now
        }
        try save()
    }

    func reviewVocabulary(
        itemID: UUID,
        accountID: UUID,
        answer: String,
        wasCorrect: Bool,
        now: Date = Date()
    ) throws {
        guard let account = try findAccount(accountID),
              let item = try findVocabulary(itemID, account: account) else {
            throw LearningError.vocabularyNotFound
        }

        recordReview(item, account: account, answer: answer, wasCorrect: wasCorrect, now: now)
        try save()
    }

    func completeVocabularyHomework(
        assignmentID: UUID,
        accountID: UUID,
        answers: [HomeworkVocabularyAnswer],
        now: Date = Date()
    ) throws {
        guard let account = try findAccount(accountID),
              let assignment = try findHomework(assignmentID, account: account) else {
            throw LearningError.homeworkNotFound
        }
        guard assignment.category == "vocabulary" else { throw LearningError.invalidHomeworkAnswers }
        guard assignment.status != "completed" else { throw LearningError.homeworkAlreadyCompleted }
        let expectedWords = try JSONDecoder().decode([HomeworkVocabularyWord].self, from: assignment.payloadJSON)
        let expectedIDs = expectedWords.map(\.id)
        guard expectedIDs == answers.map(\.itemID),
              Set(expectedIDs).count == expectedIDs.count,
              !answers.isEmpty else {
            throw LearningError.invalidHomeworkAnswers
        }
        let items = try expectedWords.map { word in
            guard let item = try findVocabulary(word.id, account: account) else {
                throw LearningError.vocabularyNotFound
            }
            return item
        }

        for (item, answer) in zip(items, answers) {
            recordReview(item, account: account, answer: answer.answer, wasCorrect: answer.isCorrect, now: now)
        }

        let correctCount = answers.filter(\.isCorrect).count
        assignment.status = "completed"
        assignment.completedAt = now
        assignment.score = Double(correctCount) / Double(answers.count)
        try save()
    }

    @discardableResult
    func completeDictationHomework(
        assignmentID: UUID,
        accountID: UUID,
        answers: [DictationAnswer],
        now: Date = Date()
    ) throws -> Int {
        guard let account = try findAccount(accountID),
              let assignment = try findHomework(assignmentID, account: account) else {
            throw LearningError.homeworkNotFound
        }
        guard assignment.category == "dictation" else { throw LearningError.invalidHomeworkAnswers }
        guard assignment.status != "completed" else { throw LearningError.homeworkAlreadyCompleted }
        let expectedWords = try JSONDecoder().decode([HomeworkVocabularyWord].self, from: assignment.payloadJSON)
        let expectedIDs = expectedWords.map(\.id)
        guard !answers.isEmpty,
              expectedIDs == answers.map(\.itemID),
              Set(expectedIDs).count == expectedIDs.count else {
            throw LearningError.invalidHomeworkAnswers
        }
        let items = try expectedWords.map { word in
            guard let item = try findVocabulary(word.id, account: account) else {
                throw LearningError.vocabularyNotFound
            }
            return (word, item)
        }

        var correctCount = 0
        for ((word, item), answer) in zip(items, answers) {
            let normalizedAnswer = answer.answer.filter { !$0.isWhitespace }
            let acceptedAnswers = [word.simplified, word.traditional ?? ""].filter { !$0.isEmpty }
            let isCorrect = acceptedAnswers.contains(normalizedAnswer)
            if isCorrect { correctCount += 1 }
            recordReview(
                item,
                account: account,
                answer: answer.answer,
                wasCorrect: isCorrect,
                now: now,
                category: "dictation",
                expectedAnswer: word.simplified
            )
        }

        assignment.status = "completed"
        assignment.completedAt = now
        assignment.score = Double(correctCount) / Double(answers.count)
        try save()
        return correctCount
    }

    private func recordReview(
        _ item: VocabularyItem,
        account: Account,
        answer: String,
        wasCorrect: Bool,
        now: Date,
        category: String = "vocabulary",
        expectedAnswer: String? = nil
    ) {
        item.reviewCount += 1
        item.lastReviewedAt = now
        let cleanAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if wasCorrect {
            item.correctStreak = Int16(min(Int(item.correctStreak) + 1, 4))
            item.status = item.correctStreak >= 4 ? VocabularyStatus.mastered.rawValue : VocabularyStatus.learning.rawValue
            let intervalDays: [Int] = [1, 3, 7, 14]
            let interval = intervalDays[min(Int(item.correctStreak) - 1, intervalDays.count - 1)]
            item.nextReviewAt = Calendar.current.date(byAdding: .day, value: interval, to: now) ?? now
        } else {
            item.correctStreak = 0
            item.status = VocabularyStatus.difficult.rawValue
            item.nextReviewAt = Calendar.current.date(byAdding: .hour, value: 8, to: now) ?? now
        }

        let attempt = StudyAttempt(context: context)
        attempt.id = UUID()
        attempt.category = category
        attempt.answer = cleanAnswer
        attempt.expectedAnswer = expectedAnswer ?? item.meaning
        attempt.isCorrect = wasCorrect
        attempt.score = wasCorrect ? 1 : 0
        attempt.occurredAt = now
        attempt.account = account
        attempt.vocabularyItem = item
    }

    @discardableResult
    func createHomework(
        for accountID: UUID,
        title: String,
        category: String,
        instructions: String,
        dueAt: Date? = nil,
        payloadJSON: Data = Data()
    ) throws -> HomeworkAssignment {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !cleanInstructions.isEmpty else { throw LearningError.incompleteHomework }

        let assignment = HomeworkAssignment(context: context)
        assignment.id = UUID()
        assignment.title = cleanTitle
        assignment.category = category
        assignment.instructions = cleanInstructions
        assignment.status = "upcoming"
        assignment.payloadJSON = payloadJSON
        assignment.createdAt = Date()
        assignment.dueAt = dueAt
        assignment.score = 0
        assignment.account = account
        try save()
        return assignment
    }

    func homework(for accountID: UUID, includeCompleted: Bool = true) throws -> [HomeworkAssignment] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<HomeworkAssignment>(entityName: "HomeworkAssignment")
        request.predicate = includeCompleted
            ? NSPredicate(format: "account == %@", account)
            : NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSPredicate(format: "account == %@", account),
                NSPredicate(format: "status != %@", "completed")
            ])
        request.sortDescriptors = [
            NSSortDescriptor(key: "dueAt", ascending: true),
            NSSortDescriptor(key: "createdAt", ascending: false)
        ]
        request.fetchBatchSize = 50
        return try context.fetch(request)
    }

    func completeHomework(
        assignmentID: UUID,
        accountID: UUID,
        score: Double,
        answerSummary: String,
        now: Date = Date()
    ) throws {
        guard (0...1).contains(score) else { throw LearningError.invalidScore }
        guard let account = try findAccount(accountID),
              let assignment = try findHomework(assignmentID, account: account) else {
            throw LearningError.homeworkNotFound
        }
        guard assignment.status != "completed" else { throw LearningError.homeworkAlreadyCompleted }
        assignment.status = "completed"
        assignment.completedAt = now
        assignment.score = score

        let attempt = StudyAttempt(context: context)
        attempt.id = UUID()
        attempt.category = assignment.category
        attempt.answer = answerSummary
        attempt.expectedAnswer = assignment.title
        attempt.isCorrect = score >= 1
        attempt.score = score
        attempt.occurredAt = now
        attempt.account = account
        try save()
    }

    func statistics(for accountID: UUID, now: Date = Date()) throws -> LearningStatistics {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let accountPredicate = NSPredicate(format: "account == %@", account)
        let vocabularyCount = try recordCount("VocabularyItem", predicate: accountPredicate)
        let masteredCount = try recordCount(
            "VocabularyItem",
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [
                accountPredicate,
                NSPredicate(format: "status == %@", VocabularyStatus.mastered.rawValue)
            ])
        )
        let dueCount = try recordCount(
            "VocabularyItem",
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [
                accountPredicate,
                NSPredicate(format: "status != %@", VocabularyStatus.mastered.rawValue),
                NSPredicate(format: "nextReviewAt <= %@", now as NSDate)
            ])
        )
        let homeworkPredicate = NSPredicate(format: "account == %@", account)
        let homeworkTotal = try recordCount("HomeworkAssignment", predicate: homeworkPredicate)
        let homeworkCompleted = try recordCount(
            "HomeworkAssignment",
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [
                homeworkPredicate,
                NSPredicate(format: "status == %@", "completed")
            ])
        )
        let writingPracticeCount = try recordCount("CharacterPractice", predicate: accountPredicate)
        let attempts = try attempts(for: accountID)
        let recentAttempts = attempts.prefix(20)
        let accuracy = recentAttempts.isEmpty
            ? nil
            : Double(recentAttempts.filter(\.isCorrect).count) / Double(recentAttempts.count)
        let activityDates = try activity(for: accountID, days: 90, now: now)
            .filter { $0.activityCount > 0 }
            .map(\.date)

        return LearningStatistics(
            vocabularyCount: vocabularyCount,
            masteredCount: masteredCount,
            dueCount: dueCount,
            homeworkCompleted: homeworkCompleted,
            homeworkTotal: homeworkTotal,
            writingPracticeCount: writingPracticeCount,
            recentAccuracy: accuracy,
            learningStreak: streak(from: activityDates, now: now)
        )
    }

    func tutorContext(for accountID: UUID) throws -> String {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let accountPredicate = NSPredicate(format: "account == %@", account)
        let difficultCount = try recordCount(
            "VocabularyItem",
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [
                accountPredicate,
                NSPredicate(format: "status == %@", VocabularyStatus.difficult.rawValue)
            ])
        )
        let masteredCount = try recordCount(
            "VocabularyItem",
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [
                accountPredicate,
                NSPredicate(format: "status == %@", VocabularyStatus.mastered.rawValue)
            ])
        )
        let dueCount = try recordCount(
            "VocabularyItem",
            predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [
                accountPredicate,
                NSPredicate(format: "status != %@", VocabularyStatus.mastered.rawValue),
                NSPredicate(format: "nextReviewAt <= %@", Date() as NSDate)
            ])
        )
        let writingPracticeCount = try recordCount("CharacterPractice", predicate: accountPredicate)

        let attemptRequest = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
        attemptRequest.fetchLimit = 12
        attemptRequest.predicate = NSPredicate(format: "account == %@", account)
        attemptRequest.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: false)]
        let recentAttempts = try context.fetch(attemptRequest)
        let errorCounts = Dictionary(grouping: recentAttempts.filter { !$0.isCorrect }, by: \.category)
            .mapValues(\.count)
        let knownCategories = ["lesson", "reading", "listening", "vocabulary", "homework", "dictation", "grammar", "writing", "voice"]
        let weakAreas = knownCategories.compactMap { category -> String? in
            guard let count = errorCounts[category], count > 0 else { return nil }
            return "\(category): \(count) recent missed answers"
        }
        let masteredWords = try vocabulary(for: accountID, status: .mastered).prefix(8)
        let dueWords = try dueVocabulary(for: accountID).prefix(8)
        let vocabularyCountLabel = masteredCount == 1 ? "item" : "items"

        var contextLines = [
            "Learner level: \(account.learningLevel).",
            "Preferred explanation language: \(account.preferredLanguage).",
            "Teaching approach: \(account.teachingMode).",
            "Structured progress: \(masteredCount) vocabulary \(vocabularyCountLabel) currently marked known; \(difficultCount) marked difficult; \(dueCount) reviews currently due; \(writingPracticeCount) character writing practices saved without automated scoring."
        ]
        if !masteredWords.isEmpty {
            contextLines.append("Vocabulary currently marked as known: \(masteredWords.map { memorySummary(for: $0) }.joined(separator: "; ")).")
        }
        if !dueWords.isEmpty {
            contextLines.append("Vocabulary requiring review: \(dueWords.map { memorySummary(for: $0) }.joined(separator: "; ")).")
        }
        if !weakAreas.isEmpty {
            contextLines.append("Recent areas to support: \(weakAreas.joined(separator: "; ")).")
        }
        contextLines.append("Treat this as a short summary, not proof of mastery. Ask the learner questions and update confidence from their actual answers.")
        return String(contextLines.joined(separator: "\n").prefix(2_000))
    }

    private func memorySummary(for item: VocabularyItem) -> String {
        let traditional = item.traditional.isEmpty ? "" : " / \(item.traditional)"
        let categories = [item.partOfSpeech, item.topic].filter { !$0.isEmpty }.joined(separator: ", ")
        let categoryDetails = categories.isEmpty ? "" : " [\(categories)]"
        return String("\(item.simplified)\(traditional) (\(item.pinyin)): \(item.meaning)\(categoryDetails)".prefix(120))
    }

    func recordLessonAttempt(
        for accountID: UUID,
        answer: String,
        expectedAnswer: String,
        wasCorrect: Bool,
        category: String = "lesson",
        now: Date = Date()
    ) throws {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let attempt = StudyAttempt(context: context)
        attempt.id = UUID()
        attempt.category = category
        attempt.answer = answer
        attempt.expectedAnswer = expectedAnswer
        attempt.isCorrect = wasCorrect
        attempt.score = wasCorrect ? 1 : 0
        attempt.occurredAt = now
        attempt.account = account
        try save()
    }

    @discardableResult
    func saveWritingPractice(
        for accountID: UUID,
        character: String,
        pinyin: String,
        meaning: String,
        drawingData: Data
    ) throws -> CharacterPractice {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let cleanCharacter = character.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPinyin = pinyin.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMeaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCharacter.isEmpty,
              cleanCharacter.count <= 4,
              !cleanPinyin.isEmpty,
              !cleanMeaning.isEmpty,
              !drawingData.isEmpty else {
            throw LearningError.incompleteWritingPractice
        }
        guard drawingData.count <= 5_000_000 else { throw LearningError.writingTooLarge }

        let practice = CharacterPractice(context: context)
        practice.id = UUID()
        practice.character = cleanCharacter
        practice.pinyin = cleanPinyin
        practice.meaning = cleanMeaning
        practice.drawingData = drawingData
        practice.createdAt = Date()
        practice.account = account
        try save()
        return practice
    }

    func writingHistory(for accountID: UUID, limit: Int = 30) throws -> [CharacterPractice] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<CharacterPractice>(entityName: "CharacterPractice")
        request.predicate = NSPredicate(format: "account == %@", account)
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        request.fetchLimit = min(max(limit, 1), 100)
        return try context.fetch(request)
    }

    func activity(for accountID: UUID, days: Int = 7, now: Date = Date()) throws -> [DailyActivity] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let calendar = Calendar.current
        let dayCount = min(max(days, 1), 90)
        let today = calendar.startOfDay(for: now)
        let firstDay = calendar.date(byAdding: .day, value: -(dayCount - 1), to: today) ?? today
        let request = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "account == %@", account),
            NSPredicate(format: "occurredAt >= %@", firstDay as NSDate)
        ])
        let attempts = try context.fetch(request)
        let counts = Dictionary(grouping: attempts, by: { calendar.startOfDay(for: $0.occurredAt) })
            .mapValues(\.count)
        let writingRequest = NSFetchRequest<NSDictionary>(entityName: "CharacterPractice")
        writingRequest.resultType = .dictionaryResultType
        writingRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "account == %@", account),
            NSPredicate(format: "createdAt >= %@", firstDay as NSDate)
        ])
        writingRequest.propertiesToFetch = ["createdAt"]
        let writingPractices = try context.fetch(writingRequest)
        var activityCounts = counts
        for practice in writingPractices {
            guard let createdAt = practice["createdAt"] as? Date else {
                throw LearningError.invalidWritingHistory
            }
            let date = calendar.startOfDay(for: createdAt)
            activityCounts[date, default: 0] += 1
        }

        return (0..<dayCount).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDay) else { return nil }
            return DailyActivity(date: date, activityCount: activityCounts[date, default: 0])
        }
    }

    private func attempts(for accountID: UUID) throws -> [StudyAttempt] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
        request.predicate = NSPredicate(format: "account == %@", account)
        request.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: false)]
        request.fetchLimit = 1_000
        request.fetchBatchSize = 100
        return try context.fetch(request)
    }

    private func recordCount(_ entityName: String, predicate: NSPredicate) throws -> Int {
        let request = NSFetchRequest<NSFetchRequestResult>(entityName: entityName)
        request.predicate = predicate
        return try context.count(for: request)
    }

    private func findAccount(_ accountID: UUID) throws -> Account? {
        let request = NSFetchRequest<Account>(entityName: "Account")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@", accountID as NSUUID)
        return try context.fetch(request).first
    }

    private func findVocabulary(_ itemID: UUID, account: Account) throws -> VocabularyItem? {
        let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@ AND account == %@", itemID as NSUUID, account)
        return try context.fetch(request).first
    }

    private func findHomework(_ assignmentID: UUID, account: Account) throws -> HomeworkAssignment? {
        let request = NSFetchRequest<HomeworkAssignment>(entityName: "HomeworkAssignment")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@ AND account == %@", assignmentID as NSUUID, account)
        return try context.fetch(request).first
    }

    private func save() throws {
        try context.save()
        changeID = UUID()
    }

    private func streak(from dates: [Date], now: Date) -> Int {
        let calendar = Calendar.current
        let studiedDays = Set(dates.map { calendar.startOfDay(for: $0) })
        var day = calendar.startOfDay(for: now)
        if !studiedDays.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day),
                  studiedDays.contains(yesterday) else { return 0 }
            day = yesterday
        }

        var count = 0
        while studiedDays.contains(day), let previousDay = calendar.date(byAdding: .day, value: -1, to: day) {
            count += 1
            day = previousDay
        }
        return count
    }
}

enum LearningError: LocalizedError {
    case incompleteVocabulary
    case duplicateVocabulary
    case vocabularyNotFound
    case incompleteHomework
    case homeworkNotFound
    case homeworkAlreadyCompleted
    case invalidScore
    case invalidHomeworkAnswers
    case incompleteWritingPractice
    case writingTooLarge
    case invalidWritingHistory

    var errorDescription: String? {
        switch self {
        case .incompleteVocabulary:
            return "Enter the Chinese characters, pinyin, and meaning."
        case .duplicateVocabulary:
            return "That word is already in this profile’s vocabulary."
        case .vocabularyNotFound:
            return "This vocabulary item is not available in the active profile."
        case .incompleteHomework:
            return "Enter a title and instructions for the assignment."
        case .homeworkNotFound:
            return "This assignment is not available in the active profile."
        case .homeworkAlreadyCompleted:
            return "This assignment has already been completed."
        case .invalidScore:
            return "Homework scores must be between zero and one."
        case .invalidHomeworkAnswers:
            return "The assignment answers do not match its saved vocabulary."
        case .incompleteWritingPractice:
            return "Enter one to four Chinese characters, their pinyin and meaning, then write in the practice grid."
        case .writingTooLarge:
            return "This drawing is too large to save. Clear part of the canvas and try again."
        case .invalidWritingHistory:
            return "A saved writing practice is missing its date and cannot be included in progress."
        }
    }
}
