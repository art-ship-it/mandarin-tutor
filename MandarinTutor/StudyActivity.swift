import CoreData
import Foundation

/// Turns real learning events (an answer, a spoken sentence, a written character, a chat
/// message) into study time. Having a screen open does not count: between two events at most
/// `maximumGap` seconds are credited, so a screen left open on a desk earns nothing.
struct ActivityMeter: Equatable {
    /// Credit for the first event after a pause: the time spent reading and thinking before it.
    static let firstEventCredit = 20
    /// Gaps longer than this are treated as a pause.
    static let maximumGap: TimeInterval = 120

    private(set) var lastEventAt: Date?

    /// The seconds this event is worth.
    mutating func credit(at now: Date) -> Int {
        defer { lastEventAt = now }
        guard let last = lastEventAt else { return Self.firstEventCredit }
        let gap = now.timeIntervalSince(last)
        if gap < 0 { return 0 }
        if gap <= Self.maximumGap { return Int(gap.rounded()) }
        return Self.firstEventCredit
    }
}

/// One meter per learner, kept in memory only.
@MainActor
final class StudyActivityLog {
    static let shared = StudyActivityLog()
    private var meters: [UUID: ActivityMeter] = [:]

    func credit(for accountID: UUID, at now: Date) -> Int {
        var meter = meters[accountID] ?? ActivityMeter()
        let seconds = meter.credit(at: now)
        meters[accountID] = meter
        return seconds
    }

    func forget(_ accountID: UUID) { meters[accountID] = nil }
}

enum StudyActivity {
    /// Adds the credit for a learning event to today's study total. The caller saves the context.
    @MainActor
    static func credit(
        account: Account,
        in context: NSManagedObjectContext,
        now: Date = Date(),
        calendar: Calendar = .current,
        log: StudyActivityLog = .shared
    ) {
        let seconds = log.credit(for: account.id, at: now)
        guard seconds > 0 else { return }
        let day = calendar.startOfDay(for: now)
        let request = NSFetchRequest<StudyDay>(entityName: "StudyDay")
        request.fetchLimit = 1
        request.predicate = NSPredicate(format: "account == %@ AND day == %@", account, day as NSDate)
        let record: StudyDay
        if let existing = try? context.fetch(request).first {
            record = existing
        } else {
            record = StudyDay(context: context)
            record.id = UUID()
            record.day = day
            record.seconds = 0
            record.account = account
        }
        record.seconds = Int32(min(Int(record.seconds) + seconds, 86_400))
    }
}
