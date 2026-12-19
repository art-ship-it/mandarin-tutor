import Foundation

/// Small per-learner values that live outside Core Data (course progress, milestone dates).
/// Every key starts with the learner's id, so erasing a learner removes all of it.
struct LearnerLocalStore {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func prefix(for accountID: UUID) -> String { "learner.\(accountID.uuidString)." }

    private func key(_ name: String, _ accountID: UUID) -> String { Self.prefix(for: accountID) + name }

    func data(_ name: String, for accountID: UUID) -> Data? {
        defaults.data(forKey: key(name, accountID))
    }

    func set(_ data: Data?, _ name: String, for accountID: UUID) {
        if let data {
            defaults.set(data, forKey: key(name, accountID))
        } else {
            defaults.removeObject(forKey: key(name, accountID))
        }
    }

    func load<T: Decodable>(_ type: T.Type, _ name: String, for accountID: UUID) -> T? {
        guard let data = data(name, for: accountID) else { return nil }
        return try? JSONDecoder.learner.decode(type, from: data)
    }

    func save<T: Encodable>(_ value: T, _ name: String, for accountID: UUID) throws {
        set(try JSONEncoder.learner.encode(value), name, for: accountID)
    }

    /// Removes everything stored for this learner. Returns how many values were removed.
    @discardableResult
    func removeAll(for accountID: UUID) -> Int {
        let prefix = Self.prefix(for: accountID)
        let keys = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) }
        keys.forEach { defaults.removeObject(forKey: $0) }
        return keys.count
    }

    func names(for accountID: UUID) -> [String] {
        let prefix = Self.prefix(for: accountID)
        return defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
            .sorted()
    }
}

extension JSONEncoder {
    static var learner: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var learner: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Removes everything about a learner that lives outside Core Data. Core Data rows are removed
/// by `AccountRepository.deleteAccount`, whose cascade rules cover the rest of the learner's data.
@MainActor
enum LearnerDataEraser {
    static func eraseDeviceData(
        for accountID: UUID,
        localStore: LearnerLocalStore = LearnerLocalStore(),
        keyStore: OpenRouterKeyStore = OpenRouterKeyStore(),
        availability: AIAvailabilityStore = AIAvailabilityStore()
    ) throws {
        try keyStore.delete(for: accountID)
        availability.removeAll(for: accountID)
        localStore.removeAll(for: accountID)
        StudyActivityLog.shared.forget(accountID)
    }
}
