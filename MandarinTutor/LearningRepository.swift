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

enum TutorMemoryKind: String, CaseIterable, Identifiable {
    case goal
    case interest
    case strength
    case weakness
    case note

    var id: String { rawValue }

    var title: String {
        switch self {
        case .goal: return "Goal"
        case .interest: return "Interest"
        case .strength: return "Strength"
        case .weakness: return "Difficulty"
        case .note: return "Note"
        }
    }
}

/// One marked answer in a finished assignment.
struct HomeworkResultLine: Codable, Equatable {
    let prompt: String
    let yourAnswer: String
    let correctAnswer: String
    let explanation: String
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
        if status == .mastered {
            // Mastered words still come back, just much later.
            item.nextReviewAt = Calendar.current.date(byAdding: .day, value: 30, to: now) ?? now
        } else {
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
        for (word, answer) in zip(expectedWords, answers) {
            // A word deleted since the homework was set has no schedule to update.
            guard let item = try findVocabulary(word.id, account: account) else { continue }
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
        var correctCount = 0
        for (word, answer) in zip(expectedWords, answers) {
            let normalizedAnswer = answer.answer.filter { !$0.isWhitespace }
            let acceptedAnswers = [word.simplified, word.traditional ?? ""].filter { !$0.isEmpty }
            let isCorrect = acceptedAnswers.contains(normalizedAnswer)
            if isCorrect { correctCount += 1 }
            guard let item = try findVocabulary(word.id, account: account) else { continue }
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
            let wasAlreadyMastered = item.correctStreak >= 4
            item.correctStreak = Int16(min(Int(item.correctStreak) + 1, 4))
            item.status = item.correctStreak >= 4 ? VocabularyStatus.mastered.rawValue : VocabularyStatus.learning.rawValue
            let intervalDays: [Int] = [1, 3, 7, 14]
            let interval = wasAlreadyMastered
                ? 45
                : intervalDays[min(Int(item.correctStreak) - 1, intervalDays.count - 1)]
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
        StudyActivity.credit(account: account, in: context, now: now)
    }

    func vocabularyItem(for accountID: UUID, simplified: String) throws -> VocabularyItem? {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        request.fetchLimit = 1
        request.predicate = NSPredicate(
            format: "account == %@ AND simplified ==[cd] %@",
            account,
            simplified.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        return try context.fetch(request).first
    }

    func vocabularyHeadwords(for accountID: UUID) throws -> Set<String> {
        Set(try vocabulary(for: accountID).map(\.simplified))
    }

    func deleteVocabulary(itemID: UUID, accountID: UUID) throws {
        guard let account = try findAccount(accountID),
              let item = try findVocabulary(itemID, account: account) else {
            throw LearningError.vocabularyNotFound
        }
        context.delete(item)
        try save()
    }

    func deleteHomework(assignmentID: UUID, accountID: UUID) throws {
        guard let account = try findAccount(accountID),
              let assignment = try findHomework(assignmentID, account: account) else {
            throw LearningError.homeworkNotFound
        }
        context.delete(assignment)
        try save()
    }

    /// Keeps the answers of a finished assignment so they can be reviewed later.
    func saveHomeworkResult(
        _ lines: [HomeworkResultLine],
        assignmentID: UUID,
        accountID: UUID
    ) throws {
        guard let account = try findAccount(accountID),
              let assignment = try findHomework(assignmentID, account: account) else {
            throw LearningError.homeworkNotFound
        }
        assignment.resultJSON = try JSONEncoder().encode(Array(lines.prefix(80)))
        try save()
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
        assignment.resultJSON = Data()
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
            "Structured progress: \(masteredCount) vocabulary \(vocabularyCountLabel) currently marked known; \(difficultCount) marked difficult; \(dueCount) reviews currently due; \(writingPracticeCount) character writing practices saved."
        ]
        // Memories come early so the length limit never cuts them off.
        let remembered = try memories(for: accountID).prefix(10)
        if !remembered.isEmpty {
            let lines = remembered.map { memory -> String in
                let kind = TutorMemoryKind(rawValue: memory.kind)?.title ?? "Note"
                return "\(kind): \(memory.content.prefix(120))"
            }
            contextLines.append("What the learner has asked you to remember: \(lines.joined(separator: "; ")).")
        }
        if let guidance = try difficultyGuidance(for: accountID) {
            contextLines.append(guidance)
        }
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

    /// Tells the tutor how hard to pitch material, from recent marked answers.
    func difficultyGuidance(for accountID: UUID) throws -> String? {
        guard let accuracy = try recentAccuracy(for: accountID) else { return nil }
        let percent = Int((accuracy.fraction * 100).rounded())
        let advice: String
        if accuracy.fraction >= 0.85 {
            advice = "Stretch the learner slightly: longer sentences and a few new words."
        } else if accuracy.fraction < 0.6 {
            advice = "Ease off: shorter sentences, more repetition and more support."
        } else {
            advice = "Keep the current difficulty."
        }
        return "Recent accuracy: \(percent)% over \(accuracy.count) answers. \(advice)"
    }

    /// The share of correct answers among the latest ones, once there are enough
    /// of them to mean something.
    func recentAccuracy(for accountID: UUID, sample: Int = 30) throws -> (fraction: Double, count: Int)? {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
        request.fetchLimit = sample
        request.predicate = NSPredicate(format: "account == %@", account)
        request.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: false)]
        let attempts = try context.fetch(request)
        guard attempts.count >= 10 else { return nil }
        let correct = attempts.filter(\.isCorrect).count
        return (Double(correct) / Double(attempts.count), attempts.count)
    }

    // MARK: - Long-term tutor memory

    func memories(for accountID: UUID) throws -> [TutorMemory] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<TutorMemory>(entityName: "TutorMemory")
        request.predicate = NSPredicate(format: "account == %@", account)
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        return try context.fetch(request)
    }

    /// Returns nil when the same thing is already remembered.
    @discardableResult
    func addMemory(
        for accountID: UUID,
        kind: TutorMemoryKind,
        content: String,
        source: String = "learner",
        now: Date = Date()
    ) throws -> TutorMemory? {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let clean = String(content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard !clean.isEmpty else { return nil }
        let existing = try memories(for: accountID)
        if existing.contains(where: { $0.content.localizedCaseInsensitiveCompare(clean) == .orderedSame }) {
            return nil
        }
        // Keep the list short enough to read and to send with a request.
        for old in existing.dropFirst(49) {
            context.delete(old)
        }
        let memory = TutorMemory(context: context)
        memory.id = UUID()
        memory.kind = kind.rawValue
        memory.content = clean
        memory.source = source
        memory.createdAt = now
        memory.account = account
        try save()
        return memory
    }

    func deleteMemory(memoryID: UUID, accountID: UUID) throws {
        guard let memory = try memories(for: accountID).first(where: { $0.id == memoryID }) else { return }
        context.delete(memory)
        try save()
    }

    // MARK: - Study time

    /// Adds practice time to the day it happened on.
    func recordStudyTime(
        for accountID: UUID,
        seconds: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws {
        guard seconds > 0 else { return }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let day = calendar.startOfDay(for: now)
        let request = NSFetchRequest<StudyDay>(entityName: "StudyDay")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "account == %@ AND day == %@", account, day as NSDate)
        let record: StudyDay
        if let existing = try context.fetch(request).first {
            record = existing
        } else {
            record = StudyDay(context: context)
            record.id = UUID()
            record.day = day
            record.seconds = 0
            record.account = account
        }
        record.seconds = Int32(min(Int(record.seconds) + seconds, 86_400))
        try save()
    }

    func studySeconds(
        for accountID: UUID,
        on date: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Int {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<StudyDay>(entityName: "StudyDay")
        request.predicate = NSPredicate(
            format: "account == %@ AND day == %@",
            account,
            calendar.startOfDay(for: date) as NSDate
        )
        return try context.fetch(request).reduce(0) { $0 + Int($1.seconds) }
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
        StudyActivity.credit(account: account, in: context, now: now)
        try save()
    }

    @discardableResult
    func saveWritingPractice(
        for accountID: UUID,
        character: String,
        pinyin: String,
        meaning: String,
        drawingData: Data,
        score: Double = -1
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
        practice.score = score < 0 ? -1 : min(score, 1)
        practice.account = account
        StudyActivity.credit(account: account, in: context)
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

    /// Everything milestones are measured against, from this learner's real activity.
    func learningSnapshot(for accountID: UUID, courseDays: Int, now: Date = Date()) throws -> LearningSnapshot {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let owned = NSPredicate(format: "account == %@", account)
        func count(_ entity: String, _ extra: String? = nil) throws -> Int {
            var predicates = [owned]
            if let extra { predicates.append(NSPredicate(format: extra)) }
            return try recordCount(entity, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: predicates))
        }
        let dayRequest = NSFetchRequest<StudyDay>(entityName: "StudyDay")
        dayRequest.predicate = NSPredicate(format: "account == %@ AND seconds > 0", account)
        let days = try context.fetch(dayRequest)
        var snapshot = LearningSnapshot()
        snapshot.words = try count("VocabularyItem")
        snapshot.mastered = try count("VocabularyItem", "status == \"mastered\"")
        snapshot.studyDays = days.count
        snapshot.studyMinutes = days.reduce(0) { $0 + Int($1.seconds) } / 60
        snapshot.streak = streak(from: days.map(\.day), now: now)
        snapshot.answers = try count("StudyAttempt")
        snapshot.correctAnswers = try count("StudyAttempt", "isCorrect == YES")
        snapshot.writtenCharacters = try count("CharacterPractice")
        snapshot.homeworkDone = try count("HomeworkAssignment", "status == \"completed\"")
        snapshot.conversations = try count("TutorSession")
        snapshot.courseDays = courseDays
        return snapshot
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
