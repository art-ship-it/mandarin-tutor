import PDFKit
import XCTest
@testable import MandarinTutor

final class HandwritingSheetTests: XCTestCase {
    private let items = (0..<12).map { index in
        HandwritingItem(character: String(UnicodeScalar(0x4E00 + index)!), pinyin: "yī", meaning: "one")
    }

    func testRowsNeverRunOffThePage() {
        for size in HandwritingSheetOptions.CellSize.allCases {
            var options = HandwritingSheetOptions()
            options.cellSize = size
            options.tracedCopies = 8
            options.blankCopies = 8
            let layout = HandwritingSheetLayout.plan(itemCount: 40, options: options)

            let rowWidth = layout.gridLeft + Double(layout.cellsPerRow) * layout.cell
            XCTAssertLessThanOrEqual(rowWidth, HandwritingSheetLayout.pageWidth - HandwritingSheetLayout.margin + 0.001, "\(size)")
            let lastRowBottom = HandwritingSheetLayout.headerHeight + Double(layout.rowsPerPage) * layout.rowHeight
            XCTAssertLessThanOrEqual(lastRowBottom, HandwritingSheetLayout.pageHeight - HandwritingSheetLayout.footerHeight)
            XCTAssertGreaterThanOrEqual(layout.tracedCopies, 0)
            XCTAssertEqual(layout.pageCount, (40 + layout.rowsPerPage - 1) / layout.rowsPerPage)
        }
    }

    func testBlankCellsAreDroppedBeforeTracedOnes() {
        var options = HandwritingSheetOptions()
        options.cellSize = .large
        options.tracedCopies = 3
        options.blankCopies = 8
        let layout = HandwritingSheetLayout.plan(itemCount: 1, options: options)
        XCTAssertEqual(layout.tracedCopies, 3)
        XCTAssertLessThan(layout.blankCopies, 8)
    }

    func testOptionsAreClampedAndTitlesCannotBeEmpty() {
        var options = HandwritingSheetOptions()
        options.title = "   "
        options.tracedCopies = 99
        options.blankCopies = -4
        options.learnerName = String(repeating: "a", count: 100)
        let clamped = options.clamped
        XCTAssertEqual(clamped.title, "Handwriting practice")
        XCTAssertEqual(clamped.tracedCopies, 8)
        XCTAssertEqual(clamped.blankCopies, 0)
        XCTAssertEqual(clamped.learnerName.count, 40)
    }

    func testTracingGetsLighterAlongTheRow() {
        let first = HandwritingSheetLayout.tracingOpacity(index: 0, total: 5, fades: true)
        let last = HandwritingSheetLayout.tracingOpacity(index: 4, total: 5, fades: true)
        XCTAssertGreaterThan(first, last)
        XCTAssertEqual(
            HandwritingSheetLayout.tracingOpacity(index: 0, total: 5, fades: false),
            HandwritingSheetLayout.tracingOpacity(index: 3, total: 5, fades: false)
        )
    }

    func testWordsBecomeUniqueCharacterRows() {
        let words = [
            HandwritingItem(character: "你好", pinyin: "nǐ hǎo", meaning: "hello"),
            HandwritingItem(character: "好", pinyin: "hǎo", meaning: "good"),
            HandwritingItem(character: "ABC", pinyin: "", meaning: "")
        ]
        let rows = HandwritingSheetBuilder.items(from: words, isHan: { DictionaryStore.isHan($0) })
        XCTAssertEqual(rows.map(\.character), ["你", "好"])
        XCTAssertEqual(rows.first?.meaning, "你好: hello")

        let limited = HandwritingSheetBuilder.items(from: words, isHan: { DictionaryStore.isHan($0) }, limit: 1)
        XCTAssertEqual(limited.count, 1)
    }

    func testPDFHasTheExpectedPagesAndText() throws {
        var options = HandwritingSheetOptions()
        options.cellSize = .large
        let layout = HandwritingSheetLayout.plan(itemCount: 40, options: options)
        let many = (0..<40).map { HandwritingItem(character: String(UnicodeScalar(0x4E00 + $0)!), pinyin: "yī", meaning: "one") }

        let data = try HandwritingSheetPDFRenderer.makePDF(items: many, options: options)
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, layout.pageCount)
        XCTAssertGreaterThan(layout.pageCount, 1)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 595, height: 842))
        XCTAssertTrue(document.string?.contains("Handwriting practice") == true)

        XCTAssertThrowsError(try HandwritingSheetPDFRenderer.makePDF(items: [], options: options))
    }

    func testSheetPreferencesLiveInTheLearnersOwnStore() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "handwriting-\(UUID().uuidString)"))
        let store = LearnerLocalStore(defaults: defaults)
        let learner = UUID()
        var options = HandwritingSheetOptions()
        options.tracedCopies = 6
        try store.save(options, "handwritingSheet", for: learner)

        XCTAssertEqual(store.load(HandwritingSheetOptions.self, "handwritingSheet", for: learner)?.tracedCopies, 6)
        XCTAssertNil(store.load(HandwritingSheetOptions.self, "handwritingSheet", for: UUID()))
        XCTAssertEqual(store.removeAll(for: learner), 1)
    }
}
