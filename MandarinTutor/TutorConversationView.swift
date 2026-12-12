import SwiftUI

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

    private let keyStore = OpenRouterKeyStore()
    private let tutor = OpenRouterTutor()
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
                            Text("Text messages are sent to OpenRouter using your API key. Provider usage may incur charges.")
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(TutorPalette.paleRed.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))

                            ForEach(turns.indices, id: \.self) { index in
                                messageBubble(turns[index])
                                    .id(index)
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
                        isShowingSettings = true
                    } label: {
                        Image(systemName: "key.horizontal")
                            .accessibilityLabel("AI settings")
                    }
                }
            }
            .sheet(isPresented: $isShowingSettings) {
                AISettingsView(accounts: accounts, learning: learning, accountID: accountID)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .task {
            loadConversation()
        }
        .onChange(of: sessions.activeAccountID) { _, activeID in
            guard activeID != accountID else { return }
            turns.removeAll()
            draft = ""
            isSending = false
            pendingRequestID = nil
            errorMessage = nil
            conversationID = nil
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
            if turn.role == "assistant" { Spacer(minLength: 30) }
            Text(turn.content)
                .font(TutorType.body)
                .foregroundStyle(turn.role == "user" ? .white : TutorPalette.ink)
                .padding(14)
                .background(
                    turn.role == "user" ? TutorPalette.ink : TutorPalette.card,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .frame(maxWidth: 560, alignment: turn.role == "user" ? .trailing : .leading)
            if turn.role == "user" { Spacer(minLength: 30) }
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

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= maximumMessageLength else {
            errorMessage = "Keep each message under \(maximumMessageLength) characters."
            return
        }
        guard let scope = sessions.activeScope, scope.accountID == accountID else {
            errorMessage = "Unlock this profile before starting a conversation."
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
                let session = try accounts.createSession(for: accountID, title: title, mode: "chat")
                sessionID = session.id
                conversationID = sessionID
                conversationTitle = title
            }
            _ = try accounts.createMessage(in: sessionID, for: accountID, role: "user", content: text)
            let prompt = Array((turns + [ChatTurn(role: "user", content: text)]).suffix(12))
            turns = prompt
            draft = ""
            errorMessage = nil
            sessions.storeDraft(nil, scope: scope)
            onConversationUpdated()
            requestTutorReply(
                to: prompt,
                sessionID: sessionID,
                apiKey: apiKey,
                model: account.aiModel,
                temperature: account.aiTemperature,
                maxTokens: Int(account.aiMaxTokens),
                tutorContext: tutorContext,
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
