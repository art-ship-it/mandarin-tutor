import SwiftUI

/// The result of opening the learner database at launch.
@MainActor
enum AppLaunch {
    case ready(AccountRepository)
    case failed(String)

    static func start() -> AppLaunch {
        do {
            var inMemory = false
            #if DEBUG
            // UI tests start from an empty store that is never written to disk.
            inMemory = ProcessInfo.processInfo.arguments.contains("-uiTesting")
            #endif
            let persistence = try PersistenceController(inMemory: inMemory)
            return .ready(AccountRepository(context: persistence.viewContext))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

@main
struct MandarinTutorApp: App {
    private let launch: AppLaunch
    @StateObject private var sessions = AccountSessionCoordinator()
    @StateObject private var cloud = CloudService()

    init() {
        launch = AppLaunch.start()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch launch {
                case .ready(let accounts):
                    AccountHomeView(accounts: accounts, sessions: sessions)
                case .failed(let message):
                    StoreUnavailableView(message: message)
                }
            }
            .environmentObject(cloud)
            .task {
                if !CommandLine.arguments.contains("-uiTesting") {
                    await cloud.refreshPlatformSettings()
                    await cloud.refreshAdminStatus()
                }
            }
            .preferredColorScheme(.light)
        }
    }
}

/// Shown instead of the app when the learner database cannot be opened.
/// The data is never deleted or replaced from here.
struct StoreUnavailableView: View {
    let message: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
            Text("Your learning data could not be opened")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Nothing has been deleted or changed. This usually happens when an older version of Mandarin Tutor is installed over data saved by a newer one. Install the latest version from Sileo, then open the app again.")
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 520)
                .textSelection(.enabled)
        }
        .padding(32)
        .accessibilityIdentifier("store-unavailable")
    }
}
