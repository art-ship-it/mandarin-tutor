import CoreData
import Combine
import Foundation

struct AccountDataExport: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let profile: ExportedLearnerProfile
    let conversations: [ExportedConversation]
    let vocabulary: [ExportedVocabularyItem]
    let homework: [ExportedHomeworkAssignment]
    let studyAttempts: [ExportedStudyAttempt]
    let characterPractices: [ExportedCharacterPractice]
    // Added after version 2 shipped, so older backups may not contain them.
    var studyDays: [ExportedStudyDay]? = nil
    var memories: [ExportedTutorMemory]? = nil
}

struct ExportedStudyDay: Codable {
    let id: UUID
    let day: Date
    let seconds: Int32
}

struct ExportedTutorMemory: Codable {
    let id: UUID
    let kind: String
    let content: String
    let source: String
    let createdAt: Date
}

struct ExportedLearnerProfile: Codable {
    let id: UUID
    let displayName: String
    let createdAt: Date
    let learningLevel: String
    let preferredLanguage: String
    let teachingMode: String
    let dailyGoalMinutes: Int16
    let voiceInputLanguage: String
    let speechRate: Double
    let mandarinVoiceIdentifier: String
    let aiModel: String
    let aiTemperature: Double
    let aiMaxTokens: Int16
    let remindersEnabled: Bool
    let reminderHour: Int16
    let reminderMinute: Int16
}

struct ExportedConversation: Codable {
    let id: UUID
    let createdAt: Date
    let title: String
    let mode: String
    let summary: String
    let messages: [ExportedTutorMessage]
}

struct ExportedTutorMessage: Codable {
    let id: UUID
    let createdAt: Date
    let role: String
    let content: String
}

struct ExportedVocabularyItem: Codable {
    let id: UUID
    let simplified: String
    let traditional: String?
    let pinyin: String
    let meaning: String
    let partOfSpeech: String?
    let topic: String?
    let exampleSentence: String
    let exampleTranslation: String
    let notes: String
    let status: String
    let createdAt: Date
    let nextReviewAt: Date
    let lastReviewedAt: Date?
    let reviewCount: Int32
    let correctStreak: Int16
}

struct ExportedHomeworkAssignment: Codable {
    let id: UUID
    let title: String
    let category: String
    let instructions: String
    let status: String
    let payloadJSON: Data
    let createdAt: Date
    let dueAt: Date?
    let completedAt: Date?
    let score: Double
    var resultJSON: Data? = nil
}

struct ExportedStudyAttempt: Codable {
    let id: UUID
    let category: String
    let answer: String
    let expectedAnswer: String
    let isCorrect: Bool
    let score: Double
    let occurredAt: Date
    let vocabularyItemID: UUID?
}

struct ExportedCharacterPractice: Codable {
    let id: UUID
    let character: String
    let pinyin: String
    let meaning: String
    let drawingData: Data
    let createdAt: Date
    var score: Double? = nil
}

/// Records received from the cloud, sorted by kind.
struct CloudRecordBatch {
    var vocabulary: [ExportedVocabularyItem] = []
    var studyDays: [ExportedStudyDay] = []
    var attempts: [ExportedStudyAttempt] = []
    var homework: [ExportedHomeworkAssignment] = []
    var practices: [ExportedCharacterPractice] = []
    var conversations: [ExportedConversation] = []
    var memories: [ExportedTutorMemory] = []
}

struct AccountBackupImportSummary {
    let conversations: Int
    let vocabulary: Int
    let homework: Int
    let studyAttempts: Int
    let characterPractices: Int

    var recordCount: Int {
        conversations + vocabulary + homework + studyAttempts + characterPractices
    }
}

enum AccountBackupError: LocalizedError, Equatable {
    case invalidBackup
    case unsupportedVersion
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidBackup:
            return "This backup is incomplete or invalid. No profile data was changed."
        case .unsupportedVersion:
            return "This backup uses an unsupported format version. No profile data was changed."
        case .tooLarge:
            return "This backup exceeds the 50 MB import limit."
        }
    }
}

@MainActor
final class AccountRepository: ObservableObject {
    @Published private(set) var accounts: [Account] = []
    @Published private(set) var loadError: String?

    private let context: NSManagedObjectContext
    var managedObjectContext: NSManagedObjectContext { context }

    init(context: NSManagedObjectContext) {
        self.context = context
        do {
            try reload()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func reload() throws {
        let request = NSFetchRequest<Account>(entityName: "Account")
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        accounts = try context.fetch(request)
        loadError = nil
    }

    @discardableResult
    /// Creates a learner. An empty `pin` creates a profile without a PIN, which opens with one tap.
    func createAccount(name: String, pin: String = "") throws -> Account {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw AccountError.emptyName }
        var salt = Data()
        var digest = Data()
        if !pin.isEmpty {
            try validate(pin: pin)
            salt = PINHasher.makeSalt()
            digest = try PINHasher.digest(pin: pin, salt: salt)
        }
        let account = Account(context: context)
        account.id = UUID()
        account.displayName = cleanName
        account.pinSalt = salt
        account.pinDigest = digest
        account.createdAt = Date()
        account.learningLevel = "Beginner"
        account.preferredLanguage = "English"
        account.teachingMode = "detailed"
        account.dailyGoalMinutes = 15
        account.voiceInputLanguage = "mandarin"
        account.speechRate = 0.42
        account.mandarinVoiceIdentifier = ""
        account.aiModel = "openai/gpt-4o-mini"
        account.aiTemperature = 0.6
        account.aiMaxTokens = 512
        account.remindersEnabled = false
        account.reminderHour = 19
        account.reminderMinute = 0
        try context.save()
        try reload()
        return account
    }

    @discardableResult
    func updateAccount(_ accountID: UUID, name: String, newPIN: String?, removePIN: Bool = false) throws -> Account {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw AccountError.emptyName }
        let credentials: (salt: Data, digest: Data)?
        if let newPIN, !newPIN.isEmpty {
            try validate(pin: newPIN)
            let salt = PINHasher.makeSalt()
            credentials = (salt, try PINHasher.digest(pin: newPIN, salt: salt))
        } else {
            credentials = nil
        }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }

        account.displayName = cleanName
        if let credentials {
            account.pinSalt = credentials.salt
            account.pinDigest = credentials.digest
            account.failedPINAttempts = 0
            account.pinLockedUntil = nil
        } else if removePIN {
            account.pinSalt = Data()
            account.pinDigest = Data()
            account.failedPINAttempts = 0
            account.pinLockedUntil = nil
        }
        try context.save()
        try reload()
        return account
    }

    /// Checks a PIN. After five wrong attempts in a row the profile is locked for
    /// a short, growing period so that PINs cannot be guessed quickly.
    func authenticate(accountID: UUID, pin: String, now: Date = Date()) throws -> Bool {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        guard account.hasPIN else { return true }
        if let lockedUntil = account.pinLockedUntil, lockedUntil > now {
            throw AccountError.tooManyAttempts(
                seconds: max(1, Int(lockedUntil.timeIntervalSince(now).rounded(.up)))
            )
        }
        let candidate = try PINHasher.digest(pin: pin, salt: account.pinSalt)
        let matches = PINHasher.matches(candidate, digest: account.pinDigest)
        if matches {
            account.failedPINAttempts = 0
            account.pinLockedUntil = nil
        } else {
            account.failedPINAttempts = Int16(min(Int(account.failedPINAttempts) + 1, 100))
            let excess = Int(account.failedPINAttempts) - 5
            if excess >= 0 {
                let delay = min(30 * (1 << min(excess, 5)), 900)
                account.pinLockedUntil = now.addingTimeInterval(TimeInterval(delay))
            }
        }
        if context.hasChanges { try context.save() }
        return matches
    }

    func updateLearningPreferences(
        accountID: UUID,
        level: String,
        preferredLanguage: String,
        teachingMode: String,
        dailyGoalMinutes: Int16
    ) throws {
        let validLevels = ["Beginner", "Elementary", "Intermediate", "Advanced"]
        let validLanguages = ["English", "Mandarin", "Bilingual"]
        let validModes = ["detailed", "conversation", "immersion", "revision", "exam"]
        guard validLevels.contains(level),
              validLanguages.contains(preferredLanguage),
              validModes.contains(teachingMode) else {
            throw AccountError.invalidLearningPreferences
        }
        guard (5...120).contains(dailyGoalMinutes) else { throw AccountError.invalidLearningGoal }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        account.learningLevel = level
        account.preferredLanguage = preferredLanguage
        account.teachingMode = teachingMode
        account.dailyGoalMinutes = dailyGoalMinutes
        try context.save()
        try reload()
    }

    func updateAISettings(
        accountID: UUID,
        model: String,
        temperature: Double,
        maxTokens: Int16
    ) throws {
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanModel.isEmpty, (0...2).contains(temperature), (64...4096).contains(maxTokens) else {
            throw AccountError.invalidAISettings
        }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        account.aiModel = cleanModel
        account.aiTemperature = temperature
        account.aiMaxTokens = maxTokens
        try context.save()
        try reload()
    }

    func updateVoiceSettings(
        accountID: UUID,
        inputLanguage: String,
        speechRate: Double,
        voiceIdentifier: String
    ) throws {
        guard ["mandarin", "english"].contains(inputLanguage),
              (0.35...0.5).contains(speechRate),
              voiceIdentifier.count <= 200 else {
            throw AccountError.invalidVoiceSettings
        }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        account.voiceInputLanguage = inputLanguage
        account.speechRate = speechRate
        account.mandarinVoiceIdentifier = voiceIdentifier
        try context.save()
        try reload()
    }

    func updateReminderSettings(
        accountID: UUID,
        enabled: Bool,
        hour: Int,
        minute: Int
    ) throws {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw AccountError.invalidReminderSettings
        }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        account.remindersEnabled = enabled
        account.reminderHour = Int16(hour)
        account.reminderMinute = Int16(minute)
        try context.save()
        try reload()
    }

    func createSession(
        for accountID: UUID,
        title: String = "New conversation",
        mode: String = "chat"
    ) throws -> TutorSession {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let session = TutorSession(context: context)
        session.id = UUID()
        session.createdAt = Date()
        session.title = title
        session.mode = mode
        session.summary = ""
        session.account = account
        try context.save()
        return session
    }

    func createMessage(in sessionID: UUID, for accountID: UUID, role: String, content: String) throws -> TutorMessage {
        guard role == "user" || role == "assistant" else { throw AccountError.invalidMessage }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AccountError.emptyMessage
        }
        guard let session = try findSession(sessionID, accountID: accountID) else {
            throw AccountError.sessionNotFound
        }

        let message = TutorMessage(context: context)
        message.id = UUID()
        message.createdAt = Date()
        message.role = role
        message.content = content
        message.session = session
        if role == "user", let account = try findAccount(accountID) {
            StudyActivity.credit(account: account, in: context)
        }
        try context.save()
        return message
    }

    func updateSessionSummary(_ summary: String, sessionID: UUID, accountID: UUID) throws {
        guard let session = try findSession(sessionID, accountID: accountID) else {
            throw AccountError.sessionNotFound
        }
        session.summary = summary
        try context.save()
    }

    func sessions(for accountID: UUID) throws -> [TutorSession] {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<TutorSession>(entityName: "TutorSession")
        request.predicate = NSPredicate(format: "account == %@", account)
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        return try context.fetch(request)
    }

    func messages(in sessionID: UUID, for accountID: UUID) throws -> [TutorMessage] {
        guard let session = try findSession(sessionID, accountID: accountID) else {
            throw AccountError.sessionNotFound
        }
        let request = NSFetchRequest<TutorMessage>(entityName: "TutorMessage")
        request.predicate = NSPredicate(format: "session == %@", session)
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        return try context.fetch(request)
    }

    /// Removes one conversation and its messages from this learner only.
    func deleteSession(_ sessionID: UUID, accountID: UUID) throws {
        guard let session = try findSession(sessionID, accountID: accountID) else {
            throw AccountError.sessionNotFound
        }
        context.delete(session)
        try context.save()
    }

    func deleteAccount(_ accountID: UUID) throws {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        context.delete(account)
        try context.save()
        try reload()
        Task {
            await StudyReminderScheduler.shared.removeNotifications(for: accountID)
        }
    }

    func exportSnapshot(for accountID: UUID, exportedAt: Date = Date()) throws -> AccountDataExport {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let accountPredicate = NSPredicate(format: "account == %@", account)

        let sessionRequest = NSFetchRequest<TutorSession>(entityName: "TutorSession")
        sessionRequest.predicate = accountPredicate
        sessionRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        let sessions = try context.fetch(sessionRequest)
        let conversations = try sessions.map { session in
            let messageRequest = NSFetchRequest<TutorMessage>(entityName: "TutorMessage")
            messageRequest.predicate = NSPredicate(format: "session == %@", session)
            messageRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
            let messages = try context.fetch(messageRequest).map {
                ExportedTutorMessage(id: $0.id, createdAt: $0.createdAt, role: $0.role, content: $0.content)
            }
            return ExportedConversation(
                id: session.id,
                createdAt: session.createdAt,
                title: session.title,
                mode: session.mode,
                summary: session.summary,
                messages: messages
            )
        }

        let vocabularyRequest = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        vocabularyRequest.predicate = accountPredicate
        vocabularyRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        let vocabulary = try context.fetch(vocabularyRequest).map {
            ExportedVocabularyItem(
                id: $0.id,
                simplified: $0.simplified,
                traditional: $0.traditional,
                pinyin: $0.pinyin,
                meaning: $0.meaning,
                partOfSpeech: $0.partOfSpeech,
                topic: $0.topic,
                exampleSentence: $0.exampleSentence,
                exampleTranslation: $0.exampleTranslation,
                notes: $0.notes,
                status: $0.status,
                createdAt: $0.createdAt,
                nextReviewAt: $0.nextReviewAt,
                lastReviewedAt: $0.lastReviewedAt,
                reviewCount: $0.reviewCount,
                correctStreak: $0.correctStreak
            )
        }

        let homeworkRequest = NSFetchRequest<HomeworkAssignment>(entityName: "HomeworkAssignment")
        homeworkRequest.predicate = accountPredicate
        homeworkRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        let homework = try context.fetch(homeworkRequest).map {
            ExportedHomeworkAssignment(
                id: $0.id,
                title: $0.title,
                category: $0.category,
                instructions: $0.instructions,
                status: $0.status,
                payloadJSON: $0.payloadJSON,
                createdAt: $0.createdAt,
                dueAt: $0.dueAt,
                completedAt: $0.completedAt,
                score: $0.score,
                resultJSON: $0.resultJSON
            )
        }

        let attemptRequest = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
        attemptRequest.predicate = accountPredicate
        attemptRequest.sortDescriptors = [NSSortDescriptor(key: "occurredAt", ascending: true)]
        let studyAttempts = try context.fetch(attemptRequest).map {
            ExportedStudyAttempt(
                id: $0.id,
                category: $0.category,
                answer: $0.answer,
                expectedAnswer: $0.expectedAnswer,
                isCorrect: $0.isCorrect,
                score: $0.score,
                occurredAt: $0.occurredAt,
                vocabularyItemID: $0.vocabularyItem?.id
            )
        }

        let practiceRequest = NSFetchRequest<CharacterPractice>(entityName: "CharacterPractice")
        practiceRequest.predicate = accountPredicate
        practiceRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        let characterPractices = try context.fetch(practiceRequest).map {
            ExportedCharacterPractice(
                id: $0.id,
                character: $0.character,
                pinyin: $0.pinyin,
                meaning: $0.meaning,
                drawingData: $0.drawingData,
                createdAt: $0.createdAt,
                score: $0.score
            )
        }

        let dayRequest = NSFetchRequest<StudyDay>(entityName: "StudyDay")
        dayRequest.predicate = accountPredicate
        dayRequest.sortDescriptors = [NSSortDescriptor(key: "day", ascending: true)]
        let studyDays = try context.fetch(dayRequest).map {
            ExportedStudyDay(id: $0.id, day: $0.day, seconds: $0.seconds)
        }

        let memoryRequest = NSFetchRequest<TutorMemory>(entityName: "TutorMemory")
        memoryRequest.predicate = accountPredicate
        memoryRequest.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        let memories = try context.fetch(memoryRequest).map {
            ExportedTutorMemory(
                id: $0.id,
                kind: $0.kind,
                content: $0.content,
                source: $0.source,
                createdAt: $0.createdAt
            )
        }

        return AccountDataExport(
            schemaVersion: 2,
            exportedAt: exportedAt,
            profile: ExportedLearnerProfile(
                id: account.id,
                displayName: account.displayName,
                createdAt: account.createdAt,
                learningLevel: account.learningLevel,
                preferredLanguage: account.preferredLanguage,
                teachingMode: account.teachingMode,
                dailyGoalMinutes: account.dailyGoalMinutes,
                voiceInputLanguage: account.voiceInputLanguage,
                speechRate: account.speechRate,
                mandarinVoiceIdentifier: account.mandarinVoiceIdentifier,
                aiModel: account.aiModel,
                aiTemperature: account.aiTemperature,
                aiMaxTokens: account.aiMaxTokens,
                remindersEnabled: account.remindersEnabled,
                reminderHour: account.reminderHour,
                reminderMinute: account.reminderMinute
            ),
            conversations: conversations,
            vocabulary: vocabulary,
            homework: homework,
            studyAttempts: studyAttempts,
            characterPractices: characterPractices,
            studyDays: studyDays,
            memories: memories
        )
    }

    func exportFile(for accountID: UUID) throws -> URL {
        let snapshot = try exportSnapshot(for: accountID)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mandarin-tutor-export-\(UUID().uuidString).json")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    @discardableResult
    func importBackup(_ data: Data, into accountID: UUID) throws -> AccountBackupImportSummary {
        guard data.count <= 50 * 1_024 * 1_024 else { throw AccountBackupError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: AccountDataExport
        do {
            backup = try decoder.decode(AccountDataExport.self, from: data)
        } catch {
            throw AccountBackupError.invalidBackup
        }
        guard backup.schemaVersion == 2 else { throw AccountBackupError.unsupportedVersion }
        guard Self.isValid(backup) else { throw AccountBackupError.invalidBackup }
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }

        try context.save()
        do {
            account.learningLevel = backup.profile.learningLevel
            account.preferredLanguage = backup.profile.preferredLanguage
            account.teachingMode = backup.profile.teachingMode
            account.dailyGoalMinutes = backup.profile.dailyGoalMinutes
            account.voiceInputLanguage = backup.profile.voiceInputLanguage
            account.speechRate = backup.profile.speechRate
            account.mandarinVoiceIdentifier = backup.profile.mandarinVoiceIdentifier
            account.aiModel = backup.profile.aiModel
            account.aiTemperature = backup.profile.aiTemperature
            account.aiMaxTokens = backup.profile.aiMaxTokens
            account.remindersEnabled = backup.profile.remindersEnabled
            account.reminderHour = backup.profile.reminderHour
            account.reminderMinute = backup.profile.reminderMinute

            var sessionsByID: [UUID: TutorSession] = [:]
            for conversation in backup.conversations {
                let sessionRequest = NSFetchRequest<TutorSession>(entityName: "TutorSession")
                sessionRequest.fetchLimit = 1
                sessionRequest.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    conversation.id as NSUUID,
                    account
                )
                let session = try context.fetch(sessionRequest).first ?? TutorSession(context: context)
                session.id = conversation.id
                session.createdAt = conversation.createdAt
                session.title = conversation.title
                session.mode = conversation.mode
                session.summary = conversation.summary
                session.account = account
                sessionsByID[conversation.id] = session

                for message in conversation.messages {
                    let messageRequest = NSFetchRequest<TutorMessage>(entityName: "TutorMessage")
                    messageRequest.fetchLimit = 1
                    messageRequest.predicate = NSPredicate(
                        format: "id == %@ AND session == %@",
                        message.id as NSUUID,
                        session
                    )
                    let object = try context.fetch(messageRequest).first ?? TutorMessage(context: context)
                    object.id = message.id
                    object.createdAt = message.createdAt
                    object.role = message.role
                    object.content = message.content
                    object.session = session
                }
            }

            var vocabularyByID: [UUID: VocabularyItem] = [:]
            for item in backup.vocabulary {
                let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
                request.fetchLimit = 1
                request.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    item.id as NSUUID,
                    account
                )
                let existingByID = try context.fetch(request).first
                let object: VocabularyItem
                if let existingByID {
                    object = existingByID
                } else {
                    let sameWordRequest = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
                    sameWordRequest.fetchLimit = 1
                    sameWordRequest.predicate = NSPredicate(
                        format: "simplified ==[cd] %@ AND account == %@",
                        item.simplified,
                        account
                    )
                    object = try context.fetch(sameWordRequest).first ?? VocabularyItem(context: context)
                }
                object.id = item.id
                object.simplified = item.simplified
                object.traditional = item.traditional ?? ""
                object.pinyin = item.pinyin
                object.meaning = item.meaning
                object.partOfSpeech = item.partOfSpeech ?? ""
                object.topic = item.topic ?? ""
                object.exampleSentence = item.exampleSentence
                object.exampleTranslation = item.exampleTranslation
                object.notes = item.notes
                object.status = item.status
                object.createdAt = item.createdAt
                object.nextReviewAt = item.nextReviewAt
                object.lastReviewedAt = item.lastReviewedAt
                object.reviewCount = item.reviewCount
                object.correctStreak = item.correctStreak
                object.account = account
                vocabularyByID[item.id] = object
            }

            for item in backup.homework {
                let request = NSFetchRequest<HomeworkAssignment>(entityName: "HomeworkAssignment")
                request.fetchLimit = 1
                request.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    item.id as NSUUID,
                    account
                )
                let object = try context.fetch(request).first ?? HomeworkAssignment(context: context)
                object.id = item.id
                object.title = item.title
                object.category = item.category
                object.instructions = item.instructions
                object.status = item.status
                object.payloadJSON = item.payloadJSON
                object.createdAt = item.createdAt
                object.dueAt = item.dueAt
                object.completedAt = item.completedAt
                object.score = item.score
                object.resultJSON = item.resultJSON ?? Data()
                object.account = account
            }

            for item in backup.studyAttempts {
                let request = NSFetchRequest<StudyAttempt>(entityName: "StudyAttempt")
                request.fetchLimit = 1
                request.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    item.id as NSUUID,
                    account
                )
                let object = try context.fetch(request).first ?? StudyAttempt(context: context)
                object.id = item.id
                object.category = item.category
                object.answer = item.answer
                object.expectedAnswer = item.expectedAnswer
                object.isCorrect = item.isCorrect
                object.score = item.score
                object.occurredAt = item.occurredAt
                object.account = account
                object.vocabularyItem = item.vocabularyItemID.flatMap { vocabularyByID[$0] ?? existingVocabularyItem(id: $0, account: account) }
            }

            for item in backup.characterPractices {
                let request = NSFetchRequest<CharacterPractice>(entityName: "CharacterPractice")
                request.fetchLimit = 1
                request.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    item.id as NSUUID,
                    account
                )
                let object = try context.fetch(request).first ?? CharacterPractice(context: context)
                object.id = item.id
                object.character = item.character
                object.pinyin = item.pinyin
                object.meaning = item.meaning
                object.drawingData = item.drawingData
                object.createdAt = item.createdAt
                object.score = item.score ?? -1
                object.account = account
            }

            for item in backup.studyDays ?? [] {
                let request = NSFetchRequest<StudyDay>(entityName: "StudyDay")
                request.fetchLimit = 1
                request.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    item.id as NSUUID,
                    account
                )
                let object = try context.fetch(request).first ?? StudyDay(context: context)
                object.id = item.id
                object.day = item.day
                object.seconds = item.seconds
                object.account = account
            }

            for item in backup.memories ?? [] {
                let request = NSFetchRequest<TutorMemory>(entityName: "TutorMemory")
                request.fetchLimit = 1
                request.predicate = NSPredicate(
                    format: "id == %@ AND account == %@",
                    item.id as NSUUID,
                    account
                )
                let object = try context.fetch(request).first ?? TutorMemory(context: context)
                object.id = item.id
                object.kind = item.kind
                object.content = item.content
                object.source = item.source
                object.createdAt = item.createdAt
                object.account = account
            }

            try context.save()
            try reload()
        } catch {
            context.rollback()
            throw error
        }

        return AccountBackupImportSummary(
            conversations: backup.conversations.count,
            vocabulary: backup.vocabulary.count,
            homework: backup.homework.count,
            studyAttempts: backup.studyAttempts.count,
            characterPractices: backup.characterPractices.count
        )
    }

    private static func isValid(_ backup: AccountDataExport) -> Bool {
        let profile = backup.profile
        guard !profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ["Beginner", "Elementary", "Intermediate", "Advanced"].contains(profile.learningLevel),
              ["English", "Mandarin", "Bilingual"].contains(profile.preferredLanguage),
              ["detailed", "conversation", "immersion", "revision", "exam"].contains(profile.teachingMode),
              (5...120).contains(profile.dailyGoalMinutes),
              ["mandarin", "english"].contains(profile.voiceInputLanguage),
              (0.35...0.5).contains(profile.speechRate),
              profile.mandarinVoiceIdentifier.count <= 200,
              !profile.aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              (0...2).contains(profile.aiTemperature),
              (64...4096).contains(profile.aiMaxTokens),
              (0...23).contains(profile.reminderHour),
              (0...59).contains(profile.reminderMinute) else {
            return false
        }

        guard uniqueIDs(backup.conversations.map(\.id)),
              uniqueIDs(backup.vocabulary.map(\.id)),
              uniqueIDs(backup.homework.map(\.id)),
              uniqueIDs(backup.studyAttempts.map(\.id)),
              uniqueIDs(backup.characterPractices.map(\.id)) else {
            return false
        }
        let allMessages = backup.conversations.flatMap(\.messages)
        guard uniqueIDs(allMessages.map(\.id)),
              uniqueIDs(backup.vocabulary.map(\.id)),
              backup.conversations.allSatisfy({
                  $0.title.count <= 300 && $0.mode.count <= 100 && $0.summary.count <= 10_000
                      && $0.messages.allSatisfy {
                          ["user", "assistant"].contains($0.role)
                              && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              && $0.content.count <= 100_000
                      }
              }),
              backup.vocabulary.allSatisfy({
                  !$0.simplified.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0.simplified.count <= 100
                      && $0.pinyin.count <= 200
                      && !$0.meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0.meaning.count <= 2_000
                      && VocabularyStatus(rawValue: $0.status) != nil
                      && $0.reviewCount >= 0
                      && $0.correctStreak >= 0
              }),
              backup.homework.allSatisfy({
                  !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0.title.count <= 300
                      && $0.instructions.count <= 10_000
                      && $0.payloadJSON.count <= 1_000_000
                      && ["upcoming", "inProgress", "completed"].contains($0.status)
                      && (0...1).contains($0.score)
              }),
              backup.studyAttempts.allSatisfy({ attempt in
                  attempt.category.count <= 100 && attempt.answer.count <= 2_000
                      && attempt.expectedAnswer.count <= 2_000
                      && (0...1).contains(attempt.score)
                      && (attempt.vocabularyItemID == nil || backup.vocabulary.contains { item in
                          item.id == attempt.vocabularyItemID
                      })
              }),
              backup.characterPractices.allSatisfy({
                  !$0.character.isEmpty && $0.character.count <= 20
                      && $0.pinyin.count <= 200 && $0.meaning.count <= 2_000
                      && $0.drawingData.count <= 5_000_000
                      && ($0.score == nil || (-1...1).contains($0.score ?? -1))
              }),
              backup.homework.allSatisfy({ ($0.resultJSON?.count ?? 0) <= 1_000_000 }),
              uniqueIDs((backup.studyDays ?? []).map(\.id)),
              uniqueIDs((backup.memories ?? []).map(\.id)),
              (backup.studyDays ?? []).allSatisfy({ (0...86_400).contains($0.seconds) }),
              (backup.memories ?? []).allSatisfy({
                  TutorMemoryKind(rawValue: $0.kind) != nil
                      && ["learner", "tutor"].contains($0.source)
                      && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && $0.content.count <= 300
              }) else {
            return false
        }
        return true
    }

    private static func uniqueIDs(_ ids: [UUID]) -> Bool {
        Set(ids).count == ids.count
    }

    private func existingVocabularyItem(id: UUID, account: Account) -> VocabularyItem? {
        let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@ AND account == %@", id as NSUUID, account)
        return try? context.fetch(request).first
    }

    /// Merges records received from the cloud into one learner without ever changing local ids
    /// and without replacing newer local progress with older cloud copies.
    func mergeCloudRecords(_ batch: CloudRecordBatch, profile: ExportedLearnerProfile, into accountID: UUID) throws {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        try context.save()
        do {
            try mergeVocabulary(batch.vocabulary, account: account)
            try mergeStudyDays(batch.studyDays, account: account)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        var homework: [ExportedHomeworkAssignment] = []
        for item in batch.homework {
            let request = NSFetchRequest<HomeworkAssignment>(entityName: "HomeworkAssignment")
            request.fetchLimit = 1
            request.predicate = NSPredicate(format: "id == %@ AND account == %@", item.id as NSUUID, account)
            if let local = try context.fetch(request).first {
                if local.completedAt == nil && item.completedAt != nil { homework.append(item) }
            } else {
                homework.append(item)
            }
        }
        let rest = AccountDataExport(
            schemaVersion: 2,
            exportedAt: Date(),
            profile: profile,
            conversations: batch.conversations,
            vocabulary: [],
            homework: homework,
            studyAttempts: batch.attempts,
            characterPractices: batch.practices,
            studyDays: nil,
            memories: batch.memories
        )
        guard !(rest.conversations.isEmpty && homework.isEmpty && rest.studyAttempts.isEmpty
                && rest.characterPractices.isEmpty && (rest.memories ?? []).isEmpty) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try importBackup(try encoder.encode(rest), into: accountID)
    }

    private static func changeDate(_ item: ExportedVocabularyItem) -> Date {
        max(item.createdAt, item.lastReviewedAt ?? item.createdAt)
    }

    private func mergeVocabulary(_ items: [ExportedVocabularyItem], account: Account) throws {
        for item in items {
            // Cloud data is checked like an imported backup before it is trusted.
            guard VocabularyStatus(rawValue: item.status) != nil,
                  !item.simplified.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  item.simplified.count <= 100, item.pinyin.count <= 200, item.meaning.count <= 2_000,
                  item.reviewCount >= 0, item.correctStreak >= 0
            else { continue }
            let byID = existingVocabularyItem(id: item.id, account: account)
            let target: VocabularyItem
            if let byID {
                target = byID
            } else {
                let request = NSFetchRequest<VocabularyItem>(entityName: "VocabularyItem")
                request.fetchLimit = 1
                request.predicate = NSPredicate(format: "simplified ==[cd] %@ AND account == %@", item.simplified, account)
                if let sameWord = try context.fetch(request).first {
                    target = sameWord
                } else {
                    let created = VocabularyItem(context: context)
                    created.id = item.id
                    created.createdAt = item.createdAt
                    created.account = account
                    target = created
                    apply(item, to: target)
                    continue
                }
            }
            let localChange = max(target.createdAt, target.lastReviewedAt ?? target.createdAt)
            if Self.changeDate(item) > localChange { apply(item, to: target) }
        }
    }

    private func apply(_ item: ExportedVocabularyItem, to object: VocabularyItem) {
        object.simplified = item.simplified
        object.traditional = item.traditional ?? ""
        object.pinyin = item.pinyin
        object.meaning = item.meaning
        object.partOfSpeech = item.partOfSpeech ?? ""
        object.topic = item.topic ?? ""
        object.exampleSentence = item.exampleSentence
        object.exampleTranslation = item.exampleTranslation
        object.notes = item.notes
        object.status = item.status
        object.nextReviewAt = item.nextReviewAt
        object.lastReviewedAt = item.lastReviewedAt
        object.reviewCount = item.reviewCount
        object.correctStreak = item.correctStreak
    }

    /// One row per calendar day: when two devices recorded the same day, the larger total wins.
    private func mergeStudyDays(_ days: [ExportedStudyDay], account: Account) throws {
        let calendar = Calendar.current
        for item in days {
            let day = calendar.startOfDay(for: item.day)
            let request = NSFetchRequest<StudyDay>(entityName: "StudyDay")
            request.predicate = NSPredicate(format: "account == %@ AND day == %@", account, day as NSDate)
            let local = try context.fetch(request)
            if let first = local.first {
                first.seconds = max(first.seconds, item.seconds)
            } else {
                let created = StudyDay(context: context)
                created.id = item.id
                created.day = day
                created.seconds = item.seconds
                created.account = account
            }
        }
    }

    private func findAccount(_ accountID: UUID) throws -> Account? {
        let request = NSFetchRequest<Account>(entityName: "Account")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@", accountID as NSUUID)
        return try context.fetch(request).first
    }

    private func findSession(_ sessionID: UUID, accountID: UUID) throws -> TutorSession? {
        guard let account = try findAccount(accountID) else { throw AccountError.accountNotFound }
        let request = NSFetchRequest<TutorSession>(entityName: "TutorSession")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "id == %@ AND account == %@", sessionID as NSUUID, account)
        return try context.fetch(request).first
    }

    private func validate(pin: String) throws {
        let digits = pin.utf8
        guard digits.count >= 4, digits.count <= 8, digits.allSatisfy({ (48...57).contains($0) }) else {
            throw AccountError.invalidPIN
        }
    }
}

enum AccountError: LocalizedError {
    case tooManyAttempts(seconds: Int)
    case emptyName
    case invalidPIN
    case accountNotFound
    case sessionNotFound
    case invalidMessage
    case emptyMessage
    case invalidLearningGoal
    case invalidAISettings
    case invalidLearningPreferences
    case invalidVoiceSettings
    case invalidReminderSettings

    var errorDescription: String? {
        switch self {
        case .tooManyAttempts(let seconds):
            return "Too many incorrect PINs. Try again in \(seconds) seconds."
        case .emptyName:
            return "Enter a name for this profile."
        case .invalidPIN:
            return "Use a PIN of 4 to 8 digits."
        case .accountNotFound:
            return "This profile is no longer available."
        case .sessionNotFound:
            return "This conversation is not available in the active profile."
        case .invalidMessage:
            return "The conversation message role is invalid."
        case .emptyMessage:
            return "Enter a message before saving it."
        case .invalidLearningGoal:
            return "Choose a daily learning goal between 5 and 120 minutes."
        case .invalidAISettings:
            return "Choose a model and supported generation settings."
        case .invalidLearningPreferences:
            return "Choose a supported learning level, language, and teaching mode."
        case .invalidVoiceSettings:
            return "Choose a supported voice language, playback speed, and system voice."
        case .invalidReminderSettings:
            return "Choose a reminder time using a valid hour and minute."
        }
    }
}
