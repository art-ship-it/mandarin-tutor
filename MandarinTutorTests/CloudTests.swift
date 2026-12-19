import CoreData
import XCTest
@testable import MandarinTutor

private final class MemoryCredentials: OpenRouterCredentialStorage {
    var values: [String: Data] = [:]
    func save(_ data: Data, service: String, accountID: UUID) throws { values[service + accountID.uuidString] = data }
    func load(service: String, accountID: UUID) throws -> Data? { values[service + accountID.uuidString] }
    func delete(service: String, accountID: UUID) throws { values[service + accountID.uuidString] = nil }
}

/// Answers every request from a closure, so cloud behaviour is tested with no network.
private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?
    nonisolated(unsafe) static var seen: [URLRequest] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var request = self.request
        if request.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            request.httpBody = data
        }
        Self.seen.append(request)
        do {
            let (status, body) = try Self.handler?(request) ?? (500, Data())
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
    override func stopLoading() {}
}

final class CloudTests: XCTestCase {
    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        StubProtocol.seen = []
        return URLSession(configuration: configuration)
    }

    private func sessionJSON(email: String = "a@example.org") -> Data {
        Data("""
        {"access_token":"AT","refresh_token":"RT","expires_in":3600,"user":{"id":"11111111-1111-1111-1111-111111111111","email":"\(email)"}}
        """.utf8)
    }

    @MainActor
    private func makeService(credentials: MemoryCredentials = MemoryCredentials()) -> CloudService {
        CloudService(
            session: makeSession(),
            credentials: credentials,
            defaults: UserDefaults(suiteName: "cloud.tests.\(UUID().uuidString)")!
        )
    }

    // MARK: settings and versions (pure)

    func testOnlyHttpsAddressesAreAcceptedForTheAIEndpoint() {
        XCTAssertTrue(PlatformSettings.isAcceptableBaseURL("https://openrouter.ai/api/v1"))
        XCTAssertFalse(PlatformSettings.isAcceptableBaseURL("http://openrouter.ai/api/v1"))
        XCTAssertFalse(PlatformSettings.isAcceptableBaseURL("https://user:pw@example.org/v1"))
        XCTAssertFalse(PlatformSettings.isAcceptableBaseURL("https://localhost/v1"))
        XCTAssertFalse(PlatformSettings.isAcceptableBaseURL("file:///etc/passwd"))
        XCTAssertFalse(PlatformSettings.isAcceptableBaseURL("https://example.org/v1?x=1"))
    }

    func testBadServerSettingsAreIgnored() {
        let settings = PlatformSettings.from(rows: [
            ("ai_base_url", "http://evil.example"), ("latest_version", "1.2.0"), ("announcement", "Hello")
        ])
        XCTAssertEqual(settings.aiBaseURL, PlatformSettings.defaultAIBaseURL)
        XCTAssertEqual(settings.latestVersion, "1.2.0")
        XCTAssertEqual(PlatformSettings.from(rows: [("ai_base_url", "https://example.org/v1/")]).aiBaseURL, "https://example.org/v1")
    }

    func testVersionsCompareNumerically() throws {
        XCTAssertLessThan(try XCTUnwrap(AppVersion("1.0.9")), try XCTUnwrap(AppVersion("1.0.10")))
        XCTAssertEqual(AppVersion("1.0"), AppVersion("1.0.0"))
        XCTAssertNil(AppVersion("one.two"))
        var settings = PlatformSettings()
        settings.latestVersion = "1.1.0"
        XCTAssertNotNil(UpdateCheck.availableUpdate(installed: "1.0.0", settings: settings))
        XCTAssertNil(UpdateCheck.availableUpdate(installed: "1.1.0", settings: settings))
        XCTAssertNil(UpdateCheck.availableUpdate(installed: "1.0.0", settings: PlatformSettings()))
    }

    // MARK: requests

    @MainActor
    func testRequestsCarryTheKeyAndEncodeTimestampsSafely() throws {
        let config = CloudConfig.production
        let request = try CloudService.makeRequest(
            config: config, method: "GET", path: "/rest/v1/learner_records",
            query: [("synced_at", "gt.2026-12-18T10:00:00.123456+00:00")], bearer: "TOKEN"
        )
        let text = try XCTUnwrap(request.url?.absoluteString)
        XCTAssertTrue(text.contains("%2B00%3A00"), "A + in a timestamp must be percent-encoded: \(text)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), config.publishableKey)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer TOKEN")
        XCTAssertFalse(config.publishableKey.contains("secret"))
    }

    // MARK: sign in

    @MainActor
    func testSignInKeepsTheSessionInTheKeychainNotThePassword() async throws {
        let credentials = MemoryCredentials()
        let cloud = makeService(credentials: credentials)
        StubProtocol.handler = { request in
            if request.url?.path == "/auth/v1/token" { return (200, self.sessionJSON()) }
            return (200, Data("false".utf8))
        }
        try await cloud.signIn(email: "a@example.org", password: "hunter22")
        XCTAssertTrue(cloud.isSignedIn)
        XCTAssertEqual(cloud.email, "a@example.org")
        let stored = try XCTUnwrap(credentials.values.values.first.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertFalse(stored.contains("hunter22"), "The password must never be stored")
        // A new service instance restores the sign-in.
        let again = CloudService(session: makeSession(), credentials: credentials,
                                 defaults: UserDefaults(suiteName: "cloud.tests.\(UUID().uuidString)")!)
        XCTAssertTrue(again.isSignedIn)
        await again.signOut()
        XCTAssertFalse(again.isSignedIn)
        XCTAssertTrue(credentials.values.isEmpty)
    }

    @MainActor
    func testSignUpReportsWhenEmailConfirmationIsNeeded() async throws {
        let cloud = makeService()
        StubProtocol.handler = { _ in (200, Data("""
        {"id":"11111111-1111-1111-1111-111111111111","email":"a@example.org"}
        """.utf8)) }
        let outcome = try await cloud.signUp(email: "a@example.org", password: "hunter22")
        XCTAssertEqual(outcome, .confirmationRequired)
        XCTAssertFalse(cloud.isSignedIn)
    }

    @MainActor
    func testWrongPasswordGivesAPlainMessage() async {
        let cloud = makeService()
        StubProtocol.handler = { _ in (400, Data(#"{"error_description":"Invalid login credentials"}"#.utf8)) }
        do {
            try await cloud.signIn(email: "a@example.org", password: "nope")
            XCTFail("Should have failed")
        } catch {
            XCTAssertEqual(error.localizedDescription, "That email and password do not match.")
        }
    }

    @MainActor
    func testOfflineIsReportedAsOfflineNotAsAFailure() async {
        let cloud = makeService()
        StubProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        do {
            try await cloud.signIn(email: "a@example.org", password: "hunter22")
            XCTFail("Should have failed")
        } catch {
            XCTAssertEqual(error as? CloudError, .offline)
        }
    }

    // MARK: administrator

    @MainActor
    func testAdministratorCodeIsCheckedByTheServerAndNeverInTheApp() async throws {
        let cloud = makeService()
        StubProtocol.handler = { request in
            if request.url?.path == "/auth/v1/token" { return (200, self.sessionJSON()) }
            if request.url?.path.hasSuffix("claim_admin") == true {
                let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                return (200, Data((body.contains("1234") ? "true" : "false").utf8))
            }
            return (200, Data("false".utf8))
        }
        try await cloud.signIn(email: "a@example.org", password: "hunter22")
        let wrong = try await cloud.claimAdmin(code: "0000")
        XCTAssertFalse(wrong)
        XCTAssertFalse(cloud.isAdmin)
        let right = try await cloud.claimAdmin(code: "1234")
        XCTAssertTrue(right)
        XCTAssertTrue(cloud.isAdmin)
    }

    @MainActor
    func testAdministratorListsDecode() async throws {
        let cloud = makeService()
        let id = "22222222-2222-2222-2222-222222222222"
        StubProtocol.handler = { request in
            if request.url?.path == "/auth/v1/token" { return (200, self.sessionJSON()) }
            if request.url?.path.hasSuffix("admin_list_profiles") == true {
                return (200, Data("""
                [{"profile_id":"\(id)","owner":"11111111-1111-1111-1111-111111111111","owner_email":"a@example.org",
                  "display_name":"Mina","learning_level":"Advanced","has_pin":false,"created_at":"2026-12-18T10:00:00+00:00",
                  "words_total":120,"words_mastered":30,"study_seconds":7200,"study_days":9,"streak_days":4,
                  "lessons_done":5,"attempts_total":200,"attempts_correct":150,"milestones":7,"course_day":5,
                  "last_active":"2026-12-18T10:00:00.5+00:00"}]
                """.utf8))
            }
            return (200, Data("{\"accounts\":2,\"profiles\":3,\"admins\":1,\"records\":40,\"study_seconds\":9000,\"words_total\":500}".utf8))
        }
        try await cloud.signIn(email: "a@example.org", password: "hunter22")
        let rows = try await cloud.adminLearners()
        XCTAssertEqual(rows.first?.displayName, "Mina")
        XCTAssertEqual(rows.first?.accuracyPercent, 75)
        let overview = try await cloud.adminOverview()
        XCTAssertEqual(overview.profiles, 3)
    }

    // MARK: records

    @MainActor
    func testPullAndPushRecords() async throws {
        let cloud = makeService()
        let profile = UUID()
        StubProtocol.handler = { request in
            if request.url?.path == "/auth/v1/token" { return (200, self.sessionJSON()) }
            if request.httpMethod == "GET" {
                return (200, Data("""
                [{"profile_id":"\(profile.uuidString.lowercased())","kind":"vocabulary","record_id":"r1",
                  "payload":{"a":1},"updated_at":"2026-12-18T10:00:00+00:00","synced_at":"2026-12-18T10:00:01.123456+00:00","deleted":false}]
                """.utf8))
            }
            return (200, Data("1".utf8))
        }
        try await cloud.signIn(email: "a@example.org", password: "hunter22")
        let pulled = try await cloud.pullRecords(profileID: profile, after: "2026-12-18T09:00:00.1+00:00")
        XCTAssertEqual(pulled.count, 1)
        XCTAssertEqual(pulled[0].syncedAt, "2026-12-18T10:00:01.123456+00:00")
        let records = (0..<250).map {
            SyncRecord(profileID: profile, kind: "vocabulary", recordID: "r\($0)", payload: Data("{}".utf8), updatedAt: Date())
        }
        StubProtocol.seen = []
        try await cloud.pushRecords(records)
        let pushes = StubProtocol.seen.filter { $0.url?.path.hasSuffix("sync_push") == true }
        XCTAssertEqual(pushes.count, 3, "250 records go in batches of 100")
    }

    @MainActor
    func testCloudDeletionIsQueuedUntilItCanBeDone() async throws {
        let cloud = makeService()
        let id = UUID()
        await cloud.deleteProfileWhenPossible(id)  // not signed in yet
        XCTAssertEqual(cloud.pendingProfileDeletes, [id])
        StubProtocol.handler = { request in
            if request.url?.path == "/auth/v1/token" { return (200, self.sessionJSON()) }
            return (204, Data())
        }
        try await cloud.signIn(email: "a@example.org", password: "hunter22")
        await cloud.flushPendingDeletes()
        XCTAssertTrue(cloud.pendingProfileDeletes.isEmpty)
        XCTAssertTrue(StubProtocol.seen.contains { $0.httpMethod == "DELETE" && ($0.url?.absoluteString.contains(id.uuidString.lowercased()) == true) })
    }

    // MARK: sync building and merging

    @MainActor
    func testChangedRecordsOnlyIncludeWhatChangedAndPutVocabularyFirst() throws {
        let controller = try PersistenceController(inMemory: true)
        let accounts = AccountRepository(context: controller.viewContext)
        let learning = LearningRepository(context: controller.viewContext)
        let learner = try accounts.createAccount(name: "Mina")
        let old = try learning.addVocabulary(for: learner.id, simplified: "你好", pinyin: "nǐ hǎo", meaning: "hello")
        _ = old
        let snapshot = try accounts.exportSnapshot(for: learner.id)
        let first = CloudSyncEngine.changedRecords(in: snapshot, since: nil, profileID: learner.id, deviceID: "dev-1")
        XCTAssertEqual(first.first?.kind, "vocabulary")
        XCTAssertEqual(CloudSyncEngine.deviceID(in: try XCTUnwrap(first.first?.payload)), "dev-1")
        let later = CloudSyncEngine.changedRecords(in: snapshot, since: Date().addingTimeInterval(3_600), profileID: learner.id, deviceID: "dev-1")
        XCTAssertTrue(later.filter { $0.kind == "vocabulary" }.isEmpty, "Nothing changed after that moment")
    }

    @MainActor
    func testOlderCloudCopiesNeverOverwriteNewerLocalProgress() throws {
        let controller = try PersistenceController(inMemory: true)
        let accounts = AccountRepository(context: controller.viewContext)
        let learning = LearningRepository(context: controller.viewContext)
        let learner = try accounts.createAccount(name: "Mina")
        let item = try learning.addVocabulary(for: learner.id, simplified: "你好", pinyin: "nǐ hǎo", meaning: "hello")
        let snapshot = try accounts.exportSnapshot(for: learner.id)
        let local = try XCTUnwrap(snapshot.vocabulary.first)
        item.reviewCount = 9
        item.lastReviewedAt = Date().addingTimeInterval(100)
        try controller.viewContext.save()

        // The same word, as another device saw it earlier (different id, fewer reviews).
        let remote = ExportedVocabularyItem(
            id: UUID(), simplified: "你好", traditional: nil, pinyin: "nǐ hǎo", meaning: "hello", partOfSpeech: nil, topic: nil,
            exampleSentence: "", exampleTranslation: "", notes: "", status: local.status,
            createdAt: local.createdAt, nextReviewAt: local.nextReviewAt, lastReviewedAt: local.createdAt,
            reviewCount: 1, correctStreak: 0
        )
        var batch = CloudRecordBatch()
        batch.vocabulary = [remote]
        try accounts.mergeCloudRecords(batch, profile: snapshot.profile, into: learner.id)

        let after = try accounts.exportSnapshot(for: learner.id)
        XCTAssertEqual(after.vocabulary.count, 1, "The same word must not be duplicated")
        XCTAssertEqual(after.vocabulary.first?.id, local.id, "Local ids never change")
        XCTAssertEqual(after.vocabulary.first?.reviewCount, 9, "Newer local progress must win")
    }

    @MainActor
    func testStudyDaysFromTwoDevicesDoNotDoubleCount() throws {
        let controller = try PersistenceController(inMemory: true)
        let accounts = AccountRepository(context: controller.viewContext)
        let learning = LearningRepository(context: controller.viewContext)
        let learner = try accounts.createAccount(name: "Mina")
        try learning.recordStudyTime(for: learner.id, seconds: 100)
        let snapshot = try accounts.exportSnapshot(for: learner.id)
        var batch = CloudRecordBatch()
        batch.studyDays = [ExportedStudyDay(id: UUID(), day: Date(), seconds: 400)]
        try accounts.mergeCloudRecords(batch, profile: snapshot.profile, into: learner.id)
        let days = try accounts.exportSnapshot(for: learner.id).studyDays ?? []
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.seconds, 400)
    }

    @MainActor
    func testDeletingALearnerRemovesTheCloudSyncStateToo() throws {
        let suite = UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
        let store = LearnerLocalStore(defaults: suite)
        let id = UUID()
        try store.save(CloudSyncState(enabled: true), CloudSyncEngine.stateName, for: id)
        try LearnerDataEraser.eraseDeviceData(for: id, localStore: store, keyStore: OpenRouterKeyStore(storage: MemoryCredentials()))
        XCTAssertNil(store.load(CloudSyncState.self, CloudSyncEngine.stateName, for: id))
    }
}
