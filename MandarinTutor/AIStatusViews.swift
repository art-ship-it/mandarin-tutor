import SwiftUI

/// Tracks whether the AI tutor is currently paused for one learner, so screens can say why.
@MainActor
final class AIPauseMonitor: ObservableObject {
    @Published private(set) var failure: AIFailure?
    private let gateway: AIGateway
    private let keyStore = OpenRouterKeyStore()

    init(gateway: AIGateway = AIGateway()) {
        self.gateway = gateway
    }

    func refresh(accountID: UUID, model: String) {
        guard let key = try? keyStore.load(for: accountID), !key.isEmpty else {
            failure = nil
            return
        }
        failure = gateway.activePause(accountID: accountID, model: model, apiKey: key)
    }

    func checkAgain(accountID: UUID, model: String) {
        gateway.clearPause(accountID: accountID)
        refresh(accountID: accountID, model: model)
    }
}

/// Keeps a monitor current while the screen is visible.
private struct AIAvailabilityWatcher: ViewModifier {
    @ObservedObject var monitor: AIPauseMonitor
    @ObservedObject var accounts: AccountRepository
    let accountID: UUID

    private var model: String {
        accounts.accounts.first(where: { $0.id == accountID })?.aiModel ?? ""
    }

    func body(content: Content) -> some View {
        content
            .onAppear { monitor.refresh(accountID: accountID, model: model) }
            .onChange(of: model) { _, _ in monitor.refresh(accountID: accountID, model: model) }
            .onReceive(NotificationCenter.default.publisher(for: .aiAvailabilityChanged)) { _ in
                monitor.refresh(accountID: accountID, model: model)
            }
    }
}

extension View {
    func watchesAIAvailability(_ monitor: AIPauseMonitor, accounts: AccountRepository, accountID: UUID) -> some View {
        modifier(AIAvailabilityWatcher(monitor: monitor, accounts: accounts, accountID: accountID))
    }
}

/// Explains why the AI tutor is paused. Everything that works without AI is unaffected.
struct AIPauseNotice: View {
    let failure: AIFailure
    var onCheckAgain: () -> Void
    var onOpenSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("AI tutor paused", systemImage: "pause.circle.fill")
                .font(TutorType.caption.weight(.bold))
                .foregroundStyle(TutorPalette.cinnabar)
            Text(failure.userMessage)
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                if let onOpenSettings {
                    Button("AI settings", action: onOpenSettings)
                        .accessibilityIdentifier("ai-pause-settings")
                }
                Button("Check again", action: onCheckAgain)
                    .accessibilityIdentifier("ai-pause-check-again")
            }
            .font(TutorType.caption.weight(.semibold))
            .buttonStyle(.borderless)
            .tint(TutorPalette.cinnabar)
            Text("“Check again” allows one new request. The tutor is paused so the app does not keep sending requests that will fail.")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TutorPalette.paleRed.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-pause-notice")
    }
}
