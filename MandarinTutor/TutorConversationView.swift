import SwiftUI
import UIKit

struct TutorConversationView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var accounts: AccountRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    @ObservedObject var learning: LearningRepository
    let accountID: UUID
    let onConversationUpdated: () -> Void

    @State private var conversationID: UUID?
    @State private var turns: [ChatTurn] = []
    @State private var draft = ""
    @State private var conversationTitle = "Mandarin tutor"
    @State private var isSending = false
    @State private var pendingRequestID: UUID?
    @State private var errorMessage: String?
    @State private var isShowingSettings = false
    @State private var isShowingMemory = false
    @State private var newlyRemembered: [String] = []

    private let keyStore = OpenRouterKeyStore()
    private let gateway = AIGateway()
    @StateObject private var monitor = AIPauseMonitor()
    private let maximumMessageLength = 2_000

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
        self.onConversationUpdated = onConversationUpdated
        _conversationID = State(initialValue: existingSessionID)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Your tutor is an AI and can make mistakes, including in characters, pinyin and grammar. Check important points in the dictionary. Messages, your level and saved notes are sent to OpenRouter using your API key, and usage may incur charges.")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(TutorPalette.paleRed.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))

                            if let paused = monitor.failure {
                                AIPauseNotice(
                                    failure: paused,
                                    onCheckAgain: { monitor.checkAgain(accountID: accountID, model: currentModel) },
                                    onOpenSettings: { isShowingSettings = true }
                                )
                            }

                            ForEach(turns.indices, id: \.self) { index in
                                messageBubble(turns[index])
                                    .id(index)
                            }

                            ForEach(newlyRemembered, id: \.self) { note in
                                Label("Remembered: \(note)", systemImage: "bookmark.fill")
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.success)
                            }

                            if isSending {
                                HStack(spacing: 10) {
                                    ProgressView()
                                        .tint(TutorPalette.cinnabar)
                                    Text("Your tutor is thinking…")
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                .id("sending")
                            }

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.cinnabar)
                                    .padding(12)
                                    .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
                            }

                            if !isSending, conversationID != nil, ChatHistory.awaitsReply(turns) {
                                Button(action: retry) {
                                    Label("Ask for the reply again", systemImage: "arrow.clockwise")
                                        .font(TutorType.caption.weight(.semibold))
                                        .foregroundStyle(TutorPalette.cinnabar)
                                        .padding(.vertical, 8)
                                }
                                .buttonStyle(.plain)
                                .id("retry")
                            }
                        }
                        .padding(20)
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .background(TutorPalette.paper)
                    .onChange(of: turns.count) { _, count in
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(count - 1, anchor: .bottom)
                        }
                    }
                    .onChange(of: isSending) { _, sending in
                        if sending { proxy.scrollTo("sending", anchor: .bottom) }
                    }
                }

                composer
            }
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle(conversationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingMemory = true
                    } label: {
                        Image(systemName: "bookmark")
                            .accessibilityLabel("Tutor memory")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "key.horizontal")
                            .accessibilityLabel("AI settings")
                    }
                }
            }
            .sheet(isPresented: $isShowingMemory) {
                TutorMemoryView(learning: learning, accountID: accountID)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .watchesAIAvailability(monitor, accounts: accounts, accountID: accountID)
            .sheet(isPresented: $isShowingSettings) {
                AISettingsView(accounts: accounts, learning: learning, accountID: accountID)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .task {
            loadConversation()
        }
        .onDisappear {
            cancelRequest()
        }
        .onChange(of: sessions.activeAccountID) { _, activeID in
            guard activeID != accountID else { return }
            turns.removeAll()
            draft = ""
            isSending = false
            pendingRequestID = nil
            errorMessage = nil
            conversationID = nil
            newlyRemembered = []
            dismiss()
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField("Ask in English or Chinese…", text: $draft, axis: .vertical)
                .font(TutorType.body)
                .lineLimit(1...4)
                .padding(13)
                .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 14))
                .onChange(of: draft) { _, value in
                    if let scope = sessions.activeScope {
                        sessions.storeDraft(value, scope: scope)
                    }
                }
            if isSending {
                Button {
                    cancelRequest()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                .accessibilityLabel("Cancel tutor response")
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send message")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(TutorPalette.paper)
        .overlay(alignment: .top) {
            Rectangle().fill(TutorPalette.rule).frame(height: 1)
        }
    }

    @ViewBuilder
    private func messageBubble(_ turn: ChatTurn) -> some View {
        HStack {
            // The learner’s messages sit on the right, the tutor’s on the left.
            if turn.role == "user" { Spacer(minLength: 30) }
            Text(turn.role == "user" ? AttributedString(turn.content) : TutorMarkdown.attributed(turn.content))
                .font(TutorType.body)
                .foregroundStyle(turn.role == "user" ? .white : TutorPalette.ink)
                .padding(14)
                .background(
                    turn.role == "user" ? TutorPalette.ink : TutorPalette.card,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = turn.content
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    Button {
                        remember(turn.content)
                    } label: {
                        Label("Remember this", systemImage: "bookmark")
                    }
                }
                .frame(maxWidth: 560, alignment: turn.role == "user" ? .trailing : .leading)
            if turn.role == "assistant" { Spacer(minLength: 30) }
        }
        .frame(maxWidth: .infinity, alignment: turn.role == "user" ? .trailing : .leading)
    }

    private func loadConversation() {
        guard let conversationID else { return }
        do {
            conversationTitle = try accounts.sessions(for: accountID)
                .first(where: { $0.id == conversationID })?.title ?? "Mandarin tutor"
            turns = try accounts.messages(in: conversationID, for: accountID)
                .map { ChatTurn(role: $0.role, content: $0.content) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var currentModel: String {
        accounts.accounts.first(where: { $0.id == accountID })?.aiModel ?? ""
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= maximumMessageLength else {
            errorMessage = "Keep each message under \(maximumMessageLength) characters."
            return
        }
        guard let request = preparedRequest() else { return }
        do {
            let sessionID: UUID
            if let conversationID {
                sessionID = conversationID
            } else {
                let title = String(text.prefix(42))
                let session = try accounts.createSession(for: accountID, title: title, mode: "chat")
                sessionID = session.id
                conversationID = sessionID
                conversationTitle = title
            }
            _ = try accounts.createMessage(in: sessionID, for: accountID, role: "user", content: text)
            turns.append(ChatTurn(role: "user", content: text))
            draft = ""
            sessions.storeDraft(nil, scope: request.scope)
            onConversationUpdated()
            requestTutorReply(for: request, sessionID: sessionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Asks again for a reply that failed, was cancelled or never arrived.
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

    /// Checks that a request can be made before anything is saved.
    private func preparedRequest() -> PreparedRequest? {
        guard let scope = sessions.activeScope, scope.accountID == accountID else {
            errorMessage = "Unlock this profile before starting a conversation."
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

    private func remember(_ text: String) {
        do {
            if try learning.addMemory(for: accountID, kind: .note, content: text) != nil {
                newlyRemembered.append(String(text.prefix(80)))
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func requestTutorReply(for request: PreparedRequest, sessionID: UUID) {
        let prompt = ChatHistory.prompt(from: turns)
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
