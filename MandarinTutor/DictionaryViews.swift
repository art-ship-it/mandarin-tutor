import SwiftUI

/// What every dictionary screen needs to know about the active learner.
struct DictionaryLearnerContext {
    let learning: LearningRepository
    let sessions: AccountSessionCoordinator
    let accountID: UUID
    let speechRate: Double
    let voiceIdentifier: String
}

struct DictionaryEntryRow: View {
    let entry: DictionaryEntry
    var isSaved = false

    var body: some View {
        HStack(spacing: 14) {
            Text(entry.simplified)
                .font(.system(size: entry.simplified.count > 4 ? 20 : 28, design: .serif))
                .foregroundStyle(TutorPalette.ink)
                .frame(minWidth: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.pinyin)
                    .font(TutorType.body.weight(.medium))
                    .foregroundStyle(TutorPalette.cinnabar)
                Text(entry.shortMeaning)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if isSaved {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(TutorPalette.success)
                    .accessibilityLabel("In your vocabulary")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Search and browse the whole built-in dictionary.
@MainActor
struct DictionaryBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    let learner: DictionaryLearnerContext

    @State private var content: DictionaryContent = .characters
    @State private var band: PracticeBand = .starter
    @State private var search = ""
    @State private var browsing: [DictionaryEntry] = []
    @State private var results: [DictionaryEntry] = []
    @State private var saved: Set<String> = []
    @State private var characterCount = 0
    @State private var wordCount = 0
    @State private var isSearching = false
    @State private var errorMessage: String?

    private let pageSize = 60

    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(TutorPalette.cinnabar)
                }
                if query.isEmpty {
                    browseSections
                } else if isSearching && results.isEmpty {
                    ProgressView("Searching…")
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    Section("Results") {
                        ForEach(results) { row(for: $0) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .searchable(
                text: $search,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Chinese, pinyin or English"
            )
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle("Dictionary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: String.self) { headword in
                DictionaryEntryView(learner: learner, headword: headword)
            }
            .task { await loadCounts() }
            .task(id: "\(content.rawValue)-\(band.rawValue)") { await reloadBrowsing() }
            .task(id: query) { await runSearch() }
            .onAppear(perform: refreshSaved)
            .onChange(of: learner.sessions.activeAccountID) { _, activeID in
                if activeID != learner.accountID { dismiss() }
            }
        }
    }

    @ViewBuilder
    private var browseSections: some View {
        Section {
            Picker("Show", selection: $content) {
                ForEach(DictionaryContent.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Start from", selection: $band) {
                ForEach(PracticeBand.allCases) { Text($0.title).tag($0) }
            }
            NavigationLink {
                DictionaryDrillView(learner: learner, style: .meaning, content: content, band: band)
            } label: {
                Label("Practise this level", systemImage: "shuffle")
                    .foregroundStyle(TutorPalette.cinnabar)
            }
        } footer: {
            if characterCount > 0 {
                Text("\(characterCount.formatted()) characters and \(wordCount.formatted()) words, available offline and listed from most to least common. Levels follow how often something is used; they are not HSK levels.")
            }
        }
        Section(content.title) {
            ForEach(browsing) { entry in
                row(for: entry)
                    .onAppear {
                        if entry.id == browsing.last?.id {
                            Task { await loadNextPage() }
                        }
                    }
            }
        }
    }

    private func row(for entry: DictionaryEntry) -> some View {
        NavigationLink(value: entry.simplified) {
            DictionaryEntryRow(entry: entry, isSaved: saved.contains(entry.simplified))
        }
        .listRowBackground(TutorPalette.card)
    }

    private func refreshSaved() {
        saved = (try? learner.learning.vocabularyHeadwords(for: learner.accountID)) ?? []
    }

    private func loadCounts() async {
        do {
            characterCount = try await DictionaryStore.shared.studyCount(.characters)
            wordCount = try await DictionaryStore.shared.studyCount(.words)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reloadBrowsing() async {
        do {
            browsing = try await DictionaryStore.shared.studyList(
                content,
                offset: band.positions(for: content).lowerBound,
                limit: pageSize
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadNextPage() async {
        let requestedContent = content
        let requestedBand = band
        let offset = band.positions(for: content).lowerBound + browsing.count
        do {
            let page = try await DictionaryStore.shared.studyList(
                requestedContent,
                offset: offset,
                limit: pageSize
            )
            // Ignore a page that arrives after the filters changed.
            guard requestedContent == content, requestedBand == band,
                  offset == band.positions(for: content).lowerBound + browsing.count else { return }
            browsing.append(contentsOf: page)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSearch() async {
        let requested = query
        results = []
        guard !requested.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        do {
            // Wait for typing to pause before searching.
            try await Task.sleep(for: .milliseconds(250))
            let found = try await DictionaryStore.shared.search(requested)
            guard !Task.isCancelled else { return }
            results = found
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}

/// Everything the dictionary knows about one word or character.
@MainActor
struct DictionaryEntryView: View {
    let learner: DictionaryLearnerContext
    let headword: String

    @StateObject private var speech = MandarinSpeechController()
    @State private var readings: [DictionaryEntry] = []
    @State private var characters: [DictionaryEntry] = []
    @State private var related: [DictionaryEntry] = []
    @State private var strokeCharacter = ""
    @State private var strokeData: StrokeOrderCharacter?
    @State private var isSaved = false
    @State private var isWriting = false
    @State private var errorMessage: String?
    @State private var hasLoaded = false

    private var hanCharacters: [String] {
        headword.filter(DictionaryStore.isHan).map { String($0) }
    }

    var body: some View {
        List {
            if let errorMessage {
                Text(errorMessage).foregroundStyle(TutorPalette.cinnabar)
            }
            if let speechError = speech.errorMessage {
                Text(speechError).foregroundStyle(TutorPalette.cinnabar)
            }
            headerSection
            ForEach(readings) { reading in
                Section(reading.pinyin) {
                    if let traditional = reading.traditionalIfDifferent {
                        LabeledContent("Traditional", value: traditional)
                    }
                    ForEach(Array(reading.meanings.enumerated()), id: \.offset) { index, meaning in
                        Text("\(index + 1). \(meaning)")
                            .font(TutorType.body)
                            .textSelection(.enabled)
                    }
                }
            }
            if hasLoaded && readings.isEmpty {
                Text("This is not in the built-in dictionary.")
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            if characters.count > 1 {
                Section("Characters in this word") {
                    ForEach(characters) { entry in
                        NavigationLink(value: entry.simplified) {
                            DictionaryEntryRow(entry: entry)
                        }
                    }
                }
            }
            if let strokeData {
                Section {
                    if hanCharacters.count > 1 {
                        Picker("Character", selection: $strokeCharacter) {
                            ForEach(uniqueCharacters, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    StrokeOrderGuideView(entry: strokeData)
                        .id(strokeData.character)
                }
            }
            if !related.isEmpty {
                Section("Words that use it") {
                    ForEach(related) { entry in
                        NavigationLink(value: entry.simplified) {
                            DictionaryEntryRow(entry: entry)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(TutorPalette.paper)
        .navigationTitle(headword)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task(id: strokeCharacter) { await loadStrokes() }
        .onDisappear { speech.stopAndReset() }
        .sheet(isPresented: $isWriting) {
            CharacterWritingLabView(
                learning: learner.learning,
                sessions: learner.sessions,
                accountID: learner.accountID,
                initialCharacters: String(hanCharacters.joined().prefix(4))
            )
        }
    }

    private var uniqueCharacters: [String] {
        var seen = Set<String>()
        return hanCharacters.filter { seen.insert($0).inserted }
    }

    private var headerSection: some View {
        Section {
            VStack(spacing: 14) {
                Text(headword)
                    .font(.system(size: headword.count > 4 ? 40 : 72, design: .serif))
                    .foregroundStyle(TutorPalette.ink)
                    .textSelection(.enabled)
                if let first = readings.first {
                    Text(first.pinyin)
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                HStack(spacing: 12) {
                    Button {
                        speech.speakMandarin(
                            headword,
                            rate: learner.speechRate,
                            voiceIdentifier: learner.voiceIdentifier
                        )
                    } label: {
                        Label("Listen", systemImage: "speaker.wave.2")
                    }
                    Button(action: addToVocabulary) {
                        Label(
                            isSaved ? "In vocabulary" : "Add to vocabulary",
                            systemImage: isSaved ? "checkmark" : "plus"
                        )
                    }
                    .disabled(isSaved || readings.isEmpty)
                    if !hanCharacters.isEmpty {
                        Button {
                            isWriting = true
                        } label: {
                            Label("Practise writing", systemImage: "pencil.tip")
                        }
                    }
                }
                .buttonStyle(.bordered)
                .tint(TutorPalette.cinnabar)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    private func addToVocabulary() {
        guard let entry = readings.first else { return }
        do {
            try learner.learning.studyItem(for: learner.accountID, entry: entry)
            isSaved = true
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func load() async {
        do {
            readings = try await DictionaryStore.shared.entries(for: headword)
            characters = try await DictionaryStore.shared.characterBreakdown(of: headword)
            if headword.count <= 4 {
                related = try await DictionaryStore.shared.search(headword, limit: 13)
                    .filter { $0.simplified != headword }
            }
            isSaved = try learner.learning.vocabularyItem(
                for: learner.accountID,
                simplified: headword
            ) != nil
            if strokeCharacter.isEmpty {
                strokeCharacter = hanCharacters.first ?? ""
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
    }

    private func loadStrokes() async {
        guard !strokeCharacter.isEmpty else { return }
        do {
            strokeData = try await StrokeOrderRepository.shared.characterData(for: strokeCharacter)
        } catch {
            strokeData = nil
            errorMessage = error.localizedDescription
        }
    }
}

/// Unlimited practice drawn from any part of the dictionary.
@MainActor
struct DictionaryDrillView: View {
    let learner: DictionaryLearnerContext

    @StateObject private var speech = MandarinSpeechController()
    @State private var style: PracticeStyle
    @State private var content: DictionaryContent
    @State private var band: PracticeBand
    @State private var entry: DictionaryEntry?
    @State private var question: AIHomeworkQuestion?
    @State private var selected: String?
    @State private var recent: [String] = []
    @State private var answered = 0
    @State private var correct = 0
    @State private var isSaved = false
    @State private var errorMessage: String?

    init(
        learner: DictionaryLearnerContext,
        style: PracticeStyle,
        content: DictionaryContent = .words,
        band: PracticeBand = .starter
    ) {
        self.learner = learner
        _style = State(initialValue: style)
        _content = State(initialValue: content)
        _band = State(initialValue: band)
    }

    private var settingsKey: String {
        "\(style.rawValue)-\(content.rawValue)-\(band.rawValue)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    Picker("Practice", selection: $style) {
                        ForEach(PracticeStyle.allCases) { Text($0.title).tag($0) }
                    }
                    HStack {
                        Picker("Show", selection: $content) {
                            ForEach(DictionaryContent.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("Level", selection: $band) {
                            ForEach(PracticeBand.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
                .tint(TutorPalette.cinnabar)
                .paperCard()

                Text("\(correct) of \(answered) correct this visit")
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(TutorPalette.cinnabar)
                }
                if let speechError = speech.errorMessage {
                    Text(speechError).foregroundStyle(TutorPalette.cinnabar)
                }

                if let question, let entry {
                    questionCard(question, entry: entry)
                } else if errorMessage == nil {
                    ProgressView()
                }
            }
            .padding(24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(TutorPalette.paper.ignoresSafeArea())
        .navigationTitle("Practice")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: settingsKey) { await nextQuestion() }
        .onDisappear { speech.stopAndReset() }
    }

    private func questionCard(_ question: AIHomeworkQuestion, entry: DictionaryEntry) -> some View {
        VStack(spacing: 14) {
            if style == .listening {
                Button {
                    speak(entry)
                } label: {
                    Label("Play again", systemImage: "speaker.wave.2.fill")
                        .font(TutorType.title)
                        .padding(8)
                }
                .buttonStyle(.bordered)
                .tint(TutorPalette.cinnabar)
            }
            Text(question.prompt)
                .font(TutorType.title)
                .foregroundStyle(TutorPalette.ink)
                .multilineTextAlignment(.center)

            ForEach(question.choices, id: \.self) { choice in
                Button {
                    answer(choice)
                } label: {
                    HStack {
                        Text(choice)
                            .font(style == .recall || style == .listening
                                ? .system(size: 28, design: .serif)
                                : TutorType.body)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if selected != nil, choice == question.correctAnswer {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(TutorPalette.success)
                                .accessibilityLabel("Correct answer")
                        } else if selected == choice {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(TutorPalette.cinnabar)
                                .accessibilityLabel("Your answer, not correct")
                        }
                    }
                    .foregroundStyle(TutorPalette.ink)
                    .frame(minHeight: 44)
                    .paperCard()
                }
                .buttonStyle(.plain)
                .disabled(selected != nil)
            }

            if selected != nil {
                Text(question.explanation)
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.mutedInk)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button {
                        speak(entry)
                    } label: {
                        Label("Listen", systemImage: "speaker.wave.2")
                    }
                    Button {
                        save(entry)
                    } label: {
                        Label(isSaved ? "In vocabulary" : "Add to vocabulary",
                              systemImage: isSaved ? "checkmark" : "plus")
                    }
                    .disabled(isSaved)
                    Button("Next") {
                        Task { await nextQuestion() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .buttonStyle(.bordered)
                .tint(TutorPalette.cinnabar)
            }
        }
    }

    private func speak(_ entry: DictionaryEntry) {
        speech.speakMandarin(
            entry.simplified,
            rate: learner.speechRate,
            voiceIdentifier: learner.voiceIdentifier
        )
    }

    private func nextQuestion() async {
        selected = nil
        question = nil
        do {
            let store = DictionaryStore.shared
            let picked = try await store.randomStudyItems(
                content,
                band: band,
                count: 1,
                excluding: Set(recent)
            ).first
            let pool = try await store.randomStudyItems(content, band: band, count: 12)
            guard !Task.isCancelled else { return }
            guard let picked,
                  let built = DictionaryPractice.question(for: picked, style: style, distractorPool: pool) else {
                errorMessage = "There is nothing to practise at this level yet."
                return
            }
            recent = Array((recent + [picked.simplified]).suffix(40))
            entry = picked
            question = built
            isSaved = try learner.learning.vocabularyItem(
                for: learner.accountID,
                simplified: picked.simplified
            ) != nil
            errorMessage = nil
            if style == .listening { speak(picked) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func answer(_ choice: String) {
        guard selected == nil, let question, let entry else { return }
        selected = choice
        let isCorrect = choice == question.correctAnswer
        answered += 1
        if isCorrect { correct += 1 }
        do {
            if let item = try learner.learning.vocabularyItem(
                for: learner.accountID,
                simplified: entry.simplified
            ) {
                // Saved words also move along their review schedule.
                try learner.learning.reviewVocabulary(
                    itemID: item.id,
                    accountID: learner.accountID,
                    answer: choice,
                    wasCorrect: isCorrect
                )
            } else {
                try learner.learning.recordLessonAttempt(
                    for: learner.accountID,
                    answer: choice,
                    expectedAnswer: question.correctAnswer,
                    wasCorrect: isCorrect,
                    category: style == .listening ? "listening" : "reading"
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save(_ entry: DictionaryEntry) {
        do {
            try learner.learning.studyItem(for: learner.accountID, entry: entry)
            isSaved = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
