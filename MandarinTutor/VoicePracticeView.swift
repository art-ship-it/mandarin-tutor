import AVFoundation
import Combine
import Network
import Speech
import SwiftUI
import UIKit

enum VoiceInputLanguage: String, CaseIterable, Identifiable {
    case mandarin
    case english

    var id: String { rawValue }
    var title: String { self == .mandarin ? "Mandarin" : "English" }
    var localeIdentifier: String { self == .mandarin ? "zh-CN" : "en-GB" }
}

enum VoicePermission: Equatable, Sendable {
    case granted
    case speechDenied
    case microphoneDenied

    var message: String? {
        switch self {
        case .granted: return nil
        case .speechDenied: return "Allow Speech Recognition in Settings to use voice practice."
        case .microphoneDenied: return "Allow microphone access in Settings to use voice practice."
        }
    }

    /// Asks for both permissions the first time and reports what was decided.
    static func requestFromSystem() async -> VoicePermission {
        var speechStatus = SFSpeechRecognizer.authorizationStatus()
        if speechStatus == .notDetermined {
            speechStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard speechStatus == .authorized else { return .speechDenied }

        if AVAudioApplication.shared.recordPermission == .undetermined {
            let granted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
            }
            return granted ? .granted : .microphoneDenied
        }
        return AVAudioApplication.shared.recordPermission == .granted ? .granted : .microphoneDenied
    }
}

@MainActor
struct VoicePracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var accounts: AccountRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    @ObservedObject var learning: LearningRepository
    let accountID: UUID
    let existingSessionID: UUID?
    let onConversationUpdated: () -> Void

    @StateObject private var speech = MandarinSpeechController()
    @State private var conversationID: UUID?
    @State private var turns: [ChatTurn] = []
    @State private var inputLanguage = VoiceInputLanguage.mandarin
    @State private var speechRate = 0.42
    @State private var mandarinVoiceIdentifier = ""
    @State private var isSending = false
    @State private var pendingRequestID: UUID?
    @State private var isShowingSettings = false
    @State private var errorMessage: String?
    @State private var conversationTitle = "Voice practice"
    @State private var newlyRemembered: [String] = []
    @AppStorage private var readsEnglish: Bool
    @AppStorage private var keepsSpeechOnDevice: Bool
    @AppStorage private var handsFree: Bool

    private let keyStore = OpenRouterKeyStore()
    private let gateway = AIGateway()
    @StateObject private var monitor = AIPauseMonitor()
    private let maximumMessageLength = 1_000

    init(
        accountID: UUID,
        accounts: AccountRepository,
        sessions: AccountSessionCoordinator,
        learning: LearningRepository,
        existingSessionID: UUID?,
        onConversationUpdated: @escaping () -> Void
    ) {
        self.accountID = accountID
        self.accounts = accounts
        self.sessions = sessions
        self.learning = learning
        self.existingSessionID = existingSessionID
        self.onConversationUpdated = onConversationUpdated
        _conversationID = State(initialValue: existingSessionID)
        let prefix = LearnerLocalStore.prefix(for: accountID)
        _readsEnglish = AppStorage(wrappedValue: false, prefix + "voice.readsEnglish")
        _keepsSpeechOnDevice = AppStorage(wrappedValue: false, prefix + "voice.onDeviceOnly")
        _handsFree = AppStorage(wrappedValue: false, prefix + "voice.handsFree")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 12) {
                        ListeningIndicator(isListening: speech.isListening)
                            .frame(height: 76)
                        Text(statusTitle)
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.ink)
                        Text(statusDetail)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .paperCard()

                    HStack(spacing: 10) {
                        ForEach(VoiceInputLanguage.allCases) { language in
                            Button {
                                inputLanguage = language
                            } label: {
                                Text(language.title)
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(inputLanguage == language ? .white : TutorPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(
                                        inputLanguage == language ? TutorPalette.cinnabar : TutorPalette.card,
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Your transcription")
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.ink)
                            Spacer()
                            if !speech.transcript.isEmpty {
                                Button("Clear") { speech.transcript = "" }
                                    .disabled(speech.isListening)
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                        }
                        TextField("Speak, then review or edit the words here…", text: $speech.transcript, axis: .vertical)
                            .font(TutorType.body)
                            .lineLimit(3...12)
                            .disabled(speech.isListening)
                            .accessibilityIdentifier("voice.transcript")
                            .padding(12)
                            .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
                        HStack(spacing: 12) {
                            Button {
                                if speech.isListening {
                                    speech.stopListening()
                                } else {
                                    beginListening()
                                }
                            } label: {
                                Label(
                                    speech.isListening ? "Stop" : "Speak now",
                                    systemImage: speech.isListening ? "stop.fill" : "mic.fill"
                                )
                                .font(TutorType.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(13)
                                .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSending || speech.isSpeaking)
                            .accessibilityIdentifier("voice.speakNow")

                            Button(action: sendTranscript) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(TutorPalette.ink)
                                    .frame(width: 48, height: 48)
                                    .background(TutorPalette.paleRed, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSending || speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityLabel("Send transcription to tutor")
                        }
                        if speech.isSpeaking {
                            Button {
                                speech.stopSpeaking()
                            } label: {
                                Label("Stop speaking", systemImage: "speaker.slash")
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                            .buttonStyle(.plain)
                        }
                        if let paused = monitor.failure {
                            AIPauseNotice(
                                failure: paused,
                                onCheckAgain: { monitor.checkAgain(accountID: accountID, model: currentModel) },
                                onOpenSettings: { isShowingSettings = true }
                            )
                        }
                        if let message = speech.errorMessage ?? errorMessage {
                            Text(message)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                        if speech.needsPermissionSettings {
                            OpenSettingsButton()
                        }
                        if !isSending, conversationID != nil, ChatHistory.awaitsReply(turns) {
                            Button(action: retry) {
                                Label("Ask for the reply again", systemImage: "arrow.clockwise")
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(newlyRemembered, id: \.self) { note in
                            Label("Remembered: \(note)", systemImage: "bookmark.fill")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.success)
                        }
                    }
                    .paperCard()

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Mandarin playback")
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.ink)
                            Spacer()
                            Text(speechRate < 0.4 ? "Slower" : "Natural")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                        Slider(value: $speechRate, in: 0.35...0.5, step: 0.01)
                            .tint(TutorPalette.cinnabar)
                            .accessibilityLabel("Mandarin speaking speed")
                        Toggle("Also read English explanations", isOn: $readsEnglish)
                            .font(TutorType.caption)
                            .tint(TutorPalette.cinnabar)
                        Toggle("Hands-free conversation", isOn: $handsFree)
                            .font(TutorType.caption)
                            .tint(TutorPalette.cinnabar)
                            .accessibilityIdentifier("voice.handsFree")
                        Text("Hands-free sends each spoken line after a pause, reads the reply aloud, then listens again.")
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                        Toggle("Keep speech on this iPad", isOn: $keepsSpeechOnDevice)
                            .font(TutorType.caption)
                            .tint(TutorPalette.cinnabar)
                            .accessibilityIdentifier("voice.onDeviceOnly")
                    }
                    .paperCard()

                    Text("Speech recognition uses Apple’s Speech framework. When the iPad is online, your recording is sent to Apple for much more accurate Mandarin recognition. Turn on “Keep speech on this iPad” to keep it on the device, which also works offline but makes more mistakes. The words you speak are never sent to the tutor until you send them. Transcription can help with words and sentence content, but it does not measure tones or diagnose precise pronunciation.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)

                    if isSending {
                        HStack(spacing: 10) {
                            ProgressView().tint(TutorPalette.cinnabar)
                            Text("Your tutor is thinking…")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                            Spacer()
                            Button("Cancel", action: cancelRequest)
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                    }

                    if !turns.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Conversation")
                                .font(TutorType.title)
                                .foregroundStyle(TutorPalette.ink)
                            ForEach(turns.indices, id: \.self) { index in
                                voiceMessage(turns[index])
                            }
                        }
                        .paperCard()
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle(conversationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "key.horizontal")
                    }
                    .accessibilityLabel("AI settings")
                }
            }
            .watchesAIAvailability(monitor, accounts: accounts, accountID: accountID)
            .sheet(isPresented: $isShowingSettings) {
                AISettingsView(accounts: accounts, learning: learning, accountID: accountID)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .task {
            loadVoicePreferences()
            loadConversation()
        }
        .onChange(of: isShowingSettings) { wasShowing, isShowing in
            if wasShowing && !isShowing { loadVoicePreferences() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { speech.stopAndReset() }
        }
        .onChange(of: sessions.activeAccountID) { _, activeID in
            guard activeID != accountID else { return }
            speech.stopAndReset()
            turns.removeAll()
            conversationID = nil
            pendingRequestID = nil
            isSending = false
            newlyRemembered = []
            dismiss()
        }
        .onChange(of: speech.utteranceCount) { _, _ in
            // Hands-free: a pause after speaking sends the line.
            guard handsFree, !isSending, speech.isListening else { return }
            sendTranscript()
        }
        .onChange(of: speech.isSpeaking) { _, speaking in
            // Hands-free: once the tutor has finished talking, listen again.
            guard !speaking, handsFree, !isSending, !speech.isListening, scenePhase == .active else { return }
            beginListening()
        }
        .onDisappear {
            cancelRequest()
            speech.stopAndReset()
        }
    }

    private var statusTitle: String {
        if speech.isListening { return "I’m listening" }
        if speech.isSpeaking { return "Listen and repeat" }
        if isSending { return "A moment, please" }
        return "Let’s speak Mandarin"
    }

    private var statusDetail: String {
        if speech.isListening { return "Speak naturally and pause between sentences. Your words appear below; tap Stop when you are done." }
        if speech.isSpeaking { return "The tutor’s reply is being read aloud." }
        return "Choose an input language, tap Speak now, and send what you said to your tutor."
    }

    @ViewBuilder
    private func voiceMessage(_ turn: ChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(turn.role == "user" ? "YOU" : "TUTOR")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1)
                    .foregroundStyle(TutorPalette.cinnabar)
                Spacer()
                if turn.role == "assistant" {
                    Button {
                        play(turn.content)
                    } label: {
                        Image(systemName: "speaker.wave.2")
                            .foregroundStyle(TutorPalette.cinnabar)
                            .frame(width: 44, height: 28)
                    }
                    .buttonStyle(.plain)
                    .disabled(speech.isListening)
                    .accessibilityLabel("Read this reply aloud")
                }
            }
            Text(turn.role == "user" ? AttributedString(turn.content) : TutorMarkdown.attributed(turn.content))
                .font(TutorType.body)
                .foregroundStyle(TutorPalette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(TutorPalette.paper, in: RoundedRectangle(cornerRadius: 12))
    }

    private func loadConversation() {
        guard let conversationID else { return }
        do {
            guard let session = try accounts.sessions(for: accountID).first(where: { $0.id == conversationID }),
                  session.mode == "voice" else {
                throw AccountError.sessionNotFound
            }
            conversationTitle = session.title
            turns = try accounts.messages(in: conversationID, for: accountID)
                .map { ChatTurn(role: $0.role, content: $0.content) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadVoicePreferences() {
        guard let account = accounts.accounts.first(where: { $0.id == accountID }) else { return }
        inputLanguage = VoiceInputLanguage(rawValue: account.voiceInputLanguage) ?? .mandarin
        speechRate = account.speechRate
        mandarinVoiceIdentifier = account.mandarinVoiceIdentifier
    }

    private func play(_ text: String) {
        speech.speakMandarin(
            text,
            rate: speechRate,
            voiceIdentifier: mandarinVoiceIdentifier,
            includeEnglish: readsEnglish
        )
    }

    private var currentModel: String {
        accounts.accounts.first(where: { $0.id == accountID })?.aiModel ?? ""
    }

    /// Words that help the recogniser: the tutor's last reply and the learner's due vocabulary.
    private func recognitionHints() -> [String] {
        guard inputLanguage == .mandarin else { return [] }
        let due = ((try? learning.dueVocabulary(for: accountID)) ?? []).prefix(60).map(\.simplified)
        return SpeechContext.contextualStrings(
            lastTutorReply: turns.last(where: { $0.role == "assistant" })?.content,
            vocabulary: Array(due)
        )
    }

    private func beginListening() {
        let language = inputLanguage
        let hints = recognitionHints()
        let onDeviceOnly = keepsSpeechOnDevice
        let silence: TimeInterval = handsFree ? 2.4 : 1.8
        Task {
            await speech.startListening(
                localeIdentifier: language.localeIdentifier,
                continuous: true,
                onDeviceOnly: onDeviceOnly,
                contextualStrings: hints,
                silenceSeconds: silence
            )
        }
    }

    private func sendTranscript() {
        let text = speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= maximumMessageLength else {
            errorMessage = "Keep each spoken message under \(maximumMessageLength) characters."
            return
        }
        // A late recognition result must not refill the box after sending.
        speech.cancelListening()
        guard let request = preparedRequest() else { return }
        do {
            let sessionID: UUID
            if let conversationID {
                sessionID = conversationID
            } else {
                let title = String(text.prefix(42))
                let session = try accounts.createSession(for: accountID, title: title, mode: "voice")
                sessionID = session.id
                conversationID = session.id
                conversationTitle = title
            }

            _ = try accounts.createMessage(in: sessionID, for: accountID, role: "user", content: text)
            sessions.recordVoiceTranscript(text, scope: request.scope)
            turns.append(ChatTurn(role: "user", content: text))
            speech.transcript = ""
            onConversationUpdated()
            requestTutorReply(for: request, sessionID: sessionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func retry() {
        guard !isSending, ChatHistory.awaitsReply(turns), let conversationID,
              let request = preparedRequest() else { return }
        requestTutorReply(for: request, sessionID: conversationID)
    }

    private struct PreparedRequest {
        let scope: AccountSessionScope
        let apiKey: String
        let model: String
        let temperature: Double
        let maxTokens: Int
        let tutorContext: String
    }

    private func preparedRequest() -> PreparedRequest? {
        guard let scope = sessions.activeScope, scope.accountID == accountID else {
            errorMessage = "Unlock this profile before starting voice practice."
            return nil
        }
        guard let account = accounts.accounts.first(where: { $0.id == accountID }) else {
            errorMessage = AccountError.accountNotFound.localizedDescription
            return nil
        }
        do {
            guard let apiKey = try keyStore.load(for: accountID), !apiKey.isEmpty else {
                errorMessage = TutorServiceError.missingAPIKey.localizedDescription
                isShowingSettings = true
                return nil
            }
            if let paused = gateway.activePause(accountID: accountID, model: account.aiModel, apiKey: apiKey) {
                errorMessage = "Message not sent: \(paused.kind == .insufficientCredits ? "the AI tutor is paused because credits ran out" : "the AI tutor is paused"). Your text is kept; see the notice above."
                monitor.refresh(accountID: accountID, model: account.aiModel)
                return nil
            }
            errorMessage = nil
            return PreparedRequest(
                scope: scope,
                apiKey: apiKey,
                model: account.aiModel,
                temperature: account.aiTemperature,
                maxTokens: Int(account.aiMaxTokens),
                tutorContext: try learning.tutorContext(for: accountID)
            )
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// The recent conversation, with the latest words marked as spoken practice.
    static func voicePrompt(from turns: [ChatTurn]) -> [ChatTurn] {
        var prompt = ChatHistory.prompt(from: turns, limit: 20)
        if let last = prompt.last, last.role == "user" {
            prompt[prompt.count - 1] = ChatTurn(
                role: "user",
                content: "Voice practice: respond in short, natural Mandarin using Chinese characters. Give a brief English correction only when useful. The learner said: \(last.content)"
            )
        }
        return prompt
    }

    private func requestTutorReply(for request: PreparedRequest, sessionID: UUID) {
        let prompt = Self.voicePrompt(from: turns)
        let scope = request.scope
        let requestID = UUID()
        pendingRequestID = requestID
        isSending = true
        let task = Task { @MainActor in
            do {
                let response = try await gateway.reply(
                    accountID: accountID,
                    apiKey: request.apiKey,
                    request: AIReplyRequest(
                        conversation: prompt,
                        model: request.model,
                        temperature: request.temperature,
                        maxTokens: request.maxTokens,
                        tutorContext: request.tutorContext
                    )
                )
                guard !Task.isCancelled, sessions.activeScope == scope else { return }
                let reply = TutorReply.parse(response)
                _ = try accounts.createMessage(in: sessionID, for: accountID, role: "assistant", content: reply.text)
                turns.append(ChatTurn(role: "assistant", content: reply.text))
                sessions.cacheResponse(reply.text, for: requestID.uuidString, scope: scope)
                for memory in reply.memories {
                    let saved = try learning.addMemory(
                        for: accountID,
                        kind: memory.kind,
                        content: memory.content,
                        source: "tutor"
                    )
                    if saved != nil { newlyRemembered.append(memory.content) }
                }
                // Do not talk over the learner if they have started speaking.
                if !speech.isListening { play(reply.text) }
                onConversationUpdated()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, sessions.activeScope == scope else { return }
                errorMessage = error.localizedDescription
            }

            guard sessions.activeScope == scope else { return }
            isSending = false
            pendingRequestID = nil
            sessions.finishRequest(requestID, scope: scope)
        }
        sessions.registerPendingRequest(requestID, task: task, scope: scope)
    }

    private func cancelRequest() {
        guard let pendingRequestID, let scope = sessions.activeScope else { return }
        sessions.cancelRequest(pendingRequestID, scope: scope)
        self.pendingRequestID = nil
        isSending = false
    }
}

struct OpenSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        }
        .font(TutorType.caption.weight(.semibold))
        .foregroundStyle(TutorPalette.cinnabar)
    }
}

private struct ListeningIndicator: View {
    let isListening: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(0..<17, id: \.self) { index in
                Capsule()
                    .fill(isListening ? TutorPalette.cinnabar : TutorPalette.rule)
                    .frame(width: 4, height: height(for: index))
                    .animation(
                        isListening
                            ? .easeInOut(duration: 0.35 + Double(index % 5) * 0.1).repeatForever(autoreverses: true)
                            : .easeOut(duration: 0.2),
                        value: isListening
                    )
            }
        }
        .accessibilityLabel(isListening ? "Listening animation" : "Voice practice indicator")
    }

    private func height(for index: Int) -> CGFloat {
        guard isListening else { return 7 }
        return CGFloat(12 + ((index * 7) % 35))
    }
}

@MainActor
final class MandarinSpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var transcript = ""
    @Published private(set) var isListening = false
    @Published private(set) var isSpeaking = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var needsPermissionSettings = false
    /// Counts lines finished by a pause, so hands-free mode can send them.
    @Published private(set) var utteranceCount = 0

    private let requestPermission: @Sendable () async -> VoicePermission
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var hasInputTap = false
    private var holdsAudioSession = false
    private var startAttempt: UUID?
    private var queuedUtterances: Set<ObjectIdentifier> = []
    private let requestRelay = SpeechRequestRelay()
    private var accumulator = TranscriptAccumulator()
    private var restartPolicy = RecognitionRestartPolicy()
    private var wantsListening = false
    private var continuousListening = false
    private var segmentID: UUID?
    private var segmentStart = Date()
    private var heardInSegment = false
    private var usingOnDevice = false
    private var keepsSpeechOnDevice = false
    private var hintStrings: [String] = []
    private var silenceInterval: TimeInterval = 1.8
    private var silenceTask: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?

    override convenience init() {
        self.init(requestPermission: { await VoicePermission.requestFromSystem() })
    }

    init(requestPermission: @escaping @Sendable () async -> VoicePermission) {
        self.requestPermission = requestPermission
        super.init()
        synthesizer.delegate = self
    }

    /// Starts recognition. By default it hears one phrase and stops, replacing `transcript`.
    /// With `continuous` it keeps going through pauses and restarts itself between segments,
    /// adding to what is already in `transcript`, until stopped.
    func startListening(
        localeIdentifier: String,
        continuous: Bool = false,
        onDeviceOnly: Bool = false,
        contextualStrings: [String] = [],
        silenceSeconds: TimeInterval = 1.8
    ) async {
        stopSpeaking()
        cancelRecognition()
        errorMessage = nil
        needsPermissionSettings = false

        let attempt = UUID()
        startAttempt = attempt
        let permission = await requestPermission()
        let online = permission.message == nil && !onDeviceOnly ? await NetworkReachability.isOnline() : false
        // The screen may have closed or the learner changed while iPadOS asked.
        guard startAttempt == attempt else { return }
        startAttempt = nil
        if let message = permission.message {
            errorMessage = message
            needsPermissionSettings = true
            return
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) else {
            errorMessage = "Speech recognition is not available for this language on this device."
            return
        }
        // Apple's online recogniser is much more accurate for Mandarin, so it is used whenever
        // the iPad is online unless the learner asked to keep speech on the device.
        let onDevice = onDeviceOnly || !online
        if onDevice && !recognizer.supportsOnDeviceRecognition {
            errorMessage = onDeviceOnly
                ? "This language cannot be recognised on the iPad itself. Turn off “Keep speech on this iPad” to use Apple’s online service."
                : "Speech recognition needs an internet connection for this language. Connect and try again."
            return
        }
        guard recognizer.isAvailable else {
            errorMessage = "Apple’s speech recognition service is currently unavailable. Try again when online."
            return
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            // Measurement mode switches off the gain control that quiet speech needs.
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
            try audioSession.setActive(true)
            holdsAudioSession = true

            audioEngine.reset()
            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                deactivateAudioSession()
                errorMessage = "The microphone is not available."
                return
            }
            Self.installTap(on: inputNode, format: format, relay: requestRelay)
            hasInputTap = true
            audioEngine.prepare()
            try audioEngine.start()

            speechRecognizer = recognizer
            usingOnDevice = onDevice
            keepsSpeechOnDevice = onDeviceOnly
            hintStrings = Array(contextualStrings.prefix(100))
            silenceInterval = max(0.8, silenceSeconds)
            continuousListening = continuous
            if !continuous { transcript = "" }
            accumulator = TranscriptAccumulator(committed: continuous ? transcript : "")
            restartPolicy.reset()
            wantsListening = true
            isListening = true
            beginSegment()
        } catch {
            cancelRecognition()
            deactivateAudioSession()
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
        }
    }

    /// Starts one recognition request. The microphone keeps running between segments.
    private func beginSegment() {
        guard wantsListening, let recognizer = speechRecognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = usingOnDevice
        if !hintStrings.isEmpty { request.contextualStrings = hintStrings }
        requestRelay.set(request)
        recognitionRequest = request

        let id = UUID()
        segmentID = id
        segmentStart = Date()
        heardInSegment = false
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard result != nil || error != nil else { return }
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let failure = error.map { $0 as NSError }
            Task { @MainActor [weak self] in
                self?.handle(text: text, isFinal: isFinal, failure: failure, segment: id)
            }
        }
        scheduleSegmentLimit(for: id)
    }

    private func handle(text: String?, isFinal: Bool, failure: NSError?, segment: UUID) {
        guard segmentID == segment else { return }
        if let text, !text.isEmpty {
            heardInSegment = true
            accumulator.updateLive(text)
            transcript = accumulator.text
            if wantsListening && continuousListening { scheduleSilenceBreak(for: segment) }
        }
        guard isFinal || failure != nil else { return }

        silenceTask?.cancel()
        limitTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        segmentID = nil
        accumulator.commitLive(newLine: isFinal && wantsListening && continuousListening)
        transcript = accumulator.text

        guard wantsListening else {
            if let failure, accumulator.isEmpty { report(failure) }
            return
        }
        guard continuousListening else {
            // A single phrase: done, and only a real failure is reported.
            endSession(message: failure != nil && !isFinal ? failureMessage(failure) : nil)
            return
        }
        let duration = Date().timeIntervalSince(segmentStart)
        switch restartPolicy.segmentEnded(heardWords: heardInSegment, duration: duration, failed: failure != nil) {
        case .restart:
            if usingOnDevice, failure != nil, !heardInSegment, !keepsSpeechOnDevice {
                // On-device recognition keeps failing; fall back to Apple's service.
                usingOnDevice = false
            }
            beginSegment()
        case .stopQuietly:
            endSession(message: nil)
        case .stopWithFailure:
            endSession(message: failureMessage(failure))
        }
    }

    /// A pause ends the line: what was said is kept and recognition starts afresh.
    private func scheduleSilenceBreak(for segment: UUID) {
        silenceTask?.cancel()
        let delay = silenceInterval
        silenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, self.segmentID == segment, self.wantsListening else { return }
            self.restartSegment(newLine: true)
        }
    }

    /// Apple's online service stops a request after about a minute, so it is renewed first.
    private func scheduleSegmentLimit(for segment: UUID) {
        limitTask?.cancel()
        guard !usingOnDevice, continuousListening else { return }
        limitTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 50 * 1_000_000_000)
            guard !Task.isCancelled, let self, self.segmentID == segment, self.wantsListening else { return }
            self.restartSegment(newLine: false)
        }
    }

    private func restartSegment(newLine: Bool) {
        silenceTask?.cancel()
        limitTask?.cancel()
        requestRelay.set(nil)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        segmentID = nil
        let hadWords = !accumulator.live.isEmpty
        accumulator.commitLive(newLine: newLine)
        transcript = accumulator.text
        if newLine && hadWords { utteranceCount += 1 }
        beginSegment()
    }

    /// Stops by itself (long silence or repeated failures), keeping the words so far.
    private func endSession(message: String?) {
        wantsListening = false
        silenceTask?.cancel()
        limitTask?.cancel()
        requestRelay.set(nil)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        segmentID = nil
        accumulator.commitLive(newLine: false)
        transcript = accumulator.text
        stopEngine()
        errorMessage = message ?? errorMessage
    }

    /// Stops the microphone and waits briefly for the final transcription.
    func stopListening() {
        guard isListening else { return }
        wantsListening = false
        isListening = false
        silenceTask?.cancel()
        limitTask?.cancel()
        requestRelay.set(nil)
        stopEngine()
        recognitionRequest?.endAudio()
        recognitionTask?.finish()
        let pending = segmentID
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, pending != nil, self.segmentID == pending else { return }
            // No final result arrived; keep what was heard.
            self.recognitionTask?.cancel()
            self.recognitionTask = nil
            self.recognitionRequest = nil
            self.segmentID = nil
            self.accumulator.commitLive(newLine: false)
            self.transcript = self.accumulator.text
        }
    }

    /// Stops the microphone and ignores anything still on its way.
    func cancelListening() {
        cancelRecognition()
    }

    func stopSpeaking() {
        queuedUtterances.removeAll()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    /// Reads the Chinese in a reply with a Mandarin voice and, when asked, the
    /// English with an English one.
    func speakMandarin(_ response: String, rate: Double, voiceIdentifier: String, includeEnglish: Bool = false) {
        stopSpeaking()
        stopListening()
        let segments = SpeechSegmenter.segments(from: response, includeEnglish: includeEnglish)
        guard !segments.isEmpty else {
            errorMessage = "There is no Chinese text to read aloud."
            return
        }
        let selectedVoice = voiceIdentifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voiceIdentifier)
        let mandarinVoice = selectedVoice ?? AVSpeechSynthesisVoice(language: "zh-CN")
        if mandarinVoice == nil, segments.contains(where: { $0.language == .mandarin }) {
            errorMessage = "A Mandarin system voice is not installed on this device."
            return
        }
        let englishVoice = AVSpeechSynthesisVoice(language: "en-GB")

        // Without this, speech after recording is routed quietly or not at all.
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audioSession.setActive(true)
        holdsAudioSession = true

        errorMessage = nil
        for segment in segments {
            let utterance = AVSpeechUtterance(string: segment.text)
            if segment.language == .mandarin {
                utterance.voice = mandarinVoice
                utterance.rate = Float(rate)
            } else {
                utterance.voice = englishVoice
                utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            }
            queuedUtterances.insert(ObjectIdentifier(utterance))
            synthesizer.speak(utterance)
        }
        isSpeaking = true
    }

    func stopAndReset() {
        startAttempt = nil
        cancelRecognition()
        stopSpeaking()
        transcript = ""
        errorMessage = nil
        needsPermissionSettings = false
        deactivateAudioSession()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.utteranceEnded(id)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.utteranceEnded(id)
        }
    }

    private func utteranceEnded(_ id: ObjectIdentifier) {
        guard queuedUtterances.remove(id) != nil, queuedUtterances.isEmpty else { return }
        isSpeaking = false
        if !isListening { deactivateAudioSession() }
    }

    private func failureMessage(_ failure: NSError?) -> String {
        // 1110 is Apple's "no speech was heard".
        if failure?.code == 1110 {
            return "No speech was heard. Tap Speak now and try again."
        }
        if usingOnDevice {
            return "On-device recognition failed. Turn off “Keep speech on this iPad” to use Apple’s online service, which sends the recording to Apple."
        }
        return "Speech recognition ended: \(failure?.localizedDescription ?? "unknown error")"
    }

    private func report(_ failure: NSError) {
        errorMessage = failureMessage(failure)
    }

    /// The tap runs on the audio thread, so it is created away from the main actor.
    private nonisolated static func installTap(
        on node: AVAudioInputNode,
        format: AVAudioFormat,
        relay: SpeechRequestRelay
    ) {
        node.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            relay.append(buffer)
        }
    }

    private func cancelRecognition() {
        startAttempt = nil
        wantsListening = false
        silenceTask?.cancel()
        limitTask?.cancel()
        requestRelay.set(nil)
        stopEngine()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        speechRecognizer = nil
        segmentID = nil
        accumulator.discardLive()
        isListening = false
    }

    private func stopEngine() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if hasInputTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
        isListening = false
    }

    private func deactivateAudioSession() {
        guard holdsAudioSession else { return }
        holdsAudioSession = false
        // A busy session is released by iPadOS later; nothing for the learner to do.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Hands microphone buffers to whichever recognition request is current. The audio thread
/// calls `append`, the main actor swaps requests, so access is locked.
final class SpeechRequestRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        self.request = request
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let current = request
        lock.unlock()
        current?.append(buffer)
    }
}

/// A one-off, quick check of whether the iPad has a network path.
enum NetworkReachability {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var open = true
        func take() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let wasOpen = open
            open = false
            return wasOpen
        }
    }

    static func isOnline(timeout: TimeInterval = 1.0) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let monitor = NWPathMonitor()
            let queue = DispatchQueue(label: "art.shipit.MandarinTutor.reachability")
            let gate = Gate()
            monitor.pathUpdateHandler = { path in
                guard gate.take() else { return }
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                guard gate.take() else { return }
                monitor.cancel()
                continuation.resume(returning: false)
            }
        }
    }
}
