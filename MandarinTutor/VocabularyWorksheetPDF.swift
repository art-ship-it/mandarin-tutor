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

enum HomeworkWorksheetPDFRenderer {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let textWidth: CGFloat = 505
    private static let contentBottom: CGFloat = 790

    static func makePDF(title: String, instructions: String, questions: [AIHomeworkQuestion]) throws -> Data {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInstructions = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty,
              cleanTitle.count <= 120,
              !cleanInstructions.isEmpty,
              cleanInstructions.count <= 400,
              (3...8).contains(questions.count),
              questions.allSatisfy({
                  let prompt = $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                  let choices = $0.choices.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                  let answer = $0.correctAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
                  let explanation = $0.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
                  return !prompt.isEmpty
                      && prompt.count <= 300
                      && (2...5).contains(choices.count)
                      && choices.allSatisfy { !$0.isEmpty && $0.count <= 200 }
                      && Set(choices).count == choices.count
                      && choices.filter { $0 == answer }.count == 1
                      && !explanation.isEmpty
                      && explanation.count <= 600
              }) else {
            throw HomeworkWorksheetError.invalidAssignment
        }

        enum DictationWorksheetPDFRenderer {
            private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
            private static let entriesPerPage = 8

            static func makePDF(title: String, words: [HomeworkVocabularyWord]) throws -> Data {
                let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanTitle.isEmpty,
                      cleanTitle.count <= 120,
                      !words.isEmpty,
                      words.count <= 80,
                      words.allSatisfy({
                          !$0.simplified.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              && $0.simplified.count <= 60
                              && $0.pinyin.count <= 120
                              && $0.meaning.count <= 240
                              && ($0.traditional?.count ?? 0) <= 60
                      }) else {
                    throw DictationWorksheetError.invalidAssignment
                }

                let renderer = UIGraphicsPDFRenderer(bounds: page)
                let pageCount = (words.count + entriesPerPage - 1) / entriesPerPage
                return renderer.pdfData { context in
                    for isAnswerKey in [false, true] {
                        for pageIndex in 0..<pageCount {
                            context.beginPage()
                            let cg = context.cgContext
                            cg.setFillColor(UIColor.white.cgColor)
                            cg.fill(page)
                            drawHeader(
                                isAnswerKey ? "Dictation answer key" : "Mandarin dictation",
                                title: cleanTitle,
                                pageIndex: pageIndex + 1,
                                pageCount: pageCount,
                                context: cg
                            )

                            let start = pageIndex * entriesPerPage
                            let end = min(start + entriesPerPage, words.count)
                            for wordIndex in start..<end {
                                draw(
                                    words[wordIndex],
                                    number: wordIndex + 1,
                                    isAnswerKey: isAnswerKey,
                                    y: 106 + CGFloat(wordIndex - start) * 82,
                                    context: cg
                                )
                            }
                        }
                    }
                }
            }

            private static func drawHeader(
                _ heading: String,
                title: String,
                pageIndex: Int,
                pageCount: Int,
                context: CGContext
            ) {
                context.setFillColor(UIColor(TutorPalette.cinnabar).cgColor)
                context.fill(CGRect(x: 38, y: 34, width: 5, height: 46))
                draw(
                    heading,
                    in: CGRect(x: 52, y: 34, width: 475, height: 26),
                    font: UIFont.systemFont(ofSize: 20, weight: .semibold),
                    color: UIColor(TutorPalette.ink)
                )
                draw(
                    title,
                    in: CGRect(x: 52, y: 61, width: 360, height: 18),
                    font: UIFont.systemFont(ofSize: 11, weight: .medium),
                    color: UIColor(TutorPalette.mutedInk)
                )
                draw(
                    "A4 · Page \(pageIndex) of \(pageCount)",
                    in: CGRect(x: 415, y: 61, width: 125, height: 18),
                    font: UIFont.systemFont(ofSize: 10),
                    color: UIColor(TutorPalette.mutedInk)
                )
            }

            private static func draw(
                _ word: HomeworkVocabularyWord,
                number: Int,
                isAnswerKey: Bool,
                y: CGFloat,
                context: CGContext
            ) {
                context.setStrokeColor(UIColor(TutorPalette.rule).cgColor)
                context.setLineWidth(0.7)
                context.stroke(CGRect(x: 40, y: y, width: 515, height: 76))
                draw(
                    "\(number).",
                    in: CGRect(x: 48, y: y + 8, width: 30, height: 20),
                    font: UIFont.systemFont(ofSize: 11, weight: .semibold),
                    color: UIColor(TutorPalette.cinnabar)
                )

                if isAnswerKey {
                    let characters = [word.simplified, word.traditional].compactMap { $0 }.filter { !$0.isEmpty }
                    draw(
                        characters.joined(separator: " / "),
                        in: CGRect(x: 82, y: y + 6, width: 450, height: 34),
                        font: chineseFont(size: 24),
                        color: UIColor(TutorPalette.ink)
                    )
                    draw(
                        "\(word.pinyin) · \(word.meaning)",
                        in: CGRect(x: 82, y: y + 43, width: 450, height: 22),
                        font: UIFont.systemFont(ofSize: 11),
                        color: UIColor(TutorPalette.mutedInk)
                    )
                    return
                }

                draw(
                    "Pinyin: \(word.pinyin)",
                    in: CGRect(x: 82, y: y + 7, width: 220, height: 20),
                    font: UIFont.systemFont(ofSize: 11, weight: .medium),
                    color: UIColor(TutorPalette.cinnabar)
                )
                draw(
                    "Meaning: \(word.meaning)",
                    in: CGRect(x: 302, y: y + 7, width: 240, height: 20),
                    font: UIFont.systemFont(ofSize: 10),
                    color: UIColor(TutorPalette.ink)
                )
                for cell in 0..<6 {
                    context.stroke(CGRect(x: 82 + CGFloat(cell) * 48, y: y + 34, width: 42, height: 34))
                }
            }

            private static func draw(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
                (text as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: color])
            }

            private static func chineseFont(size: CGFloat) -> UIFont {
                UIFont(name: "PingFangSC-Regular", size: size) ?? UIFont.systemFont(ofSize: size)
            }
        }

        private enum DictationWorksheetError: LocalizedError {
            case invalidAssignment

            var errorDescription: String? {
                "This dictation assignment cannot be used to create a worksheet."
            }
        }

        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            for answerKey in [false, true] {
                var cursorY: CGFloat = 110
                var pageNumber = 0

                func beginPage() {
                    context.beginPage()
                    pageNumber += 1
                    drawHeader(
                        answerKey ? "Homework answer key" : "Homework worksheet",
                        title: cleanTitle,
                        instructions: answerKey ? "" : cleanInstructions,
                        pageNumber: pageNumber,
                        context: context.cgContext
                    )
                    cursorY = 110
                }

                beginPage()
                for (index, question) in questions.enumerated() {
                    let answer = answerKey
                        ? "\nAnswer: \(question.correctAnswer)\nExplanation: \(question.explanation)"
                        : "\n" + question.choices.enumerated()
                            .map { "\($0.offset + 1). \($0.element)" }
                            .joined(separator: "\n")
                    let text = "\(index + 1). \(question.prompt)\(answer)"
                    let textHeight = measuredHeight(text)
                    let blockHeight = textHeight + 22
                    if cursorY + blockHeight > contentBottom, cursorY > 110 {
                        beginPage()
                    }

                    draw(
                        text,
                        in: CGRect(x: 45, y: cursorY, width: textWidth, height: min(blockHeight, contentBottom - cursorY)),
                        font: chineseFont(size: 13),
                        color: UIColor(TutorPalette.ink)
                    )
                    cursorY += blockHeight
                    context.cgContext.setStrokeColor(UIColor(TutorPalette.rule).cgColor)
                    context.cgContext.setLineWidth(0.7)
                    context.cgContext.move(to: CGPoint(x: 45, y: cursorY))
                    context.cgContext.addLine(to: CGPoint(x: 550, y: cursorY))
                    context.cgContext.strokePath()
                    cursorY += 12
                }
            }
        }
    }

    private static func drawHeader(
        _ heading: String,
        title: String,
        instructions: String,
        pageNumber: Int,
        context: CGContext
    ) {
        context.setFillColor(UIColor.white.cgColor)
        context.fill(page)
        context.setFillColor(UIColor(TutorPalette.cinnabar).cgColor)
        context.fill(CGRect(x: 38, y: 34, width: 5, height: 54))
        draw(
            heading,
            in: CGRect(x: 52, y: 34, width: 475, height: 28),
            font: UIFont.systemFont(ofSize: 20, weight: .semibold),
            color: UIColor(TutorPalette.ink)
        )
        draw(
            title,
            in: CGRect(x: 52, y: 61, width: 475, height: 20),
            font: chineseFont(size: 12),
            color: UIColor(TutorPalette.cinnabar)
        )
        if !instructions.isEmpty {
            draw(
                instructions,
                in: CGRect(x: 52, y: 81, width: 490, height: 25),
                font: chineseFont(size: 9),
                color: UIColor(TutorPalette.mutedInk)
            )
        }
        draw(
            "Mandarin Tutor · A4 · Page \(pageNumber)",
            in: CGRect(x: 45, y: 812, width: 505, height: 16),
            font: UIFont.systemFont(ofSize: 9),
            color: UIColor(TutorPalette.mutedInk)
        )
    }

    private static func measuredHeight(_ text: String) -> CGFloat {
        let font = chineseFont(size: 13)
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return ceil(bounds.height)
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

private enum HomeworkWorksheetError: LocalizedError {
    case invalidAssignment

    var errorDescription: String? {
        "This assignment does not contain valid questions for a worksheet."
    }
}
