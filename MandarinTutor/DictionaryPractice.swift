import Foundation

/// How a dictionary entry is turned into a question.
enum PracticeStyle: String, CaseIterable, Identifiable, Sendable {
    case meaning
    case recall
    case pinyin
    case listening

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meaning: return "Read: choose the meaning"
        case .recall: return "Recall: choose the Chinese"
        case .pinyin: return "Pinyin: choose the reading"
        case .listening: return "Listen: choose what you hear"
        }
    }
}

enum DictionaryPractice {
    /// Builds a four-choice question. Returns nil when the pool cannot supply at
    /// least two unambiguous alternatives.
    static func question(
        for entry: DictionaryEntry,
        style: PracticeStyle,
        distractorPool: [DictionaryEntry]
    ) -> AIHomeworkQuestion? {
        let correct = choice(for: entry, style: style)
        var choices = [correct]
        for candidate in distractorPool where candidate.simplified != entry.simplified {
            // Skip alternatives that would also be a right answer.
            if candidate.meanings.first == entry.meanings.first { continue }
            if style == .listening, candidate.pinyin.lowercased() == entry.pinyin.lowercased() { continue }
            let text = choice(for: candidate, style: style)
            if !choices.contains(text) {
                choices.append(text)
            }
            if choices.count == 4 { break }
        }
        guard choices.count >= 3 else { return nil }

        let prompt: String
        switch style {
        case .meaning:
            prompt = "What does \(entry.simplified) (\(entry.pinyin)) mean?"
        case .recall:
            prompt = "Which one means “\(clipped(entry.shortMeaning, to: 200))”?"
        case .pinyin:
            prompt = "How is \(entry.simplified) pronounced?"
        case .listening:
            prompt = "Which did you hear?"
        }
        return AIHomeworkQuestion(
            prompt: prompt,
            choices: choices.shuffled(),
            correctAnswer: correct,
            explanation: clipped("\(entry.simplified) (\(entry.pinyin)): \(entry.shortMeaning)", to: 600)
        )
    }

    private static func choice(for entry: DictionaryEntry, style: PracticeStyle) -> String {
        switch style {
        case .meaning: return clipped(entry.shortMeaning, to: 200)
        case .recall, .listening: return entry.simplified
        case .pinyin: return entry.pinyin
        }
    }

    private static func clipped(_ text: String, to length: Int) -> String {
        text.count <= length ? text : String(text.prefix(length - 1)) + "…"
    }
}

/// Marks a typed English meaning.
enum AnswerMatcher {
    /// Accepts any one of the listed meanings, with or without "to", "a" or
    /// "the" and without bracketed notes.
    static func matchesMeaning(_ answer: String, _ meaning: String) -> Bool {
        let given = normalised(answer)
        guard !given.isEmpty else { return false }
        let withoutNotes = meaning.replacingOccurrences(
            of: "\\([^)]*\\)",
            with: " ",
            options: .regularExpression
        )
        let glosses = [meaning, withoutNotes].flatMap {
            $0.components(separatedBy: CharacterSet(charactersIn: ";,/"))
        }
        return glosses.contains { normalised($0) == given }
    }

    private static func normalised(_ value: String) -> String {
        var words = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        if words.count > 1, ["to", "a", "an", "the"].contains(words[0]) {
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }
}

/// The kinds of homework that can be built from any part of the dictionary.
enum DictionaryHomeworkKind: String, CaseIterable, Identifiable, Sendable {
    case meaningQuiz
    case recallQuiz
    case pinyinQuiz
    case typedMeaning
    case dictation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .meaningQuiz: return "Choose the meaning"
        case .recallQuiz: return "Choose the Chinese"
        case .pinyinQuiz: return "Choose the pinyin"
        case .typedMeaning: return "Type the meaning"
        case .dictation: return "Spoken dictation"
        }
    }

    var category: String {
        switch self {
        case .meaningQuiz, .recallQuiz, .pinyinQuiz: return "quiz"
        case .typedMeaning: return "vocabulary"
        case .dictation: return "dictation"
        }
    }

    var instructions: String {
        switch self {
        case .meaningQuiz: return "Choose the English meaning of each item."
        case .recallQuiz: return "Choose the Chinese that matches each meaning."
        case .pinyinQuiz: return "Choose the correct pinyin, including tone marks."
        case .typedMeaning: return "Type an English meaning for each item."
        case .dictation: return "Listen to each item and write the Chinese characters."
        }
    }
}

extension LearningRepository {
    /// Adds any new items to the learner's vocabulary, so they join spaced
    /// repetition, then saves an assignment that practises them.
    @discardableResult
    func createDictionaryHomework(
        for accountID: UUID,
        kind: DictionaryHomeworkKind,
        content: DictionaryContent,
        entries: [DictionaryEntry],
        distractorPool: [DictionaryEntry],
        dueAt: Date? = nil
    ) throws -> HomeworkAssignment {
        guard !entries.isEmpty else { throw LearningError.incompleteHomework }
        let items = try entries.map { try studyItem(for: accountID, entry: $0) }

        let payload: Data
        switch kind {
        case .typedMeaning, .dictation:
            payload = try JSONEncoder().encode(items.map { item in
                HomeworkVocabularyWord(
                    id: item.id,
                    simplified: item.simplified,
                    traditional: item.traditional.isEmpty ? nil : item.traditional,
                    pinyin: item.pinyin,
                    meaning: item.meaning
                )
            })
        case .meaningQuiz, .recallQuiz, .pinyinQuiz:
            let style: PracticeStyle = kind == .meaningQuiz ? .meaning
                : kind == .recallQuiz ? .recall : .pinyin
            let pool = distractorPool + entries
            let questions = zip(entries, items).compactMap { entry, item -> AIHomeworkQuestion? in
                var question = DictionaryPractice.question(
                    for: entry,
                    style: style,
                    distractorPool: pool.shuffled()
                )
                question?.vocabularyItemID = item.id
                return question
            }
            guard questions.count >= 3 else { throw LearningError.incompleteHomework }
            payload = try JSONEncoder().encode(questions)
        }

        let noun = content == .characters ? "characters" : "words"
        return try createHomework(
            for: accountID,
            title: "\(kind.title) · \(entries.count) \(noun)",
            category: kind.category,
            instructions: kind.instructions,
            dueAt: dueAt,
            payloadJSON: payload
        )
    }

    /// The learner's vocabulary record for a dictionary entry, created if needed.
    @discardableResult
    func studyItem(for accountID: UUID, entry: DictionaryEntry) throws -> VocabularyItem {
        if let existing = try vocabularyItem(for: accountID, simplified: entry.simplified) {
            return existing
        }
        return try addVocabulary(
            for: accountID,
            simplified: entry.simplified,
            pinyin: entry.pinyin,
            meaning: entry.shortMeaning,
            traditional: entry.traditionalIfDifferent ?? "",
            topic: "Dictionary"
        )
    }
}
