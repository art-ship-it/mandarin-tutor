import SwiftUI

/// Builds a printable A4 handwriting sheet: a dark model character, faint copies to trace, then
/// empty cells to write from memory. The learner chooses the characters and how the page looks.
struct HandwritingSheetView: View {
    private enum Source: String, CaseIterable, Identifiable {
        case due, vocabulary, typed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .due: return "Due words"
            case .vocabulary: return "My vocabulary"
            case .typed: return "Type characters"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    let learning: LearningRepository
    let accountID: UUID
    let learnerName: String

    @State private var source = Source.due
    @State private var typed = ""
    @State private var count = 8
    @State private var options = HandwritingSheetOptions()
    @State private var includesName = false
    @State private var items: [HandwritingItem] = []
    @State private var pdf: Data?
    @State private var pdfURL: URL?
    @State private var message: String?
    @State private var isLoading = false

    private var store: LearnerLocalStore { LearnerLocalStore() }

    var body: some View {
        NavigationStack {
            Form {
                Section("Characters") {
                    Picker("Take them from", selection: $source) {
                        ForEach(Source.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sheet.source")
                    if source == .typed {
                        TextField("Type or paste Chinese characters", text: $typed)
                            .font(TutorType.body)
                            .accessibilityIdentifier("sheet.typed")
                    } else {
                        Stepper("Characters on the sheet: \(count)", value: $count, in: 1...40)
                    }
                    if let message {
                        Text(message)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                }

                Section("Page") {
                    TextField("Title", text: $options.title)
                    Toggle("Print the learner’s name", isOn: $includesName)
                    Picker("Grid", selection: $options.gridStyle) {
                        ForEach(HandwritingSheetOptions.GridStyle.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Box size", selection: $options.cellSize) {
                        ForEach(HandwritingSheetOptions.CellSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Stepper("Faint characters to trace: \(options.tracedCopies)", value: $options.tracedCopies, in: HandwritingSheetOptions.tracedRange)
                    Stepper("Empty boxes to fill: \(options.blankCopies)", value: $options.blankCopies, in: HandwritingSheetOptions.blankRange)
                    Toggle("Fade each traced copy", isOn: $options.fadesTracing)
                    Toggle("Show pinyin and meaning", isOn: $options.showsPinyinAndMeaning)
                }

                Section {
                    Button {
                        Task { await build() }
                    } label: {
                        Label(isLoading ? "Making the sheet…" : "Make the sheet", systemImage: "doc.richtext")
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    .disabled(isLoading)
                    .accessibilityIdentifier("sheet.make")
                }

                if let pdf, let pdfURL {
                    Section("Preview") {
                        PDFPreview(data: pdf)
                            .frame(height: 460)
                            .accessibilityLabel("Preview of the handwriting sheet")
                        Text("\(items.count) character\(items.count == 1 ? "" : "s") · A4")
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                    Section {
                        WorksheetActions(url: pdfURL, jobName: options.title)
                    }
                }
            }
            .navigationTitle("Writing sheets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { loadPreferences() }
            .onChange(of: options) { _, _ in savePreferences() }
            .onChange(of: includesName) { _, _ in savePreferences() }
            .onDisappear {
                if let pdfURL { try? FileManager.default.removeItem(at: pdfURL) }
            }
        }
    }

    // MARK: - Preferences (kept per learner, erased with the learner)

    private func loadPreferences() {
        if let saved = store.load(HandwritingSheetOptions.self, "handwritingSheet", for: accountID) {
            options = saved
        }
        includesName = store.load(Bool.self, "handwritingSheetName", for: accountID) ?? false
    }

    private func savePreferences() {
        var saved = options
        saved.learnerName = ""
        try? store.save(saved, "handwritingSheet", for: accountID)
        try? store.save(includesName, "handwritingSheetName", for: accountID)
    }

    // MARK: - Building

    private func build() async {
        isLoading = true
        defer { isLoading = false }
        message = nil
        do {
            let words = try await wordsForSource()
            let chosen = HandwritingSheetBuilder.items(from: words, isHan: DictionaryStore.isHan, limit: 40)
            guard !chosen.isEmpty else {
                message = source == .typed
                    ? "Type at least one Chinese character."
                    : "There are no matching words yet. Add vocabulary, or type characters instead."
                pdf = nil
                return
            }
            var finalOptions = options
            finalOptions.learnerName = includesName ? learnerName : ""
            let data = try HandwritingSheetPDFRenderer.makePDF(items: chosen, options: finalOptions)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("MandarinTutor-writing-\(UUID().uuidString).pdf")
            try data.write(to: url, options: .atomic)
            if let old = pdfURL { try? FileManager.default.removeItem(at: old) }
            items = chosen
            pdf = data
            pdfURL = url
        } catch {
            message = "Could not make the sheet: \(error.localizedDescription)"
        }
    }

    private func wordsForSource() async throws -> [HandwritingItem] {
        switch source {
        case .due:
            return try learning.dueVocabulary(for: accountID).prefix(count * 2).map(Self.item)
        case .vocabulary:
            return try learning.vocabulary(for: accountID)
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(count * 2)
                .map(Self.item)
        case .typed:
            var words: [HandwritingItem] = []
            for character in typed where DictionaryStore.isHan(character) {
                let text = String(character)
                let entry = try? await DictionaryStore.shared.primaryEntry(for: text)
                words.append(HandwritingItem(
                    character: text,
                    pinyin: entry?.pinyin ?? "",
                    meaning: entry?.shortMeaning ?? ""
                ))
            }
            return words
        }
    }

    private static func item(_ vocabulary: VocabularyItem) -> HandwritingItem {
        HandwritingItem(character: vocabulary.simplified, pinyin: vocabulary.pinyin, meaning: vocabulary.meaning)
    }
}
