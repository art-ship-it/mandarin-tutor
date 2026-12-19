import SwiftUI

/// Loads and saves a learner's course progress and milestone dates. Everything is stored under
/// the learner's own id, so deleting the learner deletes it.
@MainActor
struct LearnerProgress {
    let learning: LearningRepository
    var store = LearnerLocalStore()

    func course(for accountID: UUID) -> CourseState? {
        store.load(CourseState.self, "course", for: accountID)
    }

    func saveCourse(_ state: CourseState?, for accountID: UUID) throws {
        if let state {
            try store.save(state, "course", for: accountID)
        } else {
            store.set(nil, "course", for: accountID)
        }
    }

    func ledger(for accountID: UUID) -> MilestoneLedger {
        store.load(MilestoneLedger.self, "milestones", for: accountID) ?? MilestoneLedger()
    }

    func snapshot(for accountID: UUID, now: Date = Date()) -> LearningSnapshot? {
        try? learning.learningSnapshot(
            for: accountID,
            courseDays: course(for: accountID)?.completedCount ?? 0,
            now: now
        )
    }

    /// Records milestones reached since the last check and returns the new ones.
    @discardableResult
    func evaluateMilestones(for accountID: UUID, now: Date = Date()) -> [Milestone] {
        guard let snapshot = snapshot(for: accountID, now: now) else { return [] }
        var ledger = ledger(for: accountID)
        let fresh = ledger.update(with: snapshot, now: now)
        if !fresh.isEmpty {
            try? store.save(ledger, "milestones", for: accountID)
        }
        return fresh
    }
}

// MARK: - Course

struct CourseView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var learning: LearningRepository
    let accountID: UUID
    let speechRate: Double
    let voiceIdentifier: String

    @State private var course: CourseState?
    @State private var totals = (words: 0, characters: 0)
    @State private var level = PracticeBand.starter
    @State private var wordsPerDay = 10
    @State private var charactersPerDay = 2
    @State private var entries: [DictionaryEntry] = []
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var showLesson = false
    @State private var confirmReset = false

    private var progress: LearnerProgress { LearnerProgress(learning: learning) }

    var body: some View {
        NavigationStack {
            Form {
                if let course {
                    courseSections(course)
                } else {
                    setupSections
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(TutorPalette.cinnabar) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .navigationTitle("Offline course")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showLesson) {
                if let day = course?.openDay {
                    CourseLessonView(
                        day: day,
                        entries: entries,
                        speechRate: speechRate,
                        voiceIdentifier: voiceIdentifier
                    ) { results in
                        finish(results)
                    }
                }
            }
            .alert("Start the course again?", isPresented: $confirmReset) {
                Button("Reset course", role: .destructive) {
                    try? progress.saveCourse(nil, for: accountID)
                    course = nil
                    entries = []
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your vocabulary and progress stay. Words you already have are skipped, so nothing is taught twice.")
            }
            .task { await load() }
        }
    }

    // MARK: setup

    private var setupSections: some View {
        Group {
            Section {
                Text("A lesson of brand-new words and characters every day, taken in order from the 122,891-entry dictionary built into the app. It works with no internet, never repeats anything new, and is long enough for well over thirteen years.")
                    .font(TutorType.body)
            }
            Section {
                Picker("Start from", selection: $level) {
                    ForEach(PracticeBand.allCases) { band in
                        Text(band.title).tag(band)
                    }
                }
                .accessibilityIdentifier("course.level")
                Stepper("New words per day · \(wordsPerDay)", value: $wordsPerDay, in: CourseSettings.wordsPerDayRange)
                Stepper("New characters per day · \(charactersPerDay)", value: $charactersPerDay, in: CourseSettings.charactersPerDayRange)
            } header: {
                Text("Your level and pace")
            } footer: {
                Text(capacityText(startWords: level.positions(for: .words).lowerBound,
                                  startCharacters: level.positions(for: .characters).lowerBound))
            }
            Section {
                Button {
                    begin()
                } label: {
                    Label("Start the course", systemImage: "play.fill")
                }
                .accessibilityIdentifier("course.start")
            }
        }
    }

    private func capacityText(startWords: Int, startCharacters: Int) -> String {
        let wordDays = wordsPerDay > 0 ? max(0, totals.words - startWords) / wordsPerDay : 0
        let characterDays = charactersPerDay > 0 ? max(0, totals.characters - startCharacters) / charactersPerDay : 0
        let days = max(wordDays, characterDays)
        let years = Double(days) / 365
        return "At this pace there is new material for about \(days.formatted()) days (\(String(format: "%.1f", years)) years). Characters run out sooner than words; after that the course carries on with words."
    }

    // MARK: running course

    @ViewBuilder
    private func courseSections(_ course: CourseState) -> some View {
        let todayKey = CourseCalendar.dayKey(for: Date())
        Section("Today") {
            if let day = course.openDay {
                Text("Lesson \(day.number): \(day.characters.count) characters and \(day.words.count) words")
                    .font(TutorType.body)
                Button {
                    showLesson = true
                } label: {
                    Label("Continue lesson", systemImage: "play.fill")
                }
                .accessibilityIdentifier("course.continue")
            } else if course.hasCompletedDay(on: todayKey) {
                Label("Today’s lesson is done. 很好！", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(TutorPalette.success)
                Button {
                    Task { await startNext() }
                } label: {
                    Label("Learn more today", systemImage: "plus.circle")
                }
                .disabled(isWorking)
                .accessibilityIdentifier("course.more")
            } else {
                Button {
                    Task { await startNext() }
                } label: {
                    Label(isWorking ? "Preparing…" : "Start today’s lesson", systemImage: "play.fill")
                }
                .disabled(isWorking)
                .accessibilityIdentifier("course.next")
            }
        }
        Section("Progress") {
            LabeledContent("Lessons finished", value: course.completedDays.formatted())
            LabeledContent("Started at", value: PracticeBand(rawValue: course.settings.startLevel)?.title ?? "Starter")
            LabeledContent(
                "New material left",
                value: "\(course.daysOfMaterialLeft(totalWords: totals.words, totalCharacters: totals.characters).formatted()) days"
            )
        }
        Section {
            Stepper("New words per day · \(course.settings.wordsPerDay)", value: paceBinding(\.wordsPerDay), in: CourseSettings.wordsPerDayRange)
            Stepper("New characters per day · \(course.settings.charactersPerDay)", value: paceBinding(\.charactersPerDay), in: CourseSettings.charactersPerDayRange)
        } header: {
            Text("Pace")
        } footer: {
            Text("A new pace applies from the next lesson.")
        }
        Section {
            Button("Start the course again…", role: .destructive) { confirmReset = true }
        }
    }

    private func paceBinding(_ keyPath: WritableKeyPath<CourseSettings, Int>) -> Binding<Int> {
        Binding(
            get: { course?.settings[keyPath: keyPath] ?? 0 },
            set: { value in
                guard var state = course else { return }
                var settings = state.settings
                settings[keyPath: keyPath] = value
                do {
                    try state.updateSettings(settings)
                    try progress.saveCourse(state, for: accountID)
                    course = state
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        )
    }

    private func load() async {
        totals = ((try? await DictionaryStore.shared.studyCount(.words)) ?? 0,
                  (try? await DictionaryStore.shared.studyCount(.characters)) ?? 0)
        course = progress.course(for: accountID)
        await loadEntries()
    }

    private func loadEntries() async {
        guard let day = course?.openDay else {
            entries = []
            return
        }
        var found: [DictionaryEntry] = []
        for headword in day.headwords {
            if let entry = try? await DictionaryStore.shared.primaryEntry(for: headword) {
                found.append(entry)
            }
        }
        entries = found
    }

    private func begin() {
        do {
            let settings = CourseSettings(
                startLevel: level.rawValue,
                wordsPerDay: wordsPerDay,
                charactersPerDay: charactersPerDay
            )
            let state = try CourseState.start(
                settings: settings,
                wordStart: level.positions(for: .words).lowerBound,
                characterStart: level.positions(for: .characters).lowerBound
            )
            try progress.saveCourse(state, for: accountID)
            course = state
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startNext() async {
        guard var state = course else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let known = try learning.vocabularyHeadwords(for: accountID)
            _ = try await state.startNextDay(
                dayKey: CourseCalendar.dayKey(for: Date()),
                known: known,
                source: DictionaryCourseSource()
            )
            try progress.saveCourse(state, for: accountID)
            course = state
            errorMessage = nil
            await loadEntries()
            showLesson = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finish(_ results: [String: Bool]) {
        guard var state = course else { return }
        do {
            for entry in entries {
                let item = try learning.studyItem(for: accountID, entry: entry)
                if let correct = results[entry.simplified] {
                    try learning.reviewVocabulary(
                        itemID: item.id,
                        accountID: accountID,
                        answer: correct ? entry.shortMeaning : "",
                        wasCorrect: correct
                    )
                }
            }
            state.completeOpenDay(at: Date())
            try progress.saveCourse(state, for: accountID)
            course = state
            entries = []
            showLesson = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Lesson

private struct CourseLessonView: View {
    let day: CourseDay
    let entries: [DictionaryEntry]
    let speechRate: Double
    let voiceIdentifier: String
    let onFinish: ([String: Bool]) -> Void

    private enum Phase: Equatable {
        case learn
        case quiz
        case summary
    }

    @StateObject private var speech = MandarinSpeechController()
    @State private var phase = Phase.learn
    @State private var questions: [(entry: DictionaryEntry, question: AIHomeworkQuestion)] = []
    @State private var index = 0
    @State private var selected: String?
    @State private var results: [String: Bool] = [:]
    @State private var isPreparing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch phase {
                case .learn: learnContent
                case .quiz: quizContent
                case .summary: summaryContent
                }
            }
            .padding(24)
            .frame(maxWidth: 800, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(TutorPalette.paper.ignoresSafeArea())
        .navigationTitle("Lesson \(day.number)")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { speech.stopAndReset() }
    }

    private var learnContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Today’s new material")
                .font(TutorType.title)
            ForEach(entries) { entry in
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.simplified)
                            .font(.system(size: 34, design: .serif))
                        Text(entry.pinyin)
                            .font(TutorType.body)
                            .foregroundStyle(TutorPalette.cinnabar)
                        Text(entry.shortMeaning)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                    Spacer()
                    Button {
                        speech.speakMandarin(entry.simplified, rate: speechRate, voiceIdentifier: voiceIdentifier)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Hear \(entry.simplified)")
                }
                .paperCard()
            }
            Button {
                Task { await beginQuiz() }
            } label: {
                Text(isPreparing ? "Preparing…" : "Start the quiz")
                    .font(TutorType.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(isPreparing || entries.isEmpty)
            .accessibilityIdentifier("course.quiz")
        }
    }

    @ViewBuilder
    private var quizContent: some View {
        if questions.indices.contains(index) {
            let item = questions[index]
            Text("Question \(index + 1) of \(questions.count)")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
            Text(item.question.prompt)
                .font(TutorType.title)
            ForEach(item.question.choices, id: \.self) { choice in
                Button {
                    guard selected == nil else { return }
                    selected = choice
                    results[item.entry.simplified] = (choice == item.question.correctAnswer)
                } label: {
                    HStack {
                        Text(choice)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if let selected {
                            if choice == item.question.correctAnswer {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(TutorPalette.success)
                            } else if choice == selected {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(TutorPalette.cinnabar)
                            }
                        }
                    }
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.ink)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
            if selected != nil {
                Text(item.question.explanation)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
                Button(index + 1 == questions.count ? "See results" : "Next") {
                    selected = nil
                    if index + 1 == questions.count {
                        phase = .summary
                    } else {
                        index += 1
                    }
                }
                .font(TutorType.body.weight(.semibold))
                .accessibilityIdentifier("course.nextQuestion")
            }
        }
    }

    private var summaryContent: some View {
        let correct = results.values.filter { $0 }.count
        return VStack(alignment: .leading, spacing: 14) {
            Text("Lesson \(day.number) complete")
                .font(TutorType.title)
            Text("\(correct) of \(max(results.count, 1)) correct. These words are now in your vocabulary and will come back for review at the right time.")
                .font(TutorType.body)
            Button {
                onFinish(results)
            } label: {
                Text("Finish lesson")
                    .font(TutorType.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityIdentifier("course.finish")
        }
    }

    private func beginQuiz() async {
        isPreparing = true
        defer { isPreparing = false }
        let wordPool = (try? await DictionaryStore.shared.randomStudyItems(.words, band: .everything, count: 40)) ?? []
        let characterPool = (try? await DictionaryStore.shared.randomStudyItems(.characters, band: .everything, count: 40)) ?? []
        let styles: [PracticeStyle] = [.meaning, .recall, .pinyin]
        var built: [(entry: DictionaryEntry, question: AIHomeworkQuestion)] = []
        for (position, entry) in entries.enumerated() {
            let pool = entry.simplified.count == 1 ? characterPool : wordPool
            if let question = DictionaryPractice.question(
                for: entry,
                style: styles[position % styles.count],
                distractorPool: pool
            ) {
                built.append((entry, question))
            }
        }
        questions = built
        index = 0
        selected = nil
        results = [:]
        phase = built.isEmpty ? .summary : .quiz
    }
}

// MARK: - Milestones

struct MilestonesView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var learning: LearningRepository
    let accountID: UUID

    @State private var snapshot = LearningSnapshot()
    @State private var ledger = MilestoneLedger()

    private var groups: [String] {
        var seen: [String] = []
        for milestone in MilestoneCatalog.all where !seen.contains(milestone.group) { seen.append(milestone.group) }
        return seen
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("\(ledger.earnedAt.count) of \(MilestoneCatalog.all.count) milestones reached")
                        .font(TutorType.body.weight(.semibold))
                        .accessibilityIdentifier("milestones.summary")
                }
                ForEach(groups, id: \.self) { group in
                    Section(group) {
                        ForEach(MilestoneCatalog.all.filter { $0.group == group }) { milestone in
                            row(milestone)
                        }
                    }
                }
            }
            .navigationTitle("Milestones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { reload() }
        }
    }

    private func row(_ milestone: Milestone) -> some View {
        let earned = ledger.earnedAt[milestone.id]
        return HStack(spacing: 14) {
            Image(systemName: earned == nil ? "lock" : milestone.symbol)
                .frame(width: 38, height: 38)
                .foregroundStyle(earned == nil ? TutorPalette.mutedInk : TutorPalette.cinnabar)
                .background(earned == nil ? Color.gray.opacity(0.12) : TutorPalette.paleRed, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(milestone.title).font(TutorType.body.weight(.semibold))
                Text(milestone.detail).font(TutorType.caption).foregroundStyle(TutorPalette.mutedInk)
                if let earned {
                    Text("Reached \(earned.formatted(date: .abbreviated, time: .omitted))")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.success)
                } else {
                    ProgressView(value: Double(milestone.progress(in: snapshot)), total: Double(milestone.target))
                        .tint(TutorPalette.cinnabar)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func reload() {
        let progress = LearnerProgress(learning: learning)
        progress.evaluateMilestones(for: accountID)
        snapshot = progress.snapshot(for: accountID) ?? LearningSnapshot()
        ledger = progress.ledger(for: accountID)
    }
}
