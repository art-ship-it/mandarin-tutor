import CryptoKit
import Foundation

/// What is remembered about one learner's cloud sync, on this iPad only.
struct CloudSyncState: Codable, Equatable {
    var enabled = false
    /// Identifies this iPad so it can skip the records it uploaded itself.
    var deviceID = UUID().uuidString
    /// The server time of the last record received.
    var cursor: String?
    /// Everything changed up to this moment has been uploaded.
    var pushedThrough: Date?
    var lastSyncAt: Date?
    var courseHash: String?
    var milestoneHash: String?
}

struct CloudSyncReport: Equatable {
    var uploaded = 0
    var downloaded = 0
}

/// Keeps one learner's data in step with the cloud. Local storage stays the source of truth, so
/// everything works offline; a sync uploads what changed since the last one and downloads what
/// other devices uploaded. Learner data is never uploaded unless the learner switched sync on.
@MainActor
final class CloudSyncEngine {
    static let stateName = "cloudSync"

    private let cloud: CloudService
    private let accounts: AccountRepository
    private let learning: LearningRepository
    private let store: LearnerLocalStore

    init(cloud: CloudService, accounts: AccountRepository, learning: LearningRepository, store: LearnerLocalStore = LearnerLocalStore()) {
        self.cloud = cloud
        self.accounts = accounts
        self.learning = learning
        self.store = store
    }

    func state(for accountID: UUID) -> CloudSyncState {
        store.load(CloudSyncState.self, Self.stateName, for: accountID) ?? CloudSyncState()
    }

    private func save(_ state: CloudSyncState, for accountID: UUID) {
        try? store.save(state, Self.stateName, for: accountID)
    }

    func setEnabled(_ enabled: Bool, for accountID: UUID) {
        var current = state(for: accountID)
        current.enabled = enabled
        if !enabled { current.cursor = nil; current.pushedThrough = nil }
        save(current, for: accountID)
    }

    /// Removes this learner's cloud copy (used when the learner is deleted or sync is turned off for good).
    func deleteCloudCopy(of accountID: UUID) async throws {
        try await cloud.deleteProfile(id: accountID)
    }

    @discardableResult
    func sync(accountID: UUID) async throws -> CloudSyncReport {
        var current = state(for: accountID)
        guard current.enabled else { return CloudSyncReport() }
        guard cloud.isSignedIn else { throw CloudError.notSignedIn }
        let startedAt = Date()
        var report = CloudSyncReport()

        var snapshot = try accounts.exportSnapshot(for: accountID)
        let hasPIN = accounts.accounts.first(where: { $0.id == accountID })?.hasPIN ?? false
        try await cloud.upsertProfile(
            id: accountID, name: snapshot.profile.displayName,
            level: snapshot.profile.learningLevel, hasPIN: hasPIN
        )

        // 1. Download what other devices uploaded.
        var cursor = current.cursor
        while true {
            let page = try await cloud.pullRecords(profileID: accountID, after: cursor)
            if page.isEmpty { break }
            let foreign = page.filter { Self.deviceID(in: $0.payload) != current.deviceID }
            report.downloaded += try apply(foreign, to: accountID, profile: snapshot.profile)
            cursor = page.last?.syncedAt
            current.cursor = cursor
            save(current, for: accountID)
            if page.count < 200 { break }
        }

        // 2. Upload what changed here.
        snapshot = try accounts.exportSnapshot(for: accountID)
        var records = Self.changedRecords(in: snapshot, since: current.pushedThrough, profileID: accountID, deviceID: current.deviceID)
        try Self.addLocalStateRecords(
            to: &records, store: store, accountID: accountID, state: &current, now: startedAt
        )
        report.uploaded = records.count
        try await cloud.pushRecords(records)
        try await cloud.uploadStats(profileID: accountID, stats(for: accountID, snapshot: snapshot))

        current.pushedThrough = startedAt
        current.lastSyncAt = Date()
        save(current, for: accountID)
        return report
    }

    // MARK: building uploads

    static func deviceID(in payload: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: payload) as? [String: Any])?["_device"] as? String
    }

    static func record<T: Encodable>(
        kind: String, id: String, value: T, profileID: UUID, deviceID: String, updatedAt: Date
    ) -> SyncRecord? {
        guard let data = try? JSONEncoder.learner.encode(value),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        object["_device"] = deviceID
        guard let payload = try? JSONSerialization.data(withJSONObject: object),
              payload.count < 60_000
        else { return nil }
        return SyncRecord(profileID: profileID, kind: kind, recordID: id, payload: payload, updatedAt: updatedAt)
    }

    /// Records changed after `since` (everything on the first sync). Vocabulary goes first so
    /// attempts that refer to it arrive after it.
    static func changedRecords(
        in snapshot: AccountDataExport, since: Date?, profileID: UUID, deviceID: String
    ) -> [SyncRecord] {
        func isNew(_ date: Date) -> Bool { since.map { date > $0 } ?? true }
        var records: [SyncRecord] = []
        for item in snapshot.vocabulary where isNew(max(item.createdAt, item.lastReviewedAt ?? item.createdAt)) {
            let changed = max(item.createdAt, item.lastReviewedAt ?? item.createdAt)
            if let r = record(kind: "vocabulary", id: item.id.uuidString, value: item, profileID: profileID, deviceID: deviceID, updatedAt: changed) {
                records.append(r)
            }
        }
        let calendar = Calendar.current
        let recentDays = since.map { calendar.startOfDay(for: $0).addingTimeInterval(-86_400) }
        for item in snapshot.studyDays ?? [] where recentDays.map({ item.day >= $0 }) ?? true {
            let key = CourseCalendar.dayKey(for: item.day)
            if let r = record(kind: "study_day", id: key, value: item, profileID: profileID, deviceID: deviceID, updatedAt: Date()) {
                records.append(r)
            }
        }
        for item in snapshot.studyAttempts where isNew(item.occurredAt) {
            if let r = record(kind: "attempt", id: item.id.uuidString, value: item, profileID: profileID, deviceID: deviceID, updatedAt: item.occurredAt) {
                records.append(r)
            }
        }
        for item in snapshot.homework where isNew(item.completedAt ?? item.createdAt) {
            if let r = record(kind: "homework", id: item.id.uuidString, value: item, profileID: profileID, deviceID: deviceID, updatedAt: item.completedAt ?? item.createdAt) {
                records.append(r)
            }
        }
        for item in snapshot.characterPractices where isNew(item.createdAt) {
            if let r = record(kind: "practice", id: item.id.uuidString, value: item, profileID: profileID, deviceID: deviceID, updatedAt: item.createdAt) {
                records.append(r)
            }
        }
        for item in snapshot.memories ?? [] where isNew(item.createdAt) {
            if let r = record(kind: "memory", id: item.id.uuidString, value: item, profileID: profileID, deviceID: deviceID, updatedAt: item.createdAt) {
                records.append(r)
            }
        }
        for item in snapshot.conversations {
            let last = item.messages.last?.createdAt ?? item.createdAt
            guard isNew(last) else { continue }
            // A long conversation is cut to its newest messages so one record stays small.
            var trimmed = item
            while trimmed.messages.count > 1,
                  record(kind: "conversation", id: item.id.uuidString, value: trimmed, profileID: profileID, deviceID: deviceID, updatedAt: last) == nil {
                trimmed = ExportedConversation(
                    id: item.id, createdAt: item.createdAt, title: item.title, mode: item.mode,
                    summary: item.summary, messages: Array(trimmed.messages.dropFirst(max(1, trimmed.messages.count / 4)))
                )
            }
            if let r = record(kind: "conversation", id: item.id.uuidString, value: trimmed, profileID: profileID, deviceID: deviceID, updatedAt: last) {
                records.append(r)
            }
        }
        return records
    }

    /// Course progress and milestone dates, uploaded when they changed.
    static func addLocalStateRecords(
        to records: inout [SyncRecord], store: LearnerLocalStore, accountID: UUID, state: inout CloudSyncState, now: Date
    ) throws {
        if let course = store.load(CourseState.self, "course", for: accountID),
           let r = record(kind: "course", id: "course", value: course, profileID: accountID, deviceID: state.deviceID, updatedAt: now) {
            let hash = digest(r.payload)
            if hash != state.courseHash { records.append(r); state.courseHash = hash }
        }
        if let ledger = store.load(MilestoneLedger.self, "milestones", for: accountID),
           let r = record(kind: "milestone", id: "ledger", value: ledger, profileID: accountID, deviceID: state.deviceID, updatedAt: now) {
            let hash = digest(r.payload)
            if hash != state.milestoneHash { records.append(r); state.milestoneHash = hash }
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: applying downloads

    private func apply(_ records: [RemoteRecord], to accountID: UUID, profile: ExportedLearnerProfile) throws -> Int {
        guard !records.isEmpty else { return 0 }
        let decoder = JSONDecoder.learner
        var batch = CloudRecordBatch()
        var applied = 0
        for record in records where !record.deleted {
            switch record.kind {
            case "vocabulary":
                if let value = try? decoder.decode(ExportedVocabularyItem.self, from: record.payload) { batch.vocabulary.append(value); applied += 1 }
            case "study_day":
                if let value = try? decoder.decode(ExportedStudyDay.self, from: record.payload) { batch.studyDays.append(value); applied += 1 }
            case "attempt":
                if let value = try? decoder.decode(ExportedStudyAttempt.self, from: record.payload) { batch.attempts.append(value); applied += 1 }
            case "homework":
                if let value = try? decoder.decode(ExportedHomeworkAssignment.self, from: record.payload) { batch.homework.append(value); applied += 1 }
            case "practice":
                if let value = try? decoder.decode(ExportedCharacterPractice.self, from: record.payload) { batch.practices.append(value); applied += 1 }
            case "conversation":
                if let value = try? decoder.decode(ExportedConversation.self, from: record.payload) { batch.conversations.append(value); applied += 1 }
            case "memory":
                if let value = try? decoder.decode(ExportedTutorMemory.self, from: record.payload) { batch.memories.append(value); applied += 1 }
            case "course":
                if let remote = try? decoder.decode(CourseState.self, from: record.payload) {
                    mergeCourse(remote, into: accountID)
                    applied += 1
                }
            case "milestone":
                if let remote = try? decoder.decode(MilestoneLedger.self, from: record.payload) {
                    mergeLedger(remote, into: accountID)
                    applied += 1
                }
            default:
                break
            }
        }
        // Each batch is merged on its own; one bad record must not block the rest.
        try accounts.mergeCloudRecords(batch, profile: profile, into: accountID)
        return applied
    }

    /// Course progress only ever moves forward: the copy that is further along wins.
    private func mergeCourse(_ remote: CourseState, into accountID: UUID) {
        let local = store.load(CourseState.self, "course", for: accountID)
        if local == nil || remote.dayCount > (local?.dayCount ?? 0) {
            try? store.save(remote, "course", for: accountID)
        }
    }

    private func mergeLedger(_ remote: MilestoneLedger, into accountID: UUID) {
        var local = store.load(MilestoneLedger.self, "milestones", for: accountID) ?? MilestoneLedger()
        for (id, date) in remote.earnedAt where MilestoneCatalog.milestone(id: id) != nil {
            if let existing = local.earnedAt[id] {
                local.earnedAt[id] = min(existing, date)
            } else {
                local.earnedAt[id] = date
            }
        }
        try? store.save(local, "milestones", for: accountID)
    }

    // MARK: statistics

    private func stats(for accountID: UUID, snapshot: AccountDataExport) throws -> ProfileStatsUpload {
        let progress = LearnerProgress(learning: learning, store: store)
        let ledger = progress.ledger(for: accountID)
        let learned = progress.snapshot(for: accountID) ?? LearningSnapshot()
        var upload = ProfileStatsUpload()
        upload.wordsTotal = learned.words
        upload.wordsMastered = learned.mastered
        upload.studySeconds = (snapshot.studyDays ?? []).reduce(0) { $0 + Int($1.seconds) }
        upload.studyDays = learned.studyDays
        upload.streakDays = learned.streak
        upload.lessonsDone = learned.courseDays
        upload.attemptsTotal = learned.answers
        upload.attemptsCorrect = learned.correctAnswers
        upload.milestones = ledger.earnedAt.count
        upload.courseDay = learned.courseDays
        upload.lastActive = (snapshot.studyDays ?? []).map(\.day).max()
        return upload
    }
}
