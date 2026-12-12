import Foundation
import UserNotifications

struct ReminderScheduleResult {
    let homeworkScheduled: Int
    let homeworkSkipped: Int
}

@MainActor
final class StudyReminderScheduler {
    static let shared = StudyReminderScheduler()

    private let center: UNUserNotificationCenter
    private let notificationLimit = 64

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async throws -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return try await center.requestAuthorization(options: [.alert, .sound])
        @unknown default:
            return false
        }
    }

    func synchronize(
        accountID: UUID,
        enabled: Bool,
        hour: Int,
        minute: Int,
        assignments: [HomeworkAssignment],
        now: Date = Date()
    ) async throws -> ReminderScheduleResult {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw StudyReminderError.invalidTime
        }
        let prefix = identifierPrefix(for: accountID)
        let pendingRequests = await center.pendingNotificationRequests()
        let ownedRequests = pendingRequests.filter { $0.identifier.hasPrefix(prefix) }
        let otherRequestCount = pendingRequests.count - ownedRequests.count
        center.removePendingNotificationRequests(withIdentifiers: ownedRequests.map(\.identifier))
        await removeDeliveredNotifications(withPrefix: prefix)

        guard enabled else {
            return ReminderScheduleResult(homeworkScheduled: 0, homeworkSkipped: 0)
        }
        guard await hasPermission() else { throw StudyReminderError.permissionNotGranted }

        let availableSlots = max(0, notificationLimit - otherRequestCount)
        guard availableSlots > 0 else { throw StudyReminderError.notificationLimitReached }

        do {
            let daily = UNMutableNotificationContent()
            daily.title = "Mandarin study reminder"
            let hasOverdueHomework = assignments.contains {
                $0.status != "completed" && ($0.dueAt.map { $0 <= now } ?? false)
            }
            daily.body = hasOverdueHomework
                ? "You have Mandarin homework ready for review."
                : "Take a few minutes for Mandarin practice."
            daily.sound = .default
            var dailyComponents = DateComponents()
            dailyComponents.hour = hour
            dailyComponents.minute = minute
            dailyComponents.calendar = Calendar.current
            let dailyTrigger = UNCalendarNotificationTrigger(dateMatching: dailyComponents, repeats: true)
            let dailyRequest = UNNotificationRequest(
                identifier: prefix + "daily",
                content: daily,
                trigger: dailyTrigger
            )
            try await center.add(dailyRequest)

            let upcoming = assignments
                .filter { $0.status != "completed" }
                .compactMap { assignment -> (HomeworkAssignment, Date)? in
                    guard let dueAt = assignment.dueAt, dueAt > now else { return nil }
                    return (assignment, dueAt)
                }
                .sorted { $0.1 < $1.1 }
            let homeworkCapacity = max(0, availableSlots - 1)
            let selectedAssignments = Array(upcoming.prefix(homeworkCapacity))

            for (assignment, dueAt) in selectedAssignments {
                let content = UNMutableNotificationContent()
                content.title = "Mandarin homework"
                content.body = "A Mandarin homework activity is due."
                content.sound = .default
                let dueComponents = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: dueAt
                )
                let request = UNNotificationRequest(
                    identifier: prefix + "homework." + assignment.id.uuidString,
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: dueComponents, repeats: false)
                )
                try await center.add(request)
            }

            return ReminderScheduleResult(
                homeworkScheduled: selectedAssignments.count,
                homeworkSkipped: upcoming.count - selectedAssignments.count
            )
        } catch {
            let newlyScheduled = await center.pendingNotificationRequests()
                .filter { $0.identifier.hasPrefix(prefix) }
                .map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: newlyScheduled)
            await removeDeliveredNotifications(withPrefix: prefix)
            throw error
        }
    }

    func removeNotifications(for accountID: UUID) async {
        let prefix = identifierPrefix(for: accountID)
        let identifiers = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(prefix) }
            .map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        await removeDeliveredNotifications(withPrefix: prefix)
    }

    private func hasPermission() async -> Bool {
        let settings = await center.notificationSettings()
        return [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
    }

    private func identifierPrefix(for accountID: UUID) -> String {
        "mandarin-tutor.\(accountID.uuidString)."
    }

    private func removeDeliveredNotifications(withPrefix prefix: String) async {
        let identifiers = await center.deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(prefix) }
            .map { $0.request.identifier }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}

enum StudyReminderError: LocalizedError {
    case invalidTime
    case permissionNotGranted
    case notificationLimitReached

    var errorDescription: String? {
        switch self {
        case .invalidTime:
            return "Choose a valid daily reminder time."
        case .permissionNotGranted:
            return "Notifications are not allowed for Mandarin Tutor. Enable them in iPad Settings to schedule reminders."
        case .notificationLimitReached:
            return "iPadOS has no available notification slots for this profile."
        }
    }
}
