import SwiftUI

/// Listen, say it aloud, and see which characters speech recognition heard.
/// Works with anything in the dictionary and needs no AI service.
@MainActor
struct PronunciationPracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let learner: DictionaryLearnerContext

    @StateObject private var speech = MandarinSpeechController()
    @State private var content = DictionaryContent.words
    @State private var band: PracticeBand
    @State private var target = ""
    @State private var pinyin = ""
    @State private var meaning = ""
    @State private var ownText = ""
    @State private var recent: [String] = []
    @State private var errorMessage: String?

    init(learner: DictionaryLearnerContext, learningLevel: String) {
        self.learner = learner
        _band = State(initialValue: PracticeBand.matching(learningLevel: learningLevel))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Practise", selection: $content) {
                        ForEach(DictionaryContent.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Level", selection: $band) {
                        ForEach(PracticeBand.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .tint(TutorPalette.cinnabar)

                    if !target.isEmpty {
                        phraseCard
                        recordingCard
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Say something of your own")
                            .font(TutorType.caption.weight(.semibold))
                            .foregroundStyle(TutorPalette.ink)
                        HStack {
                            TextField("Type Chinese characters", text: $ownText)
                                .font(TutorType.body)
                                .padding(12)
                                .background(TutorPalette.paper, in: RoundedRectangle(cornerRadius: 12))
                                .onSubmit { Task { await useOwnText() } }
                            Button("Use") { Task { await useOwnText() } }
                                .buttonStyle(.bordered)
                                .tint(TutorPalette.cinnabar)
                                .disabled(!ownText.contains(where: DictionaryStore.isHan))
                        }
                    }
                    .paperCard()

                    if let errorMessage {
                        Text(errorMessage)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }

                    Text("This checks which characters speech recognition understood. It cannot measure your tones or judge pronunciation precisely: compare your voice with the playback. Recognition chooses characters from context, so a word that sounds the same (他 and 她) may appear.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Say it")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task(id: "\(content.rawValue)-\(band.rawValue)") {
            await next()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speech.stopAndReset() }
        }
        .onChange(of: learner.sessions.activeAccountID) { _, activeID in
            guard activeID != learner.accountID else { return }
            speech.stopAndReset()
            dismiss()
        }
        .onDisappear { speech.stopAndReset() }
    }

    private var phraseCard: some View {
        let syllables = ToneAdvice.syllables(in: pinyin)
        return VStack(spacing: 12) {
            Text(target)
                .font(.system(size: 52, weight: .regular, design: .serif))
                .foregroundStyle(TutorPalette.ink)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
            Text(pinyin)
                .font(TutorType.title)
                .foregroundStyle(TutorPalette.cinnabar)
                .multilineTextAlignment(.center)
            if !meaning.isEmpty {
                Text(meaning)
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.mutedInk)
                    .multilineTextAlignment(.center)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 8)], spacing: 8) {
                ForEach(Array(syllables.enumerated()), id: \.offset) { _, advice in
                    HStack(spacing: 8) {
                        Text(advice.contour)
                            .font(.system(size: 24))
                            .foregroundStyle(TutorPalette.cinnabar)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(advice.syllable)
                                .font(TutorType.body.weight(.semibold))
                            Text(advice.name)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(TutorPalette.paper, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityElement(children: .combine)
                }
            }
            if let note = ToneAdvice.sandhiNote(for: syllables) {
                Text(note)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            HStack(spacing: 12) {
                Button {
                    play(rate: learner.speechRate)
                } label: {
                    Label("Listen", systemImage: "speaker.wave.2")
                }
                Button {
                    play(rate: 0.3)
                } label: {
                    Label("Slowly", systemImage: "tortoise")
                }
                Button {
                    Task { await next() }
                } label: {
                    Label("Next", systemImage: "arrow.right")
                }
            }
            .buttonStyle(.bordered)
            .tint(TutorPalette.cinnabar)
            .disabled(speech.isListening)
        }
        .frame(maxWidth: .infinity)
        .paperCard()
    }

    private var recordingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                if speech.isListening {
                    speech.stopListening()
                } else {
                    Task { await speech.startListening(localeIdentifier: VoiceInputLanguage.mandarin.localeIdentifier) }
                }
            } label: {
                Label(
                    speech.isListening ? "Stop" : "Say it",
                    systemImage: speech.isListening ? "stop.fill" : "mic.fill"
                )
                .font(TutorType.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(14)
                .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)

            if !speech.transcript.isEmpty {
                Text("Heard: \(speech.transcript)")
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.ink)
                if !speech.isListening {
                    result
                }
            }
            if let message = speech.errorMessage {
                Text(message)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.cinnabar)
            }
            if speech.needsPermissionSettings {
                OpenSettingsButton()
            }
        }
        .paperCard()
    }

    private var result: some View {
        let characters = PronunciationCheck.compare(target: target, heard: speech.transcript)
        let recognised = characters.filter(\.recognised).count
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(Array(characters.enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 2) {
                        Text(item.character)
                            .font(.system(size: 26, design: .serif))
                        Image(systemName: item.recognised ? "checkmark" : "questionmark")
                            .font(.caption)
                    }
                    .foregroundStyle(item.recognised ? TutorPalette.success : TutorPalette.cinnabar)
                    .frame(width: 56, height: 56)
                    .background(TutorPalette.paper, in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.character) \(item.recognised ? "recognised" : "not recognised")")
                }
            }
            Text(recognised == characters.count
                ? "Every character was recognised."
                : "\(recognised) of \(characters.count) characters recognised. Listen again and try once more.")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
        }
    }

    private func play(rate: Double) {
        speech.speakMandarin(target, rate: rate, voiceIdentifier: learner.voiceIdentifier)
    }

    private func next() async {
        speech.stopAndReset()
        do {
            let entry = try await DictionaryStore.shared.randomStudyItems(
                content,
                band: band,
                count: 1,
                excluding: Set(recent)
            ).first
            guard !Task.isCancelled else { return }
            guard let entry else {
                errorMessage = "There is nothing to practise at this level yet."
                return
            }
            recent = Array((recent + [entry.simplified]).suffix(30))
            target = entry.simplified
            pinyin = entry.pinyin
            meaning = entry.shortMeaning
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func useOwnText() async {
        let text = String(ownText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard text.contains(where: DictionaryStore.isHan) else { return }
        speech.stopAndReset()
        do {
            let parts = try await DictionaryStore.shared.segment(text)
            target = text
            pinyin = parts.compactMap { $0.entry?.pinyin }.joined(separator: " ")
            meaning = parts.count == 1 ? parts.first?.entry?.shortMeaning ?? "" : ""
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
