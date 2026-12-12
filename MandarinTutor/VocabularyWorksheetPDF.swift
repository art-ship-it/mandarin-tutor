import SwiftUI
import UIKit

struct VocabularyWorksheetEntry {
    let simplified: String
    let traditional: String?
    let pinyin: String
    let meaning: String
    let topic: String
}

enum VocabularyWorksheetPDFRenderer {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let entriesPerPage = 10

    static func makePDF(entries: [VocabularyWorksheetEntry]) throws -> Data {
        guard !entries.isEmpty else { throw VocabularyWorksheetError.noVocabulary }
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        let worksheetPageCount = (entries.count + entriesPerPage - 1) / entriesPerPage

        return renderer.pdfData { context in
            for isAnswerKey in [false, true] {
                for pageIndex in 0..<worksheetPageCount {
                    context.beginPage()
                    let cg = context.cgContext
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fill(page)
                    drawHeader(
                        isAnswerKey ? "Vocabulary answer key" : "Vocabulary recall worksheet",
                        pageIndex: pageIndex + 1,
                        pageCount: worksheetPageCount,
                        context: cg
                    )

                    let start = pageIndex * entriesPerPage
                    let end = min(start + entriesPerPage, entries.count)
                    for entryIndex in start..<end {
                        draw(
                            entries[entryIndex],
                            number: entryIndex + 1,
                            isAnswerKey: isAnswerKey,
                            y: 112 + CGFloat(entryIndex - start) * 67,
                            context: cg
                        )
                    }
                }
            }
        }
    }

    private static func drawHeader(_ title: String, pageIndex: Int, pageCount: Int, context: CGContext) {
        context.setFillColor(UIColor(TutorPalette.cinnabar).cgColor)
        context.fill(CGRect(x: 38, y: 34, width: 5, height: 42))
        draw(
            title,
            in: CGRect(x: 52, y: 34, width: 450, height: 30),
            font: UIFont.systemFont(ofSize: 21, weight: .semibold),
            color: UIColor(TutorPalette.ink)
        )
        draw(
            "Mandarin Tutor · A4 · Page \(pageIndex) of \(pageCount)",
            in: CGRect(x: 52, y: 62, width: 480, height: 18),
            font: UIFont.systemFont(ofSize: 10),
            color: UIColor(TutorPalette.mutedInk)
        )
    }

    private static func draw(
        _ entry: VocabularyWorksheetEntry,
        number: Int,
        isAnswerKey: Bool,
        y: CGFloat,
        context: CGContext
    ) {
        let row = CGRect(x: 40, y: y, width: 515, height: 62)
        context.setStrokeColor(UIColor(TutorPalette.rule).cgColor)
        context.setLineWidth(0.7)
        context.stroke(row)

        let characters = [entry.simplified, entry.traditional].compactMap { $0 }.filter { !$0.isEmpty }
        draw(
            "\(number). \(characters.joined(separator: " / "))",
            in: CGRect(x: 50, y: y + 7, width: 280, height: 27),
            font: chineseFont(size: 21),
            color: UIColor(TutorPalette.ink)
        )
        draw(
            entry.pinyin,
            in: CGRect(x: 345, y: y + 9, width: 195, height: 20),
            font: UIFont.systemFont(ofSize: 11, weight: .medium),
            color: UIColor(TutorPalette.cinnabar)
        )

        if isAnswerKey {
            let topic = entry.topic.isEmpty ? "" : " · \(entry.topic)"
            draw(
                "\(entry.meaning)\(topic)",
                in: CGRect(x: 50, y: y + 34, width: 490, height: 21),
                font: UIFont.systemFont(ofSize: 11),
                color: UIColor(TutorPalette.mutedInk)
            )
        } else {
            if !entry.topic.isEmpty {
                draw(
                    entry.topic,
                    in: CGRect(x: 345, y: y + 31, width: 195, height: 16),
                    font: UIFont.systemFont(ofSize: 9),
                    color: UIColor(TutorPalette.mutedInk)
                )
            }
            draw(
                "Meaning:",
                in: CGRect(x: 50, y: y + 39, width: 60, height: 15),
                font: UIFont.systemFont(ofSize: 9),
                color: UIColor(TutorPalette.mutedInk)
            )
            context.beginPath()
            context.move(to: CGPoint(x: 112, y: y + 53))
            context.addLine(to: CGPoint(x: 540, y: y + 53))
            context.strokePath()
        }
    }

    private static func draw(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        (text as NSString).draw(in: rect, withAttributes: [
            .font: font,
            .foregroundColor: color
        ])
    }

    private static func chineseFont(size: CGFloat) -> UIFont {
        UIFont(name: "PingFangSC-Regular", size: size) ?? UIFont.systemFont(ofSize: size)
    }
}

private enum VocabularyWorksheetError: LocalizedError {
    case noVocabulary

    var errorDescription: String? {
        "Add or select vocabulary before creating a worksheet."
    }
}
