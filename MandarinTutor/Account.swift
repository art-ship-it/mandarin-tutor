import CoreData
import Foundation

@objc(Account)
final class Account: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var displayName: String
    @NSManaged var pinSalt: Data
    @NSManaged var pinDigest: Data

    /// Profiles may be created without a PIN; they open with one tap.
    var hasPIN: Bool { !pinDigest.isEmpty }
    @NSManaged var createdAt: Date
    @NSManaged var learningLevel: String
    @NSManaged var preferredLanguage: String
    @NSManaged var teachingMode: String
    @NSManaged var dailyGoalMinutes: Int16
    @NSManaged var voiceInputLanguage: String
    @NSManaged var speechRate: Double
    @NSManaged var mandarinVoiceIdentifier: String
    @NSManaged var aiModel: String
    @NSManaged var aiTemperature: Double
    @NSManaged var aiMaxTokens: Int16
    @NSManaged var remindersEnabled: Bool
    @NSManaged var reminderHour: Int16
    @NSManaged var reminderMinute: Int16
    @NSManaged var failedPINAttempts: Int16
    @NSManaged var pinLockedUntil: Date?
    @NSManaged var sessions: NSSet?
    @NSManaged var vocabularyItems: NSSet?
    @NSManaged var homeworkAssignments: NSSet?
    @NSManaged var studyAttempts: NSSet?
    @NSManaged var writingPractices: NSSet?
    @NSManaged var studyDays: NSSet?
    @NSManaged var memories: NSSet?
}

@objc(TutorSession)
final class TutorSession: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var createdAt: Date
    @NSManaged var title: String
    @NSManaged var mode: String
    @NSManaged var summary: String
    @NSManaged var account: Account?
    @NSManaged var messages: NSSet?
}

@objc(TutorMessage)
final class TutorMessage: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var createdAt: Date
    @NSManaged var role: String
    @NSManaged var content: String
    @NSManaged var session: TutorSession?
}

@objc(VocabularyItem)
final class VocabularyItem: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var simplified: String
    @NSManaged var traditional: String
    @NSManaged var pinyin: String
    @NSManaged var meaning: String
    @NSManaged var partOfSpeech: String
    @NSManaged var topic: String
    @NSManaged var exampleSentence: String
    @NSManaged var exampleTranslation: String
    @NSManaged var notes: String
    @NSManaged var status: String
    @NSManaged var createdAt: Date
    @NSManaged var nextReviewAt: Date
    @NSManaged var lastReviewedAt: Date?
    @NSManaged var reviewCount: Int32
    @NSManaged var correctStreak: Int16
    @NSManaged var account: Account?
    @NSManaged var attempts: NSSet?
}

@objc(HomeworkAssignment)
final class HomeworkAssignment: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var title: String
    @NSManaged var category: String
    @NSManaged var instructions: String
    @NSManaged var status: String
    @NSManaged var payloadJSON: Data
    @NSManaged var createdAt: Date
    @NSManaged var dueAt: Date?
    @NSManaged var completedAt: Date?
    @NSManaged var score: Double
    @NSManaged var resultJSON: Data
    @NSManaged var account: Account?
}

@objc(StudyAttempt)
final class StudyAttempt: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var category: String
    @NSManaged var answer: String
    @NSManaged var expectedAnswer: String
    @NSManaged var isCorrect: Bool
    @NSManaged var score: Double
    @NSManaged var occurredAt: Date
    @NSManaged var account: Account?
    @NSManaged var vocabularyItem: VocabularyItem?
}

@objc(CharacterPractice)
final class CharacterPractice: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var character: String
    @NSManaged var pinyin: String
    @NSManaged var meaning: String
    @NSManaged var drawingData: Data
    @NSManaged var createdAt: Date
    @NSManaged var score: Double
    @NSManaged var account: Account?
}

/// Time spent practising on one calendar day.
@objc(StudyDay)
final class StudyDay: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var day: Date
    @NSManaged var seconds: Int32
    @NSManaged var account: Account?
}

/// Something the tutor should remember about a learner. The learner can see,
/// edit and delete every one of these.
@objc(TutorMemory)
final class TutorMemory: NSManagedObject, Identifiable {
    @NSManaged var id: UUID
    @NSManaged var kind: String
    @NSManaged var content: String
    @NSManaged var source: String
    @NSManaged var createdAt: Date
    @NSManaged var account: Account?
}

enum AccountModel {
    static let shared = make()

    static func make() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        let accountEntity = NSEntityDescription()
        accountEntity.name = "Account"
        accountEntity.managedObjectClassName = NSStringFromClass(Account.self)
        accountEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("displayName", type: .stringAttributeType),
            attribute("pinSalt", type: .binaryDataAttributeType),
            attribute("pinDigest", type: .binaryDataAttributeType),
            attribute("createdAt", type: .dateAttributeType),
            attribute("learningLevel", type: .stringAttributeType, defaultValue: "Beginner"),
            attribute("preferredLanguage", type: .stringAttributeType, defaultValue: "English"),
            attribute("teachingMode", type: .stringAttributeType, defaultValue: "detailed"),
            attribute("dailyGoalMinutes", type: .integer16AttributeType, defaultValue: 15),
            attribute("voiceInputLanguage", type: .stringAttributeType, defaultValue: "mandarin"),
            attribute("speechRate", type: .doubleAttributeType, defaultValue: 0.42),
            attribute("mandarinVoiceIdentifier", type: .stringAttributeType, defaultValue: ""),
            attribute("aiModel", type: .stringAttributeType, defaultValue: "openai/gpt-4o-mini"),
            attribute("aiTemperature", type: .doubleAttributeType, defaultValue: 0.6),
            attribute("aiMaxTokens", type: .integer16AttributeType, defaultValue: 512),
            attribute("remindersEnabled", type: .booleanAttributeType, defaultValue: false),
            attribute("reminderHour", type: .integer16AttributeType, defaultValue: 19),
            attribute("reminderMinute", type: .integer16AttributeType, defaultValue: 0),
            attribute("failedPINAttempts", type: .integer16AttributeType, defaultValue: 0),
            attribute("pinLockedUntil", type: .dateAttributeType, optional: true)
        ]

        let sessionEntity = NSEntityDescription()
        sessionEntity.name = "TutorSession"
        sessionEntity.managedObjectClassName = NSStringFromClass(TutorSession.self)
        sessionEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("createdAt", type: .dateAttributeType),
            attribute("title", type: .stringAttributeType),
            attribute("mode", type: .stringAttributeType),
            attribute("summary", type: .stringAttributeType)
        ]

        let messageEntity = NSEntityDescription()
        messageEntity.name = "TutorMessage"
        messageEntity.managedObjectClassName = NSStringFromClass(TutorMessage.self)
        messageEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("createdAt", type: .dateAttributeType),
            attribute("role", type: .stringAttributeType),
            attribute("content", type: .stringAttributeType)
        ]

        let vocabularyEntity = NSEntityDescription()
        vocabularyEntity.name = "VocabularyItem"
        vocabularyEntity.managedObjectClassName = NSStringFromClass(VocabularyItem.self)
        vocabularyEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("simplified", type: .stringAttributeType),
            attribute("traditional", type: .stringAttributeType, defaultValue: ""),
            attribute("pinyin", type: .stringAttributeType),
            attribute("meaning", type: .stringAttributeType),
            attribute("partOfSpeech", type: .stringAttributeType, defaultValue: ""),
            attribute("topic", type: .stringAttributeType, defaultValue: ""),
            attribute("exampleSentence", type: .stringAttributeType, defaultValue: ""),
            attribute("exampleTranslation", type: .stringAttributeType, defaultValue: ""),
            attribute("notes", type: .stringAttributeType, defaultValue: ""),
            attribute("status", type: .stringAttributeType, defaultValue: "new"),
            attribute("createdAt", type: .dateAttributeType),
            attribute("nextReviewAt", type: .dateAttributeType),
            attribute("lastReviewedAt", type: .dateAttributeType, optional: true),
            attribute("reviewCount", type: .integer32AttributeType, defaultValue: 0),
            attribute("correctStreak", type: .integer16AttributeType, defaultValue: 0)
        ]

        let homeworkEntity = NSEntityDescription()
        homeworkEntity.name = "HomeworkAssignment"
        homeworkEntity.managedObjectClassName = NSStringFromClass(HomeworkAssignment.self)
        homeworkEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("title", type: .stringAttributeType),
            attribute("category", type: .stringAttributeType),
            attribute("instructions", type: .stringAttributeType),
            attribute("status", type: .stringAttributeType, defaultValue: "upcoming"),
            attribute("payloadJSON", type: .binaryDataAttributeType, defaultValue: Data()),
            attribute("createdAt", type: .dateAttributeType),
            attribute("dueAt", type: .dateAttributeType, optional: true),
            attribute("completedAt", type: .dateAttributeType, optional: true),
            attribute("score", type: .doubleAttributeType, defaultValue: 0.0),
            attribute("resultJSON", type: .binaryDataAttributeType, defaultValue: Data())
        ]

        let attemptEntity = NSEntityDescription()
        attemptEntity.name = "StudyAttempt"
        attemptEntity.managedObjectClassName = NSStringFromClass(StudyAttempt.self)
        attemptEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("category", type: .stringAttributeType),
            attribute("answer", type: .stringAttributeType, defaultValue: ""),
            attribute("expectedAnswer", type: .stringAttributeType, defaultValue: ""),
            attribute("isCorrect", type: .booleanAttributeType),
            attribute("score", type: .doubleAttributeType),
            attribute("occurredAt", type: .dateAttributeType)
        ]

        let writingEntity = NSEntityDescription()
        writingEntity.name = "CharacterPractice"
        writingEntity.managedObjectClassName = NSStringFromClass(CharacterPractice.self)
        writingEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("character", type: .stringAttributeType),
            attribute("pinyin", type: .stringAttributeType),
            attribute("meaning", type: .stringAttributeType),
            attribute("drawingData", type: .binaryDataAttributeType),
            attribute("createdAt", type: .dateAttributeType),
            // -1 means the attempt was saved without stroke comparison.
            attribute("score", type: .doubleAttributeType, defaultValue: -1.0)
        ]

        let studyDayEntity = NSEntityDescription()
        studyDayEntity.name = "StudyDay"
        studyDayEntity.managedObjectClassName = NSStringFromClass(StudyDay.self)
        studyDayEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("day", type: .dateAttributeType),
            attribute("seconds", type: .integer32AttributeType, defaultValue: 0)
        ]

        let memoryEntity = NSEntityDescription()
        memoryEntity.name = "TutorMemory"
        memoryEntity.managedObjectClassName = NSStringFromClass(TutorMemory.self)
        memoryEntity.properties = [
            attribute("id", type: .UUIDAttributeType),
            attribute("kind", type: .stringAttributeType),
            attribute("content", type: .stringAttributeType),
            attribute("source", type: .stringAttributeType, defaultValue: "learner"),
            attribute("createdAt", type: .dateAttributeType)
        ]

        let accountSessions = NSRelationshipDescription()
        accountSessions.name = "sessions"
        accountSessions.destinationEntity = sessionEntity
        accountSessions.minCount = 0
        accountSessions.maxCount = 0
        accountSessions.deleteRule = .cascadeDeleteRule
        accountSessions.isOptional = true

        let sessionAccount = NSRelationshipDescription()
        sessionAccount.name = "account"
        sessionAccount.destinationEntity = accountEntity
        sessionAccount.minCount = 1
        sessionAccount.maxCount = 1
        sessionAccount.deleteRule = .nullifyDeleteRule
        sessionAccount.isOptional = false

        accountSessions.inverseRelationship = sessionAccount
        sessionAccount.inverseRelationship = accountSessions
        accountEntity.properties.append(accountSessions)
        sessionEntity.properties.append(sessionAccount)

        let accountVocabulary = relationship(
            "vocabularyItems",
            to: vocabularyEntity,
            deleteRule: .cascadeDeleteRule
        )
        let vocabularyAccount = relationship(
            "account",
            to: accountEntity,
            deleteRule: .nullifyDeleteRule,
            optional: false,
            maximumCount: 1
        )
        accountVocabulary.inverseRelationship = vocabularyAccount
        vocabularyAccount.inverseRelationship = accountVocabulary
        accountEntity.properties.append(accountVocabulary)
        vocabularyEntity.properties.append(vocabularyAccount)

        let accountHomework = relationship(
            "homeworkAssignments",
            to: homeworkEntity,
            deleteRule: .cascadeDeleteRule
        )
        let homeworkAccount = relationship(
            "account",
            to: accountEntity,
            deleteRule: .nullifyDeleteRule,
            optional: false,
            maximumCount: 1
        )
        accountHomework.inverseRelationship = homeworkAccount
        homeworkAccount.inverseRelationship = accountHomework
        accountEntity.properties.append(accountHomework)
        homeworkEntity.properties.append(homeworkAccount)

        let accountAttempts = relationship(
            "studyAttempts",
            to: attemptEntity,
            deleteRule: .cascadeDeleteRule
        )
        let attemptAccount = relationship(
            "account",
            to: accountEntity,
            deleteRule: .nullifyDeleteRule,
            optional: false,
            maximumCount: 1
        )
        accountAttempts.inverseRelationship = attemptAccount
        attemptAccount.inverseRelationship = accountAttempts
        accountEntity.properties.append(accountAttempts)
        attemptEntity.properties.append(attemptAccount)

        let accountWriting = relationship(
            "writingPractices",
            to: writingEntity,
            deleteRule: .cascadeDeleteRule
        )
        let writingAccount = relationship(
            "account",
            to: accountEntity,
            deleteRule: .nullifyDeleteRule,
            optional: false,
            maximumCount: 1
        )
        accountWriting.inverseRelationship = writingAccount
        writingAccount.inverseRelationship = accountWriting
        accountEntity.properties.append(accountWriting)
        writingEntity.properties.append(writingAccount)

        for (name, entity) in [("studyDays", studyDayEntity), ("memories", memoryEntity)] {
            let owned = relationship(name, to: entity, deleteRule: .cascadeDeleteRule)
            let owner = relationship(
                "account",
                to: accountEntity,
                deleteRule: .nullifyDeleteRule,
                optional: false,
                maximumCount: 1
            )
            owned.inverseRelationship = owner
            owner.inverseRelationship = owned
            accountEntity.properties.append(owned)
            entity.properties.append(owner)
        }

        // Deleting a word keeps the learner's answer history for progress.
        let vocabularyAttempts = relationship(
            "attempts",
            to: attemptEntity,
            deleteRule: .nullifyDeleteRule
        )
        let attemptVocabulary = relationship(
            "vocabularyItem",
            to: vocabularyEntity,
            deleteRule: .nullifyDeleteRule,
            optional: true,
            maximumCount: 1
        )
        vocabularyAttempts.inverseRelationship = attemptVocabulary
        attemptVocabulary.inverseRelationship = vocabularyAttempts
        vocabularyEntity.properties.append(vocabularyAttempts)
        attemptEntity.properties.append(attemptVocabulary)

        let sessionMessages = NSRelationshipDescription()
        sessionMessages.name = "messages"
        sessionMessages.destinationEntity = messageEntity
        sessionMessages.minCount = 0
        sessionMessages.maxCount = 0
        sessionMessages.deleteRule = .cascadeDeleteRule
        sessionMessages.isOptional = true

        let messageSession = NSRelationshipDescription()
        messageSession.name = "session"
        messageSession.destinationEntity = sessionEntity
        messageSession.minCount = 1
        messageSession.maxCount = 1
        messageSession.deleteRule = .nullifyDeleteRule
        messageSession.isOptional = false

        sessionMessages.inverseRelationship = messageSession
        messageSession.inverseRelationship = sessionMessages
        sessionEntity.properties.append(sessionMessages)
        messageEntity.properties.append(messageSession)
        model.entities = [
            accountEntity,
            sessionEntity,
            messageEntity,
            vocabularyEntity,
            homeworkEntity,
            attemptEntity,
            writingEntity,
            studyDayEntity,
            memoryEntity
        ]
        return model
    }

    private static func attribute(
        _ name: String,
        type: NSAttributeType,
        optional: Bool = false,
        defaultValue: Any? = nil
    ) -> NSAttributeDescription {
        let description = NSAttributeDescription()
        description.name = name
        description.attributeType = type
        description.isOptional = optional
        description.defaultValue = defaultValue
        return description
    }

    private static func relationship(
        _ name: String,
        to: NSEntityDescription,
        deleteRule: NSDeleteRule,
        optional: Bool = true,
        maximumCount: Int = 0
    ) -> NSRelationshipDescription {
        let description = NSRelationshipDescription()
        description.name = name
        description.destinationEntity = to
        description.minCount = optional ? 0 : 1
        description.maxCount = maximumCount
        description.deleteRule = deleteRule
        description.isOptional = optional
        return description
    }
}
