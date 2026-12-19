import PDFKit
import SwiftUI
import UIKit

enum HandwritingSheetError: LocalizedError {
    case nothingToPrint

    var errorDescription: String? {
        "Choose or type at least one Chinese character to make a sheet."
    }
}

enum HandwritingSheetPDFRenderer {
    static func makePDF(items: [HandwritingItem], options: HandwritingSheetOptions) throws -> Data {
        guard !items.isEmpty else { throw HandwritingSheetError.nothingToPrint }
        let options = options.clamped
        let layout = HandwritingSheetLayout.plan(itemCount: items.count, options: options)
        let page = CGRect(x: 0, y: 0, width: HandwritingSheetLayout.pageWidth, height: HandwritingSheetLayout.pageHeight)
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: pdfFormat(title: options.title))

        return renderer.pdfData { context in
            for pageIndex in 0..<layout.pageCount {
                context.beginPage()
                let cg = context.cgContext
                cg.setFillColor(UIColor.white.cgColor)
                cg.fill(page)
                drawHeader(options: options, pageIndex: pageIndex + 1, pageCount: layout.pageCount, context: cg)

                let start = pageIndex * layout.rowsPerPage
                let end = min(start + layout.rowsPerPage, items.count)
                for index in start..<end {
                    let y = HandwritingSheetLayout.headerHeight + Double(index - start) * layout.rowHeight
                    drawRow(items[index], y: y, layout: layout, options: options, context: cg)
                }
                draw(
                    "Mandarin Tutor · Handwriting sheet",
                    in: CGRect(x: HandwritingSheetLayout.margin, y: HandwritingSheetLayout.pageHeight - 34, width: 400, height: 14),
                    font: UIFont.systemFont(ofSize: 8),
                    color: UIColor(TutorPalette.rule)
                )
            }
        }
    }

    private static func pdfFormat(title: String) -> UIGraphicsPDFRendererFormat {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: title,
            kCGPDFContextCreator as String: "Mandarin Tutor"
        ]
        return format
    }

    private static func drawHeader(options: HandwritingSheetOptions, pageIndex: Int, pageCount: Int, context: CGContext) {
        let margin = HandwritingSheetLayout.margin
        context.setFillColor(UIColor(TutorPalette.cinnabar).cgColor)
        context.fill(CGRect(x: margin, y: 30, width: 5, height: 44))
        draw(
            options.title,
            in: CGRect(x: margin + 14, y: 30, width: 400, height: 28),
            font: UIFont.systemFont(ofSize: 21, weight: .semibold),
            color: UIColor(TutorPalette.ink)
        )
        var detail = "Trace the faint characters, then write from memory"
        if !options.learnerName.isEmpty { detail += " · \(options.learnerName)" }
        draw(
            detail,
            in: CGRect(x: margin + 14, y: 58, width: 420, height: 16),
            font: UIFont.systemFont(ofSize: 10),
            color: UIColor(TutorPalette.mutedInk)
        )
        draw(
            "Page \(pageIndex) of \(pageCount)",
            in: CGRect(x: HandwritingSheetLayout.pageWidth - margin - 90, y: 34, width: 90, height: 14),
            font: UIFont.systemFont(ofSize: 9),
            color: UIColor(TutorPalette.mutedInk),
            alignment: .right
        )
        draw(
            "Date: ____________",
            in: CGRect(x: HandwritingSheetLayout.pageWidth - margin - 130, y: 58, width: 130, height: 14),
            font: UIFont.systemFont(ofSize: 9),
            color: UIColor(TutorPalette.mutedInk),
            alignment: .right
        )
    }

    private static func drawRow(
        _ item: HandwritingItem,
        y: Double,
        layout: HandwritingSheetLayout,
        options: HandwritingSheetOptions,
        context: CGContext
    ) {
        let margin = HandwritingSheetLayout.margin
        if layout.hasLabel {
            draw(
                item.pinyin,
                in: CGRect(x: margin, y: y + 4, width: HandwritingSheetLayout.labelWidth - 8, height: 16),
                font: UIFont.systemFont(ofSize: 12, weight: .medium),
                color: UIColor(TutorPalette.cinnabar)
            )
            draw(
                item.meaning,
                in: CGRect(x: margin, y: y + 21, width: HandwritingSheetLayout.labelWidth - 8, height: max(12, layout.cell - 22)),
                font: UIFont.systemFont(ofSize: 8.5),
                color: UIColor(TutorPalette.mutedInk)
            )
        }

        let fontSize = layout.cell * 0.78
        for column in 0..<layout.cellsPerRow {
            let rect = CGRect(
                x: layout.gridLeft + Double(column) * layout.cell,
                y: y,
                width: layout.cell,
                height: layout.cell
            )
            drawGrid(in: rect, style: options.gridStyle, context: context)
            if column == 0 {
                drawCharacter(item.character, in: rect, size: fontSize, color: UIColor(TutorPalette.ink))
            } else if column <= layout.tracedCopies {
                let opacity = HandwritingSheetLayout.tracingOpacity(
                    index: column - 1,
                    total: layout.tracedCopies,
                    fades: options.fadesTracing
                )
                drawCharacter(item.character, in: rect, size: fontSize, color: UIColor(TutorPalette.ink).withAlphaComponent(opacity))
            }
        }
    }

    private static func drawGrid(in rect: CGRect, style: HandwritingSheetOptions.GridStyle, context: CGContext) {
        context.saveGState()
        context.setStrokeColor(UIColor(TutorPalette.rule).cgColor)
        context.setLineWidth(1)
        context.stroke(rect)
        if style != .box {
            context.setLineWidth(0.5)
            context.setLineDash(phase: 0, lengths: [3, 3])
            context.beginPath()
            context.move(to: CGPoint(x: rect.midX, y: rect.minY))
            context.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            context.move(to: CGPoint(x: rect.minX, y: rect.midY))
            context.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            if style == .mi {
                context.move(to: CGPoint(x: rect.minX, y: rect.minY))
                context.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                context.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                context.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            }
            context.strokePath()
        }
        context.restoreGState()
    }

    private static func drawCharacter(_ character: String, in rect: CGRect, size: Double, color: UIColor) {
        let font = chineseFont(size: size)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let measured = (character as NSString).size(withAttributes: attributes)
        let origin = CGPoint(x: rect.midX - measured.width / 2, y: rect.midY - measured.height / 2)
        (character as NSString).draw(at: origin, withAttributes: attributes)
    }

    private static func draw(
        _ text: String,
        in rect: CGRect,
        font: UIFont,
        color: UIColor,
        alignment: NSTextAlignment = .left
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: rect, withAttributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style
        ])
    }

    private static func chineseFont(size: Double) -> UIFont {
        UIFont(name: "PingFangSC-Regular", size: size) ?? UIFont.systemFont(ofSize: size)
    }
}

/// Opens iPadOS's print sheet for a PDF, so no other app is needed.
@MainActor
enum PDFPrinter {
    @discardableResult
    static func printPDF(at url: URL, jobName: String) -> Bool {
        guard UIPrintInteractionController.isPrintingAvailable else { return false }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = jobName
        controller.printInfo = info
        controller.printingItem = url
        controller.showsNumberOfCopies = true
        controller.showsPaperSelectionForLoadedPapers = true

        // On iPad the print sheet must point at something on screen.
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        if let view = scene?.keyWindow?.rootViewController?.view {
            let anchor = CGRect(x: view.bounds.midX - 1, y: view.bounds.midY - 1, width: 2, height: 2)
            return controller.present(from: anchor, in: view, animated: true) { _, _, _ in }
        }
        return controller.present(animated: true) { _, _, _ in }
    }
}

/// Share and print buttons for a finished PDF. Used wherever a worksheet is made.
struct WorksheetActions: View {
    let url: URL
    var jobName = "Mandarin Tutor worksheet"
    @State private var printMessage: String?

    var body: some View {
        Group {
            ShareLink(item: url) {
                Label("Share or save the PDF", systemImage: "square.and.arrow.up")
                    .foregroundStyle(TutorPalette.cinnabar)
            }
            .accessibilityIdentifier("worksheet.share")
            Button {
                if !PDFPrinter.printPDF(at: url, jobName: jobName) {
                    printMessage = "Printing is not available on this iPad."
                }
            } label: {
                Label("Print", systemImage: "printer")
                    .foregroundStyle(TutorPalette.cinnabar)
            }
            .accessibilityIdentifier("worksheet.print")
            if let printMessage {
                Text(printMessage)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
        }
    }
}

/// A scrollable preview of a PDF.
struct PDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = .clear
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.document = PDFDocument(data: data)
    }
}
