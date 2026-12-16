import Foundation

// MARK: - Provider abstraction

/// The AI services the app can talk to. Only OpenRouter is implemented.
/// To add another provider: add a case here, write a type conforming to `TutorAIProvider`,
/// and return it from `AIProviders.make`. Nothing else in the app talks to a provider directly.
enum AIProviderID: String, Codable, CaseIterable, Sendable {
    case openRouter = "openrouter"

    var displayName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        }
    }

    var accountPageDescription: String {
        switch self {
        case .openRouter: return "openrouter.ai"
        }
    }
}

struct AIReplyRequest: Sendable {
    let conversation: [ChatTurn]
    let model: String
    let temperature: Double
    let maxTokens: Int
    let tutorContext: String
}

struct AIModelInfo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let contextLength: Int?
    /// True when the provider lists the model at no charge.
    let isFree: Bool
}

/// What the provider reports about the key. Every field is optional because providers differ.
struct AIUsageSummary: Equatable, Sendable {
    var creditsUsed: Double?
    var keyCreditLimit: Double?
    var keyCreditsRemaining: Double?
    var hasPurchasedCredits: Bool?
    var freeRequestsUsedToday: Double?
    var freeRequestsDailyLimit: Double?
    var freeRequestsRemainingToday: Double?

    /// True when the provider says this key has no credit left to spend.
    var keyLimitExhausted: Bool {
        guard let remaining = keyCreditsRemaining else { return false }
        return remaining <= 0
    }
}

protocol TutorAIProvider: Sendable {
    var id: AIProviderID { get }
    func reply(_ request: AIReplyRequest, apiKey: String) async throws -> String
    func availableModels() async throws -> [AIModelInfo]
    func usage(apiKey: String) async throws -> AIUsageSummary
}

// MARK: - Failures

enum AIFailureKind: String, Codable, Sendable {
    case authentication
    case insufficientCredits
    case rateLimited
    case dailyFreeLimit
    case modelUnavailable
    case contentRejected
    case badRequest
    case serviceUnavailable
    case network
    case unreadable
    case emptyReply

    /// Failures after which sending the same request again cannot succeed until something changes,
    /// so the app stops sending instead of retrying.
    var pausesRequests: Bool {
        switch self {
        case .authentication, .insufficientCredits, .rateLimited, .dailyFreeLimit: return true
        default: return false
        }
    }
}

struct AIFailure: Error, LocalizedError, Codable, Equatable, Sendable {
    var kind: AIFailureKind
    var providerID: AIProviderID = .openRouter
    var statusCode: Int?
    var providerMessage: String?
    var model: String
    /// Seconds the provider asked us to wait, when it said.
    var retryAfter: TimeInterval?
    /// True when this error was produced without contacting the provider because a pause was active.
    var skippedNetwork = false

    var errorDescription: String? { userMessage }

    var userMessage: String {
        let service = providerID.displayName
        let status = statusCode.map { " (HTTP \($0))" } ?? ""
        let safety = " Your conversations, vocabulary, homework and progress are saved, and every offline feature still works."
        switch kind {
        case .insufficientCredits:
            return "\(service) reports that this account does not have enough credits for “\(model)”\(status). "
                + "The tutor is paused so the app does not keep sending requests that will fail. "
                + "Add credits at \(providerID.accountPageDescription), lower “Maximum output” in AI settings, or choose a free model (its ID ends in :free). "
                + "The app never changes your model for you." + safety
        case .authentication:
            return "\(service) did not accept the saved API key\(status). The tutor is paused until you save a working key in AI settings." + safety
        case .dailyFreeLimit:
            return "The daily limit for free \(service) models has been reached\(status). Free models become available again after the daily reset (00:00 UTC), "
                + "or you can choose a model that uses credits. The app never changes your model for you." + safety
        case .rateLimited:
            let wait = retryAfter.map { " Try again in about \(Int(max($0, 1).rounded(.up))) seconds." } ?? " Wait a minute, then try again."
            return "\(service) is limiting requests for “\(model)”\(status).\(wait)" + safety
        case .modelUnavailable:
            return "“\(model)” is not available on \(service) right now\(status). Choose another model in AI settings." + safety
        case .contentRejected:
            return "\(service) declined this message\(status). Rephrase it and try again."
        case .badRequest:
            return "\(service) could not process that request\(status). Check the model and the output length in AI settings."
                + (providerMessage.map { " Provider message: \($0)" } ?? "")
        case .serviceUnavailable:
            return "\(service) is temporarily unavailable\(status). Try again in a little while." + safety
        case .network:
            return "The tutor could not be reached. Check the internet connection and try again." + safety
        case .unreadable:
            return "The tutor service returned an unreadable response. Please try again."
        case .emptyReply:
            return "The tutor did not return a message. Please try again."
        }
    }

    /// When a pause caused by this failure ends by itself. Nil means: not until something changes.
    func pauseEnd(from now: Date) -> Date? {
        switch kind {
        case .rateLimited:
            return now.addingTimeInterval(min(max(retryAfter ?? 60, 15), 3_600))
        case .dailyFreeLimit:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
            return calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
        default:
            return nil
        }
    }
}

// MARK: - Classifying OpenRouter responses

enum OpenRouterErrorClassifier {
    struct EmbeddedError: Equatable {
        let code: Int
        let message: String
    }

    /// OpenRouter normally uses the HTTP status for errors, but some failures arrive as a 200
    /// response whose body holds an `error` object instead of `choices`.
    static func embeddedError(in body: Data) -> EmbeddedError? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let error = object["error"] as? [String: Any] else { return nil }
        let message = (error["message"] as? String) ?? ""
        var code = 0
        if let number = error["code"] as? Int {
            code = number
        } else if let text = error["code"] as? String, let number = Int(text) {
            code = number
        }
        return EmbeddedError(code: code, message: message)
    }

    static func classify(
        statusCode: Int,
        body: Data,
        model: String,
        retryAfterHeader: String? = nil
    ) -> AIFailure {
        let embedded = embeddedError(in: body)
        let effectiveStatus = (200..<300).contains(statusCode) ? (embedded?.code ?? statusCode) : statusCode
        let message = String((embedded?.message ?? "").prefix(300))
        let lower = message.lowercased()

        var kind: AIFailureKind
        if lower.contains("insufficient credit") || lower.contains("more credits") || lower.contains("can only afford")
            || lower.contains("insufficient funds") {
            kind = .insufficientCredits
        } else {
            switch effectiveStatus {
            case 402:
                kind = .insufficientCredits
            case 401:
                kind = .authentication
            case 403:
                kind = (lower.contains("moderation") || lower.contains("flagged")) ? .contentRejected : .authentication
            case 429:
                kind = (lower.contains("free-models-per-day") || (lower.contains("free") && lower.contains("per day")))
                    ? .dailyFreeLimit : .rateLimited
            case 404:
                kind = .modelUnavailable
            case 400:
                kind = (lower.contains("not a valid model") || lower.contains("no endpoints found")) ? .modelUnavailable : .badRequest
            case 408, 500...599:
                kind = .serviceUnavailable
            default:
                kind = .badRequest
            }
        }
        if kind == .rateLimited, lower.contains("free-models-per-day") { kind = .dailyFreeLimit }

        return AIFailure(
            kind: kind,
            statusCode: effectiveStatus == 0 ? statusCode : effectiveStatus,
            providerMessage: message.isEmpty ? nil : message,
            model: model,
            retryAfter: retryAfterHeader.flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
        )
    }
}

// MARK: - Remembering that the provider said no

/// A request pause for one learner. It is stored so that restarting the app does not send the
/// same failing request again.
struct AIPause: Codable, Equatable, Sendable {
    enum Scope: String, Codable, Sendable { case thisModel, allModels, freeModels }

    var failure: AIFailure
    var scope: Scope
    var model: String
    var keyTag: String
    var since: Date
    var until: Date?
}

struct AIUsageCounters: Codable, Equatable, Sendable {
    var requestsSucceeded = 0
    var requestsFailed = 0
    var lastSuccess: Date?
    var lastFailure: Date?
    var lastFailureKind: AIFailureKind?
}

struct AIAvailabilityRecord: Codable, Equatable, Sendable {
    var pause: AIPause?
    var counters = AIUsageCounters()
}

extension Notification.Name {
    static let aiAvailabilityChanged = Notification.Name("art.shipit.MandarinTutor.aiAvailabilityChanged")
}

/// Per-learner availability state. Each learner has a separate record, removed with the learner.
struct AIAvailabilityStore {
    private let defaults: UserDefaults
    private let keyPrefix = "ai.availability."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func isFreeModel(_ id: String) -> Bool { id.hasSuffix(":free") }

    /// A short tag that changes when the key changes. It is not a secret and cannot recover the key.
    static func keyTag(for apiKey: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in apiKey.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    static func scope(for kind: AIFailureKind) -> AIPause.Scope {
        switch kind {
        case .authentication: return .allModels
        case .dailyFreeLimit: return .freeModels
        default: return .thisModel
        }
    }

    func record(for accountID: UUID) -> AIAvailabilityRecord {
        guard let data = defaults.data(forKey: keyPrefix + accountID.uuidString),
              let record = try? JSONDecoder().decode(AIAvailabilityRecord.self, from: data) else {
            return AIAvailabilityRecord()
        }
        return record
    }

    private func save(_ record: AIAvailabilityRecord, for accountID: UUID) {
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: keyPrefix + accountID.uuidString)
        }
    }

    /// The pause that applies to this learner, key and model right now, if any.
    /// Choosing a different model or saving a different key lifts a pause that does not cover it.
    func activePause(accountID: UUID, model: String, apiKey: String, now: Date = Date()) -> AIPause? {
        var record = record(for: accountID)
        guard let pause = record.pause else { return nil }
        if let until = pause.until, now >= until {
            record.pause = nil
            save(record, for: accountID)
            return nil
        }
        guard pause.keyTag == Self.keyTag(for: apiKey) else { return nil }
        switch pause.scope {
        case .allModels: return pause
        case .thisModel: return pause.model == model ? pause : nil
        case .freeModels: return Self.isFreeModel(model) ? pause : nil
        }
    }

    func recordSuccess(accountID: UUID, now: Date = Date()) {
        var record = record(for: accountID)
        record.counters.requestsSucceeded += 1
        record.counters.lastSuccess = now
        record.pause = nil
        save(record, for: accountID)
    }

    func recordFailure(_ failure: AIFailure, accountID: UUID, model: String, apiKey: String, now: Date = Date()) {
        var record = record(for: accountID)
        if !failure.skippedNetwork {
            record.counters.requestsFailed += 1
            record.counters.lastFailure = now
            record.counters.lastFailureKind = failure.kind
        }
        if failure.kind.pausesRequests, !failure.skippedNetwork {
            record.pause = AIPause(
                failure: failure,
                scope: Self.scope(for: failure.kind),
                model: model,
                keyTag: Self.keyTag(for: apiKey),
                since: now,
                until: failure.pauseEnd(from: now)
            )
        }
        save(record, for: accountID)
    }

    /// Lets the next request go to the provider. Used by "Check again" and when the key changes.
    func clearPause(accountID: UUID) {
        var record = record(for: accountID)
        guard record.pause != nil else { return }
        record.pause = nil
        save(record, for: accountID)
    }

    func removeAll(for accountID: UUID) {
        defaults.removeObject(forKey: keyPrefix + accountID.uuidString)
    }
}

// MARK: - The one place requests pass through

/// Sends tutor requests through a provider and keeps the availability record up to date.
/// It never retries, never changes the model, and does not contact the provider while a pause applies.
struct AIGateway {
    let provider: any TutorAIProvider
    let store: AIAvailabilityStore

    init(provider: any TutorAIProvider = AIProviders.make(.openRouter), store: AIAvailabilityStore = AIAvailabilityStore()) {
        self.provider = provider
        self.store = store
    }

    func activePause(accountID: UUID, model: String, apiKey: String, now: Date = Date()) -> AIFailure? {
        guard let pause = store.activePause(accountID: accountID, model: model, apiKey: apiKey, now: now) else { return nil }
        var failure = pause.failure
        failure.skippedNetwork = true
        return failure
    }

    func reply(accountID: UUID, apiKey: String, request: AIReplyRequest) async throws -> String {
        if let paused = activePause(accountID: accountID, model: request.model, apiKey: apiKey) {
            throw paused
        }
        do {
            let text = try await provider.reply(request, apiKey: apiKey)
            store.recordSuccess(accountID: accountID)
            notifyChange()
            return text
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as AIFailure {
            store.recordFailure(failure, accountID: accountID, model: request.model, apiKey: apiKey)
            notifyChange()
            throw failure
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            let failure = AIFailure(kind: .network, statusCode: nil, providerMessage: error.localizedDescription, model: request.model)
            store.recordFailure(failure, accountID: accountID, model: request.model, apiKey: apiKey)
            notifyChange()
            throw failure
        }
    }

    func clearPause(accountID: UUID) {
        store.clearPause(accountID: accountID)
        notifyChange()
    }

    private func notifyChange() {
        NotificationCenter.default.post(name: .aiAvailabilityChanged, object: nil)
    }
}

enum AIProviders {
    static func make(_ id: AIProviderID, urlSession: URLSession = .shared) -> any TutorAIProvider {
        switch id {
        case .openRouter: return OpenRouterTutor(urlSession: urlSession)
        }
    }
}
