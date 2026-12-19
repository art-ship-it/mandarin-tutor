import Combine
import Foundation

struct AccountSessionScope: Equatable {
    let accountID: UUID
    fileprivate let generation: UUID
}

@MainActor
final class AccountSessionCoordinator: ObservableObject {
    @Published private(set) var activeAccountID: UUID?

    private(set) var activeScope: AccountSessionScope?
    private(set) var draftText: String?
    private(set) var cachedResponses: [String: String] = [:]
    private(set) var voiceTranscripts: [String] = []
    private(set) var pendingRequestIDs: Set<UUID> = []
    private(set) var temporaryAudio: Data?
    private var tasks: [UUID: Task<Void, Never>] = [:]

    @discardableResult
    func activate(accountID: UUID?) -> AccountSessionScope? {
        clearAccountState()
        activeAccountID = accountID
        let scope = accountID.map { AccountSessionScope(accountID: $0, generation: UUID()) }
        activeScope = scope
        return scope
    }

    func storeDraft(_ value: String?, scope: AccountSessionScope) {
        guard isCurrent(scope) else { return }
        draftText = value
    }

    func cacheResponse(_ response: String, for key: String, scope: AccountSessionScope) {
        guard isCurrent(scope) else { return }
        cachedResponses[key] = response
    }

    func recordVoiceTranscript(_ transcript: String, scope: AccountSessionScope) {
        guard isCurrent(scope) else { return }
        voiceTranscripts.append(transcript)
    }

    func setTemporaryAudio(_ data: Data?, scope: AccountSessionScope) {
        guard isCurrent(scope) else { return }
        temporaryAudio = data
    }

    func registerPendingRequest(_ id: UUID, task: Task<Void, Never>, scope: AccountSessionScope) {
        guard isCurrent(scope) else {
            task.cancel()
            return
        }
        pendingRequestIDs.insert(id)
        tasks[id] = task
    }

    func finishRequest(_ id: UUID, scope: AccountSessionScope) {
        guard isCurrent(scope) else { return }
        tasks.removeValue(forKey: id)
        pendingRequestIDs.remove(id)
    }

    func cancelRequest(_ id: UUID, scope: AccountSessionScope) {
        guard isCurrent(scope) else { return }
        tasks.removeValue(forKey: id)?.cancel()
        pendingRequestIDs.remove(id)
    }

    private func isCurrent(_ scope: AccountSessionScope) -> Bool {
        activeScope == scope
    }

    private func clearAccountState() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        draftText = nil
        cachedResponses.removeAll()
        voiceTranscripts.removeAll()
        pendingRequestIDs.removeAll()
        temporaryAudio = nil
        activeScope = nil
    }
}
