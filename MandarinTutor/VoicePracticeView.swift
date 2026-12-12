import AVFoundation
import Combine
import Speech
import SwiftUI

enum VoiceInputLanguage: String, CaseIterable, Identifiable {
    case mandarin
    case english

    var id: String { rawValue }
    var title: String { self == .mandarin ? "Mandarin" : "English" }
    var localeIdentifier: String { self == .mandarin ? "zh-CN" : "en-US" }
}

@MainActor
struct VoicePracticeView: View {
    @Environment(\.dismiss) private var dismiss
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

    private let keyStore = OpenRouterKeyStore()
    private let tutor = OpenRouterTutor()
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
                        if let message = speech.errorMessage ?? errorMessage {
                            Text(message)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.cinnabar)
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
        .onChange(of: sessions.activeAccountID) { _, activeID in
            guard activeID != accountID else { return }
            speech.stopAndReset()
            turns.removeAll()
            conversationID = nil
            pendingRequestID = nil
            isSending = false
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
        if speech.isSpeaking { return "The tutor’s Chinese response is being read aloud." }
        return "Choose an input language, speak a phrase, and send its transcription to your tutor."
    }

    @ViewBuilder
    private func voiceMessage(_ turn: ChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(turn.role == "user" ? "YOU" : "TUTOR")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .tracking(1)
                .foregroundStyle(TutorPalette.cinnabar)
            Text(turn.content)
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

    private func sendTranscript() {
        let text = speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= maximumMessageLength else {
            errorMessage = "Keep each spoken message under \(maximumMessageLength) characters."
            return
        }
        guard let scope = sessions.activeScope, scope.accountID == accountID else {
            errorMessage = "Unlock this profile before starting voice practice."
            return
        }
        guard let account = accounts.accounts.first(where: { $0.id == accountID }) else {
            errorMessage = AccountError.accountNotFound.localizedDescription
            return
        }

        do {
            guard let apiKey = try keyStore.load(for: accountID), !apiKey.isEmpty else {
                errorMessage = TutorServiceError.missingAPIKey.localizedDescription
                isShowingSettings = true
                return
            }
            let tutorContext = try learning.tutorContext(for: accountID)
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
            sessions.recordVoiceTranscript(text, scope: scope)
            let voicePrompt = ChatTurn(
                role: "user",
                content: "Voice practice: respond in short, natural Mandarin using Chinese characters. Give a brief English correction only when useful. The learner said: \(text)"
            )
            let prompt = Array((turns + [voicePrompt]).suffix(12))
            turns = Array((turns + [ChatTurn(role: "user", content: text)]).suffix(12))
            speech.transcript = ""
            errorMessage = nil
            onConversationUpdated()
            requestTutorReply(
                to: prompt,
                sessionID: sessionID,
                apiKey: apiKey,
                model: account.aiModel,
                temperature: account.aiTemperature,
                maxTokens: Int(account.aiMaxTokens),
                tutorContext: tutorContext,
                speechRate: speechRate,
                voiceIdentifier: mandarinVoiceIdentifier,
                scope: scope
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func requestTutorReply(
        to prompt: [ChatTurn],
        sessionID: UUID,
        apiKey: String,
        model: String,
        temperature: Double,
        maxTokens: Int,
        tutorContext: String,
        speechRate: Double,
        voiceIdentifier: String,
        scope: AccountSessionScope
    ) {
        let requestID = UUID()
        pendingRequestID = requestID
        isSending = true
        let task = Task { @MainActor in
            do {
                let response = try await tutor.reply(
                    to: prompt,
                    apiKey: apiKey,
                    model: model,
                    temperature: temperature,
                    maxTokens: maxTokens,
                    tutorContext: tutorContext
                )
                guard !Task.isCancelled, sessions.activeScope == scope else { return }
                _ = try accounts.createMessage(in: sessionID, for: accountID, role: "assistant", content: response)
                turns.append(ChatTurn(role: "assistant", content: response))
                sessions.cacheResponse(response, for: requestID.uuidString, scope: scope)
                speech.speakMandarin(response, rate: speechRate, voiceIdentifier: voiceIdentifier)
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

    private let audioEngine = AVAudioEngine()
    private let synthesizer = AVSpeechSynthesizer()
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var hasInputTap = false
    private var recognitionID: UUID?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func startListening(localeIdentifier: String) async {
        guard await requestPermissions() else { return }
        stopSpeaking()
        cancelRecognition()
        transcript = ""
        errorMessage = nil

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
            try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .duckOthers])
            try audioSession.setActive(true)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.channelCount > 0 else {
                deactivateAudioSession()
                errorMessage = "The microphone is not available."
                return
            }
            inputNode.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
                request.append(buffer)
            }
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
                Task { @MainActor [weak self] in
                    guard let self, self.recognitionID == currentRecognitionID else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                    }
                    if let error, result?.isFinal != true {
                        self.errorMessage = "Speech recognition ended: \(error.localizedDescription)"
                    }
                    if result?.isFinal == true || error != nil {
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

    func stopListening() {
        guard isListening else { return }
        isListening = false
        recognitionRequest?.endAudio()
        recognitionTask?.finish()
        stopAudioCapture()
    }

    func stopSpeaking() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    func speakMandarin(_ response: String, rate: Double, voiceIdentifier: String) {
        stopSpeaking()
        let allowedPunctuation: Set<UInt32> = [0xFF0C, 0x3002, 0xFF01, 0xFF1F, 0x3001, 0xFF1B, 0xFF1A]
        let hanScalars = response.unicodeScalars.filter { scalar in
            let value = scalar.value
            return (0x3400...0x4DBF).contains(value)
                || (0x4E00...0x9FFF).contains(value)
                || (0xF900...0xFAFF).contains(value)
                || allowedPunctuation.contains(value)
        }
        let mandarinText = hanScalars.map { String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mandarinText.isEmpty else {
            errorMessage = "The tutor response did not contain Chinese text to read aloud."
            return
        }
        let selectedVoice = voiceIdentifier.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voiceIdentifier)
        guard let voice = selectedVoice ?? AVSpeechSynthesisVoice(language: "zh-CN") else {
            errorMessage = "A Mandarin system voice is not installed on this device."
            return
        }

        let utterance = AVSpeechUtterance(string: mandarinText)
        utterance.voice = voice
        utterance.rate = Float(rate)
        synthesizer.speak(utterance)
        isSpeaking = true
        errorMessage = nil
    }

    func stopAndReset() {
        cancelRecognition()
        stopSpeaking()
        transcript = ""
        errorMessage = nil
        deactivateAudioSession()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
        }
    }

    private func requestPermissions() async -> Bool {
        let speechStatus: SFSpeechRecognizerAuthorizationStatus
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            speechStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        } else {
            speechStatus = SFSpeechRecognizer.authorizationStatus()
        }
        guard speechStatus == .authorized else {
            errorMessage = "Allow Speech Recognition in Settings to use voice practice."
            return false
        }

        let microphoneGranted: Bool
        if AVAudioApplication.shared.recordPermission == .undetermined {
            microphoneGranted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        } else {
            microphoneGranted = AVAudioApplication.shared.recordPermission == .granted
        }
        guard microphoneGranted else {
            errorMessage = "Allow microphone access in Settings to use voice practice."
            return false
        }
        return true
    }

    private func cancelRecognition() {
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
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "Could not release the audio session: \(error.localizedDescription)"
        }
    }
}
