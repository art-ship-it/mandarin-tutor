import Foundation
import SQLite3

/// One headword and pronunciation from the bundled CC-CEDICT dictionary.
struct DictionaryEntry: Identifiable, Hashable, Sendable {
    let id: Int
    let simplified: String
    let traditional: String
    let pinyin: String
    let meanings: [String]
    /// Position in a general word-frequency list; large for words that are not in it.
    let rank: Int

    var traditionalIfDifferent: String? {
        traditional == simplified ? nil : traditional
    }

    /// A compact definition for flashcards, homework and vocabulary lists.
    var shortMeaning: String {
        let core = meanings.filter { !$0.hasPrefix("measure word:") }
        let chosen = (core.isEmpty ? meanings : core).prefix(3).joined(separator: "; ")
        return chosen.count <= 160 ? chosen : String(chosen.prefix(159)) + "…"
    }
}

enum DictionaryContent: String, CaseIterable, Identifiable, Sendable {
    case characters
    case words

    var id: String { rawValue }
    var title: String { self == .characters ? "Characters" : "Words" }
}

/// Frequency bands used to choose practice material. These are not HSK levels.
enum PracticeBand: String, CaseIterable, Identifiable, Sendable {
    case starter
    case elementary
    case intermediate
    case advanced
    case everything

    var id: String { rawValue }

    var title: String {
        switch self {
        case .starter: return "Starter"
        case .elementary: return "Elementary"
        case .intermediate: return "Intermediate"
        case .advanced: return "Advanced"
        case .everything: return "Rare and specialist"
        }
    }

    /// Zero-based positions within the frequency-ordered study list.
    func positions(for content: DictionaryContent) -> Range<Int> {
        let bounds = content == .characters
            ? [0, 300, 1_000, 2_500, 5_000, 200_000]
            : [0, 1_000, 3_000, 8_000, 20_000, 200_000]
        let index = Self.allCases.firstIndex(of: self) ?? 0
        return bounds[index]..<bounds[index + 1]
    }

    static func matching(learningLevel: String) -> PracticeBand {
        switch learningLevel {
        case "Elementary": return .elementary
        case "Intermediate": return .intermediate
        case "Advanced": return .advanced
        default: return .starter
        }
    }
}

enum DictionaryError: LocalizedError, Equatable {
    case unavailable
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "The built-in dictionary could not be opened. Reinstall the app."
        case .queryFailed(let message):
            return "The dictionary search failed: \(message)"
        }
    }
}

/// Read-only access to the dictionary that ships inside the app. Works offline.
actor DictionaryStore {
    static let shared = DictionaryStore()

    private static let columns =
        "e.id, e.simplified, e.traditional, e.pinyin, e.meanings, e.rank"

    private let url: URL?
    private var database: OpaquePointer?

    init(url: URL? = Bundle.main.url(forResource: "Dictionary", withExtension: "sqlite")) {
        self.url = url
    }

    deinit {
        sqlite3_close(database)
    }

    // MARK: - Lookup

    /// Every pronunciation of an exact simplified or traditional headword,
    /// with the usual reading first.
    func entries(for headword: String) throws -> [DictionaryEntry] {
        let word = headword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return [] }
        return try query(
            """
            SELECT \(Self.columns) FROM entries e
            WHERE e.simplified = ?1 OR e.traditional = ?1
            ORDER BY (e.simplified = ?1) DESC, e.is_primary DESC, e.id
            """,
            [.text(word)]
        )
    }

    func primaryEntry(for headword: String) throws -> DictionaryEntry? {
        try entries(for: headword).first
    }

    /// The usual reading of each distinct Chinese character in `text`, in order.
    func characterBreakdown(of text: String) throws -> [DictionaryEntry] {
        var seen = Set<Character>()
        var result: [DictionaryEntry] = []
        for character in text where Self.isHan(character) && !seen.contains(character) {
            seen.insert(character)
            if let entry = try primaryEntry(for: String(character)) {
                result.append(entry)
            }
        }
        return result
    }

    /// Searches by Chinese characters, pinyin (with or without tones) or English.
    func search(_ text: String, limit: Int = 80) throws -> [DictionaryEntry] {
        let trimmed = String(
            text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
        )
        guard !trimmed.isEmpty else { return [] }
        if trimmed.contains(where: Self.isHan) {
            return try query(
                """
                SELECT \(Self.columns) FROM entries e
                WHERE e.simplified LIKE ?2 ESCAPE '\\' OR e.traditional LIKE ?2 ESCAPE '\\'
                ORDER BY (e.simplified = ?1 OR e.traditional = ?1) DESC,
                         (e.simplified LIKE ?3 ESCAPE '\\') DESC,
                         e.rank, e.length, e.id
                LIMIT ?4
                """,
                [
                    .text(trimmed),
                    .text("%\(Self.escapedForLike(trimmed))%"),
                    .text("\(Self.escapedForLike(trimmed))%"),
                    .integer(limit)
                ]
            )
        }

        let english = trimmed.lowercased()
        let pinyin = Self.pinyinKey(trimmed)
        let hasToneNumbers = pinyin.contains(where: \.isNumber)
        let pinyinColumn = hasToneNumbers ? "e.pinyin_numbered" : "e.pinyin_plain"
        let pinyinPrefix = pinyin.isEmpty ? "\u{1}" : pinyin
        return try query(
            """
            SELECT \(Self.columns),
                CASE
                    WHEN e.gloss_keys LIKE ?3 ESCAPE '\\' THEN 0
                    WHEN \(pinyinColumn) = ?1 THEN 0
                    WHEN substr(\(pinyinColumn), 1, length(?1)) = ?1 THEN 2
                    WHEN ' ' || replace(replace(replace(lower(e.meanings), char(10), ' '), ';', ' '), ',', ' ') || ' '
                         LIKE ?4 ESCAPE '\\' THEN 3
                    ELSE 9
                END AS score
            FROM entries e
            WHERE (substr(\(pinyinColumn), 1, length(?1)) = ?1 OR e.meanings LIKE ?6 ESCAPE '\\')
                AND score < 9
            ORDER BY score, e.rank, e.length, e.id
            LIMIT ?5
            """,
            [
                .text(pinyinPrefix),
                .text(english),
                .text("%|\(Self.escapedForLike(english))|%"),
                .text("% \(Self.escapedForLike(english)) %"),
                .integer(limit),
                .text("%\(Self.escapedForLike(english))%")
            ]
        )
    }

    // MARK: - Frequency-ordered study material

    func studyCount(_ content: DictionaryContent) throws -> Int {
        let sql = content == .characters
            ? "SELECT count(*) FROM characters"
            : "SELECT count(*) FROM entries WHERE study = 1 AND length > 1"
        return try integers(sql, []).first ?? 0
    }

    /// Entries in frequency order, so the whole dictionary can be paged through.
    func studyList(
        _ content: DictionaryContent,
        offset: Int,
        limit: Int
    ) throws -> [DictionaryEntry] {
        switch content {
        case .characters:
            return try query(
                """
                SELECT \(Self.columns) FROM characters c JOIN entries e ON e.id = c.entry_id
                WHERE c.position > ?1 AND c.position <= ?1 + ?2
                ORDER BY c.position
                """,
                [.integer(max(offset, 0)), .integer(max(limit, 0))]
            )
        case .words:
            return try query(
                """
                SELECT \(Self.columns) FROM entries e
                WHERE e.study = 1 AND e.length > 1
                ORDER BY e.id
                LIMIT ?2 OFFSET ?1
                """,
                [.integer(max(offset, 0)), .integer(max(limit, 0))]
            )
        }
    }

    /// The most frequent items in a band that are not in `excluding`. Moves on to
    /// later bands once the chosen one has been used up.
    func nextStudyItems(
        _ content: DictionaryContent,
        band: PracticeBand,
        count: Int,
        excluding: Set<String>
    ) throws -> [DictionaryEntry] {
        var offset = band.positions(for: content).lowerBound
        var chosen: [DictionaryEntry] = []
        while chosen.count < count {
            let page = try studyList(content, offset: offset, limit: 200)
            if page.isEmpty { break }
            for entry in page where isStudyable(entry) && !excluding.contains(entry.simplified) {
                chosen.append(entry)
                if chosen.count == count { break }
            }
            offset += 200
        }
        return chosen
    }

    /// Like `nextStudyItems`, but starts at an exact position and also returns where to continue,
    /// so a course can move through the frequency list without ever going back.
    func studyItems(
        _ content: DictionaryContent,
        from start: Int,
        count: Int,
        excluding: Set<String>
    ) throws -> (entries: [DictionaryEntry], next: Int) {
        var offset = max(start, 0)
        var chosen: [DictionaryEntry] = []
        while chosen.count < count {
            let page = try studyList(content, offset: offset, limit: 200)
            if page.isEmpty { break }
            for (index, entry) in page.enumerated() where isStudyable(entry) && !excluding.contains(entry.simplified) {
                chosen.append(entry)
                if chosen.count == count { return (chosen, offset + index + 1) }
            }
            offset += page.count
        }
        return (chosen, offset)
    }

    /// A random selection from a band, for endless drills and quiz distractors.
    func randomStudyItems(
        _ content: DictionaryContent,
        band: PracticeBand,
        count: Int,
        excluding: Set<String> = []
    ) throws -> [DictionaryEntry] {
        let range = band.positions(for: content)
        let total = try studyCount(content)
        let upper = min(range.upperBound, total)
        let lower = min(range.lowerBound, upper)
        guard upper > lower else { return [] }
        var chosen: [DictionaryEntry] = []
        var used = excluding
        var attempts = 0
        while chosen.count < count && attempts < count * 12 {
            attempts += 1
            let position = Int.random(in: lower..<upper)
            guard let entry = try studyList(content, offset: position, limit: 1).first,
                  isStudyable(entry),
                  used.insert(entry.simplified).inserted else {
                continue
            }
            chosen.append(entry)
        }
        return chosen
    }

    /// Splits running text into the longest words found in the dictionary.
    func segment(_ text: String) throws -> [(text: String, entry: DictionaryEntry?)] {
        let characters = Array(text.prefix(400))
        var result: [(text: String, entry: DictionaryEntry?)] = []
        var index = 0
        while index < characters.count {
            guard Self.isHan(characters[index]) else {
                result.append((String(characters[index]), nil))
                index += 1
                continue
            }
            var length = min(5, characters.count - index)
            var found: DictionaryEntry?
            while length > 0 {
                let candidate = String(characters[index..<(index + length)])
                if candidate.allSatisfy(Self.isHan),
                   let entry = try primaryEntry(for: candidate) {
                    found = entry
                    break
                }
                length -= 1
            }
            let width = max(length, 1)
            result.append((String(characters[index..<(index + width)]), found))
            index += width
        }
        return result
    }

    // MARK: - Helpers

    static func isHan(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
             0x20000...0x2EBEF, 0x2F800...0x2FA1F, 0x30000...0x323AF:
            return true
        default:
            return false
        }
    }

    /// `Nǚ'ér` and `nu:3 er2` both become comparable keys (`nver`, `nv3er2`).
    static func pinyinKey(_ text: String) -> String {
        var value = text.lowercased().replacingOccurrences(of: "u:", with: "v")
        for umlaut in ["ü", "ǖ", "ǘ", "ǚ", "ǜ"] {
            value = value.replacingOccurrences(of: umlaut, with: "v")
        }
        value = value.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US"))
        return String(value.unicodeScalars.filter {
            (97...122).contains($0.value) || (49...53).contains($0.value)
        }.map(Character.init))
    }

    private func isStudyable(_ entry: DictionaryEntry) -> Bool {
        entry.meanings.contains { meaning in
            !["variant of", "old variant", "used in ", "see ", "measure word:", "surname "]
                .contains { meaning.hasPrefix($0) }
        }
    }

    private static func escapedForLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: - SQLite

    private enum Binding {
        case text(String)
        case integer(Int)
    }

    private func connection() throws -> OpaquePointer {
        if let database { return database }
        guard let url else { throw DictionaryError.unavailable }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw DictionaryError.unavailable
        }
        database = handle
        return handle
    }

    private func statement(_ sql: String, _ bindings: [Binding]) throws -> OpaquePointer {
        let database = try connection()
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &prepared, nil) == SQLITE_OK,
              let prepared else {
            throw DictionaryError.queryFailed(String(cString: sqlite3_errmsg(database)))
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, binding) in bindings.enumerated() {
            let position = Int32(index + 1)
            switch binding {
            case .text(let value):
                sqlite3_bind_text(prepared, position, value, -1, transient)
            case .integer(let value):
                sqlite3_bind_int64(prepared, position, Int64(value))
            }
        }
        return prepared
    }

    private func query(_ sql: String, _ bindings: [Binding]) throws -> [DictionaryEntry] {
        let prepared = try statement(sql, bindings)
        defer { sqlite3_finalize(prepared) }
        var result: [DictionaryEntry] = []
        while true {
            switch sqlite3_step(prepared) {
            case SQLITE_ROW:
                result.append(DictionaryEntry(
                    id: Int(sqlite3_column_int64(prepared, 0)),
                    simplified: Self.string(prepared, 1),
                    traditional: Self.string(prepared, 2),
                    pinyin: Self.string(prepared, 3),
                    meanings: Self.string(prepared, 4).components(separatedBy: "\n"),
                    rank: Int(sqlite3_column_int64(prepared, 5))
                ))
            case SQLITE_DONE:
                return result
            default:
                throw DictionaryError.queryFailed(
                    String(cString: sqlite3_errmsg(sqlite3_db_handle(prepared)))
                )
            }
        }
    }

    private func integers(_ sql: String, _ bindings: [Binding]) throws -> [Int] {
        let prepared = try statement(sql, bindings)
        defer { sqlite3_finalize(prepared) }
        var result: [Int] = []
        while sqlite3_step(prepared) == SQLITE_ROW {
            result.append(Int(sqlite3_column_int64(prepared, 0)))
        }
        return result
    }

    private static func string(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }
}

/// The bundled dictionary as the source of course material. Works fully offline.
struct DictionaryCourseSource: CourseSource {
    let store: DictionaryStore

    init(store: DictionaryStore = .shared) { self.store = store }

    func nextItems(
        _ track: CourseTrack,
        from offset: Int,
        count: Int,
        excluding: Set<String>
    ) async throws -> (headwords: [String], next: Int) {
        let result = try await store.studyItems(
            track == .words ? .words : .characters,
            from: offset,
            count: count,
            excluding: excluding
        )
        return (result.entries.map(\.simplified), result.next)
    }
}
