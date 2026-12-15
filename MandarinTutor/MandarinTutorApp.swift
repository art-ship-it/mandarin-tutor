import SwiftUI

@main
struct MandarinTutorApp: App {
    @StateObject private var accounts: AccountRepository
    @StateObject private var sessions = AccountSessionCoordinator()

    init() {
        do {
            var inMemory = false
            #if DEBUG
            // UI tests start from an empty store that is never written to disk.
            inMemory = ProcessInfo.processInfo.arguments.contains("-uiTesting")
            #endif
            let persistence = try PersistenceController(inMemory: inMemory)
            _accounts = StateObject(wrappedValue: AccountRepository(context: persistence.viewContext))
        } catch {
            fatalError("Unable to initialize the local account store: \(error.localizedDescription)")
        }
    }

    var body: some Scene {
        WindowGroup {
            AccountHomeView(accounts: accounts, sessions: sessions)
                .preferredColorScheme(.light)
        }
    }
}
