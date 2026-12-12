import AVFoundation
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
                dashboardButton("Reading", symbol: "text.book.closed") { sheet = .reading }
                dashboardButton("Listening", symbol: "headphones") { sheet = .listening }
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

            let textPracticeSessions = recentSessions.filter {
                $0.mode == "reading" || $0.mode == "listening"
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("Reading & listening history")
                    .font(TutorType.title)
                    .foregroundStyle(TutorPalette.ink)
                if textPracticeSessions.isEmpty {
                    Text("Completed comprehension practices will appear here.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        .paperCard()
                } else {
                    ForEach(textPracticeSessions.prefix(6), id: \.id) { practice in
                        HStack {
                            Image(systemName: practice.mode == "reading" ? "text.book.closed" : "headphones")
                                .foregroundStyle(TutorPalette.cinnabar)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(practice.title)
                                    .font(TutorType.body.weight(.medium))
                                    .foregroundStyle(TutorPalette.ink)
                                Text("\(practice.mode.capitalized) · \(practice.createdAt, style: .date)")
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                            }
                            Spacer()
                            Text(practice.summary)
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.cinnabar)
                        }
                        .paperCard()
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
            case .reading:
                ReadingPracticeLibraryView(
                    accountID: account.id,
                    accounts: accounts,
                    sessions: sessions,
                    learning: learning
                ) {
                    refresh()
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            case .listening:
                ListeningPracticeLibraryView(
                    accountID: account.id,
                    accounts: accounts,
                    sessions: sessions,
                    learning: learning,
                    speechRate: account.speechRate,
                    voiceIdentifier: account.mandarinVoiceIdentifier
                ) {
                    refresh()
                }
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
    case reading
    case listening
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
        case .reading:
            return "reading"
        case .listening:
            return "listening"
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

                    private struct TextPracticeQuestion: Identifiable {
                        let prompt: String
                        let choices: [String]
                        let correctIndex: Int
                        let explanation: String

                        var id: String { prompt }
                    }

                    private struct TextPracticePassage: Identifiable {
                        let id: String
                        let title: String
                        let level: String
                        let text: String
                        let pinyin: String
                        let translation: String
                        let vocabulary: [LessonVocabulary]
                        let questions: [TextPracticeQuestion]

                        var expectedQuestionCount: Int { questions.count }
                    }

                    private enum ReadingPracticeCatalog {
                        static let passages = [
                            TextPracticePassage(
                                id: "park-walk",
                                title: "An afternoon in the park",
                                level: "BEGINNER · EVERYDAY LIFE",
                                text: "今天下午天气很好。小林和朋友在公园散步。他们看见一只小狗。小狗跑得很快。",
                                pinyin: "Jīntiān xiàwǔ tiānqì hěn hǎo. Xiǎo Lín hé péngyou zài gōngyuán sànbù. Tāmen kànjiàn yì zhī xiǎogǒu. Xiǎogǒu pǎo de hěn kuài.",
                                translation: "The weather is very nice this afternoon. Xiao Lin and a friend are walking in the park. They see a little dog. The dog runs very fast.",
                                vocabulary: [
                                    LessonVocabulary(simplified: "下午", pinyin: "xiàwǔ", meaning: "afternoon"),
                                    LessonVocabulary(simplified: "天气", pinyin: "tiānqì", meaning: "weather"),
                                    LessonVocabulary(simplified: "公园", pinyin: "gōngyuán", meaning: "park"),
                                    LessonVocabulary(simplified: "散步", pinyin: "sànbù", meaning: "to take a walk")
                                ],
                                questions: [
                                    TextPracticeQuestion(
                                        prompt: "When do Xiao Lin and the friend go for a walk?",
                                        choices: ["In the morning", "In the afternoon", "At night"],
                                        correctIndex: 1,
                                        explanation: "下午 (xiàwǔ) means “afternoon”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "Where do they walk?",
                                        choices: ["At school", "At a restaurant", "In the park"],
                                        correctIndex: 2,
                                        explanation: "公园 (gōngyuán) means “park”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "What do they see?",
                                        choices: ["A little dog", "A cat", "A teacher"],
                                        correctIndex: 0,
                                        explanation: "They see 一只小狗 (yì zhī xiǎogǒu), a little dog."
                                    )
                                ]
                            ),
                            TextPracticePassage(
                                id: "morning-market",
                                title: "At the morning market",
                                level: "BEGINNER · FOOD",
                                text: "星期六早上，王阿姨去市场买水果。她买了三个苹果和两根香蕉。回家的路上，她遇见了邻居。",
                                pinyin: "Xīngqīliù zǎoshang, Wáng āyí qù shìchǎng mǎi shuǐguǒ. Tā mǎi le sān ge píngguǒ hé liǎng gēn xiāngjiāo. Huí jiā de lùshang, tā yùjiàn le línjū.",
                                translation: "On Saturday morning, Auntie Wang goes to the market to buy fruit. She buys three apples and two bananas. On the way home, she meets a neighbor.",
                                vocabulary: [
                                    LessonVocabulary(simplified: "星期六", pinyin: "xīngqīliù", meaning: "Saturday"),
                                    LessonVocabulary(simplified: "市场", pinyin: "shìchǎng", meaning: "market"),
                                    LessonVocabulary(simplified: "水果", pinyin: "shuǐguǒ", meaning: "fruit"),
                                    LessonVocabulary(simplified: "邻居", pinyin: "línjū", meaning: "neighbor")
                                ],
                                questions: [
                                    TextPracticeQuestion(
                                        prompt: "What day is it?",
                                        choices: ["Friday", "Saturday", "Sunday"],
                                        correctIndex: 1,
                                        explanation: "星期六 (xīngqīliù) means “Saturday”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "How many apples does Auntie Wang buy?",
                                        choices: ["Two", "Three", "Five"],
                                        correctIndex: 1,
                                        explanation: "三个苹果 (sān ge píngguǒ) means “three apples”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "Who does she meet on the way home?",
                                        choices: ["A neighbor", "A friend from school", "A shopkeeper"],
                                        correctIndex: 0,
                                        explanation: "邻居 (línjū) means “neighbor”."
                                    )
                                ]
                            ),
                            TextPracticePassage(
                                id: "weekend-plans",
                                title: "Making weekend plans",
                                level: "ELEMENTARY · PLANS",
                                text: "大卫星期天没有工作。他想和朋友一起去看电影，但是朋友要学习中文。他们决定下午先在图书馆学习，然后一起吃晚饭。",
                                pinyin: "Dàwèi xīngqītiān méiyǒu gōngzuò. Tā xiǎng hé péngyou yìqǐ qù kàn diànyǐng, dànshì péngyou yào xuéxí Zhōngwén. Tāmen juédìng xiàwǔ xiān zài túshūguǎn xuéxí, ránhòu yìqǐ chī wǎnfàn.",
                                translation: "David does not work on Sunday. He wants to see a film with a friend, but the friend needs to study Chinese. They decide to study at the library first in the afternoon, then have dinner together.",
                                vocabulary: [
                                    LessonVocabulary(simplified: "一起", pinyin: "yìqǐ", meaning: "together"),
                                    LessonVocabulary(simplified: "但是", pinyin: "dànshì", meaning: "but"),
                                    LessonVocabulary(simplified: "决定", pinyin: "juédìng", meaning: "to decide"),
                                    LessonVocabulary(simplified: "图书馆", pinyin: "túshūguǎn", meaning: "library")
                                ],
                                questions: [
                                    TextPracticeQuestion(
                                        prompt: "Why can’t the friend go to a film first?",
                                        choices: ["The friend has to study Chinese", "The friend is working", "The library is closed"],
                                        correctIndex: 0,
                                        explanation: "朋友要学习中文 means “the friend needs to study Chinese”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "Where do they decide to study?",
                                        choices: ["At David’s home", "At the library", "At a café"],
                                        correctIndex: 1,
                                        explanation: "图书馆 (túshūguǎn) means “library”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "What do they do after studying?",
                                        choices: ["Go to work", "Watch a film", "Have dinner together"],
                                        correctIndex: 2,
                                        explanation: "然后一起吃晚饭 means “then have dinner together”."
                                    )
                                ]
                            )
                        ]
                    }

                    private enum ListeningPracticeCatalog {
                        static let dialogues = [
                            TextPracticePassage(
                                id: "introductions",
                                title: "Meeting someone new",
                                level: "BEGINNER · INTRODUCTIONS",
                                text: "你好，我叫安娜。你叫什么名字？我叫李明。很高兴认识你！我也很高兴认识你。",
                                pinyin: "Nǐ hǎo, wǒ jiào Ānnà. Nǐ jiào shénme míngzi? Wǒ jiào Lǐ Míng. Hěn gāoxìng rènshi nǐ! Wǒ yě hěn gāoxìng rènshi nǐ.",
                                translation: "Hello, my name is Anna. What is your name? My name is Li Ming. Nice to meet you! Nice to meet you too.",
                                vocabulary: [
                                    LessonVocabulary(simplified: "名字", pinyin: "míngzi", meaning: "name"),
                                    LessonVocabulary(simplified: "认识", pinyin: "rènshi", meaning: "to meet; to know"),
                                    LessonVocabulary(simplified: "高兴", pinyin: "gāoxìng", meaning: "happy; glad"),
                                    LessonVocabulary(simplified: "也", pinyin: "yě", meaning: "also; too")
                                ],
                                questions: [
                                    TextPracticeQuestion(
                                        prompt: "What is the first speaker’s name?",
                                        choices: ["Li Ming", "Anna", "Xiao Lin"],
                                        correctIndex: 1,
                                        explanation: "The speaker says 我叫安娜 (wǒ jiào Ānnà), “My name is Anna”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "How does Li Ming feel about meeting Anna?",
                                        choices: ["He is glad", "He is tired", "He is surprised"],
                                        correctIndex: 0,
                                        explanation: "很高兴认识你 means “Nice to meet you”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "What does 也 (yě) mean in the final reply?",
                                        choices: ["Again", "Also; too", "Goodbye"],
                                        correctIndex: 1,
                                        explanation: "我也很高兴 means “I’m glad too”."
                                    )
                                ]
                            ),
                            TextPracticePassage(
                                id: "ordering-tea",
                                title: "Ordering tea",
                                level: "BEGINNER · AT A CAFÉ",
                                text: "你好，请给我一杯热茶。好的。你要不要加牛奶？不用了，谢谢。多少钱？十八块。",
                                pinyin: "Nǐ hǎo, qǐng gěi wǒ yì bēi rè chá. Hǎo de. Nǐ yào bú yào jiā niúnǎi? Bú yòng le, xièxie. Duōshao qián? Shíbā kuài.",
                                translation: "Hello, please give me a cup of hot tea. Certainly. Would you like to add milk? No, thank you. How much is it? Eighteen yuan.",
                                vocabulary: [
                                    LessonVocabulary(simplified: "一杯", pinyin: "yì bēi", meaning: "one cup or glass"),
                                    LessonVocabulary(simplified: "热茶", pinyin: "rè chá", meaning: "hot tea"),
                                    LessonVocabulary(simplified: "牛奶", pinyin: "niúnǎi", meaning: "milk"),
                                    LessonVocabulary(simplified: "多少钱", pinyin: "duōshao qián", meaning: "how much money")
                                ],
                                questions: [
                                    TextPracticeQuestion(
                                        prompt: "What does the customer order?",
                                        choices: ["A cup of hot tea", "A glass of milk", "A cup of coffee"],
                                        correctIndex: 0,
                                        explanation: "一杯热茶 (yì bēi rè chá) means “a cup of hot tea”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "Does the customer add milk?",
                                        choices: ["Yes, a little", "No", "The dialogue does not say"],
                                        correctIndex: 1,
                                        explanation: "不用了 (bú yòng le) means “No need” or “No, thanks”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "How much does the tea cost?",
                                        choices: ["Eight yuan", "Eighteen yuan", "Eighty yuan"],
                                        correctIndex: 1,
                                        explanation: "十八块 (shíbā kuài) means “eighteen yuan”."
                                    )
                                ]
                            ),
                            TextPracticePassage(
                                id: "train-station",
                                title: "Finding the train station",
                                level: "ELEMENTARY · DIRECTIONS",
                                text: "请问，火车站怎么走？一直往前走，在第二个路口向右转。走路要多久？大概十分钟。",
                                pinyin: "Qǐngwèn, huǒchēzhàn zěnme zǒu? Yìzhí wǎng qián zǒu, zài dì èr ge lùkǒu xiàng yòu zhuǎn. Zǒulù yào duōjiǔ? Dàgài shí fēnzhōng.",
                                translation: "Excuse me, how do I get to the train station? Go straight ahead and turn right at the second intersection. How long does it take to walk? About ten minutes.",
                                vocabulary: [
                                    LessonVocabulary(simplified: "火车站", pinyin: "huǒchēzhàn", meaning: "train station"),
                                    LessonVocabulary(simplified: "一直", pinyin: "yìzhí", meaning: "straight; continuously"),
                                    LessonVocabulary(simplified: "路口", pinyin: "lùkǒu", meaning: "intersection"),
                                    LessonVocabulary(simplified: "大概", pinyin: "dàgài", meaning: "about; approximately")
                                ],
                                questions: [
                                    TextPracticeQuestion(
                                        prompt: "Which direction should the traveler go at the second intersection?",
                                        choices: ["Turn left", "Turn right", "Turn around"],
                                        correctIndex: 1,
                                        explanation: "向右转 (xiàng yòu zhuǎn) means “turn right”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "How long is the walk?",
                                        choices: ["About five minutes", "About ten minutes", "About twenty minutes"],
                                        correctIndex: 1,
                                        explanation: "大概十分钟 (dàgài shí fēnzhōng) means “about ten minutes”."
                                    ),
                                    TextPracticeQuestion(
                                        prompt: "Where is the traveler going?",
                                        choices: ["To the train station", "To the market", "To the airport"],
                                        correctIndex: 0,
                                        explanation: "火车站 (huǒchēzhàn) means “train station”."
                                    )
                                ]
                            )
                        ]
                    }

                    private struct ReadingPracticeLibraryView: View {
                        @Environment(\.dismiss) private var dismiss
                        let accountID: UUID
                        let accounts: AccountRepository
                        let sessions: AccountSessionCoordinator
                        let learning: LearningRepository
                        let onComplete: () -> Void

                        @State private var selectedPassage: TextPracticePassage?

                        var body: some View {
                            NavigationStack {
                                List {
                                    Section {
                                        Text("Read at your own pace. Reveal pinyin or translation when useful, then check your understanding.")
                                            .font(TutorType.body)
                                            .foregroundStyle(TutorPalette.mutedInk)
                                            .listRowBackground(Color.clear)
                                    }
                                    Section("Offline reading") {
                                        ForEach(ReadingPracticeCatalog.passages) { passage in
                                            Button {
                                                selectedPassage = passage
                                            } label: {
                                                practiceRow(passage, symbol: "text.book.closed")
                                            }
                                            .buttonStyle(.plain)
                                            .listRowBackground(TutorPalette.card)
                                        }
                                    }
                                }
                                .scrollContentBackground(.hidden)
                                .background(TutorPalette.paper)
                                .navigationTitle("Reading")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Done") { dismiss() }
                                    }
                                }
                                .sheet(item: $selectedPassage) { passage in
                                    TextComprehensionPracticeView(
                                        passage: passage,
                                        mode: .reading,
                                        accountID: accountID,
                                        accounts: accounts,
                                        sessions: sessions,
                                        learning: learning,
                                        onComplete: onComplete
                                    )
                                    .presentationDetents([.large])
                                    .presentationDragIndicator(.visible)
                                }
                                .onChange(of: sessions.activeAccountID) { _, activeID in
                                    if activeID != accountID { dismiss() }
                                }
                            }
                        }

                        private func practiceRow(_ passage: TextPracticePassage, symbol: String) -> some View {
                            HStack(spacing: 14) {
                                Image(systemName: symbol)
                                    .font(.system(size: 21))
                                    .foregroundStyle(TutorPalette.cinnabar)
                                    .frame(width: 42, height: 42)
                                    .background(TutorPalette.paleRed, in: Circle())
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(passage.title)
                                        .font(TutorType.body.weight(.semibold))
                                        .foregroundStyle(TutorPalette.ink)
                                    Text("\(passage.level) · \(passage.questions.count) questions")
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(TutorPalette.rule)
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                    }

                    @MainActor
                    private struct ListeningPracticeLibraryView: View {
                        @Environment(\.dismiss) private var dismiss
                        let accountID: UUID
                        let accounts: AccountRepository
                        let sessions: AccountSessionCoordinator
                        let learning: LearningRepository
                        let speechRate: Double
                        let voiceIdentifier: String
                        let onComplete: () -> Void

                        @State private var selectedPassage: TextPracticePassage?

                        var body: some View {
                            NavigationStack {
                                List {
                                    Section {
                                        Text("Listen to natural Mandarin spoken by the installed system voice. Replay as often as you need; the transcript stays hidden until you finish the questions.")
                                            .font(TutorType.body)
                                            .foregroundStyle(TutorPalette.mutedInk)
                                            .listRowBackground(Color.clear)
                                    }
                                    Section("Offline listening") {
                                        ForEach(ListeningPracticeCatalog.dialogues) { dialogue in
                                            Button {
                                                selectedPassage = dialogue
                                            } label: {
                                                HStack(spacing: 14) {
                                                    Image(systemName: "headphones")
                                                        .font(.system(size: 21))
                                                        .foregroundStyle(TutorPalette.cinnabar)
                                                        .frame(width: 42, height: 42)
                                                        .background(TutorPalette.paleRed, in: Circle())
                                                    VStack(alignment: .leading, spacing: 5) {
                                                        Text(dialogue.title)
                                                            .font(TutorType.body.weight(.semibold))
                                                            .foregroundStyle(TutorPalette.ink)
                                                        Text("\(dialogue.level) · \(dialogue.questions.count) questions")
                                                            .font(TutorType.caption)
                                                            .foregroundStyle(TutorPalette.mutedInk)
                                                    }
                                                    Spacer()
                                                    Image(systemName: "chevron.right")
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(TutorPalette.rule)
                                                }
                                                .padding(.vertical, 7)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .listRowBackground(TutorPalette.card)
                                        }
                                    }
                                }
                                .scrollContentBackground(.hidden)
                                .background(TutorPalette.paper)
                                .navigationTitle("Listening")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Done") { dismiss() }
                                    }
                                }
                                .sheet(item: $selectedPassage) { dialogue in
                                    TextComprehensionPracticeView(
                                        passage: dialogue,
                                        mode: .listening,
                                        accountID: accountID,
                                        accounts: accounts,
                                        sessions: sessions,
                                        learning: learning,
                                        speechRate: speechRate,
                                        voiceIdentifier: voiceIdentifier,
                                        onComplete: onComplete
                                    )
                                    .presentationDetents([.large])
                                    .presentationDragIndicator(.visible)
                                }
                                .onChange(of: sessions.activeAccountID) { _, activeID in
                                    if activeID != accountID { dismiss() }
                                }
                            }
                        }
                    }

                    private enum TextPracticeMode: String {
                        case reading
                        case listening

                        var title: String { rawValue.capitalized }
                        var category: String { rawValue }
                    }

                    @MainActor
                    private struct TextComprehensionPracticeView: View {
                        @Environment(\.dismiss) private var dismiss
                        @StateObject private var speech = MandarinSpeechController()
                        let passage: TextPracticePassage
                        let mode: TextPracticeMode
                        let accountID: UUID
                        let accounts: AccountRepository
                        let sessions: AccountSessionCoordinator
                        let learning: LearningRepository
                        var speechRate: Double = 0.42
                        var voiceIdentifier: String = ""
                        let onComplete: () -> Void

                        @State private var questionIndex = 0
                        @State private var selectedChoice: Int?
                        @State private var isAnswered = false
                        @State private var correctCount = 0
                        @State private var showingPinyin = false
                        @State private var showingTranslation = false
                        @State private var completed = false
                        @State private var savedSessionID: UUID?
                        @State private var errorMessage: String?

                        private var question: TextPracticeQuestion {
                            passage.questions[questionIndex]
                        }

                        var body: some View {
                            NavigationStack {
                                ScrollView {
                                    VStack(alignment: .leading, spacing: 20) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text(passage.level)
                                                .font(TutorType.caption)
                                                .tracking(1.2)
                                                .foregroundStyle(TutorPalette.cinnabar)
                                            Text(passage.title)
                                                .font(TutorType.display)
                                                .foregroundStyle(TutorPalette.ink)
                                        }

                                        if completed {
                                            completionCard
                                        } else {
                                            if mode == .reading {
                                                readingCard
                                            } else {
                                                listeningCard
                                            }
                                            vocabularyCard
                                            questionCard
                                        }

                                        if let errorMessage {
                                            Text(errorMessage)
                                                .font(TutorType.caption)
                                                .foregroundStyle(TutorPalette.cinnabar)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .frame(maxWidth: 760, alignment: .leading)
                                    .padding(22)
                                    .frame(maxWidth: .infinity)
                                }
                                .scrollDismissesKeyboard(.interactively)
                                .background(TutorPalette.paper.ignoresSafeArea())
                                .navigationTitle("\(mode.title) practice")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Close") { dismiss() }
                                    }
                                }
                                .onChange(of: sessions.activeAccountID) { _, activeID in
                                    if activeID != accountID { dismiss() }
                                }
                                .onDisappear {
                                    speech.stopAndReset()
                                }
                            }
                        }

                        private var readingCard: some View {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(passage.text)
                                    .font(.system(size: 26, weight: .regular, design: .serif))
                                    .foregroundStyle(TutorPalette.ink)
                                    .lineSpacing(10)
                                    .fixedSize(horizontal: false, vertical: true)
                                if showingPinyin {
                                    Text(passage.pinyin)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.cinnabar)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                if showingTranslation {
                                    Text(passage.translation)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                HStack(spacing: 12) {
                                    Button(showingPinyin ? "Hide pinyin" : "Show pinyin") {
                                        showingPinyin.toggle()
                                    }
                                    Button(showingTranslation ? "Hide translation" : "Show translation") {
                                        showingTranslation.toggle()
                                    }
                                }
                                .font(TutorType.caption.weight(.semibold))
                                .foregroundStyle(TutorPalette.cinnabar)
                            }
                            .paperCard()
                        }

                        private var listeningCard: some View {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Listen first. The transcript and translation will be revealed after the comprehension check.")
                                    .font(TutorType.body)
                                    .foregroundStyle(TutorPalette.mutedInk)
                                HStack(spacing: 12) {
                                    Button {
                                        speech.speakMandarin(
                                            passage.text,
                                            rate: speechRate,
                                            voiceIdentifier: voiceIdentifier
                                        )
                                    } label: {
                                        Label(speech.isSpeaking ? "Replay Mandarin" : "Play Mandarin", systemImage: "play.fill")
                                            .font(TutorType.body.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity)
                                            .padding(14)
                                            .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                    Button {
                                        speech.stopSpeaking()
                                    } label: {
                                        Image(systemName: "stop.fill")
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(TutorPalette.ink)
                                            .frame(width: 48, height: 48)
                                            .background(TutorPalette.paleRed, in: RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!speech.isSpeaking)
                                    .accessibilityLabel("Stop listening exercise")
                                }
                                Text("Speech is synthesized by iPadOS. Voice availability and pronunciation vary by installed system voice.")
                                    .font(TutorType.caption)
                                    .foregroundStyle(TutorPalette.mutedInk)
                                if completed {
                                    Text(passage.text)
                                        .font(.system(size: 23, design: .serif))
                                        .foregroundStyle(TutorPalette.ink)
                                    Text(passage.pinyin)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.cinnabar)
                                    Text(passage.translation)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                if let speechError = speech.errorMessage {
                                    Text(speechError)
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.cinnabar)
                                }
                            }
                            .paperCard()
                        }

                        private var vocabularyCard: some View {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Useful words")
                                    .font(TutorType.title)
                                    .foregroundStyle(TutorPalette.ink)
                                ForEach(passage.vocabulary) { word in
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text(word.simplified)
                                            .font(.system(size: 21, design: .serif))
                                            .foregroundStyle(TutorPalette.cinnabar)
                                        Text(word.pinyin)
                                            .font(TutorType.caption.weight(.medium))
                                            .foregroundStyle(TutorPalette.ink)
                                        Spacer(minLength: 4)
                                        Text(word.meaning)
                                            .font(TutorType.caption)
                                            .foregroundStyle(TutorPalette.mutedInk)
                                            .multilineTextAlignment(.trailing)
                                    }
                                    Rectangle().fill(TutorPalette.rule.opacity(0.7)).frame(height: 1)
                                }
                            }
                            .paperCard()
                        }

                        private var questionCard: some View {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("COMPREHENSION · \(questionIndex + 1) OF \(passage.questions.count)")
                                    .font(TutorType.caption)
                                    .tracking(1.1)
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
                                    .disabled(isAnswered)
                                }
                                if isAnswered {
                                    Label(
                                        selectedChoice == question.correctIndex ? "Correct" : "Not quite",
                                        systemImage: selectedChoice == question.correctIndex ? "checkmark.circle.fill" : "arrow.counterclockwise.circle"
                                    )
                                    .font(TutorType.body.weight(.semibold))
                                    .foregroundStyle(TutorPalette.cinnabar)
                                    Text(question.explanation)
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                Button(isAnswered
                                    ? (questionIndex == passage.questions.count - 1 ? "Finish practice" : "Next question")
                                    : "Check answer") {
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

                        private var completionCard: some View {
                            VStack(alignment: .leading, spacing: 12) {
                                Label("Practice complete", systemImage: "checkmark.seal.fill")
                                    .font(TutorType.title)
                                    .foregroundStyle(TutorPalette.cinnabar)
                                Text("You answered \(correctCount) of \(passage.questions.count) questions correctly. Your attempts and result are saved to this learner profile.")
                                    .font(TutorType.body)
                                    .foregroundStyle(TutorPalette.ink)
                                if mode == .listening {
                                    Text(passage.text)
                                        .font(.system(size: 23, design: .serif))
                                        .foregroundStyle(TutorPalette.ink)
                                    Text(passage.pinyin)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.cinnabar)
                                    Text(passage.translation)
                                        .font(TutorType.body)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                Button("Return to practice library") {
                                    dismiss()
                                }
                                .font(TutorType.body.weight(.semibold))
                                .foregroundStyle(TutorPalette.cinnabar)
                                .padding(.top, 4)
                            }
                            .paperCard()
                        }

                        private func advance() {
                            guard isAnswered else {
                                guard let selectedChoice else { return }
                                do {
                                    let wasCorrect = selectedChoice == question.correctIndex
                                    try learning.recordLessonAttempt(
                                        for: accountID,
                                        answer: question.choices[selectedChoice],
                                        expectedAnswer: question.choices[question.correctIndex],
                                        wasCorrect: wasCorrect,
                                        category: mode.category
                                    )
                                    if wasCorrect { correctCount += 1 }
                                    isAnswered = true
                                    errorMessage = nil
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                                return
                            }

                            guard questionIndex == passage.questions.count - 1 else {
                                questionIndex += 1
                                selectedChoice = nil
                                isAnswered = false
                                return
                            }

                            do {
                                let sessionID: UUID
                                if let savedSessionID {
                                    sessionID = savedSessionID
                                } else {
                                    sessionID = try accounts.createSession(
                                        for: accountID,
                                        title: passage.title,
                                        mode: mode.rawValue
                                    ).id
                                    savedSessionID = sessionID
                                }
                                try accounts.updateSessionSummary(
                                    "\(correctCount)/\(passage.questions.count)",
                                    sessionID: sessionID,
                                    accountID: accountID
                                )
                                if mode == .listening, showingPinyin {
                                    showingPinyin = false
                                }
                                completed = true
                                errorMessage = nil
                                onComplete()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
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
