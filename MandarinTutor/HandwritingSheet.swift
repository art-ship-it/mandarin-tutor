import Foundation

/// One character to practise, with what is printed beside it.
struct HandwritingItem: Equatable, Sendable {
    let character: String
    let pinyin: String
    let meaning: String
}

/// Everything the learner can change about a printable handwriting sheet.
struct HandwritingSheetOptions: Equatable, Codable, Sendable {
    enum GridStyle: String, CaseIterable, Codable, Identifiable, Sendable {
        case tian, mi, box
        var id: String { rawValue }
        var title: String {
            switch self {
            case .tian: return "Cross (田)"
            case .mi: return "Cross and diagonals (米)"
            case .box: return "Plain box"
            }
        }
    }

    enum CellSize: String, CaseIterable, Codable, Identifiable, Sendable {
        case small, medium, large
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var points: Double {
            switch self {
            case .small: return 44
            case .medium: return 56
            case .large: return 76
            }
        }
    }

    var title = "Handwriting practice"
    var learnerName = ""
    var gridStyle = GridStyle.mi
    var cellSize = CellSize.medium
    /// Faint copies to trace over, after the dark model character.
    var tracedCopies = 4
    /// Empty cells to write in from memory.
    var blankCopies = 3
    /// Each traced copy a little lighter than the one before.
    var fadesTracing = true
    var showsPinyinAndMeaning = true

    static let tracedRange = 0...8
    static let blankRange = 0...8

    /// Keeps the numbers inside what the page can show.
    var clamped: HandwritingSheetOptions {
        var copy = self
        copy.tracedCopies = min(max(copy.tracedCopies, Self.tracedRange.lowerBound), Self.tracedRange.upperBound)
        copy.blankCopies = min(max(copy.blankCopies, Self.blankRange.lowerBound), Self.blankRange.upperBound)
        copy.title = copy.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if copy.title.isEmpty { copy.title = "Handwriting practice" }
        if copy.title.count > 60 { copy.title = String(copy.title.prefix(60)) }
        copy.learnerName = String(copy.learnerName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        return copy
    }
}

/// Where things go on an A4 page (in PDF points, origin at the top left).
struct HandwritingSheetLayout: Equatable {
    static let pageWidth = 595.0
    static let pageHeight = 842.0
    static let margin = 36.0
    static let headerHeight = 96.0
    static let footerHeight = 40.0
    static let labelWidth = 112.0
    static let rowGap = 8.0

    let cell: Double
    let hasLabel: Bool
    let modelCells = 1
    let tracedCopies: Int
    let blankCopies: Int
    let rowsPerPage: Int
    let pageCount: Int

    var cellsPerRow: Int { modelCells + tracedCopies + blankCopies }
    var rowHeight: Double { cell + Self.rowGap }
    var gridLeft: Double { Self.margin + (hasLabel ? Self.labelWidth : 0) }

    /// Works out how many cells fit in a row and how many rows fit on a page. If the learner asks
    /// for more cells than fit, blank cells are dropped first, then traced ones.
    static func plan(itemCount: Int, options: HandwritingSheetOptions) -> HandwritingSheetLayout {
        let options = options.clamped
        let cell = options.cellSize.points
        let available = pageWidth - 2 * margin - (options.showsPinyinAndMeaning ? labelWidth : 0)
        let fit = max(1, Int(available / cell))
        var traced = options.tracedCopies
        var blank = options.blankCopies
        while 1 + traced + blank > fit {
            if blank > 0 { blank -= 1 } else if traced > 0 { traced -= 1 } else { break }
        }
        let usable = pageHeight - headerHeight - footerHeight - margin
        let rows = max(1, Int(usable / (cell + rowGap)))
        let pages = max(1, (max(itemCount, 0) + rows - 1) / rows)
        return HandwritingSheetLayout(
            cell: cell,
            hasLabel: options.showsPinyinAndMeaning,
            tracedCopies: traced,
            blankCopies: blank,
            rowsPerPage: rows,
            pageCount: pages
        )
    }

    /// Opacity of the traced copy at `index` (0 is the first traced copy).
    static func tracingOpacity(index: Int, total: Int, fades: Bool) -> Double {
        guard fades, total > 1 else { return 0.32 }
        let step = 0.22 / Double(total - 1)
        return 0.42 - step * Double(index)
    }
}

enum HandwritingSheetBuilder {
    /// The characters to print, one row each, without repeats. Words are split into characters;
    /// each character keeps the pinyin and meaning of the word it came from.
    static func items(from words: [HandwritingItem], isHan: (Character) -> Bool, limit: Int = 40) -> [HandwritingItem] {
        var seen = Set<String>()
        var result: [HandwritingItem] = []
        for word in words {
            let characters = word.character.filter(isHan)
            for character in characters {
                let key = String(character)
                guard seen.insert(key).inserted else { continue }
                let label = characters.count > 1 ? "\(word.character): " : ""
                result.append(HandwritingItem(
                    character: key,
                    pinyin: word.pinyin,
                    meaning: label + word.meaning
                ))
                if result.count >= limit { return result }
            }
        }
        return result
    }
}
