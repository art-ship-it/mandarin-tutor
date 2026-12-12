import PencilKit
import SwiftUI
import UIKit

@MainActor
struct CharacterWritingLabView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var learning: LearningRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    let accountID: UUID

    @State private var character = ""
    @State private var pinyin = ""
    @State private var meaning = ""
    @State private var drawing = PKDrawing()
    @State private var history: [CharacterPractice] = []
    @State private var worksheetURL: URL?
    @State private var errorMessage: String?
    @State private var selectedGuideIndex = 0
    @State private var strokeGuide: StrokeOrderCharacter?
    @State private var strokeGuideLoading = false
    @State private var strokeGuideError: String?

    private var guideCharacters: [String] {
        character.filter { !$0.isWhitespace }.map { String($0) }
    }

    private var selectedGuideCharacter: String? {
        guard guideCharacters.indices.contains(selectedGuideIndex) else { return nil }
        return guideCharacters[selectedGuideIndex]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Choose one to four Chinese characters")
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.ink)
                        TextField("Chinese characters", text: $character)
                            .font(.system(size: 24, design: .serif))
                        TextField("Pinyin with tone marks", text: $pinyin)
                            .textInputAutocapitalization(.never)
                        TextField("English meaning", text: $meaning)
                    }
                    .textFieldStyle(.roundedBorder)
                    .paperCard()

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Learn the stroke order")
                                    .font(TutorType.title)
                                    .foregroundStyle(TutorPalette.ink)
                                Text("Offline reference data for common simplified and traditional characters.")
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                            }
                            Spacer(minLength: 0)
                        }

                        if guideCharacters.count > 1 {
                            HStack(spacing: 8) {
                                ForEach(guideCharacters.indices, id: \.self) { index in
                                    Button {
                                        selectedGuideIndex = index
                                    } label: {
                                        Text(guideCharacters[index])
                                            .font(.system(size: 20, design: .serif))
                                            .foregroundStyle(index == selectedGuideIndex ? .white : TutorPalette.ink)
                                            .frame(minWidth: 42, minHeight: 42)
                                            .background(
                                                index == selectedGuideIndex ? TutorPalette.cinnabar : TutorPalette.paper,
                                                in: RoundedRectangle(cornerRadius: 10)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Show stroke order for \(guideCharacters[index])")
                                    .accessibilityAddTraits(index == selectedGuideIndex ? .isSelected : [])
                                }
                            }
                        }

                        if strokeGuideLoading {
                            ProgressView("Loading stroke order...")
                                .tint(TutorPalette.cinnabar)
                        } else if let strokeGuide {
                            StrokeOrderGuideView(entry: strokeGuide)
                        } else if let strokeGuideError {
                            Text(strokeGuideError)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.cinnabar)
                        } else if let selectedGuideCharacter {
                            Text("No verified stroke-order reference is available for \(selectedGuideCharacter). Freehand practice is still available below.")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Enter a Chinese character to see its stroke-order reference.")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                    }
                    .paperCard()

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Freehand practice")
                                    .font(TutorType.title)
                                    .foregroundStyle(TutorPalette.ink)
                                Text("Use Apple Pencil or your finger.")
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                            }
                            Spacer()
                            Button("Clear") { drawing = PKDrawing() }
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.cinnabar)
                        }

                        CharacterWritingGrid(character: character, drawing: $drawing)
                            .frame(maxWidth: 520)
                            .frame(maxWidth: .infinity)

                        HStack(spacing: 12) {
                            Button(action: savePractice) {
                                Label("Save practice", systemImage: "square.and.arrow.down")
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(13)
                                    .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || drawing.strokes.isEmpty)

                            Button(action: createWorksheet) {
                                Label("Create A4 PDF", systemImage: "doc.richtext")
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(TutorPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(13)
                                    .background(TutorPalette.paleRed, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || pinyin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if let worksheetURL {
                            ShareLink(item: worksheetURL) {
                                Label("Share, save, or print worksheet", systemImage: "square.and.arrow.up")
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                    }
                    .paperCard()

                    Text("Saved drawings stay private to this learner profile. Stroke guides are visual references only; this lab does not score handwriting accuracy.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recent writing")
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.ink)
                        if history.isEmpty {
                            Text("Saved character practice will appear here.")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        } else {
                            ForEach(history, id: \.id) { practice in
                                Button {
                                    restore(practice)
                                } label: {
                                    HStack {
                                        Text(practice.character)
                                            .font(.system(size: 25, design: .serif))
                                            .foregroundStyle(TutorPalette.cinnabar)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("\(practice.pinyin) · \(practice.meaning)")
                                                .font(TutorType.body)
                                                .foregroundStyle(TutorPalette.ink)
                                            Text(practice.createdAt, style: .date)
                                                .font(TutorType.caption)
                                                .foregroundStyle(TutorPalette.mutedInk)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.uturn.backward")
                                            .foregroundStyle(TutorPalette.cinnabar)
                                    }
                                    .padding(12)
                                    .background(TutorPalette.paper, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .paperCard()
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Character writing lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                refreshHistory()
            }
            .task(id: selectedGuideCharacter) {
                await loadStrokeGuide()
            }
            .onChange(of: learning.changeID) { _, _ in refreshHistory() }
            .onChange(of: sessions.activeAccountID) { _, activeID in
                if activeID != accountID { dismiss() }
            }
            .onChange(of: character) { _, _ in
                worksheetURL = nil
                selectedGuideIndex = 0
            }
            .onChange(of: pinyin) { _, _ in worksheetURL = nil }
            .onChange(of: meaning) { _, _ in worksheetURL = nil }
        }
    }

    private func savePractice() {
        do {
            _ = try learning.saveWritingPractice(
                for: accountID,
                character: character,
                pinyin: pinyin,
                meaning: meaning,
                drawingData: drawing.dataRepresentation()
            )
            drawing = PKDrawing()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createWorksheet() {
        do {
            let data = try WorksheetPDFRenderer.makePDF(character: character, pinyin: pinyin, meaning: meaning)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("MandarinTutor-\(UUID().uuidString).pdf")
            try data.write(to: url, options: .atomic)
            worksheetURL = url
            errorMessage = nil
        } catch {
            errorMessage = "Could not create the worksheet: \(error.localizedDescription)"
        }
    }

    private func restore(_ practice: CharacterPractice) {
        do {
            drawing = try PKDrawing(data: practice.drawingData)
            character = practice.character
            pinyin = practice.pinyin
            meaning = practice.meaning
            errorMessage = nil
        } catch {
            errorMessage = "This saved drawing could not be opened: \(error.localizedDescription)"
        }
    }

    private func refreshHistory() {
        do {
            history = try learning.writingHistory(for: accountID)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadStrokeGuide() async {
        strokeGuide = nil
        strokeGuideError = nil
        guard let selectedGuideCharacter else { return }
        strokeGuideLoading = true
        defer {
            if !Task.isCancelled {
                strokeGuideLoading = false
            }
        }
        do {
            let entry = try await StrokeOrderRepository.shared.characterData(for: selectedGuideCharacter)
            guard !Task.isCancelled else { return }
            strokeGuide = entry
        } catch {
            guard !Task.isCancelled else { return }
            strokeGuideError = "Could not load stroke order: \(error.localizedDescription)"
        }
    }
}

private struct CharacterWritingGrid: View {
    let character: String
    @Binding var drawing: PKDrawing

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(TutorPalette.card)
            GeometryReader { geometry in
                let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                Path { path in
                    path.move(to: CGPoint(x: center.x, y: 0))
                    path.addLine(to: CGPoint(x: center.x, y: geometry.size.height))
                    path.move(to: CGPoint(x: 0, y: center.y))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: center.y))
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height))
                    path.move(to: CGPoint(x: geometry.size.width, y: 0))
                    path.addLine(to: CGPoint(x: 0, y: geometry.size.height))
                }
                .stroke(TutorPalette.rule, style: StrokeStyle(lineWidth: 1, dash: [5, 5]))

                if !character.isEmpty {
                    Text(character)
                        .font(.system(size: min(geometry.size.width, geometry.size.height) * 0.43, design: .serif))
                        .foregroundStyle(TutorPalette.mutedInk.opacity(0.13))
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .position(center)
                        .allowsHitTesting(false)
                }
            }
            PencilCanvasView(drawing: $drawing)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(TutorPalette.rule, lineWidth: 1)
        }
        .accessibilityLabel("Chinese character handwriting grid. Draw with Apple Pencil or finger.")
    }
}

private struct PencilCanvasView: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.delegate = context.coordinator
        canvas.drawingPolicy = .anyInput
        canvas.isRulerActive = false
        canvas.isScrollEnabled = false
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.tool = PKInkingTool(.pen, color: UIColor(TutorPalette.ink), width: 6)
        canvas.drawing = drawing
        context.coordinator.lastDrawingData = drawing.dataRepresentation()
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        context.coordinator.parent = self
        let data = drawing.dataRepresentation()
        guard context.coordinator.lastDrawingData != data else { return }
        canvas.drawing = drawing
        context.coordinator.lastDrawingData = data
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilCanvasView
        var lastDrawingData: Data?

        init(_ parent: PencilCanvasView) {
            self.parent = parent
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            let currentDrawing = canvasView.drawing
            lastDrawingData = currentDrawing.dataRepresentation()
            parent.drawing = currentDrawing
        }
    }
}

private enum WorksheetPDFRenderer {
    static func makePDF(character: String, pinyin: String, meaning: String) throws -> Data {
        let characters = Array(character.filter { !$0.isWhitespace })
        guard (1...4).contains(characters.count),
              !pinyin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorksheetError.incompleteDetails
        }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(page)
            cg.setFillColor(UIColor(TutorPalette.cinnabar).cgColor)
            cg.fill(CGRect(x: 40, y: 34, width: 5, height: 42))

            draw("Mandarin Character Practice", in: CGRect(x: 56, y: 34, width: 500, height: 30),
                 font: UIFont.systemFont(ofSize: 21, weight: .semibold), color: UIColor(TutorPalette.ink))
            draw("Write with care. Notice the balance and shape of each character.",
                 in: CGRect(x: 56, y: 60, width: 500, height: 22),
                 font: UIFont.systemFont(ofSize: 10), color: UIColor(TutorPalette.mutedInk))
            draw(character, in: CGRect(x: 42, y: 96, width: 220, height: 112),
                 font: chineseFont(size: 58), color: UIColor(TutorPalette.ink))
            draw(pinyin, in: CGRect(x: 280, y: 115, width: 270, height: 30),
                 font: UIFont.systemFont(ofSize: 19, weight: .medium), color: UIColor(TutorPalette.cinnabar))
            draw(meaning, in: CGRect(x: 280, y: 151, width: 270, height: 38),
                 font: UIFont.systemFont(ofSize: 13), color: UIColor(TutorPalette.mutedInk))

            draw("TRACE THE MODEL", in: CGRect(x: 40, y: 220, width: 500, height: 20),
                 font: UIFont.systemFont(ofSize: 10, weight: .bold), color: UIColor(TutorPalette.cinnabar))
            for index in 0..<4 {
                let rect = CGRect(x: 40 + CGFloat(index) * 128, y: 246, width: 112, height: 112)
                drawGrid(in: rect, context: cg)
                let guide = characters[index % characters.count]
                draw(String(guide), in: rect.insetBy(dx: 4, dy: 4),
                     font: chineseFont(size: 78), color: UIColor(TutorPalette.rule.opacity(0.72)))
            }

            draw("WRITE FROM MEMORY", in: CGRect(x: 40, y: 385, width: 500, height: 20),
                 font: UIFont.systemFont(ofSize: 10, weight: .bold), color: UIColor(TutorPalette.cinnabar))
            for index in 0..<6 {
                let column = index % 3
                let row = index / 3
                let rect = CGRect(x: 40 + CGFloat(column) * 174, y: 413 + CGFloat(row) * 174, width: 150, height: 150)
                drawGrid(in: rect, context: cg)
            }

            draw("Meaning: \(meaning)", in: CGRect(x: 40, y: 770, width: 500, height: 22),
                 font: UIFont.systemFont(ofSize: 11), color: UIColor(TutorPalette.mutedInk))
            draw("Mandarin Tutor · Personal practice worksheet", in: CGRect(x: 40, y: 800, width: 500, height: 18),
                 font: UIFont.systemFont(ofSize: 9), color: UIColor(TutorPalette.rule))
        }
    }

    private static func drawGrid(in rect: CGRect, context: CGContext) {
        context.setStrokeColor(UIColor(TutorPalette.rule).cgColor)
        context.setLineWidth(1)
        context.stroke(rect)
        context.setLineDash(phase: 0, lengths: [4, 4])
        context.beginPath()
        context.move(to: CGPoint(x: rect.midX, y: rect.minY))
        context.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        context.move(to: CGPoint(x: rect.minX, y: rect.midY))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        context.move(to: CGPoint(x: rect.minX, y: rect.minY))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        context.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        context.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [])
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

    private enum WorksheetError: LocalizedError {
        case incompleteDetails

        var errorDescription: String? {
            "Enter one to four Chinese characters, pinyin, and an English meaning."
        }
    }
}
