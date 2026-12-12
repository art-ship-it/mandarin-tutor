import SwiftUI

@MainActor
struct TutorStudyDashboard: View {
    @ObservedObject var accounts: AccountRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    let account: Account
    @StateObject private var learning: LearningRepository

    @State private var recentSessions: [TutorSession] = []
    @State private var sheet: DashboardSheet?
    @State private var loadError: String?

    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 16)]

    init(accounts: AccountRepository, sessions: AccountSessionCoordinator, account: Account) {
        _accounts = ObservedObject(wrappedValue: accounts)
        _sessions = ObservedObject(wrappedValue: sessions)
        self.account = account
        _learning = StateObject(wrappedValue: LearningRepository(context: accounts.managedObjectContext))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("YOUR PRACTICE")
                        .font(TutorType.caption)
                        .tracking(1.5)
                        .foregroundStyle(TutorPalette.cinnabar)
                    Text("Small steps, steady fluency.")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                }
                Spacer()
                Button {
                    sheet = .settings
                } label: {
                    Label("Settings", systemImage: "slider.horizontal.3")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.ink)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 16) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 23, weight: .regular))
                    .foregroundStyle(TutorPalette.cinnabar)
                    .frame(width: 50, height: 50)
                    .background(TutorPalette.paleRed, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(recentSessions.filter { $0.mode == "lesson" }.count) lessons completed")
                        .font(TutorType.body.weight(.semibold))
                        .foregroundStyle(TutorPalette.ink)
                    Text("Guided lessons work offline. AI conversation is optional.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                Spacer(minLength: 0)
            }
            .paperCard()

            HStack(spacing: 10) {
                dashboardButton("Voice", symbol: "waveform") { sheet = .voice(nil) }
                dashboardButton("Vocabulary", symbol: "character.book.closed") { sheet = .vocabulary }
                dashboardButton("Homework", symbol: "checklist") { sheet = .homework }
                dashboardButton("Progress", symbol: "chart.xyaxis.line") { sheet = .progress }
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Guided lessons")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                    Spacer()
                    Button {
                        sheet = .writing
                    } label: {
                        Label("Writing lab", systemImage: "pencil.and.outline")
                            .font(TutorType.caption.weight(.semibold))
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    .buttonStyle(.plain)
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    ForEach(MandarinLesson.all) { lesson in
                        Button {
                            sheet = .lesson(lesson)
                        } label: {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(lesson.level)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .tracking(1)
                                    .foregroundStyle(TutorPalette.cinnabar)
                                Text(lesson.title)
                                    .font(TutorType.title)
                                    .foregroundStyle(TutorPalette.ink)
                                Text(lesson.introduction)
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Label("Start lesson", systemImage: "arrow.right")
                                    .font(TutorType.caption.weight(.semibold))
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                            .frame(maxWidth: .infinity, minHeight: 160, alignment: .leading)
                            .paperCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Tutor conversations")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                    Spacer()
                    Button {
                        sheet = .conversation(nil)
                    } label: {
                        Label("New chat", systemImage: "plus")
                            .font(TutorType.caption.weight(.semibold))
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    .buttonStyle(.plain)
                }
                Text("Ask about a phrase, practice a dialogue, or get a gentle correction. Messages are sent to OpenRouter when you choose to chat.")
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                if let loadError {
                    Text(loadError)
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                if recentSessions.filter({ $0.mode == "chat" }).isEmpty {
                    Text("Your conversations will appear here.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        .paperCard()
                } else {
                    ForEach(recentSessions.filter { $0.mode == "chat" }.prefix(4), id: \.id) { conversation in
                        Button {
                            sheet = .conversation(conversation.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(conversation.title)
                                        .font(TutorType.body.weight(.medium))
                                        .foregroundStyle(TutorPalette.ink)
                                    Text(conversation.createdAt, style: .date)
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                            .paperCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Voice practice")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                    Spacer()
                    Button {
                        sheet = .voice(nil)
                    } label: {
                        Label("New practice", systemImage: "waveform")
                            .font(TutorType.caption.weight(.semibold))
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                    .buttonStyle(.plain)
                }
                let voiceSessions = recentSessions.filter { $0.mode == "voice" }
                if voiceSessions.isEmpty {
                    Text("Spoken practice sessions will appear here.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        .paperCard()
                } else {
                    ForEach(voiceSessions.prefix(4), id: \.id) { voiceSession in
                        Button {
                            sheet = .voice(voiceSession.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(voiceSession.title)
                                        .font(TutorType.body.weight(.medium))
                                        .foregroundStyle(TutorPalette.ink)
                                    Text(voiceSession.createdAt, style: .date)
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .foregroundStyle(TutorPalette.cinnabar)
                            }
                            .paperCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .task(id: account.id) {
            refresh()
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .settings:
                AISettingsView(accounts: accounts, learning: learning, accountID: account.id)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            case .vocabulary:
                VocabularyLibraryView(learning: learning, sessions: sessions, accountID: account.id)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            case .homework:
                HomeworkListView(learning: learning, sessions: sessions, accounts: accounts, accountID: account.id)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            case .progress:
                LearningProgressView(learning: learning, sessions: sessions, accountID: account.id)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            case .writing:
                CharacterWritingLabView(learning: learning, sessions: sessions, accountID: account.id)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            case .voice(let sessionID):
                VoicePracticeView(
                    accountID: account.id,
                    accounts: accounts,
                    sessions: sessions,
                    learning: learning,
                    existingSessionID: sessionID
                ) {
                    refresh()
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            case .lesson(let lesson):
                GuidedLessonView(lesson: lesson, accountID: account.id, accounts: accounts, learning: learning) {
                    refresh()
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            case .conversation(let sessionID):
                TutorConversationView(
                    accountID: account.id,
                    accounts: accounts,
                    sessions: sessions,
                    learning: learning,
                    existingSessionID: sessionID
                ) {
                    refresh()
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    private func dashboardButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 19))
                    .foregroundStyle(TutorPalette.cinnabar)
                Text(title)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
            .paperCard()
        }
        .buttonStyle(.plain)
    }

    private func refresh() {
        do {
            recentSessions = try accounts.sessions(for: account.id)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

private enum DashboardSheet: Identifiable {
    case settings
    case vocabulary
    case homework
    case progress
    case writing
    case voice(UUID?)
    case lesson(MandarinLesson)
    case conversation(UUID?)

    var id: String {
        switch self {
        case .settings:
            return "settings"
        case .vocabulary:
            return "vocabulary"
        case .homework:
            return "homework"
        case .progress:
            return "progress"
        case .writing:
            return "writing"
        case .voice(let id):
            return "voice-\(id?.uuidString ?? "new")"
        case .lesson(let lesson):
            return "lesson-\(lesson.id)"
        case .conversation(let id):
            return "conversation-\(id?.uuidString ?? "new")"
        }
    }
}

private struct GuidedLessonView: View {
    @Environment(\.dismiss) private var dismiss
    let lesson: MandarinLesson
    let accountID: UUID
    let accounts: AccountRepository
    let learning: LearningRepository
    let onComplete: () -> Void

    @State private var questionIndex = 0
    @State private var selectedChoice: Int?
    @State private var isAnswered = false
    @State private var score = 0
    @State private var errorMessage: String?

    private var question: LessonQuestion {
        lesson.questions[questionIndex]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(lesson.level)
                            .font(TutorType.caption)
                            .tracking(1.4)
                            .foregroundStyle(TutorPalette.cinnabar)
                        Text(lesson.title)
                            .font(TutorType.display)
                            .foregroundStyle(TutorPalette.ink)
                        Text(lesson.introduction)
                            .font(TutorType.body)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        Text("Words to keep")
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.ink)
                        ForEach(lesson.vocabulary) { word in
                            HStack(alignment: .firstTextBaseline) {
                                Text(word.simplified)
                                    .font(.system(size: 25, design: .serif))
                                    .foregroundStyle(TutorPalette.cinnabar)
                                    .frame(width: 60, alignment: .leading)
                                Text(word.pinyin)
                                    .font(TutorType.body.weight(.medium))
                                    .foregroundStyle(TutorPalette.ink)
                                Spacer(minLength: 8)
                                Text(word.meaning)
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                            }
                            Rectangle().fill(TutorPalette.rule.opacity(0.7)).frame(height: 1)
                        }
                    }
                    .paperCard()

                    VStack(alignment: .leading, spacing: 14) {
                        Text("CHECK YOURSELF · \(questionIndex + 1) OF \(lesson.questions.count)")
                            .font(TutorType.caption)
                            .tracking(1.2)
                            .foregroundStyle(TutorPalette.cinnabar)
                        Text(question.prompt)
                            .font(TutorType.title)
                            .foregroundStyle(TutorPalette.ink)
                        ForEach(question.choices.indices, id: \.self) { index in
                            Button {
                                guard !isAnswered else { return }
                                selectedChoice = index
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selectedChoice == index ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(selectedChoice == index ? TutorPalette.cinnabar : TutorPalette.rule)
                                    Text(question.choices[index])
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.ink)
                                    Spacer()
                                }
                                .padding(13)
                                .background(
                                    selectedChoice == index ? TutorPalette.paleRed : TutorPalette.card,
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        if isAnswered {
                            Text(question.explanation)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                                .padding(.top, 4)
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                        Button(isAnswered ? (questionIndex == lesson.questions.count - 1 ? "Finish lesson" : "Next question") : "Check answer") {
                            advance()
                        }
                        .disabled(!isAnswered && selectedChoice == nil)
                        .font(TutorType.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .paperCard()
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Guided practice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func advance() {
        if !isAnswered {
            guard let selectedChoice else { return }
            let wasCorrect = selectedChoice == question.correctIndex
            do {
                try learning.recordLessonAttempt(
                    for: accountID,
                    answer: question.choices[selectedChoice],
                    expectedAnswer: question.choices[question.correctIndex],
                    wasCorrect: wasCorrect
                )
                if wasCorrect { score += 1 }
                isAnswered = true
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        guard questionIndex == lesson.questions.count - 1 else {
            questionIndex += 1
            selectedChoice = nil
            isAnswered = false
            return
        }

        do {
            let session = try accounts.createSession(
                for: accountID,
                title: lesson.title,
                mode: "lesson"
            )
            try accounts.updateSessionSummary(
                "\(score)/\(lesson.questions.count)",
                sessionID: session.id,
                accountID: accountID
            )
            onComplete()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
