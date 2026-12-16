import Charts
import SwiftUI

@MainActor
struct VocabularyLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var learning: LearningRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    let accountID: UUID
    let speechRate: Double
    let voiceIdentifier: String

    @StateObject private var speech = MandarinSpeechController()
    @State private var vocabulary: [VocabularyItem] = []
    @State private var reviewItems: [VocabularyItem] = []
    @State private var worksheetURL: URL?
    @State private var editingItem: VocabularyItem?
    @State private var selectedStatus = "all"
    @State private var search = ""
    @State private var isAddingWord = false
    @State private var isReviewing = false
    @State private var isBrowsingDictionary = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                }
                if let speechError = speech.errorMessage {
                    Section {
                        Text(speechError)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                }

                Section {
                    Picker("Learning status", selection: $selectedStatus) {
                        Text("All").tag("all")
                        ForEach(VocabularyStatus.allCases) { status in
                            Text(status.title).tag(status.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if let worksheetURL {
                    Section {
                        ShareLink(item: worksheetURL) {
                            Label("Share, save, or print worksheet", systemImage: "square.and.arrow.up")
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                    }
                }

                Section {
                    if vocabulary.isEmpty {
                        ContentUnavailableView(
                            "No matching vocabulary",
                            systemImage: "character.book.closed",
                            description: Text("Add a word you want to remember, or change the search and status filters.")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(vocabulary, id: \.id) { item in
                            vocabularyRow(item)
                                .swipeActions {
                                    Button("Delete", role: .destructive) {
                                        delete(item)
                                    }
                                }
                        }
                    }
                } header: {
                    Text("\(vocabulary.count) words")
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .searchable(text: $search, prompt: "Search Chinese, pinyin, meaning, topic")
            .navigationTitle("Vocabulary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        isBrowsingDictionary = true
                    } label: {
                        Image(systemName: "character.magnify")
                    }
                    .accessibilityLabel("Browse the dictionary")
                    Button {
                        isAddingWord = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add vocabulary")
                    Button {
                        prepareReview()
                    } label: {
                        Image(systemName: "rectangle.stack.badge.play")
                    }
                    .disabled(reviewItems.isEmpty)
                    .accessibilityLabel("Practice due vocabulary")
                    Button(action: createWorksheet) {
                        Image(systemName: "doc.richtext")
                    }
                    .disabled(vocabulary.isEmpty)
                    .accessibilityLabel("Create a vocabulary revision worksheet")
                }
            }
            .sheet(isPresented: $isAddingWord) {
                AddVocabularySheet(learning: learning, accountID: accountID) {
                    refresh()
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $isBrowsingDictionary, onDismiss: refresh) {
                DictionaryBrowserView(learner: DictionaryLearnerContext(
                    learning: learning,
                    sessions: sessions,
                    accountID: accountID,
                    speechRate: speechRate,
                    voiceIdentifier: voiceIdentifier
                ))
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $isReviewing) {
                VocabularyReviewView(items: reviewItems, learning: learning, accountID: accountID) {
                    refresh()
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $editingItem) { item in
                AddVocabularySheet(
                    learning: learning,
                    accountID: accountID,
                    item: item
                ) {
                    refresh()
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .task {
                refresh()
            }
            .onChange(of: selectedStatus) { _, _ in
                worksheetURL = nil
                refresh()
            }
            .onChange(of: search) { _, _ in
                worksheetURL = nil
                refresh()
            }
            .onChange(of: learning.changeID) { _, _ in
                worksheetURL = nil
                refresh()
            }
            .onChange(of: sessions.activeAccountID) { _, activeID in
                if activeID != accountID { dismiss() }
            }
            .onDisappear {
                speech.stopAndReset()
            }
        }
    }

    private func vocabularyRow(_ item: VocabularyItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.simplified)
                    .font(.system(size: 27, design: .serif))
                    .foregroundStyle(TutorPalette.ink)
                if !item.traditional.isEmpty {
                    Text(item.traditional)
                        .font(.system(size: 21, design: .serif))
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                Text(item.pinyin)
                    .font(TutorType.body.weight(.medium))
                    .foregroundStyle(TutorPalette.cinnabar)
                Spacer()
                Button {
                    speech.speakMandarin(item.simplified, rate: speechRate, voiceIdentifier: voiceIdentifier)
                } label: {
                    Image(systemName: "speaker.wave.2")
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play pronunciation for \(item.simplified)")
                Button {
                    editingItem = item
                } label: {
                    Image(systemName: "pencil")
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit \(item.simplified)")
                Menu {
                    Button("Mark as known", systemImage: "checkmark.circle") {
                        setStatus(for: item, to: .mastered)
                    }
                    Button("Needs revision", systemImage: "arrow.counterclockwise") {
                        setStatus(for: item, to: .difficult)
                    }
                } label: {
                    Label(
                        item.status.capitalized,
                        systemImage: item.status == VocabularyStatus.mastered.rawValue
                            ? "checkmark.circle.fill"
                            : "circle.dashed"
                    )
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
                }
                .accessibilityLabel("Set learning status for \(item.simplified)")
            }
            Text(item.meaning)
                .font(TutorType.body)
                .foregroundStyle(TutorPalette.ink)
            let metadata = [item.partOfSpeech, item.topic].filter { !$0.isEmpty }.joined(separator: " · ")
            if !metadata.isEmpty {
                Text(metadata)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            if !item.exampleSentence.isEmpty {
                Text("\(item.exampleSentence) · \(item.exampleTranslation)")
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            Text("Review \(item.nextReviewAt, style: .relative)")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
        }
        .padding(.vertical, 7)
        .listRowBackground(TutorPalette.card)
    }

    private func refresh() {
        do {
            let status = selectedStatus == "all" ? nil : VocabularyStatus(rawValue: selectedStatus)
            vocabulary = try learning.vocabulary(for: accountID, status: status, search: search)
            reviewItems = try learning.dueVocabulary(for: accountID)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func prepareReview() {
        do {
            reviewItems = try learning.dueVocabulary(for: accountID)
            isReviewing = !reviewItems.isEmpty
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ item: VocabularyItem) {
        do {
            try learning.deleteVocabulary(itemID: item.id, accountID: accountID)
            worksheetURL = nil
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func setStatus(for item: VocabularyItem, to status: VocabularyStatus) {
        do {
            try learning.setVocabularyStatus(itemID: item.id, accountID: accountID, status: status)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createWorksheet() {
        do {
            let entries = vocabulary.map {
                VocabularyWorksheetEntry(
                    simplified: $0.simplified,
                    traditional: $0.traditional.isEmpty ? nil : $0.traditional,
                    pinyin: $0.pinyin,
                    meaning: $0.meaning,
                    topic: [$0.partOfSpeech, $0.topic].filter { !$0.isEmpty }.joined(separator: " · ")
                )
            }
            let data = try VocabularyWorksheetPDFRenderer.makePDF(entries: entries)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("MandarinTutor-Vocabulary-\(UUID().uuidString).pdf")
            try data.write(to: url, options: .atomic)
            worksheetURL = url
            errorMessage = nil
        } catch {
            errorMessage = "Could not create the vocabulary worksheet: \(error.localizedDescription)"
        }
    }
}

private extension VocabularyStatus {
    var title: String {
        switch self {
        case .new: return "New"
        case .learning: return "Learning"
        case .difficult: return "Difficult"
        case .mastered: return "Mastered"
        }
    }
}

private struct AddVocabularySheet: View {
    @Environment(\.dismiss) private var dismiss
    let learning: LearningRepository
    let accountID: UUID
    let onSave: () -> Void

    @State private var simplified = ""
    @State private var traditional = ""
    @State private var pinyin = ""
    @State private var meaning = ""
    @State private var partOfSpeech = ""
    @State private var topic = ""
    @State private var example = ""
    @State private var translation = ""
    @State private var notes = ""
    @State private var errorMessage: String?
    @State private var lookup = ""
    @State private var matches: [DictionaryEntry] = []

    init(
        learning: LearningRepository,
        accountID: UUID,
        item: VocabularyItem? = nil,
        onSave: @escaping () -> Void
    ) {
        self.learning = learning
        self.accountID = accountID
        self.item = item
        self.onSave = onSave
        _simplified = State(initialValue: item?.simplified ?? "")
        _traditional = State(initialValue: item?.traditional ?? "")
        _pinyin = State(initialValue: item?.pinyin ?? "")
        _meaning = State(initialValue: item?.meaning ?? "")
        _partOfSpeech = State(initialValue: item?.partOfSpeech ?? "")
        _topic = State(initialValue: item?.topic ?? "")
        _example = State(initialValue: item?.exampleSentence ?? "")
        _translation = State(initialValue: item?.exampleTranslation ?? "")
        _notes = State(initialValue: item?.notes ?? "")
    }

    private let item: VocabularyItem?

    var body: some View {
        NavigationStack {
            Form {
                if item == nil {
                    Section {
                        TextField("Search Chinese, pinyin or English", text: $lookup)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        ForEach(matches) { entry in
                            Button {
                                fill(from: entry)
                            } label: {
                                DictionaryEntryRow(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("Find in dictionary")
                    } footer: {
                        Text("Choosing a result fills in the fields below. You can change them before saving.")
                    }
                }
                Section("Word") {
                    TextField("Chinese characters", text: $simplified)
                    TextField("Traditional characters (optional)", text: $traditional)
                    TextField("Pinyin with tone marks", text: $pinyin)
                        .textInputAutocapitalization(.never)
                    TextField("English meaning", text: $meaning)
                    TextField("Part of speech (optional)", text: $partOfSpeech)
                    TextField("Topic (optional)", text: $topic)
                }
                Section("Example (optional)") {
                    TextField("Chinese sentence", text: $example)
                    TextField("Translation", text: $translation)
                }
                Section("Personal note (optional)") {
                    TextField("Usage, grammar, or memory cue", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(TutorPalette.cinnabar)
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .task(id: lookup) { await search() }
            .navigationTitle(item == nil ? "Add vocabulary" : "Edit vocabulary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(item == nil ? "Save" : "Save changes", action: save)
                        .disabled(simplified.isEmpty || pinyin.isEmpty || meaning.isEmpty)
                }
            }
        }
    }

    private func fill(from entry: DictionaryEntry) {
        simplified = entry.simplified
        traditional = entry.traditionalIfDifferent ?? ""
        pinyin = entry.pinyin
        meaning = entry.shortMeaning
        lookup = ""
        matches = []
        errorMessage = nil
    }

    private func search() async {
        let query = lookup.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            matches = []
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let found = try await DictionaryStore.shared.search(query, limit: 6)
            guard !Task.isCancelled else { return }
            matches = found
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        do {
            if let item {
                try learning.updateVocabulary(
                    itemID: item.id,
                    accountID: accountID,
                    simplified: simplified,
                    pinyin: pinyin,
                    meaning: meaning,
                    traditional: traditional,
                    partOfSpeech: partOfSpeech,
                    topic: topic,
                    exampleSentence: example,
                    exampleTranslation: translation,
                    notes: notes
                )
            } else {
                try learning.addVocabulary(
                    for: accountID,
                    simplified: simplified,
                    pinyin: pinyin,
                    meaning: meaning,
                    traditional: traditional,
                    partOfSpeech: partOfSpeech,
                    topic: topic,
                    exampleSentence: example,
                    exampleTranslation: translation,
                    notes: notes
                )
            }
            onSave()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct VocabularyReviewView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [VocabularyItem]
    let learning: LearningRepository
    let accountID: UUID
    let onComplete: () -> Void

    @State private var index = 0
    @State private var isRevealed = false
    @State private var completedCount = 0
    @State private var errorMessage: String?

    private var isComplete: Bool { index >= items.count }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                if isComplete {
                    ContentUnavailableView(
                        "Review complete",
                        systemImage: "checkmark.seal",
                        description: Text("\(completedCount) words reviewed. Your next review dates have been updated.")
                    )
                } else {
                    Text("WORD \(index + 1) OF \(items.count)")
                        .font(TutorType.caption)
                        .tracking(1.3)
                        .foregroundStyle(TutorPalette.cinnabar)
                    VStack(spacing: 12) {
                        Text(items[index].simplified)
                            .font(.system(size: 58, weight: .regular, design: .serif))
                            .foregroundStyle(TutorPalette.ink)
                        if !items[index].traditional.isEmpty {
                            Text(items[index].traditional)
                                .font(TutorType.body)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                        Text(items[index].pinyin)
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.cinnabar)
                        if isRevealed {
                            Text(items[index].meaning)
                                .font(TutorType.body)
                                .foregroundStyle(TutorPalette.ink)
                        } else {
                            Text("Recall the meaning before revealing it.")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                    .paperCard()

                    if isRevealed {
                        HStack(spacing: 12) {
                            gradeButton("Need more practice", correct: false)
                            gradeButton("I knew it", correct: true)
                        }
                    } else {
                        Button("Reveal meaning") { isRevealed = true }
                            .font(TutorType.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Spaced review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        onComplete()
                        dismiss()
                    }
                }
            }
        }
    }

    private func gradeButton(_ title: String, correct: Bool) -> some View {
        Button(title) {
            do {
                try learning.reviewVocabulary(
                    itemID: items[index].id,
                    accountID: accountID,
                    answer: correct ? items[index].meaning : "",
                    wasCorrect: correct
                )
                if correct { completedCount += 1 }
                index += 1
                isRevealed = false
                errorMessage = nil
                if isComplete { onComplete() }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .font(TutorType.caption.weight(.semibold))
        .foregroundStyle(correct ? .white : TutorPalette.ink)
        .frame(maxWidth: .infinity)
        .padding(13)
        .background(correct ? TutorPalette.cinnabar : TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
    }
}

@MainActor
struct HomeworkListView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var learning: LearningRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    @ObservedObject var accounts: AccountRepository
    let accountID: UUID

    @State private var assignments: [HomeworkAssignment] = []
    @State private var dueItems: [VocabularyItem] = []
    @State private var activeAssignment: HomeworkAssignment?
    @State private var hasAPIKey = false
    @State private var isGeneratingAIHomework = false
    @State private var selectedHomeworkFocus = AIHomeworkFocus.adaptive
    @State private var hasHomeworkDeadline = true
    @State private var homeworkDeadline = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var errorMessage: String?

    private let keyStore = OpenRouterKeyStore()
    private let gateway = AIGateway()
    @StateObject private var monitor = AIPauseMonitor()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let paused = monitor.failure {
                        AIPauseNotice(
                            failure: paused,
                            onCheckAgain: { monitor.checkAgain(accountID: accountID, model: currentModel) },
                            onOpenSettings: nil
                        )
                        Text("Homework from your dictionary and due words below does not need AI. Open AI settings from a tutor chat to change the model or key.")
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                    Text("Create a short review from words that are due for this learner. Assignments and results stay in this profile.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    Picker("Exercise focus", selection: $selectedHomeworkFocus) {
                        ForEach(AIHomeworkFocus.allCases) { focus in
                            Text(focus.title).tag(focus)
                        }
                    }
                    .pickerStyle(.menu)
                    Toggle("Set a homework deadline", isOn: $hasHomeworkDeadline)
                    if hasHomeworkDeadline {
                        DatePicker(
                            "Due date and time",
                            selection: $homeworkDeadline,
                            in: Date()...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        Text("Due reminders follow this learner’s notification settings.")
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                    Button {
                        Task { await generateAIHomework() }
                    } label: {
                        Label(
                            isGeneratingAIHomework ? "Generating tailored questions…" : "Generate AI homework",
                            systemImage: isGeneratingAIHomework ? "hourglass" : "sparkles"
                        )
                    }
                    .disabled(isGeneratingAIHomework || !hasAPIKey)
                    Text(hasAPIKey
                         ? "Uses this learner’s chosen OpenRouter model. Provider usage may incur a charge."
                         : "Add an OpenRouter key in this learner’s settings to generate assignments. Offline review is always available.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    Button {
                        createReviewAssignment()
                    } label: {
                        Label("Prepare due-word homework · \(min(dueItems.count, 10)) words", systemImage: "sparkles")
                    }
                    .disabled(dueItems.isEmpty)
                    Button {
                        createReviewAssignment(asDictation: true)
                    } label: {
                        Label("Prepare spoken dictation · \(min(dueItems.count, 10)) words", systemImage: "speaker.wave.2")
                    }
                    .disabled(dueItems.isEmpty)
                } header: {
                    Text("Personalised review")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(TutorPalette.cinnabar)
                    }
                }

                DictionaryHomeworkSection(
                    learning: learning,
                    accountID: accountID,
                    learningLevel: accounts.accounts.first(where: { $0.id == accountID })?.learningLevel ?? "Beginner",
                    dueAt: hasHomeworkDeadline ? homeworkDeadline : nil
                ) {
                    refresh()
                }

                Section("Assignments") {
                    if assignments.isEmpty {
                        ContentUnavailableView(
                            "No homework yet",
                            systemImage: "checklist",
                            description: Text("Create one from the dictionary above, or from words due for review.")
                        )
                        .listRowBackground(Color.clear)
                    }
                    ForEach(assignments, id: \.id) { assignment in
                        Button {
                            activeAssignment = assignment
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(assignment.title)
                                        .font(TutorType.body.weight(.medium))
                                        .foregroundStyle(TutorPalette.ink)
                                    Text(assignment.status == "completed"
                                         ? "Completed · \(Int(assignment.score * 100))%"
                                         : assignment.instructions)
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                        .lineLimit(2)
                                    if assignment.status != "completed", let dueAt = assignment.dueAt {
                                        Text("Due \(dueAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(TutorType.caption)
                                            .foregroundStyle(TutorPalette.mutedInk)
                                    }
                                }
                                Spacer()
                                Image(systemName: assignment.status == "completed" ? "checkmark.circle" : "arrow.right")
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                        }
                        .accessibilityIdentifier("homework-assignment")
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                delete(assignment)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .watchesAIAvailability(monitor, accounts: accounts, accountID: accountID)
            .navigationTitle("Homework")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $activeAssignment) { assignment in
                if assignment.status == "completed" {
                    HomeworkResultView(assignment: assignment, learning: learning, accountID: accountID) {
                        refresh()
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                } else if assignment.category == "dictation" {
                    if let account = accounts.accounts.first(where: { $0.id == accountID }) {
                        DictationHomeworkView(
                            assignment: assignment,
                            learning: learning,
                            accountID: accountID,
                            speechRate: account.speechRate,
                            voiceIdentifier: account.mandarinVoiceIdentifier
                        ) {
                            refresh()
                        }
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                    } else {
                        ContentUnavailableView(
                            "Profile unavailable",
                            systemImage: "person.crop.circle.badge.questionmark",
                            description: Text("This assignment cannot be opened without its profile.")
                        )
                    }
                } else if assignment.category == "ai-quiz" || assignment.category == "quiz" {
                    AIQuizHomeworkView(assignment: assignment, learning: learning, sessions: sessions, accountID: accountID) {
                        refresh()
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                } else {
                    VocabularyHomeworkView(assignment: assignment, learning: learning, accountID: accountID) {
                        refresh()
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
            }
            .task {
                refresh()
                refreshKeyStatus()
            }
            .onChange(of: learning.changeID) { _, _ in refresh() }
            .onChange(of: sessions.activeAccountID) { _, activeID in
                if activeID != accountID { dismiss() }
            }
        }
    }

    private func refresh() {
        do {
            assignments = try learning.homework(for: accountID)
            dueItems = try learning.dueVocabulary(for: accountID)
            errorMessage = nil
            guard let account = accounts.accounts.first(where: { $0.id == accountID }) else { return }
            let enabled = account.remindersEnabled
            let hour = Int(account.reminderHour)
            let minute = Int(account.reminderMinute)
            let currentAssignments = assignments
            Task {
                do {
                    let result = try await StudyReminderScheduler.shared.synchronize(
                        accountID: accountID,
                        enabled: enabled,
                        hour: hour,
                        minute: minute,
                        assignments: currentAssignments
                    )
                    if result.homeworkSkipped > 0 {
                        errorMessage = "Some homework reminders could not be scheduled because iPadOS reached its notification limit."
                    }
                } catch {
                    errorMessage = "Could not update local reminders: \(error.localizedDescription)"
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshKeyStatus() {
        do {
            hasAPIKey = try keyStore.load(for: accountID) != nil
        } catch {
            hasAPIKey = false
            errorMessage = error.localizedDescription
        }
    }

    private var currentModel: String {
        accounts.accounts.first(where: { $0.id == accountID })?.aiModel ?? ""
    }

    private func generateAIHomework() async {
        guard let account = accounts.accounts.first(where: { $0.id == accountID }) else {
            errorMessage = AccountError.accountNotFound.localizedDescription
            return
        }
        guard sessions.activeAccountID == accountID else {
            errorMessage = "Unlock this profile before generating homework."
            return
        }
        isGeneratingAIHomework = true
        defer { isGeneratingAIHomework = false }

        do {
            guard let apiKey = try keyStore.load(for: accountID), !apiKey.isEmpty else {
                hasAPIKey = false
                throw TutorServiceError.missingAPIKey
            }
            let tutorContext = try learning.tutorContext(for: accountID)
            let dueWords = try learning.dueVocabulary(for: accountID)
                .prefix(8)
                .map { item in
                    let traditional = item.traditional.isEmpty ? "" : " / \(item.traditional)"
                    let topic = item.topic.isEmpty ? "" : " [\(item.topic)]"
                    return String("\(item.simplified)\(traditional) (\(item.pinyin)): \(item.meaning)\(topic)".prefix(200))
                }
                .joined(separator: "\n")
            let prompt = """
            Create a useful Mandarin homework assignment for this learner. Target level: \(account.learningLevel). Explanation language: \(account.preferredLanguage). Teaching mode: \(account.teachingMode).

            Learner progress summary:
            \(tutorContext)

            Exercise focus:
            \(selectedHomeworkFocus.instructions)

            Vocabulary currently due for review:
            \(dueWords.isEmpty ? "No vocabulary is due; focus on the learner's level and recorded weak areas." : dueWords)

            Return only a valid JSON object with this exact shape:
            {"title":"short title","instructions":"clear learner-facing directions","questions":[{"prompt":"question","choices":["choice A","choice B","choice C"],"correctAnswer":"choice A","explanation":"brief teaching explanation"}]}

            Include 3 to 5 multiple-choice questions and give the assignment a title that reflects the requested focus. Use accurate Mandarin, keep each question focused on one skill, and make correctAnswer exactly match one choice. Do not include markdown fences or any text outside the JSON.
            """
            let response = try await gateway.reply(
                accountID: accountID,
                apiKey: apiKey,
                request: AIReplyRequest(
                    conversation: [ChatTurn(role: "user", content: prompt)],
                    model: account.aiModel,
                    temperature: min(account.aiTemperature, 0.4),
                    maxTokens: min(Int(account.aiMaxTokens), 1_600),
                    tutorContext: "Generate an offline-checkable Mandarin assignment using the learner summary and due vocabulary in the prompt. Return only the requested JSON."
                )
            )
            guard sessions.activeAccountID == accountID else { return }
            let homework = try AIHomeworkParser.parse(response)
            let payload = try JSONEncoder().encode(homework.questions)
            _ = try learning.createHomework(
                for: accountID,
                title: homework.title,
                category: "ai-quiz",
                instructions: homework.instructions,
                dueAt: hasHomeworkDeadline ? homeworkDeadline : nil,
                payloadJSON: payload
            )
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete(_ assignment: HomeworkAssignment) {
        do {
            try learning.deleteHomework(assignmentID: assignment.id, accountID: accountID)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createReviewAssignment(asDictation: Bool = false) {
        do {
            let selectedItems = Array(dueItems.prefix(10))
            let payload = try JSONEncoder().encode(selectedItems.map {
                HomeworkVocabularyWord(
                    id: $0.id,
                    simplified: $0.simplified,
                    traditional: $0.traditional.isEmpty ? nil : $0.traditional,
                    pinyin: $0.pinyin,
                    meaning: $0.meaning
                )
            })
            _ = try learning.createHomework(
                for: accountID,
                title: "\(asDictation ? "Mandarin dictation" : "Vocabulary review") · \(selectedItems.count) words",
                category: asDictation ? "dictation" : "vocabulary",
                instructions: asDictation
                    ? "Listen to each Mandarin word and write the Chinese characters."
                    : "Recall each English meaning before submitting your answer.",
                dueAt: hasHomeworkDeadline ? homeworkDeadline : nil,
                payloadJSON: payload
            )
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private enum AIHomeworkFocus: String, CaseIterable, Identifiable, Hashable {
    case adaptive
    case vocabulary
    case translation
    case grammar
    case sentenceBuilding
    case characterRecognition
    case readingComprehension

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adaptive: return "Adaptive mixed practice"
        case .vocabulary: return "Vocabulary"
        case .translation: return "Translation"
        case .grammar: return "Grammar"
        case .sentenceBuilding: return "Sentence building"
        case .characterRecognition: return "Character recognition"
        case .readingComprehension: return "Reading comprehension"
        }
    }

    var instructions: String {
        switch self {
        case .adaptive:
            return "Choose question types that address this learner's recent mistakes and due vocabulary."
        case .vocabulary:
            return "Test the meaning, pinyin, or appropriate use of this learner's due Mandarin vocabulary."
        case .translation:
            return "Ask the learner to translate short, level-appropriate Mandarin or English phrases. Include context when a phrase has more than one valid translation."
        case .grammar:
            return "Test one practical grammar pattern per question, using clear examples and plausible but distinct alternatives."
        case .sentenceBuilding:
            return "Ask the learner to arrange words or phrases into a natural Mandarin sentence. Put the available parts in the prompt and complete sentence orders in the choices."
        case .characterRecognition:
            return "Test recognition of simplified Chinese characters, pinyin, and meanings at the learner's level. Use visually distinct, valid alternatives."
        case .readingComprehension:
            return "Include a very short (2-3 sentence) level-appropriate Mandarin passage in a question prompt and test understanding of information stated in that passage."
        }
    }
}

@MainActor
private struct AIQuizHomeworkView: View {
    @Environment(\.dismiss) private var dismiss
    let assignment: HomeworkAssignment
    let learning: LearningRepository
    let sessions: AccountSessionCoordinator
    let accountID: UUID
    let onComplete: () -> Void

    @State private var questions: [AIHomeworkQuestion] = []
    @State private var questionIndex = 0
    @State private var selectedChoice: String?
    @State private var isAnswered = false
    @State private var correctCount = 0
    @State private var isFinished = false
    @State private var errorMessage: String?
    @State private var worksheetURL: URL?
    @State private var resultLines: [HomeworkResultLine] = []

    private var question: AIHomeworkQuestion? {
        questions.indices.contains(questionIndex) ? questions[questionIndex] : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let worksheetURL {
                        ShareLink(item: worksheetURL) {
                            Label("Share or print homework worksheet", systemImage: "square.and.arrow.up")
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    if isFinished {
                        ContentUnavailableView(
                            "Assignment complete",
                            systemImage: "checkmark.seal",
                            description: Text("You scored \(correctCount) out of \(questions.count). Your answers are saved to this profile.")
                        )
                    } else if let question {
                        Text("QUESTION \(questionIndex + 1) OF \(questions.count)")
                            .font(TutorType.caption)
                            .tracking(1.2)
                            .foregroundStyle(TutorPalette.cinnabar)
                        Text(question.prompt)
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.ink)
                        ForEach(question.choices, id: \.self) { choice in
                            Button {
                                guard !isAnswered else { return }
                                selectedChoice = choice
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selectedChoice == choice ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(selectedChoice == choice ? TutorPalette.cinnabar : TutorPalette.rule)
                                    Text(choice)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.ink)
                                    Spacer()
                                }
                                .padding(13)
                                .background(
                                    selectedChoice == choice ? TutorPalette.paleRed : TutorPalette.card,
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isAnswered)
                            .accessibilityIdentifier("homework-choice")
                        }
                        if isAnswered, let selectedChoice {
                            let wasCorrect = selectedChoice == question.correctAnswer
                            Label(
                                wasCorrect ? "Correct" : "Review this answer",
                                systemImage: wasCorrect ? "checkmark.circle.fill" : "arrow.counterclockwise.circle"
                            )
                            .font(TutorType.body.weight(.semibold))
                            .foregroundStyle(TutorPalette.cinnabar)
                            Text(wasCorrect
                                 ? question.explanation
                                 : "Correct answer: \(question.correctAnswer). \(question.explanation)")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                        Button(isAnswered
                            ? (questionIndex == questions.count - 1 ? "Finish assignment" : "Next question")
                            : "Check answer") {
                                advance()
                            }
                            .disabled(!isAnswered && selectedChoice == nil)
                            .font(TutorType.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(14)
                            .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        ContentUnavailableView(
                            "Assignment unavailable",
                            systemImage: "exclamationmark.triangle",
                            description: Text("The saved questions could not be opened.")
                        )
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle(assignment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(action: createWorksheet) {
                        Image(systemName: "doc.richtext")
                    }
                    .disabled(questions.isEmpty)
                    .accessibilityLabel("Create a homework worksheet")
                }
            }
            .task {
                decodeAssignment()
            }
            .onChange(of: sessions.activeAccountID) { _, activeID in
                if activeID != accountID { dismiss() }
            }
        }
    }

    private func decodeAssignment() {
        do {
            let decoded = try JSONDecoder().decode([AIHomeworkQuestion].self, from: assignment.payloadJSON)
            guard (3...30).contains(decoded.count),
                  decoded.allSatisfy({ question in
                      question.choices.contains(question.correctAnswer)
                          && !question.prompt.isEmpty
                          && !question.explanation.isEmpty
                  }) else {
                errorMessage = AIHomeworkError.invalidResponse.localizedDescription
                return
            }
            questions = decoded
            errorMessage = nil
        } catch {
            errorMessage = "The saved assignment could not be opened: \(error.localizedDescription)"
        }
    }

    private func createWorksheet() {
        do {
            let data = try HomeworkWorksheetPDFRenderer.makePDF(
                title: assignment.title,
                instructions: assignment.instructions,
                questions: questions
            )
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("MandarinTutor-Homework-\(UUID().uuidString).pdf")
            try data.write(to: url, options: .atomic)
            worksheetURL = url
            errorMessage = nil
        } catch {
            errorMessage = "Could not create the homework worksheet: \(error.localizedDescription)"
        }
    }

    private func advance() {
        guard let question else { return }
        guard isAnswered else {
            guard let selectedChoice else { return }
            do {
                let wasCorrect = selectedChoice == question.correctAnswer
                try record(selectedChoice, for: question, wasCorrect: wasCorrect)
                if wasCorrect { correctCount += 1 }
                resultLines.append(HomeworkResultLine(
                    prompt: question.prompt,
                    yourAnswer: selectedChoice,
                    correctAnswer: question.correctAnswer,
                    explanation: question.explanation,
                    isCorrect: wasCorrect
                ))
                isAnswered = true
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        guard questionIndex == questions.count - 1 else {
            questionIndex += 1
            selectedChoice = nil
            isAnswered = false
            errorMessage = nil
            return
        }

        do {
            try learning.completeHomework(
                assignmentID: assignment.id,
                accountID: accountID,
                score: Double(correctCount) / Double(questions.count),
                answerSummary: "\(correctCount)/\(questions.count) questions correct"
            )
            try learning.saveHomeworkResult(resultLines, assignmentID: assignment.id, accountID: accountID)
            isFinished = true
            errorMessage = nil
            onComplete()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension AIQuizHomeworkView {
    /// Answers about a saved word also move along its review schedule.
    func record(_ answer: String, for question: AIHomeworkQuestion, wasCorrect: Bool) throws {
        if let itemID = question.vocabularyItemID {
            do {
                try learning.reviewVocabulary(
                    itemID: itemID,
                    accountID: accountID,
                    answer: answer,
                    wasCorrect: wasCorrect
                )
                return
            } catch LearningError.vocabularyNotFound {
                // The word was deleted; still record the homework answer.
            }
        }
        try learning.recordLessonAttempt(
            for: accountID,
            answer: answer,
            expectedAnswer: question.correctAnswer,
            wasCorrect: wasCorrect,
            category: "homework"
        )
    }
}

private struct VocabularyHomeworkView: View {
    @Environment(\.dismiss) private var dismiss
    let assignment: HomeworkAssignment
    let learning: LearningRepository
    let accountID: UUID
    let onComplete: () -> Void

    @State private var words: [HomeworkVocabularyWord] = []
    @State private var answers: [HomeworkVocabularyAnswer] = []
    @State private var index = 0
    @State private var answer = ""
    @State private var correctCount = 0
    @State private var errorMessage: String?
    @State private var isFinished = false
    @State private var checkedCorrect: Bool?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                if isFinished {
                    ContentUnavailableView(
                        "Assignment complete",
                        systemImage: "checkmark.seal",
                        description: Text("You scored \(correctCount) out of \(words.count). Your vocabulary schedule has been updated.")
                    )
                } else if words.isEmpty {
                    ContentUnavailableView(
                        "Assignment unavailable",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage ?? "The assignment did not contain a readable exercise.")
                    )
                } else {
                    Text("WORD \(index + 1) OF \(words.count)")
                        .font(TutorType.caption)
                        .tracking(1.2)
                        .foregroundStyle(TutorPalette.cinnabar)
                    VStack(spacing: 10) {
                        Text(words[index].simplified)
                            .font(.system(size: 58, design: .serif))
                            .foregroundStyle(TutorPalette.ink)
                        if let traditional = words[index].traditional {
                            Text(traditional)
                                .font(TutorType.body)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                        Text(words[index].pinyin)
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .paperCard()
                    TextField("Write the English meaning", text: $answer)
                        .font(TutorType.body)
                        .padding(14)
                        .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
                        .disabled(checkedCorrect != nil)
                        .onSubmit {
                            if checkedCorrect == nil { submitAnswer() }
                        }
                    if let checkedCorrect {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(
                                checkedCorrect ? "Correct" : "Not quite",
                                systemImage: checkedCorrect ? "checkmark.circle.fill" : "xmark.circle.fill"
                            )
                            .font(TutorType.body.weight(.semibold))
                            .foregroundStyle(checkedCorrect ? TutorPalette.success : TutorPalette.cinnabar)
                            Text(words[index].meaning)
                                .font(TutorType.body)
                                .foregroundStyle(TutorPalette.ink)
                            if !checkedCorrect {
                                Button("My answer means the same, count it") {
                                    self.checkedCorrect = true
                                }
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.cinnabar)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    Button(checkedCorrect == nil ? "Check answer" : index == words.count - 1 ? "Finish assignment" : "Next word") {
                        submitAnswer()
                    }
                    .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .font(TutorType.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle(assignment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                decodeAssignment()
            }
        }
    }

    private func decodeAssignment() {
        do {
            words = try JSONDecoder().decode([HomeworkVocabularyWord].self, from: assignment.payloadJSON)
            guard !words.isEmpty else { errorMessage = "This assignment has no vocabulary items."; return }
            errorMessage = nil
        } catch {
            errorMessage = "The saved assignment could not be opened: \(error.localizedDescription)"
        }
    }

    private func submitAnswer() {
        guard words.indices.contains(index) else { return }
        let word = words[index]
        guard let isCorrect = checkedCorrect else {
            guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            checkedCorrect = AnswerMatcher.matchesMeaning(answer, word.meaning)
            return
        }

        let updatedAnswers = answers + [
            HomeworkVocabularyAnswer(itemID: word.id, answer: answer, isCorrect: isCorrect)
        ]
        if index == words.count - 1 {
            do {
                try learning.completeVocabularyHomework(
                    assignmentID: assignment.id,
                    accountID: accountID,
                    answers: updatedAnswers
                )
                try learning.saveHomeworkResult(
                    zip(words, updatedAnswers).map { word, given in
                        HomeworkResultLine(
                            prompt: "\(word.simplified) (\(word.pinyin))",
                            yourAnswer: given.answer,
                            correctAnswer: word.meaning,
                            explanation: "",
                            isCorrect: given.isCorrect
                        )
                    },
                    assignmentID: assignment.id,
                    accountID: accountID
                )
                answers = updatedAnswers
                correctCount = updatedAnswers.filter(\.isCorrect).count
                isFinished = true
                answer = ""
                onComplete()
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        answers = updatedAnswers
        answer = ""
        checkedCorrect = nil
        index += 1
        errorMessage = nil
    }
}

private struct DictationHomeworkView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speech = MandarinSpeechController()

    let assignment: HomeworkAssignment
    let learning: LearningRepository
    let accountID: UUID
    let speechRate: Double
    let voiceIdentifier: String
    let onComplete: () -> Void

    @State private var words: [HomeworkVocabularyWord] = []
    @State private var answers: [DictationAnswer] = []
    @State private var index = 0
    @State private var answer = ""
    @State private var checkedCorrect: Bool?
    @State private var errorMessage: String?
    @State private var correctCount = 0
    @State private var isFinished = false
    @State private var worksheetURL: URL?
    @State private var worksheetError: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                if isFinished {
                    ContentUnavailableView(
                        "Dictation complete",
                        systemImage: "checkmark.seal",
                        description: Text("You wrote \(correctCount) of \(words.count) words correctly. The results are saved to this profile.")
                    )
                } else if words.isEmpty {
                    ContentUnavailableView(
                        "Dictation unavailable",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage ?? "The assignment did not contain a readable exercise.")
                    )
                } else {
                    Text("WORD \(index + 1) OF \(words.count)")
                        .font(TutorType.caption)
                        .tracking(1.2)
                        .foregroundStyle(TutorPalette.cinnabar)

                    VStack(spacing: 14) {
                        Image(systemName: speech.isSpeaking ? "waveform" : "speaker.wave.2")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(TutorPalette.cinnabar)
                            .symbolEffect(.variableColor.iterative, isActive: speech.isSpeaking)
                        Text(checkedCorrect == nil ? "Listen, then write the characters" : "Your answer")
                            .font(TutorType.body)
                            .foregroundStyle(TutorPalette.mutedInk)
                        if let checkedCorrect {
                            Text(answer.isEmpty ? "—" : answer)
                                .font(.system(size: 36, design: .serif))
                                .foregroundStyle(TutorPalette.ink)
                            if checkedCorrect {
                                Label("Correct", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(TutorPalette.success)
                            } else {
                                VStack(spacing: 6) {
                                    Text("Correct characters: \(words[index].simplified)")
                                        .font(.system(size: 30, design: .serif))
                                        .foregroundStyle(TutorPalette.cinnabar)
                                    if let traditional = words[index].traditional {
                                        Text("Traditional: \(traditional)")
                                            .font(TutorType.caption)
                                            .foregroundStyle(TutorPalette.mutedInk)
                                    }
                                    Text("\(words[index].pinyin) · \(words[index].meaning)")
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                    Text("Review the characters shown above and try them again in a later session.")
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                        .multilineTextAlignment(.center)
                                }
                            }
                        } else {
                            Button {
                                speech.speakMandarin(
                                    words[index].simplified,
                                    rate: speechRate,
                                    voiceIdentifier: voiceIdentifier
                                )
                            } label: {
                                Label("Play dictation", systemImage: "play.circle.fill")
                                    .font(TutorType.body.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(TutorPalette.cinnabar)
                            .accessibilityHint("Plays the Mandarin word without showing its written answer.")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 230)
                    .paperCard()

                    if checkedCorrect == nil {
                        TextField("Write Chinese characters", text: $answer)
                            .font(TutorType.body)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    if let speechError = speech.errorMessage {
                        Text(speechError)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }

                    Button(checkedCorrect == nil ? "Check answer" : index == words.count - 1 ? "Finish dictation" : "Next word") {
                        advanceOrCheck()
                    }
                    .disabled(checkedCorrect == nil && answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .font(TutorType.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                }

                Spacer(minLength: 0)
            }
            .padding(24)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle(assignment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isFinished ? "Done" : "Close") { dismiss() }
                }
                if !words.isEmpty, let worksheetURL {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: worksheetURL) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share dictation worksheet")
                    }
                } else if !words.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            createWorksheet()
                        } label: {
                            Image(systemName: "doc.text")
                        }
                        .accessibilityLabel("Create dictation worksheet")
                    }
                }
            }
            .alert("Worksheet unavailable", isPresented: Binding(
                get: { worksheetError != nil },
                set: { if !$0 { worksheetError = nil } }
            )) {
                Button("OK", role: .cancel) { worksheetError = nil }
            } message: {
                Text(worksheetError ?? "")
            }
            .task {
                decodeAssignment()
            }
            .onDisappear {
                speech.stopAndReset()
            }
        }
    }

    private func decodeAssignment() {
        do {
            words = try JSONDecoder().decode([HomeworkVocabularyWord].self, from: assignment.payloadJSON)
            guard !words.isEmpty else { errorMessage = "This assignment has no vocabulary items."; return }
            errorMessage = nil
        } catch {
            errorMessage = "The saved assignment could not be opened: \(error.localizedDescription)"
        }
    }

    private func createWorksheet() {
        do {
            let data = try DictationWorksheetPDFRenderer.makePDF(title: assignment.title, words: words)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("mandarin-dictation-\(UUID().uuidString).pdf")
            try data.write(to: url, options: .atomic)
            worksheetURL = url
        } catch {
            worksheetError = error.localizedDescription
        }
    }

    private func advanceOrCheck() {
        guard words.indices.contains(index) else { return }
        if checkedCorrect == nil {
            let normalizedAnswer = answer.filter { !$0.isWhitespace }
            checkedCorrect = normalizedAnswer == words[index].simplified
                || normalizedAnswer == words[index].traditional
            speech.stopSpeaking()
            return
        }

        let currentAnswer = DictationAnswer(itemID: words[index].id, answer: answer)
        let updatedAnswers = answers + [currentAnswer]
        if index == words.count - 1 {
            do {
                correctCount = try learning.completeDictationHomework(
                    assignmentID: assignment.id,
                    accountID: accountID,
                    answers: updatedAnswers
                )
                try learning.saveHomeworkResult(
                    zip(words, updatedAnswers).map { word, given in
                        let written = given.answer.filter { !$0.isWhitespace }
                        return HomeworkResultLine(
                            prompt: "\(word.pinyin) · \(word.meaning)",
                            yourAnswer: given.answer,
                            correctAnswer: word.simplified,
                            explanation: "",
                            isCorrect: written == word.simplified || written == word.traditional
                        )
                    },
                    assignmentID: assignment.id,
                    accountID: accountID
                )
                answers = updatedAnswers
                isFinished = true
                onComplete()
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        if checkedCorrect == true { correctCount += 1 }
        answers = updatedAnswers
        index += 1
        answer = ""
        checkedCorrect = nil
        errorMessage = nil
    }
}

struct LearningProgressView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var learning: LearningRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    let accountID: UUID

    @State private var statistics: LearningStatistics?
    @State private var activity: [DailyActivity] = []
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    if let statistics {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                            metric("Vocabulary", value: "\(statistics.vocabularyCount)", detail: "personal words")
                            metric("Mastered", value: "\(statistics.masteredCount)", detail: "four successful reviews")
                            metric("Due today", value: "\(statistics.dueCount)", detail: "scheduled for review")
                            metric("Learning streak", value: "\(statistics.learningStreak)", detail: "consecutive active days")
                            metric(
                                "Homework",
                                value: "\(statistics.homeworkCompleted)/\(statistics.homeworkTotal)",
                                detail: "assignments completed"
                            )
                            metric(
                                "Character writing",
                                value: "\(statistics.writingPracticeCount)",
                                detail: "saved practice drawings"
                            )
                            metric(
                                "Recent accuracy",
                                value: statistics.recentAccuracy.map { "\(Int($0 * 100))%" } ?? "—",
                                detail: statistics.recentAccuracy == nil ? "no attempts recorded" : "last 20 attempts"
                            )
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            Text("Practice activity")
                                .font(TutorType.title)
                                .foregroundStyle(TutorPalette.ink)
                            if activity.allSatisfy({ $0.activityCount == 0 }) {
                                Text("Your activity chart will fill with real attempts as you study.")
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                            }
                            Chart(activity) { day in
                                BarMark(
                                    x: .value("Day", day.date, unit: .day),
                                    y: .value("Recorded activities", day.activityCount)
                                )
                                .foregroundStyle(TutorPalette.cinnabar.gradient)
                                .cornerRadius(4)
                            }
                            .chartYAxis {
                                AxisMarks(position: .leading)
                            }
                            .frame(height: 190)
                        }
                        .paperCard()
                    } else if errorMessage == nil {
                        ProgressView("Loading learning history…")
                            .tint(TutorPalette.cinnabar)
                    }
                }
                .frame(maxWidth: 850, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Your progress")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                refresh()
            }
            .onChange(of: learning.changeID) { _, _ in refresh() }
            .onChange(of: sessions.activeAccountID) { _, activeID in
                if activeID != accountID { dismiss() }
            }
        }
    }

    private func metric(_ title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(0.7)
                .foregroundStyle(TutorPalette.cinnabar)
            Text(value)
                .font(TutorType.title)
                .foregroundStyle(TutorPalette.ink)
            Text(detail)
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
        }
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .paperCard()
    }

    private func refresh() {
        do {
            statistics = try learning.statistics(for: accountID)
            activity = try learning.activity(for: accountID, days: 7)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
