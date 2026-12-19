import Foundation

/// The numbers milestones are measured against. All of them come from real learning activity.
struct LearningSnapshot: Equatable, Codable {
    var words = 0
    var mastered = 0
    var studyDays = 0
    var streak = 0
    var studyMinutes = 0
    var answers = 0
    var correctAnswers = 0
    var writtenCharacters = 0
    var homeworkDone = 0
    var courseDays = 0
    var conversations = 0
}

struct Milestone: Identifiable, Equatable {
    let id: String
    let group: String
    let title: String
    let detail: String
    let symbol: String
    let metric: KeyPath<LearningSnapshot, Int>
    let target: Int

    func progress(in snapshot: LearningSnapshot) -> Int { min(snapshot[keyPath: metric], target) }
    func isEarned(in snapshot: LearningSnapshot) -> Bool { snapshot[keyPath: metric] >= target }
}

enum MilestoneCatalog {
    private struct Ladder {
        let group: String
        let symbol: String
        let metric: KeyPath<LearningSnapshot, Int>
        let id: String
        let targets: [Int]
        let title: (Int) -> String
        let detail: (Int) -> String
    }

    private static let ladders: [Ladder] = [
        Ladder(group: "Words", symbol: "character.book.closed", metric: \.words, id: "words",
               targets: [1, 10, 50, 100, 250, 500, 1_000, 2_500, 5_000, 10_000, 25_000],
               title: { $0 == 1 ? "First word" : "\($0.formatted()) words" },
               detail: { "Add \($0.formatted()) words to your vocabulary." }),
        Ladder(group: "Words", symbol: "checkmark.seal", metric: \.mastered, id: "mastered",
               targets: [1, 10, 50, 100, 500, 1_000, 5_000],
               title: { $0 == 1 ? "First word mastered" : "\($0.formatted()) words mastered" },
               detail: { "Answer \($0.formatted()) words correctly four reviews in a row." }),
        Ladder(group: "Habit", symbol: "flame", metric: \.streak, id: "streak",
               targets: [3, 7, 14, 30, 60, 100],
               title: { "\($0)-day streak" },
               detail: { "Learn on \($0) days in a row." }),
        Ladder(group: "Habit", symbol: "calendar", metric: \.studyDays, id: "days",
               targets: [1, 7, 30, 100, 365, 730, 1_825, 4_745],
               title: { $0 == 1 ? "First study day" : "\($0.formatted()) days of study" },
               detail: { "Study on \($0.formatted()) different days." }),
        Ladder(group: "Habit", symbol: "clock", metric: \.studyMinutes, id: "hours",
               targets: [60, 300, 600, 1_500, 3_000, 6_000, 30_000, 60_000],
               title: { "\($0 / 60) hours of practice" },
               detail: { "Spend \($0 / 60) hours answering, speaking, writing and chatting." }),
        Ladder(group: "Practice", symbol: "target", metric: \.correctAnswers, id: "correct",
               targets: [10, 100, 500, 1_000, 5_000, 10_000, 50_000, 100_000],
               title: { "\($0.formatted()) correct answers" },
               detail: { "Give \($0.formatted()) correct answers." }),
        Ladder(group: "Practice", symbol: "pencil.tip", metric: \.writtenCharacters, id: "writing",
               targets: [1, 10, 50, 100, 500, 1_000, 5_000],
               title: { $0 == 1 ? "First character written" : "\($0.formatted()) characters written" },
               detail: { "Save \($0.formatted()) handwritten characters." }),
        Ladder(group: "Practice", symbol: "checklist", metric: \.homeworkDone, id: "homework",
               targets: [1, 5, 25, 100, 500],
               title: { $0 == 1 ? "First homework done" : "\($0) homework sets done" },
               detail: { "Finish \($0) homework sets." }),
        Ladder(group: "Practice", symbol: "bubble.left.and.bubble.right", metric: \.conversations, id: "chat",
               targets: [1, 10, 50, 250],
               title: { $0 == 1 ? "First conversation" : "\($0) conversations" },
               detail: { "Hold \($0) tutor conversations." }),
        Ladder(group: "Course", symbol: "map", metric: \.courseDays, id: "course",
               targets: [1, 7, 30, 100, 365, 730, 1_825, 3_650, 4_745],
               title: { days in
                   switch days {
                   case 1: return "First course day"
                   case 365: return "One year of the course"
                   case 4_745: return "Thirteen years of the course"
                   default: return "\(days.formatted()) course days"
                   }
               },
               detail: { "Complete \($0.formatted()) days of the offline course." })
    ]

    static let all: [Milestone] = ladders.flatMap { ladder in
        ladder.targets.map { target in
            Milestone(
                id: "\(ladder.id).\(target)",
                group: ladder.group,
                title: ladder.title(target),
                detail: ladder.detail(target),
                symbol: ladder.symbol,
                metric: ladder.metric,
                target: target
            )
        }
    }

    static func milestone(id: String) -> Milestone? { all.first { $0.id == id } }
}

/// Remembers when each milestone was first earned, for one learner.
struct MilestoneLedger: Codable, Equatable {
    var earnedAt: [String: Date] = [:]

    /// Records any newly reached milestones and returns them, in catalogue order.
    mutating func update(with snapshot: LearningSnapshot, now: Date) -> [Milestone] {
        var fresh: [Milestone] = []
        for milestone in MilestoneCatalog.all where earnedAt[milestone.id] == nil && milestone.isEarned(in: snapshot) {
            earnedAt[milestone.id] = now
            fresh.append(milestone)
        }
        return fresh
    }
}
