import AVFoundation
import Combine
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
        _readsEnglish = AppStorage(wrappedValue: false, "voice.readsEnglish.\(accountID.uuidString)")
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
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                        }
                        TextField("Speak, then review or edit the words here…", text: $speech.transcript, axis: .vertical)
                            .font(TutorType.body)
                            .lineLimit(2...5)
                            .padding(12)
                            .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
                        HStack(spacing: 12) {
                            Button {
                                if speech.isListening {
                                    speech.stopListening()
                                } else {
                                    Task { await speech.startListening(localeIdentifier: inputLanguage.localeIdentifier) }
                                }
                            } label: {
                                Label(
                                    speech.isListening ? "Stop listening" : "Listen",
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
                    }
                    .paperCard()

                    Text("Speech recognition uses Apple’s Speech framework. On-device recognition is requested when the selected language supports it; otherwise Apple’s service may require a network connection. Transcription can help with words and sentence content, but it does not measure tones or diagnose precise pronunciation.")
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
        if speech.isListening { return "Speak naturally. Your transcription will appear below." }
        if speech.isSpeaking { return "The tutor’s reply is being read aloud." }
        return "Choose an input language, speak a phrase, and send its transcription to your tutor."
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
        var prompt = ChatHistory.prompt(from: turns)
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

    private let requestPermission: @Sendable () async -> VoicePermission
    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var hasInputTap = false
    private var holdsAudioSession = false
    private var recognitionID: UUID?
    private var startAttempt: UUID?
    private var queuedUtterances: Set<ObjectIdentifier> = []
    /// Languages where on-device recognition failed and the learner was told.
    private var onlineLocales: Set<String> = []

    override convenience init() {
        self.init(requestPermission: { await VoicePermission.requestFromSystem() })
    }

    init(requestPermission: @escaping @Sendable () async -> VoicePermission) {
        self.requestPermission = requestPermission
        super.init()
        synthesizer.delegate = self
    }

    func startListening(localeIdentifier: String) async {
        stopSpeaking()
        cancelRecognition()
        transcript = ""
        errorMessage = nil
        needsPermissionSettings = false

        let attempt = UUID()
        startAttempt = attempt
        let permission = await requestPermission()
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
        guard recognizer.isAvailable else {
            errorMessage = "Apple’s speech recognition service is currently unavailable. Try again when online."
            return
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
            try audioSession.setActive(true)
            holdsAudioSession = true

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            let onDevice = recognizer.supportsOnDeviceRecognition && !onlineLocales.contains(localeIdentifier)
            request.requiresOnDeviceRecognition = onDevice
            audioEngine.reset()
            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                deactivateAudioSession()
                errorMessage = "The microphone is not available."
                return
            }
            Self.installTap(on: inputNode, format: format, request: request)
            hasInputTap = true
            audioEngine.prepare()
            try audioEngine.start()

            recognitionRequest = request
            speechRecognizer = recognizer
            isListening = true
            let currentRecognitionID = UUID()
            recognitionID = currentRecognitionID
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                guard result != nil || error != nil else { return }
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal == true
                let failure = error.map { $0 as NSError }
                Task { @MainActor [weak self] in
                    guard let self, self.recognitionID == currentRecognitionID else { return }
                    if let text, !text.isEmpty {
                        self.transcript = text
                    }
                    if let failure, !isFinal {
                        self.report(failure, onDevice: onDevice, localeIdentifier: localeIdentifier)
                    }
                    if isFinal || failure != nil {
                        self.stopAudioCapture()
                        self.recognitionTask = nil
                        self.recognitionID = nil
                    }
                }
            }
        } catch {
            cancelRecognition()
            deactivateAudioSession()
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
        }
    }

    /// Stops the microphone and waits for the final transcription.
    func stopListening() {
        guard isListening else { return }
        isListening = false
        recognitionRequest?.endAudio()
        recognitionTask?.finish()
        stopAudioCapture()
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

    private func report(_ failure: NSError, onDevice: Bool, localeIdentifier: String) {
        // 1110 is Apple's "no speech was heard".
        if failure.code == 1110 {
            errorMessage = "No speech was heard. Tap Listen and try again."
        } else if onDevice {
            onlineLocales.insert(localeIdentifier)
            errorMessage = "On-device recognition failed. Tap Listen again to use Apple’s online service, which sends the recording to Apple."
        } else {
            errorMessage = "Speech recognition ended: \(failure.localizedDescription)"
        }
    }

    /// The tap runs on the audio thread, so it is created away from the main actor.
    private nonisolated static func installTap(
        on node: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        node.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private func cancelRecognition() {
        startAttempt = nil
        stopAudioCapture()
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        speechRecognizer = nil
        recognitionID = nil
        isListening = false
    }

    private func stopAudioCapture() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if hasInputTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
        recognitionRequest = nil
        isListening = false
    }

    private func deactivateAudioSession() {
        guard holdsAudioSession else { return }
        holdsAudioSession = false
        // A busy session is released by iPadOS later; nothing for the learner to do.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
