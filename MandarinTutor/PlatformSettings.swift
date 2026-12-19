import Foundation

/// Settings every learner shares, set by an administrator in the cloud and cached on the device so
/// they also apply offline. Defaults apply until a valid value has been downloaded.
struct PlatformSettings: Codable, Equatable {
    var aiBaseURL = PlatformSettings.defaultAIBaseURL
    var latestVersion = ""
    var updateMessage = ""
    var updateURL = ""
    var announcement = ""

    static let defaultAIBaseURL = "https://openrouter.ai/api/v1"
    static let defaultsKey = "platform.settings.v1"

    /// Only https addresses with a real host may be used, because learners' OpenRouter keys are
    /// sent to this address.
    static func isAcceptableBaseURL(_ text: String) -> Bool {
        guard text.count <= 300,
              let components = URLComponents(string: text),
              components.scheme == "https",
              let host = components.host, host.contains("."),
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return false }
        return true
    }

    /// Builds settings from the key/value rows the server returns, ignoring anything invalid.
    static func from(rows: [(key: String, value: String)]) -> PlatformSettings {
        var settings = PlatformSettings()
        for row in rows {
            switch row.key {
            case "ai_base_url":
                if isAcceptableBaseURL(row.value) { settings.aiBaseURL = trimmedSlash(row.value) }
            case "latest_version": settings.latestVersion = row.value
            case "update_message": settings.updateMessage = row.value
            case "update_url": settings.updateURL = row.value
            case "announcement": settings.announcement = row.value
            default: break
            }
        }
        return settings
    }

    private static func trimmedSlash(_ text: String) -> String {
        var result = text
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }

    static func cached(defaults: UserDefaults = .standard) -> PlatformSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let value = try? JSONDecoder().decode(PlatformSettings.self, from: data)
        else { return PlatformSettings() }
        return value
    }

    func cache(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// The OpenRouter-compatible addresses the app talks to, following the administrator's setting.
enum AIEndpoints {
    static var base: String {
        let value = PlatformSettings.cached().aiBaseURL
        return PlatformSettings.isAcceptableBaseURL(value) ? value : PlatformSettings.defaultAIBaseURL
    }

    static var chatCompletions: String { base + "/chat/completions" }
    static var key: String { base + "/key" }
    static var models: String { base + "/models" }
    static var host: String { URL(string: base)?.host ?? "openrouter.ai" }
}

/// Compares dotted version numbers such as "1.0.10" and "1.0.9".
struct AppVersion: Comparable, Equatable {
    let parts: [Int]

    init?(_ text: String) {
        let pieces = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard let number = Int(piece), number >= 0 else { return nil }
            numbers.append(number)
        }
        parts = numbers
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        for index in 0..<count {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool { !(lhs < rhs) && !(rhs < lhs) }
}

enum UpdateCheck {
    /// The message to show when the cloud says a newer version exists.
    static func availableUpdate(installed: String, settings: PlatformSettings) -> String? {
        guard let latest = AppVersion(settings.latestVersion),
              let current = AppVersion(installed),
              current < latest
        else { return nil }
        let extra = settings.updateMessage.isEmpty ? "" : " \(settings.updateMessage)"
        return "Version \(settings.latestVersion) is available.\(extra)"
    }
}
