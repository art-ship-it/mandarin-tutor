import Foundation

/// Where the cloud lives. The URL and the publishable key are public by design: they only identify
/// the project, and every table is protected by row level security (see supabase/migrations).
struct CloudConfig: Equatable {
    let url: URL
    let publishableKey: String

    static let production = CloudConfig(
        url: URL(string: "https://awydavpzwhvothrjiohd.supabase.co")!,
        publishableKey: "sb_publishable_s9Z4M6LMqNPp5UOvNU0NXw_2JEi63dt"
    )
}

enum CloudError: LocalizedError, Equatable {
    case notSignedIn
    case offline
    case server(status: Int, message: String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Sign in to your cloud account first."
        case .offline: return "No internet connection. Your changes are kept on this iPad and will sync when you are back online."
        case .server(_, let message): return message
        case .badResponse: return "The cloud sent a response the app could not read."
        }
    }

    var isOffline: Bool { self == .offline }
}

struct CloudTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: String
    var email: String
}

enum SignUpOutcome: Equatable {
    case signedIn
    /// The project asks new people to confirm their email address before the first sign-in.
    case confirmationRequired
}

struct CloudHTTPResponse {
    let status: Int
    let data: Data
}

/// One synced record exchanged with the cloud.
struct SyncRecord: Equatable {
    var profileID: UUID
    var kind: String
    var recordID: String
    /// A JSON object.
    var payload: Data
    var updatedAt: Date
    var deleted = false
}

struct RemoteRecord: Equatable {
    var profileID: UUID
    var kind: String
    var recordID: String
    var payload: Data
    var updatedAt: Date
    var syncedAt: String
    var deleted: Bool
}

struct ProfileStatsUpload: Equatable {
    var wordsTotal = 0
    var wordsMastered = 0
    var studySeconds = 0
    var studyDays = 0
    var streakDays = 0
    var lessonsDone = 0
    var attemptsTotal = 0
    var attemptsCorrect = 0
    var milestones = 0
    var courseDay = 0
    var lastActive: Date?
}

struct AdminOverview: Decodable, Equatable {
    let accounts: Int
    let profiles: Int
    let admins: Int
    let records: Int
    let studySeconds: Int
    let wordsTotal: Int

    enum CodingKeys: String, CodingKey {
        case accounts, profiles, admins, records
        case studySeconds = "study_seconds"
        case wordsTotal = "words_total"
    }
}

struct AdminLearnerRow: Decodable, Equatable, Identifiable {
    let profileID: UUID
    let owner: UUID
    let ownerEmail: String?
    let displayName: String
    let learningLevel: String
    let hasPin: Bool
    let wordsTotal: Int
    let wordsMastered: Int
    let studySeconds: Int
    let studyDays: Int
    let streakDays: Int
    let lessonsDone: Int
    let attemptsTotal: Int
    let attemptsCorrect: Int
    let milestones: Int
    let courseDay: Int
    let lastActive: String?

    var id: UUID { profileID }

    var accuracyPercent: Int {
        attemptsTotal == 0 ? 0 : Int((Double(attemptsCorrect) / Double(attemptsTotal) * 100).rounded())
    }

    enum CodingKeys: String, CodingKey {
        case profileID = "profile_id"
        case owner
        case ownerEmail = "owner_email"
        case displayName = "display_name"
        case learningLevel = "learning_level"
        case hasPin = "has_pin"
        case wordsTotal = "words_total"
        case wordsMastered = "words_mastered"
        case studySeconds = "study_seconds"
        case studyDays = "study_days"
        case streakDays = "streak_days"
        case lessonsDone = "lessons_done"
        case attemptsTotal = "attempts_total"
        case attemptsCorrect = "attempts_correct"
        case milestones
        case courseDay = "course_day"
        case lastActive = "last_active"
    }
}

/// Talks to the Supabase project over plain HTTPS. It keeps the sign-in in the Keychain, refreshes
/// it when it is about to expire, and never stores the password.
@MainActor
final class CloudService: ObservableObject {
    @Published private(set) var tokens: CloudTokens?
    @Published private(set) var isAdmin = false
    @Published private(set) var settings = PlatformSettings.cached()

    let config: CloudConfig
    private let session: URLSession
    private let credentials: any OpenRouterCredentialStorage
    private let credentialService = "art.shipit.MandarinTutor.cloud"
    private let credentialAccount = UUID(uuidString: "00000000-0000-0000-0000-00000000C10D")!
    private let defaults: UserDefaults

    var isSignedIn: Bool { tokens != nil }
    var email: String? { tokens?.email }

    init(
        config: CloudConfig = .production,
        session: URLSession = .shared,
        credentials: any OpenRouterCredentialStorage = KeychainCredentialStorage(),
        defaults: UserDefaults = .standard
    ) {
        self.config = config
        self.session = session
        self.credentials = credentials
        self.defaults = defaults
        if let data = try? credentials.load(service: credentialService, accountID: credentialAccount),
           let saved = try? JSONDecoder.learner.decode(CloudTokens.self, from: data) {
            tokens = saved
        }
    }

    // MARK: sign in and out

    func signUp(email: String, password: String) async throws -> SignUpOutcome {
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        let response = try await send("POST", "/auth/v1/signup", body: body, bearer: nil)
        let object = try Self.object(from: response.data)
        if object["access_token"] != nil {
            try store(session: object, fallbackEmail: email)
            return .signedIn
        }
        return .confirmationRequired
    }

    func signIn(email: String, password: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        let response = try await send("POST", "/auth/v1/token", query: [("grant_type", "password")], body: body, bearer: nil)
        try store(session: try Self.object(from: response.data), fallbackEmail: email)
        await refreshAdminStatus()
    }

    func sendPasswordReset(email: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["email": email])
        _ = try await send("POST", "/auth/v1/recover", body: body, bearer: nil)
    }

    /// Signs out on this iPad. Learner data stays on the device; it just stops syncing.
    func signOut() async {
        if let token = tokens?.accessToken {
            _ = try? await send("POST", "/auth/v1/logout", bearer: token)
        }
        clearSession()
    }

    private func clearSession() {
        tokens = nil
        isAdmin = false
        try? credentials.delete(service: credentialService, accountID: credentialAccount)
    }

    private func store(session object: [String: Any], fallbackEmail: String) throws {
        guard let access = object["access_token"] as? String,
              let refresh = object["refresh_token"] as? String,
              let user = object["user"] as? [String: Any],
              let userID = user["id"] as? String
        else { throw CloudError.badResponse }
        let lifetime = (object["expires_in"] as? Double) ?? 3_600
        let value = CloudTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(lifetime),
            userID: userID,
            email: (user["email"] as? String) ?? fallbackEmail
        )
        tokens = value
        try? credentials.save(try JSONEncoder.learner.encode(value), service: credentialService, accountID: credentialAccount)
    }

    private func validAccessToken() async throws -> String {
        guard let current = tokens else { throw CloudError.notSignedIn }
        if current.expiresAt.timeIntervalSinceNow > 60 { return current.accessToken }
        let body = try JSONSerialization.data(withJSONObject: ["refresh_token": current.refreshToken])
        do {
            let response = try await send("POST", "/auth/v1/token", query: [("grant_type", "refresh_token")], body: body, bearer: nil)
            try store(session: try Self.object(from: response.data), fallbackEmail: current.email)
        } catch CloudError.server(let status, _) where status == 400 || status == 401 {
            clearSession()
            throw CloudError.notSignedIn
        }
        guard let refreshed = tokens else { throw CloudError.notSignedIn }
        return refreshed.accessToken
    }

    // MARK: requests

    /// A request with the signed-in user's token.
    func authed(
        _ method: String,
        _ path: String,
        query: [(String, String)] = [],
        body: Data? = nil,
        headers: [String: String] = [:]
    ) async throws -> CloudHTTPResponse {
        let token = try await validAccessToken()
        return try await send(method, path, query: query, body: body, bearer: token, headers: headers)
    }

    func rpc(_ name: String, _ parameters: [String: Any] = [:]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: parameters)
        return try await authed("POST", "/rest/v1/rpc/\(name)", body: body).data
    }

    func send(
        _ method: String,
        _ path: String,
        query: [(String, String)] = [],
        body: Data? = nil,
        bearer: String?,
        headers: [String: String] = [:]
    ) async throws -> CloudHTTPResponse {
        let request = try Self.makeRequest(
            config: config, method: method, path: path, query: query, body: body, bearer: bearer, headers: headers
        )
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where Self.offlineCodes.contains(error.code) {
            throw CloudError.offline
        }
        guard let http = response as? HTTPURLResponse else { throw CloudError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw CloudError.server(status: http.statusCode, message: Self.message(from: data, status: http.statusCode))
        }
        return CloudHTTPResponse(status: http.statusCode, data: data)
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
        .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff
    ]

    /// Builds a request. Query values are percent-encoded strictly so a "+" in a timestamp survives.
    static func makeRequest(
        config: CloudConfig,
        method: String,
        path: String,
        query: [(String, String)] = [],
        body: Data? = nil,
        bearer: String?,
        headers: [String: String] = [:]
    ) throws -> URLRequest {
        var text = config.url.absoluteString + path
        if !query.isEmpty {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            text += "?" + query.map { name, value in
                "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }.joined(separator: "&")
        }
        guard let url = URL(string: text) else { throw CloudError.badResponse }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(config.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(bearer ?? config.publishableKey)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    static func object(from data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CloudError.badResponse
        }
        return object
    }

    static func message(from data: Data, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["msg", "message", "error_description", "error"] {
                if let text = object[key] as? String, !text.isEmpty { return friendly(text, status: status) }
            }
        }
        return "The cloud reported an error (\(status))."
    }

    private static func friendly(_ text: String, status: Int) -> String {
        let lower = text.lowercased()
        if lower.contains("invalid login") { return "That email and password do not match." }
        if lower.contains("already registered") || lower.contains("already been registered") {
            return "That email already has an account. Sign in instead."
        }
        if lower.contains("email not confirmed") { return "Confirm your email address first, using the link we sent you." }
        if lower.contains("password") && lower.contains("character") { return "Use a longer password (at least 6 characters)." }
        if lower.contains("rate limit") || status == 429 { return "Too many tries. Wait a little and try again." }
        if lower.contains("too many attempts") { return "Too many wrong codes. Try again in an hour." }
        if lower.contains("administrators only") { return "Only administrators can do that." }
        return text
    }

    // MARK: platform settings (public, no sign-in needed)

    func refreshPlatformSettings() async {
        guard let response = try? await send("GET", "/rest/v1/platform_settings", query: [("select", "key,value")], bearer: nil),
              let rows = try? JSONSerialization.jsonObject(with: response.data) as? [[String: Any]]
        else { return }
        let pairs = rows.compactMap { row -> (key: String, value: String)? in
            guard let key = row["key"] as? String, let value = row["value"] as? String else { return nil }
            return (key, value)
        }
        guard !pairs.isEmpty else { return }
        let fresh = PlatformSettings.from(rows: pairs)
        fresh.cache(defaults: defaults)
        settings = fresh
    }

    // MARK: profiles and records

    func upsertProfile(id: UUID, name: String, level: String, hasPIN: Bool) async throws {
        guard let userID = tokens?.userID else { throw CloudError.notSignedIn }
        let row: [String: Any] = [
            "id": id.uuidString.lowercased(), "owner": userID, "display_name": String(name.prefix(60)),
            "learning_level": String(level.prefix(40)), "has_pin": hasPIN
        ]
        let body = try JSONSerialization.data(withJSONObject: [row])
        _ = try await authed(
            "POST", "/rest/v1/profiles", query: [("on_conflict", "id")], body: body,
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    func deleteProfile(id: UUID) async throws {
        _ = try await authed("DELETE", "/rest/v1/profiles", query: [("id", "eq.\(id.uuidString.lowercased())")])
    }

    private static let pendingKey = "cloud.pendingProfileDeletes"

    var pendingProfileDeletes: [UUID] {
        (defaults.stringArray(forKey: Self.pendingKey) ?? []).compactMap(UUID.init(uuidString:))
    }

    /// Deletes a learner's cloud copy now, or remembers to do it as soon as the iPad is online and signed in.
    func deleteProfileWhenPossible(_ id: UUID) async {
        var pending = pendingProfileDeletes
        if !pending.contains(id) { pending.append(id) }
        defaults.set(pending.map(\.uuidString), forKey: Self.pendingKey)
        await flushPendingDeletes()
    }

    func flushPendingDeletes() async {
        guard isSignedIn else { return }
        var remaining = pendingProfileDeletes
        for id in remaining {
            do {
                try await deleteProfile(id: id)
                remaining.removeAll { $0 == id }
            } catch {
                break
            }
        }
        defaults.set(remaining.map(\.uuidString), forKey: Self.pendingKey)
    }

    func deleteMyAccount() async throws {
        _ = try await rpc("delete_my_account")
        clearSession()
    }

    func pushRecords(_ records: [SyncRecord]) async throws {
        let formatter = ISO8601DateFormatter()
        for start in stride(from: 0, to: records.count, by: 100) {
            let chunk = records[start..<min(start + 100, records.count)]
            let items: [[String: Any]] = try chunk.map { record in
                let payload = try JSONSerialization.jsonObject(with: record.payload, options: [.fragmentsAllowed])
                return [
                    "profile_id": record.profileID.uuidString.lowercased(), "kind": record.kind,
                    "record_id": record.recordID, "payload": payload,
                    "updated_at": formatter.string(from: record.updatedAt), "deleted": record.deleted
                ]
            }
            _ = try await rpc("sync_push", ["records": items])
        }
    }

    func pullRecords(profileID: UUID, after cursor: String?, limit: Int = 200) async throws -> [RemoteRecord] {
        var query: [(String, String)] = [
            ("profile_id", "eq.\(profileID.uuidString.lowercased())"),
            ("order", "synced_at.asc"), ("limit", String(limit))
        ]
        if let cursor { query.append(("synced_at", "gt.\(cursor)")) }
        let response = try await authed("GET", "/rest/v1/learner_records", query: query)
        guard let rows = try? JSONSerialization.jsonObject(with: response.data) as? [[String: Any]] else {
            throw CloudError.badResponse
        }
        return try rows.map { row in
            guard let profile = (row["profile_id"] as? String).flatMap(UUID.init(uuidString:)),
                  let kind = row["kind"] as? String,
                  let recordID = row["record_id"] as? String,
                  let payload = row["payload"],
                  let updated = row["updated_at"] as? String,
                  let synced = row["synced_at"] as? String
            else { throw CloudError.badResponse }
            return RemoteRecord(
                profileID: profile, kind: kind, recordID: recordID,
                payload: try JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed]),
                updatedAt: Self.parseDate(updated) ?? Date(), syncedAt: synced,
                deleted: (row["deleted"] as? Bool) ?? false
            )
        }
    }

    func uploadStats(profileID: UUID, _ stats: ProfileStatsUpload) async throws {
        var row: [String: Any] = [
            "profile_id": profileID.uuidString.lowercased(), "words_total": stats.wordsTotal,
            "words_mastered": stats.wordsMastered, "study_seconds": stats.studySeconds,
            "study_days": stats.studyDays, "streak_days": stats.streakDays, "lessons_done": stats.lessonsDone,
            "attempts_total": stats.attemptsTotal, "attempts_correct": stats.attemptsCorrect,
            "milestones": stats.milestones, "course_day": stats.courseDay,
            "updated_at": ISO8601DateFormatter().string(from: Date())
        ]
        if let last = stats.lastActive { row["last_active"] = ISO8601DateFormatter().string(from: last) }
        let body = try JSONSerialization.data(withJSONObject: [row])
        _ = try await authed(
            "POST", "/rest/v1/profile_stats", query: [("on_conflict", "profile_id")], body: body,
            headers: ["Prefer": "resolution=merge-duplicates,return=minimal"]
        )
    }

    static func parseDate(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }

    // MARK: administrator

    func refreshAdminStatus() async {
        guard isSignedIn,
              let data = try? await rpc("is_admin"),
              let flag = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? Bool
        else { return }
        isAdmin = flag
    }

    /// Asks the server to check the administrator code. The code is never stored in the app.
    func claimAdmin(code: String) async throws -> Bool {
        let data = try await rpc("claim_admin", ["code": code])
        let granted = (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? Bool) ?? false
        isAdmin = granted
        return granted
    }

    func revokeAdmin() async throws {
        _ = try await rpc("revoke_my_admin")
        isAdmin = false
    }

    func adminOverview() async throws -> AdminOverview {
        let data = try await rpc("admin_overview")
        do { return try JSONDecoder().decode(AdminOverview.self, from: data) } catch { throw CloudError.badResponse }
    }

    func adminLearners() async throws -> [AdminLearnerRow] {
        let data = try await rpc("admin_list_profiles")
        do { return try JSONDecoder().decode([AdminLearnerRow].self, from: data) } catch { throw CloudError.badResponse }
    }

    func adminDeleteProfile(_ id: UUID) async throws {
        _ = try await rpc("admin_delete_profile", ["target": id.uuidString.lowercased()])
    }

    func adminDeleteAccount(_ id: UUID) async throws {
        _ = try await rpc("admin_delete_account", ["target": id.uuidString.lowercased()])
    }

    func adminSet(_ key: String, to value: String) async throws {
        _ = try await rpc("admin_set_setting", ["setting_key": key, "setting_value": value])
        await refreshPlatformSettings()
    }
}
