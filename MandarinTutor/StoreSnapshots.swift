import Foundation

/// Keeps a copy of the learner database whenever the installed app version changes.
///
/// An update replaces the app bundle only. The learner database lives in the app's data
/// container, which an update never touches, but a new version may migrate the database
/// on first launch. This takes a copy first so a failed or unwanted migration can be undone
/// by hand. Nothing here ever deletes the live database.
struct StoreSnapshotManager {
    static let markerFileName = "store-version.txt"
    static let backupsDirectoryName = "Backups"

    let storeURL: URL
    let currentVersion: String
    var keepCount = 3
    var now: () -> Date = Date.init

    private var directory: URL { storeURL.deletingLastPathComponent() }
    private var markerURL: URL { directory.appendingPathComponent(Self.markerFileName) }
    private var backupsURL: URL { directory.appendingPathComponent(Self.backupsDirectoryName, isDirectory: true) }

    /// The version string used for the running app, such as `1.0.0 (3)`.
    static func versionString(for bundle: Bundle = .main) -> String {
        let info = bundle.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "0"
        let build = info["CFBundleVersion"] as? String ?? "0"
        return "\(short) (\(build))"
    }

    /// Copies the database when it was last opened by a different app version.
    /// Returns the folder holding the copy, or nil when no copy was needed.
    @discardableResult
    func snapshotIfAppVersionChanged() throws -> URL? {
        let manager = FileManager.default
        let previous = (try? String(contentsOf: markerURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard manager.fileExists(atPath: storeURL.path), previous != currentVersion else {
            if previous != currentVersion {
                try? currentVersion.write(to: markerURL, atomically: true, encoding: .utf8)
            }
            return nil
        }

        let stamp = Self.timestamp(now())
        let from = Self.safeName(previous ?? "unknown")
        let target = backupsURL.appendingPathComponent("\(stamp)-from-\(from)", isDirectory: true)
        try manager.createDirectory(at: target, withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: storeURL.path + suffix)
            guard manager.fileExists(atPath: source.path) else { continue }
            try manager.copyItem(at: source, to: target.appendingPathComponent(source.lastPathComponent))
        }
        try prune()
        // Only recorded once the copy exists, so a failed copy is tried again next launch.
        try currentVersion.write(to: markerURL, atomically: true, encoding: .utf8)
        return target
    }

    /// Snapshot folders, oldest first.
    func existingSnapshots() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: backupsURL,
            includingPropertiesForKeys: nil
        )) ?? []
        return urls.filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func prune() throws {
        let snapshots = existingSnapshots()
        guard snapshots.count > keepCount else { return }
        for url in snapshots.prefix(snapshots.count - keepCount) {
            try FileManager.default.removeItem(at: url)
        }
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    static func safeName(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let mapped = text.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(mapped)
    }
}
