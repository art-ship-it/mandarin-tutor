import SwiftUI

@main
struct MandarinTutorApp: App {
    @StateObject private var accounts: AccountRepository
    @StateObject private var sessions = AccountSessionCoordinator()

    init() {
        do {
            let persistence = try PersistenceController()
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
