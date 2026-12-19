import CoreData
import Foundation

final class PersistenceController {
    let viewContext: NSManagedObjectContext

    init(inMemory: Bool = false, storeURL: URL? = nil) throws {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: AccountModel.shared)
        if inMemory {
            try coordinator.addPersistentStore(
                ofType: NSInMemoryStoreType,
                configurationName: nil,
                at: nil,
                options: nil
            )
        } else {
            let persistentStoreURL: URL
            if let storeURL {
                persistentStoreURL = storeURL
                try FileManager.default.createDirectory(
                    at: storeURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            } else {
                let supportDirectory = try FileManager.default.url(
                    for: .applicationSupportDirectory,
                    in: .userDomainMask,
                    appropriateFor: nil,
                    create: true
                )
                let storeDirectory = supportDirectory.appendingPathComponent("MandarinTutor", isDirectory: true)
                try FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
                persistentStoreURL = storeDirectory.appendingPathComponent("Accounts.sqlite")
            }
            // Keep a copy first when the app version changed since the last launch, because
            // opening the store may migrate it to the new data model.
            // A failed copy (for example a full disk) must not stop the app opening.
            _ = try? StoreSnapshotManager(
                storeURL: persistentStoreURL,
                currentVersion: StoreSnapshotManager.versionString()
            ).snapshotIfAppVersionChanged()
            try coordinator.addPersistentStore(
                ofType: NSSQLiteStoreType,
                configurationName: nil,
                at: persistentStoreURL,
                options: [NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true]
            )
        }

        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        viewContext = context
    }
}
