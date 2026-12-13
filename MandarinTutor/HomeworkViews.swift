import SwiftUI

/// Builds homework from any part of the dictionary, without needing an API key.
@MainActor
struct DictionaryHomeworkSection: View {
    let learning: LearningRepository
    let accountID: UUID
    let learningLevel: String
    let dueAt: Date?
    let onCreated: () -> Void

    @State private var content: DictionaryContent = .words
    @State private var band: PracticeBand?
    @State private var kind: DictionaryHomeworkKind = .meaningQuiz
    @State private var count = 10
    @State private var onlyNew = true
    @State private var isCreating = false
    @State private var errorMessage: String?

    private var selectedBand: PracticeBand {
        band ?? PracticeBand.matching(learningLevel: learningLevel)
    }

    var body: some View {
        Section {
            Picker("Exercise", selection: $kind) {
                ForEach(DictionaryHomeworkKind.allCases) { Text($0.title).tag($0) }
            }
            Picker("Practise", selection: $content) {
                ForEach(DictionaryContent.allCases) { Text($0.title).tag($0) }
            }
            Picker("Level", selection: Binding(get: { selectedBand }, set: { band = $0 })) {
                ForEach(PracticeBand.allCases) { Text($0.title).tag($0) }
            }
            Picker("Number of items", selection: $count) {
                ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0)").tag($0) }
            }
            Toggle("Only items not yet in my vocabulary", isOn: $onlyNew)
            Button {
                Task { await create() }
            } label: {
                Label(isCreating ? "Preparing…" : "Create homework", systemImage: "plus.square.on.square")
            }
            .disabled(isCreating)
            if let errorMessage {
                Text(errorMessage).foregroundStyle(TutorPalette.cinnabar)
            }
        } header: {
            Text("From the dictionary")
        } footer: {
            Text("Draws on every character and word in the built-in dictionary. Items you practise are added to your vocabulary for spaced review.")
        }
    }

    private func create() async {
        isCreating = true
        defer { isCreating = false }
        do {
            let store = DictionaryStore.shared
            let entries: [DictionaryEntry]
            if onlyNew {
                entries = try await store.nextStudyItems(
                    content,
                    band: selectedBand,
                    count: count,
                    excluding: try learning.vocabularyHeadwords(for: accountID)
                )
            } else {
                entries = try await store.randomStudyItems(content, band: selectedBand, count: count)
            }
            guard !entries.isEmpty else {
                errorMessage = "There is nothing new left at this level. Choose another level."
                return
            }
            let pool = try await store.randomStudyItems(
                content,
                band: selectedBand,
                count: 40,
                excluding: Set(entries.map(\.simplified))
            )
            try learning.createDictionaryHomework(
                for: accountID,
                kind: kind,
                content: content,
                entries: entries,
                distractorPool: pool,
                dueAt: dueAt
            )
            errorMessage = nil
            onCreated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The marked answers of a finished assignment.
@MainActor
struct HomeworkResultView: View {
    @Environment(\.dismiss) private var dismiss
    let assignment: HomeworkAssignment
    let learning: LearningRepository
    let accountID: UUID
    let onChange: () -> Void

    @State private var lines: [HomeworkResultLine] = []
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Score", value: "\(Int((assignment.score * 100).rounded()))%")
                    if let completedAt = assignment.completedAt {
                        LabeledContent("Completed") {
                            Text(completedAt.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    Button {
                        practiseAgain()
                    } label: {
                        Label("Set this again", systemImage: "arrow.counterclockwise")
                    }
                    if let message {
                        Text(message)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                }
                if lines.isEmpty {
                    Text("Individual answers were not saved for this assignment.")
                        .foregroundStyle(TutorPalette.mutedInk)
                } else {
                    Section("Your answers") {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            resultRow(line)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .navigationTitle(assignment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                lines = (try? JSONDecoder().decode(
                    [HomeworkResultLine].self,
                    from: assignment.resultJSON
                )) ?? []
            }
        }
    }

    private func resultRow(_ line: HomeworkResultLine) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: line.isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(line.isCorrect ? TutorPalette.success : TutorPalette.cinnabar)
                .accessibilityLabel(line.isCorrect ? "Correct" : "Not correct")
            VStack(alignment: .leading, spacing: 5) {
                Text(line.prompt).font(TutorType.body.weight(.medium))
                Text("Your answer: \(line.yourAnswer)")
                    .font(TutorType.caption)
                if !line.isCorrect {
                    Text("Correct answer: \(line.correctAnswer)")
                        .font(TutorType.caption.weight(.semibold))
                }
                if !line.explanation.isEmpty {
                    Text(line.explanation)
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func practiseAgain() {
        do {
            try learning.createHomework(
                for: accountID,
                title: assignment.title,
                category: assignment.category,
                instructions: assignment.instructions,
                payloadJSON: assignment.payloadJSON
            )
            message = "A fresh copy is now in your assignments."
            onChange()
        } catch {
            message = error.localizedDescription
        }
    }
}
