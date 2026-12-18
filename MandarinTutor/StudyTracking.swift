import SwiftUI

/// Measures one stretch of practice. A stretch is capped so that an iPad left
/// open on a desk does not count as hours of study.
struct StudyClock {
    static let longestStretch: TimeInterval = 30 * 60
    static let shortestCounted: TimeInterval = 5

    private(set) var startedAt: Date?

    mutating func start(at now: Date) {
        if startedAt == nil { startedAt = now }
    }

    /// Returns the seconds to record, and stops the clock.
    mutating func stop(at now: Date) -> Int {
        guard let startedAt else { return 0 }
        self.startedAt = nil
        let elapsed = min(now.timeIntervalSince(startedAt), Self.longestStretch)
        return elapsed >= Self.shortestCounted ? Int(elapsed) : 0
    }
}

private struct StudyTimeTracking: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let learning: LearningRepository
    let accountID: UUID
    let isEnabled: Bool
    @State private var clock = StudyClock()

    func body(content: Content) -> some View {
        content
            .onAppear {
                if isEnabled { clock.start(at: Date()) }
            }
            .onDisappear(perform: record)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    if isEnabled { clock.start(at: Date()) }
                } else {
                    record()
                }
            }
    }

    private func record() {
        let seconds = clock.stop(at: Date())
        guard seconds > 0 else { return }
        // Losing a few minutes of the daily total is not worth interrupting anyone.
        try? learning.recordStudyTime(for: accountID, seconds: seconds)
    }
}

extension View {
    func tracksStudyTime(learning: LearningRepository, accountID: UUID, isEnabled: Bool = true) -> some View {
        modifier(StudyTimeTracking(learning: learning, accountID: accountID, isEnabled: isEnabled))
    }
}

struct DailyGoalCard: View {
    let seconds: Int
    let goalMinutes: Int

    private var minutes: Int { seconds / 60 }
    private var fraction: Double {
        goalMinutes > 0 ? min(Double(seconds) / Double(goalMinutes * 60), 1) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today’s goal")
                    .font(TutorType.body.weight(.semibold))
                    .foregroundStyle(TutorPalette.ink)
                Spacer()
                Text("\(minutes) of \(goalMinutes) minutes")
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            ProgressView(value: fraction)
                .tint(fraction >= 1 ? TutorPalette.success : TutorPalette.cinnabar)
                .animation(.easeOut(duration: 0.4), value: fraction)
            Text(fraction >= 1 ? "Goal reached. 很好！" : "Time counts while you answer, speak, write or chat, not while a screen is open.")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
        .accessibilityElement(children: .combine)
    }
}

/// Everything the tutor has been asked to remember, which the learner controls.
@MainActor
struct TutorMemoryView: View {
    @Environment(\.dismiss) private var dismiss
    let learning: LearningRepository
    let accountID: UUID

    private struct Row: Identifiable {
        let id: UUID
        let title: String
        let content: String
        let fromTutor: Bool
    }

    @State private var rows: [Row] = []
    @State private var kind = TutorMemoryKind.goal
    @State private var text = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(TutorMemoryKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    TextField("For example: I want to order food in Chinese", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                    Button("Remember", action: add)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let message {
                        Text(message)
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                } header: {
                    Text("Add something")
                } footer: {
                    Text("These notes are saved on this iPad for this learner and sent to OpenRouter with tutor requests.")
                }

                Section("Remembered") {
                    if rows.isEmpty {
                        Text("Nothing yet. Add a note here, or the tutor will note lasting goals as you chat.")
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.mutedInk)
                    }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.content)
                                .font(TutorType.body)
                            Text(row.fromTutor ? "\(row.title) · noted by the tutor" : row.title)
                                .font(TutorType.caption)
                                .foregroundStyle(TutorPalette.mutedInk)
                        }
                        .swipeActions {
                            Button("Forget", role: .destructive) { delete(row.id) }
                        }
                        .contextMenu {
                            Button("Forget", role: .destructive) { delete(row.id) }
                        }
                    }
                }
            }
            .navigationTitle("Tutor memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { refresh() }
        }
    }

    private func refresh() {
        do {
            rows = try learning.memories(for: accountID).map {
                Row(
                    id: $0.id,
                    title: TutorMemoryKind(rawValue: $0.kind)?.title ?? "Note",
                    content: $0.content,
                    fromTutor: $0.source == "tutor"
                )
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func add() {
        do {
            if try learning.addMemory(for: accountID, kind: kind, content: text) == nil {
                message = "That is already remembered."
            } else {
                message = nil
                text = ""
            }
            refresh()
        } catch {
            message = error.localizedDescription
        }
    }

    private func delete(_ id: UUID) {
        do {
            try learning.deleteMemory(memoryID: id, accountID: accountID)
            refresh()
        } catch {
            message = error.localizedDescription
        }
    }
}
