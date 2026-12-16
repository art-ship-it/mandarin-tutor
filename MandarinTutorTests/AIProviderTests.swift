import XCTest
@testable import MandarinTutor

/// A provider that never touches the network, for checking the gateway's behaviour.
private final class ScriptedProvider: TutorAIProvider, @unchecked Sendable {
    var id: AIProviderID { .openRouter }
    private let lock = NSLock()
    private var outcomes: [Result<String, Error>]
    private(set) var requests: [AIReplyRequest] = []

    init(_ outcomes: [Result<String, Error>]) { self.outcomes = outcomes }

    private func next(_ request: AIReplyRequest) -> Result<String, Error> {
        lock.lock()
        defer { lock.unlock() }
        requests.append(request)
        return outcomes.isEmpty ? .success("ok") : outcomes.removeFirst()
    }

    func reply(_ request: AIReplyRequest, apiKey: String) async throws -> String {
        try next(request).get()
    }
    func availableModels() async throws -> [AIModelInfo] { [] }
    func usage(apiKey: String) async throws -> AIUsageSummary { AIUsageSummary() }
}

final class AIProviderTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        suiteName = "ai-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func body(_ code: Int, _ message: String) -> Data {
        Data(#"{"error":{"code":\#(code),"message":"\#(message)"}}"#.utf8)
    }

    private func request(model: String = "openai/gpt-4o-mini") -> AIReplyRequest {
        AIReplyRequest(
            conversation: [ChatTurn(role: "user", content: "你好")],
            model: model, temperature: 0.2, maxTokens: 64, tutorContext: "Beginner"
        )
    }

    private func credits(_ model: String = "openai/gpt-4o-mini") -> AIFailure {
        OpenRouterErrorClassifier.classify(statusCode: 402, body: body(402, "Insufficient credits"), model: model)
    }

    // MARK: classification

    func testClassifiesEachProviderFailure() {
        let cases: [(Int, String, AIFailureKind)] = [
            (402, "Insufficient credits", .insufficientCredits),
            (402, "", .insufficientCredits),
            (400, "This request requires more credits, or fewer max_tokens. You requested up to 4096 tokens, but can only afford 120", .insufficientCredits),
            (401, "No auth credentials found", .authentication),
            (403, "Forbidden", .authentication),
            (403, "Input was flagged by moderation", .contentRejected),
            (429, "Rate limit exceeded", .rateLimited),
            (429, "Rate limit exceeded: free-models-per-day", .dailyFreeLimit),
            (404, "No endpoints found for x", .modelUnavailable),
            (400, "x is not a valid model ID", .modelUnavailable),
            (400, "Bad request", .badRequest),
            (408, "", .serviceUnavailable),
            (502, "", .serviceUnavailable),
            (503, "", .serviceUnavailable)
        ]
        for (status, message, expected) in cases {
            let failure = OpenRouterErrorClassifier.classify(statusCode: status, body: body(status, message), model: "m/x")
            XCTAssertEqual(failure.kind, expected, "HTTP \(status) “\(message)”")
        }
    }

    func testErrorInsideASuccessfulResponseIsClassified() {
        let failure = OpenRouterErrorClassifier.classify(statusCode: 200, body: body(402, "Insufficient credits"), model: "m/x")
        XCTAssertEqual(failure.kind, .insufficientCredits)
        XCTAssertEqual(failure.statusCode, 402)
        let stringCode = Data(#"{"error":{"code":"429","message":"Rate limit exceeded"}}"#.utf8)
        XCTAssertEqual(OpenRouterErrorClassifier.classify(statusCode: 200, body: stringCode, model: "m/x").kind, .rateLimited)
    }

    func testRetryAfterHeaderIsKept() {
        let failure = OpenRouterErrorClassifier.classify(statusCode: 429, body: Data(), model: "m/x", retryAfterHeader: "30")
        XCTAssertEqual(failure.retryAfter, 30)
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(failure.pauseEnd(from: now), now.addingTimeInterval(30))
    }

    func testDailyFreeLimitPausesUntilMidnightUTC() throws {
        let failure = OpenRouterErrorClassifier.classify(
            statusCode: 429, body: body(429, "free-models-per-day"), model: "a/b:free")
        let now = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14 22:13:20 UTC
        let end = try XCTUnwrap(failure.pauseEnd(from: now))
        XCTAssertEqual(end.timeIntervalSince1970, 1_700_006_400, accuracy: 1) // 2023-11-15 00:00:00 UTC
    }

    func testCreditMessageExplainsTheCauseAndTheOptions() {
        let text = credits("openai/gpt-4o-mini").userMessage
        XCTAssertTrue(text.contains("enough credits"))
        XCTAssertTrue(text.contains("openai/gpt-4o-mini"))
        XCTAssertTrue(text.contains(":free"))
        XCTAssertTrue(text.contains("never changes your model"))
        XCTAssertTrue(text.contains("offline feature"))
    }

    func testFailureNeverContainsTheKey() {
        let failure = OpenRouterErrorClassifier.classify(statusCode: 401, body: body(401, "bad"), model: "m/x")
        XCTAssertFalse(failure.userMessage.contains("sk-or"))
    }

    func testFreeModelDetectionAndPricingDecoding() throws {
        let json = Data("""
        {"data":[
          {"id":"meta/llama:free","name":"Llama","context_length":8000,"pricing":{"prompt":"0","completion":"0"}},
          {"id":"vendor/zero","name":"Zero","pricing":{"prompt":"0","completion":"0.0"}},
          {"id":"openai/paid","name":"Paid","pricing":{"prompt":"0.0000001","completion":"0.0000004"}},
          {"id":"odd/none","name":"No price"}
        ]}
        """.utf8)
        struct Wrapper: Decodable { let data: [OpenRouterAvailableModel] }
        let models = try JSONDecoder().decode(Wrapper.self, from: json).data.map(\.info)
        XCTAssertEqual(models.map(\.isFree), [true, true, false, false])
    }

    func testUsageParsing() throws {
        let json = Data(#"{"data":{"label":"k","usage":1.5,"limit":5,"limit_remaining":3.5,"is_free_tier":false,"free_model_daily_requests":{"used":4,"limit":50,"remaining":46}}}"#.utf8)
        let usage = try OpenRouterTutor.parseUsage(json)
        XCTAssertEqual(usage.creditsUsed, 1.5)
        XCTAssertEqual(usage.keyCreditsRemaining, 3.5)
        XCTAssertEqual(usage.freeRequestsRemainingToday, 46)
        XCTAssertFalse(usage.keyLimitExhausted)
        let empty = try OpenRouterTutor.parseUsage(Data(#"{"data":{"limit":null,"limit_remaining":0}}"#.utf8))
        XCTAssertTrue(empty.keyLimitExhausted)
        XCTAssertNil(empty.keyCreditLimit)
    }

    // MARK: the gateway and its pause

    func testInsufficientCreditsStopsAllFurtherRequestsAndNeverRetries() async {
        let provider = ScriptedProvider([.failure(credits())])
        let gateway = AIGateway(provider: provider, store: AIAvailabilityStore(defaults: defaults))
        let learner = UUID()

        for attempt in 1...5 {
            do {
                _ = try await gateway.reply(accountID: learner, apiKey: "key-a", request: request())
                XCTFail("attempt \(attempt) should fail")
            } catch let failure as AIFailure {
                XCTAssertEqual(failure.kind, .insufficientCredits)
                XCTAssertEqual(failure.skippedNetwork, attempt > 1)
            } catch {
                XCTFail("\(error)")
            }
        }
        XCTAssertEqual(provider.requests.count, 1, "only the first attempt may reach the provider")
    }

    func testPauseSurvivesRestartButIsPerLearner() async {
        let first = ScriptedProvider([.failure(credits())])
        let learner = UUID()
        _ = try? await AIGateway(provider: first, store: AIAvailabilityStore(defaults: defaults))
            .reply(accountID: learner, apiKey: "key-a", request: request())

        let restarted = ScriptedProvider([])
        let gateway = AIGateway(provider: restarted, store: AIAvailabilityStore(defaults: defaults))
        XCTAssertNotNil(gateway.activePause(accountID: learner, model: "openai/gpt-4o-mini", apiKey: "key-a"))
        XCTAssertNil(gateway.activePause(accountID: UUID(), model: "openai/gpt-4o-mini", apiKey: "key-a"),
                     "another learner is not affected")
        _ = try? await gateway.reply(accountID: learner, apiKey: "key-a", request: request())
        XCTAssertTrue(restarted.requests.isEmpty)
    }

    func testChoosingAnotherModelOrKeyAllowsOneNewAttempt() async throws {
        let provider = ScriptedProvider([.failure(credits()), .success("free reply")])
        let gateway = AIGateway(provider: provider, store: AIAvailabilityStore(defaults: defaults))
        let learner = UUID()
        _ = try? await gateway.reply(accountID: learner, apiKey: "key-a", request: request())

        XCTAssertNil(gateway.activePause(accountID: learner, model: "meta/llama:free", apiKey: "key-a"))
        let reply = try await gateway.reply(accountID: learner, apiKey: "key-a", request: request(model: "meta/llama:free"))
        XCTAssertEqual(reply, "free reply")
        XCTAssertEqual(provider.requests.last?.model, "meta/llama:free")
        XCTAssertNil(AIAvailabilityStore(defaults: defaults).record(for: learner).pause, "success clears the pause")

        let again = ScriptedProvider([.failure(credits())])
        let other = AIGateway(provider: again, store: AIAvailabilityStore(defaults: defaults))
        _ = try? await other.reply(accountID: learner, apiKey: "key-a", request: request())
        XCTAssertNil(other.activePause(accountID: learner, model: "openai/gpt-4o-mini", apiKey: "key-b"),
                     "a different key lifts the pause")
    }

    func testTheModelIsNeverSwitchedAutomatically() async {
        let provider = ScriptedProvider([.failure(credits()), .failure(credits("meta/llama:free"))])
        let gateway = AIGateway(provider: provider, store: AIAvailabilityStore(defaults: defaults))
        let learner = UUID()
        _ = try? await gateway.reply(accountID: learner, apiKey: "k", request: request())
        _ = try? await gateway.reply(accountID: learner, apiKey: "k", request: request())
        XCTAssertEqual(provider.requests.map(\.model), ["openai/gpt-4o-mini"])
    }

    func testClearingThePauseLetsTheNextRequestThrough() async throws {
        let provider = ScriptedProvider([.failure(credits()), .success("back")])
        let gateway = AIGateway(provider: provider, store: AIAvailabilityStore(defaults: defaults))
        let learner = UUID()
        _ = try? await gateway.reply(accountID: learner, apiKey: "k", request: request())
        gateway.clearPause(accountID: learner)
        let reply = try await gateway.reply(accountID: learner, apiKey: "k", request: request())
        XCTAssertEqual(reply, "back")
        XCTAssertEqual(provider.requests.count, 2)
    }

    func testRateLimitPauseExpires() {
        let store = AIAvailabilityStore(defaults: defaults)
        let learner = UUID()
        let now = Date(timeIntervalSince1970: 2_000_000)
        let failure = OpenRouterErrorClassifier.classify(statusCode: 429, body: Data(), model: "m/x", retryAfterHeader: "45")
        store.recordFailure(failure, accountID: learner, model: "m/x", apiKey: "k", now: now)
        XCTAssertNotNil(store.activePause(accountID: learner, model: "m/x", apiKey: "k", now: now.addingTimeInterval(30)))
        XCTAssertNil(store.activePause(accountID: learner, model: "m/x", apiKey: "k", now: now.addingTimeInterval(46)))
    }

    func testAuthenticationPauseCoversEveryModelAndDailyFreePauseOnlyFreeModels() {
        let store = AIAvailabilityStore(defaults: defaults)
        let learner = UUID()
        store.recordFailure(OpenRouterErrorClassifier.classify(statusCode: 401, body: Data(), model: "a/b"),
                            accountID: learner, model: "a/b", apiKey: "k")
        XCTAssertNotNil(store.activePause(accountID: learner, model: "c/d", apiKey: "k"))

        let other = UUID()
        store.recordFailure(OpenRouterErrorClassifier.classify(statusCode: 429, body: body(429, "free-models-per-day"), model: "a/b:free"),
                            accountID: other, model: "a/b:free", apiKey: "k")
        XCTAssertNotNil(store.activePause(accountID: other, model: "x/y:free", apiKey: "k"))
        XCTAssertNil(store.activePause(accountID: other, model: "paid/model", apiKey: "k"))
    }

    func testTransientFailuresDoNotPauseAndAreCounted() async {
        let provider = ScriptedProvider([
            .failure(OpenRouterErrorClassifier.classify(statusCode: 503, body: Data(), model: "m/x")),
            .failure(URLError(.notConnectedToInternet)),
            .success("fine")
        ])
        let store = AIAvailabilityStore(defaults: defaults)
        let gateway = AIGateway(provider: provider, store: store)
        let learner = UUID()
        for _ in 0..<3 { _ = try? await gateway.reply(accountID: learner, apiKey: "k", request: request()) }
        XCTAssertEqual(provider.requests.count, 3, "offline and server errors may simply be tried again")
        let counters = store.record(for: learner).counters
        XCTAssertEqual(counters.requestsFailed, 2)
        XCTAssertEqual(counters.requestsSucceeded, 1)
    }

    func testRemovingALearnerRemovesTheirAvailabilityRecord() {
        let store = AIAvailabilityStore(defaults: defaults)
        let learner = UUID()
        store.recordFailure(credits(), accountID: learner, model: "openai/gpt-4o-mini", apiKey: "k")
        store.removeAll(for: learner)
        XCTAssertEqual(store.record(for: learner), AIAvailabilityRecord())
    }

    func testStoredRecordHoldsNoKey() throws {
        let store = AIAvailabilityStore(defaults: defaults)
        let learner = UUID()
        store.recordFailure(credits(), accountID: learner, model: "m/x", apiKey: "sk-or-v1-secret-value")
        let raw = try XCTUnwrap(defaults.data(forKey: "ai.availability.\(learner.uuidString)"))
        XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains("secret-value"))
    }
}
