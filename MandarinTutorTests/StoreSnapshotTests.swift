import XCTest
@testable import MandarinTutor

final class StoreSnapshotTests: XCTestCase {
    private var directory: URL!
    private var store: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("snapshot-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = directory.appendingPathComponent("Accounts.sqlite")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func manager(_ version: String, at date: Date = Date(), keep: Int = 3) -> StoreSnapshotManager {
        var manager = StoreSnapshotManager(storeURL: store, currentVersion: version)
        manager.keepCount = keep
        manager.now = { date }
        return manager
    }

    func testFreshInstallTakesNoSnapshotAndRecordsVersion() throws {
        XCTAssertNil(try manager("1.0.0 (1)").snapshotIfAppVersionChanged())
        let marker = try String(contentsOf: directory.appendingPathComponent(StoreSnapshotManager.markerFileName))
        XCTAssertEqual(marker, "1.0.0 (1)")
    }

    func testSameVersionTakesNoSnapshot() throws {
        try manager("1.0.0 (1)").snapshotIfAppVersionChanged()
        try Data("a".utf8).write(to: store)
        XCTAssertNil(try manager("1.0.0 (1)").snapshotIfAppVersionChanged())
        XCTAssertTrue(manager("1.0.0 (1)").existingSnapshots().isEmpty)
    }

    func testUpdateCopiesDatabaseAndWriteAheadLogAndLeavesLiveFilesAlone() throws {
        try manager("1.0.0 (1)").snapshotIfAppVersionChanged()
        try Data("main".utf8).write(to: store)
        try Data("main-2".utf8).write(to: store)
        try Data("wal".utf8).write(to: URL(fileURLWithPath: store.path + "-wal"))

        let snapshot = try XCTUnwrap(try manager("1.0.0 (2)").snapshotIfAppVersionChanged())
        XCTAssertTrue(snapshot.lastPathComponent.hasSuffix("-from-1.0.0__1_"))
        XCTAssertEqual(try String(contentsOf: snapshot.appendingPathComponent("Accounts.sqlite")), "main-2")
        XCTAssertEqual(try String(contentsOf: snapshot.appendingPathComponent("Accounts.sqlite-wal")), "wal")
        XCTAssertEqual(try String(contentsOf: store), "main-2")
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: store.path + "-wal")), "wal")
    }

    func testOnlyNewestSnapshotsAreKept() throws {
        try manager("1").snapshotIfAppVersionChanged()
        try Data("x".utf8).write(to: store)
        for index in 2...6 {
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 60)
            try manager("\(index)", at: date).snapshotIfAppVersionChanged()
        }
        let names = manager("6").existingSnapshots().map(\.lastPathComponent)
        XCTAssertEqual(names.count, 3)
        XCTAssertTrue(names.last?.hasSuffix("-from-5") ?? false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.path))
    }

    func testOpeningTheStoreFromAFileRecordsTheRunningVersion() throws {
        let storeURL = directory.appendingPathComponent("Nested/Accounts.sqlite")
        _ = try PersistenceController(storeURL: storeURL)
        let marker = try String(contentsOf: storeURL.deletingLastPathComponent()
            .appendingPathComponent(StoreSnapshotManager.markerFileName))
        XCTAssertEqual(marker, StoreSnapshotManager.versionString())
    }
}
