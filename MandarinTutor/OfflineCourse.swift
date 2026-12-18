import Foundation

/// The two kinds of new material the offline course hands out.
enum CourseTrack: String, Codable, CaseIterable {
    case words
    case characters
}

/// Where new course material comes from, in a fixed (frequency) order. The bundled dictionary
/// provides this offline; tests provide a plain list.
protocol CourseSource {
    /// Up to `count` headwords at or after `offset` that are not in `excluding`, and the offset
    /// to continue from next time.
    func nextItems(_ track: CourseTrack, from offset: Int, count: Int, excluding: Set<String>) async throws -> (headwords: [String], next: Int)
}

struct CourseSettings: Codable, Equatable {
    /// `PracticeBand` raw value the course started from: advanced learners start further up the list.
    var startLevel: String
    var wordsPerDay: Int
    var charactersPerDay: Int

    static let wordsPerDayRange = 1...50
    static let charactersPerDayRange = 0...20

    var isValid: Bool {
        Self.wordsPerDayRange.contains(wordsPerDay) && Self.charactersPerDayRange.contains(charactersPerDay)
    }
}

struct CourseDay: Codable, Equatable, Identifiable {
    var number: Int
    /// The calendar day it was handed out, "yyyy-MM-dd".
    var dayKey: String
    var words: [String]
    var characters: [String]
    var completedAt: Date?

    var id: Int { number }
    var isComplete: Bool { completedAt != nil }
    var headwords: [String] { characters + words }
}

enum CourseError: LocalizedError, Equatable {
    case invalidSettings
    case exhausted
    case previousDayUnfinished

    var errorDescription: String? {
        switch self {
        case .invalidSettings: return "Choose 1 to 50 words and 0 to 20 characters per day."
        case .exhausted: return "You have been through everything in the dictionary at this pace. Reset the course to go round again."
        case .previousDayUnfinished: return "Finish the lesson you have open first."
        }
    }
}

/// The offline course: a lesson of brand-new words and characters for every day, taken in order
/// from the bundled dictionary. The two positions only ever move forward, so nothing new is ever
/// handed out twice, however long the course is used. Only the most recent lessons are kept in
/// full, so years of use stay small.
struct CourseState: Codable, Equatable {
    static let lessonsKept = 60

    var settings: CourseSettings
    var wordCursor: Int
    var characterCursor: Int
    /// The most recent lessons, oldest first.
    var days: [CourseDay] = []
    /// How many lessons have been handed out, and how many of those were finished.
    var dayCount = 0
    var completedCount = 0

    static func start(settings: CourseSettings, wordStart: Int, characterStart: Int) throws -> CourseState {
        guard settings.isValid else { throw CourseError.invalidSettings }
        return CourseState(settings: settings, wordCursor: wordStart, characterCursor: characterStart)
    }

    /// The lesson that has been handed out but not finished yet.
    var openDay: CourseDay? {
        guard let last = days.last, !last.isComplete else { return nil }
        return last
    }

    var completedDays: Int { completedCount }

    func hasCompletedDay(on dayKey: String) -> Bool {
        days.contains { $0.isComplete && $0.dayKey == dayKey }
    }

    mutating func updateSettings(_ settings: CourseSettings) throws {
        guard settings.isValid else { throw CourseError.invalidSettings }
        self.settings = settings
    }

    /// Hands out the next lesson. `known` is everything the learner already has elsewhere, which
    /// is skipped so the course never re-teaches it.
    mutating func startNextDay(
        dayKey: String,
        known: Set<String>,
        source: some CourseSource
    ) async throws -> CourseDay {
        guard openDay == nil else { throw CourseError.previousDayUnfinished }
        var excluded = known
        var words: [String] = []
        var characters: [String] = []
        var nextWordCursor = wordCursor
        var nextCharacterCursor = characterCursor
        if settings.wordsPerDay > 0 {
            let result = try await source.nextItems(.words, from: wordCursor, count: settings.wordsPerDay, excluding: excluded)
            words = result.headwords
            nextWordCursor = max(result.next, wordCursor)
            excluded.formUnion(words)
        }
        if settings.charactersPerDay > 0 {
            let result = try await source.nextItems(.characters, from: characterCursor, count: settings.charactersPerDay, excluding: excluded)
            characters = result.headwords
            nextCharacterCursor = max(result.next, characterCursor)
        }
        guard !words.isEmpty || !characters.isEmpty else { throw CourseError.exhausted }
        wordCursor = nextWordCursor
        characterCursor = nextCharacterCursor
        dayCount += 1
        let day = CourseDay(number: dayCount, dayKey: dayKey, words: words, characters: characters, completedAt: nil)
        days.append(day)
        if days.count > Self.lessonsKept { days.removeFirst(days.count - Self.lessonsKept) }
        return day
    }

    mutating func completeOpenDay(at date: Date) {
        guard let index = days.indices.last, !days[index].isComplete else { return }
        days[index].completedAt = date
        completedCount += 1
    }

    /// How many more days of new material there are at the current pace.
    func daysOfMaterialLeft(totalWords: Int, totalCharacters: Int) -> Int {
        func left(_ total: Int, _ cursor: Int, _ perDay: Int) -> Int {
            perDay > 0 ? max(0, (total - cursor + perDay - 1) / perDay) : 0
        }
        return max(
            left(totalWords, wordCursor, settings.wordsPerDay),
            left(totalCharacters, characterCursor, settings.charactersPerDay)
        )
    }
}

enum CourseCalendar {
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
