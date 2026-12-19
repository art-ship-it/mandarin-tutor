import SwiftUI

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }
}

// MARK: - Cloud account, sync, administrator entry, updates

struct CloudSettingsView: View {
    @EnvironmentObject private var cloud: CloudService
    @ObservedObject var accounts: AccountRepository
    @ObservedObject var learning: LearningRepository
    let accountID: UUID

    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var isBusy = false
    @State private var syncEnabled = false
    @State private var lastSync: Date?
    @State private var showAdminCode = false
    @State private var adminCode = ""
    @State private var confirmDeleteCloudAccount = false
    @State private var updateMessage: String?

    private var engine: CloudSyncEngine {
        CloudSyncEngine(cloud: cloud, accounts: accounts, learning: learning)
    }

    var body: some View {
        Form {
            accountSection
            if cloud.isSignedIn { syncSection }
            administratorSection
            updatesSection
            if let message {
                Section { Text(message).font(TutorType.caption).foregroundStyle(TutorPalette.mutedInk) }
            }
        }
        .navigationTitle("Cloud and administration")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload() }
        .sheet(isPresented: $showAdminCode) { adminCodeSheet }
        .alert("Delete your cloud account?", isPresented: $confirmDeleteCloudAccount) {
            Button("Delete cloud account", role: .destructive) { Task { await deleteCloudAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes your sign-in and every learner copy stored in the cloud. Learners on this iPad keep their data but stop syncing.")
        }
    }

    // MARK: sections

    private var accountSection: some View {
        Section {
            if cloud.isSignedIn {
                LabeledContent("Signed in as", value: cloud.email ?? "")
                Button("Sign out", role: .destructive) {
                    Task {
                        await cloud.signOut()
                        message = "Signed out. Learner data stays on this iPad."
                    }
                }
                Button("Delete my cloud account…", role: .destructive) { confirmDeleteCloudAccount = true }
            } else {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("cloud.email")
                SecureField("Password (at least 6 characters)", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("cloud.password")
                Button("Sign in") { Task { await signIn() } }
                    .disabled(isBusy || email.isEmpty || password.isEmpty)
                Button("Create cloud account") { Task { await signUp() } }
                    .disabled(isBusy || email.isEmpty || password.count < 6)
                Button("Forgot password?") { Task { await reset() } }
                    .disabled(isBusy || email.isEmpty)
            }
        } header: {
            Text("Cloud account (optional)")
        } footer: {
            Text("Everything works without an account. Sign in only if you want your learners kept safe in the cloud and shared between devices. This is separate from a learner’s PIN.")
        }
    }

    private var syncSection: some View {
        Section {
            Toggle("Sync this learner", isOn: Binding(
                get: { syncEnabled },
                set: { newValue in
                    syncEnabled = newValue
                    engine.setEnabled(newValue, for: accountID)
                    if newValue { Task { await syncNow() } }
                }
            ))
            .accessibilityIdentifier("cloud.syncToggle")
            if syncEnabled {
                LabeledContent("Last synced", value: lastSync.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet")
                Button {
                    Task { await syncNow() }
                } label: {
                    Label(isBusy ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(isBusy)
                .accessibilityIdentifier("cloud.syncNow")
            }
        } header: {
            Text("Sync")
        } footer: {
            Text("Uploads vocabulary, homework, practice, conversations, study time, course progress and milestones. Never uploaded: PINs and OpenRouter keys. Offline, everything keeps working and syncs later. Words deleted on one device are not removed from the others.")
        }
    }

    private var administratorSection: some View {
        Section {
            if cloud.isAdmin {
                NavigationLink("Administrator panel") {
                    AdminPanelView()
                }
                .accessibilityIdentifier("cloud.adminPanel")
                Button("Stop being an administrator", role: .destructive) {
                    Task {
                        do { try await cloud.revokeAdmin() } catch { message = error.localizedDescription }
                    }
                }
            } else {
                Button("Become an administrator…") {
                    adminCode = ""
                    showAdminCode = true
                }
                .disabled(!cloud.isSignedIn)
                .accessibilityIdentifier("cloud.becomeAdmin")
            }
        } header: {
            Text("Administrator")
        } footer: {
            Text(cloud.isSignedIn
                 ? "Administrators can see every learner’s statistics, delete learners and accounts, and set platform-wide options. The code is checked by the server."
                 : "Sign in to your cloud account first. Administrator tools need the cloud.")
        }
    }

    private var updatesSection: some View {
        Section {
            LabeledContent("Installed", value: "\(AppInfo.version) (build \(AppInfo.build))")
            Button("Check for updates") { Task { await checkUpdates() } }
                .disabled(isBusy)
            if let updateMessage {
                Text(updateMessage).font(TutorType.caption)
            }
            if let url = URL(string: cloud.settings.updateURL), !cloud.settings.updateURL.isEmpty {
                Link("Open the download page", destination: url)
            }
            if let url = URL(string: "sileo://package/art.shipit.mandarintutor") {
                Link("Open in Sileo", destination: url)
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Mandarin Tutor is installed with Sileo. When a newer version exists, install the new package the same way as before; your learners and data are kept.")
        }
    }

    private var adminCodeSheet: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Enter the administrator code")
                    .font(TutorType.title)
                PINEntry(pin: $adminCode, caption: "The server checks this code. Too many wrong tries are blocked.")
                Button {
                    Task { await claimAdmin() }
                } label: {
                    Text("Confirm")
                        .font(TutorType.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: 320)
                        .padding(14)
                        .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(adminCode.count < PINRules.minimumLength || isBusy)
                .accessibilityIdentifier("cloud.adminConfirm")
                Spacer()
            }
            .padding(24)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Administrator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showAdminCode = false }
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: actions

    private func reload() {
        let state = engine.state(for: accountID)
        syncEnabled = state.enabled
        lastSync = state.lastSyncAt
    }

    private func run(_ work: () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await work()
        } catch {
            message = error.localizedDescription
        }
    }

    private func signIn() async {
        await run {
            try await cloud.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password)
            password = ""
            message = "Signed in."
        }
    }

    private func signUp() async {
        await run {
            let outcome = try await cloud.signUp(email: email.trimmingCharacters(in: .whitespaces), password: password)
            password = ""
            switch outcome {
            case .signedIn:
                message = "Account created and signed in."
            case .confirmationRequired:
                message = "Account created. Open the confirmation email we sent, then come back and sign in."
            }
        }
    }

    private func reset() async {
        await run {
            try await cloud.sendPasswordReset(email: email.trimmingCharacters(in: .whitespaces))
            message = "If that email has an account, a reset link is on its way."
        }
    }

    private func syncNow() async {
        await run {
            let report = try await engine.sync(accountID: accountID)
            reload()
            message = "Synced: \(report.uploaded) uploaded, \(report.downloaded) downloaded."
        }
    }

    private func claimAdmin() async {
        await run {
            let granted = try await cloud.claimAdmin(code: adminCode)
            adminCode = ""
            if granted {
                showAdminCode = false
                message = "You are now an administrator."
            } else {
                message = "That code is not right."
            }
        }
    }

    private func deleteCloudAccount() async {
        await run {
            try await cloud.deleteMyAccount()
            message = "Your cloud account was deleted."
            reload()
        }
    }

    private func checkUpdates() async {
        isBusy = true
        defer { isBusy = false }
        await cloud.refreshPlatformSettings()
        updateMessage = UpdateCheck.availableUpdate(installed: AppInfo.version, settings: cloud.settings)
            ?? "You have the latest version (\(AppInfo.version))."
    }
}

// MARK: - Administrator panel

struct AdminPanelView: View {
    @EnvironmentObject private var cloud: CloudService
    @State private var overview: AdminOverview?
    @State private var learners: [AdminLearnerRow] = []
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var learnerToDelete: AdminLearnerRow?
    @State private var accountToDelete: AdminLearnerRow?
    @State private var aiBaseURL = ""
    @State private var latestVersion = ""
    @State private var updateMessage = ""
    @State private var announcement = ""
    @State private var settingsMessage: String?

    var body: some View {
        List {
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(TutorPalette.cinnabar) }
            }
            overviewSection
            learnersSection
            platformSection
        }
        .navigationTitle("Administrator panel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await load() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .task {
            aiBaseURL = cloud.settings.aiBaseURL
            latestVersion = cloud.settings.latestVersion
            updateMessage = cloud.settings.updateMessage
            announcement = cloud.settings.announcement
            await load()
        }
        .alert(
            "Delete \(learnerToDelete?.displayName ?? "learner")’s cloud copy?",
            isPresented: Binding(get: { learnerToDelete != nil }, set: { if !$0 { learnerToDelete = nil } })
        ) {
            Button("Delete learner", role: .destructive) {
                guard let row = learnerToDelete else { return }
                learnerToDelete = nil
                Task { await perform { try await cloud.adminDeleteProfile(row.profileID) } }
            }
            Button("Cancel", role: .cancel) { learnerToDelete = nil }
        } message: {
            Text("Removes this learner and all their synced data from the cloud. The copy on their own iPad is not touched.")
        }
        .alert(
            "Delete the whole account of \(accountToDelete?.ownerEmail ?? "this person")?",
            isPresented: Binding(get: { accountToDelete != nil }, set: { if !$0 { accountToDelete = nil } })
        ) {
            Button("Delete account", role: .destructive) {
                guard let row = accountToDelete else { return }
                accountToDelete = nil
                Task { await perform { try await cloud.adminDeleteAccount(row.owner) } }
            }
            Button("Cancel", role: .cancel) { accountToDelete = nil }
        } message: {
            Text("Deletes the sign-in and every learner under it from the cloud. This cannot be undone.")
        }
    }

    private var overviewSection: some View {
        Section("Platform") {
            if let overview {
                LabeledContent("Cloud accounts", value: overview.accounts.formatted())
                LabeledContent("Learners", value: overview.profiles.formatted())
                LabeledContent("Administrators", value: overview.admins.formatted())
                LabeledContent("Synced records", value: overview.records.formatted())
                LabeledContent("Words learned", value: overview.wordsTotal.formatted())
                LabeledContent("Study time", value: Self.hours(overview.studySeconds))
            } else if isLoading {
                ProgressView()
            }
        }
    }

    private var learnersSection: some View {
        Section("Learner statistics") {
            if learners.isEmpty && !isLoading {
                Text("No learners are syncing yet.").foregroundStyle(TutorPalette.mutedInk)
            }
            ForEach(learners) { row in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(row.displayName).font(TutorType.body.weight(.semibold))
                        Text(row.learningLevel).font(TutorType.caption).foregroundStyle(TutorPalette.mutedInk)
                        Spacer()
                        if row.hasPin { Image(systemName: "lock.fill").foregroundStyle(TutorPalette.mutedInk) }
                    }
                    Text(row.ownerEmail ?? "")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    statGrid(row)
                    HStack {
                        Button("Delete learner", role: .destructive) { learnerToDelete = row }
                        Spacer()
                        Button("Delete account", role: .destructive) { accountToDelete = row }
                    }
                    .font(TutorType.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
            }
        }
    }

    private func statGrid(_ row: AdminLearnerRow) -> some View {
        let items: [(String, String)] = [
            ("Words", row.wordsTotal.formatted()),
            ("Mastered", row.wordsMastered.formatted()),
            ("Study time", Self.hours(row.studySeconds)),
            ("Days studied", row.studyDays.formatted()),
            ("Streak", "\(row.streakDays) d"),
            ("Accuracy", row.attemptsTotal == 0 ? "–" : "\(row.accuracyPercent)%"),
            ("Course day", row.courseDay.formatted()),
            ("Milestones", row.milestones.formatted()),
            ("Last active", Self.lastActive(row.lastActive))
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.0) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.1).font(TutorType.body.weight(.semibold))
                    Text(item.0).font(TutorType.caption).foregroundStyle(TutorPalette.mutedInk)
                }
            }
        }
    }

    private var platformSection: some View {
        Section {
            TextField("AI address (https://…)", text: $aiBaseURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("admin.aiBaseURL")
            Button("Save AI address") { save("ai_base_url", aiBaseURL) }
            TextField("Latest app version (e.g. 1.0.4)", text: $latestVersion)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Save latest version") { save("latest_version", latestVersion) }
            TextField("Update note shown to learners", text: $updateMessage)
            Button("Save update note") { save("update_message", updateMessage) }
            TextField("Announcement shown to everyone", text: $announcement)
            Button("Save announcement") { save("announcement", announcement) }
            if let settingsMessage {
                Text(settingsMessage).font(TutorType.caption).foregroundStyle(TutorPalette.mutedInk)
            }
        } header: {
            Text("Worldwide settings")
        } footer: {
            Text("The AI address applies to every learner who opens the app online. Learners’ OpenRouter keys are sent to this address, so only use an OpenRouter-compatible service you trust. Only https addresses are accepted.")
        }
    }

    private func save(_ key: String, _ value: String) {
        Task {
            do {
                try await cloud.adminSet(key, to: value.trimmingCharacters(in: .whitespacesAndNewlines))
                settingsMessage = "Saved."
            } catch {
                settingsMessage = error.localizedDescription
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let summary = cloud.adminOverview()
            async let rows = cloud.adminLearners()
            overview = try await summary
            learners = try await rows
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func perform(_ work: () async throws -> Void) async {
        do {
            try await work()
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    static func hours(_ seconds: Int) -> String {
        seconds >= 3_600 ? String(format: "%.1f h", Double(seconds) / 3_600) : "\(seconds / 60) min"
    }

    static func lastActive(_ text: String?) -> String {
        guard let text, let date = CloudService.parseDate(text) else { return "–" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Notices on the learner's page

/// An update notice or an announcement from the administrator.
struct CloudNoticeBanner: View {
    @EnvironmentObject private var cloud: CloudService

    var body: some View {
        let update = UpdateCheck.availableUpdate(installed: AppInfo.version, settings: cloud.settings)
        let announcement = cloud.settings.announcement
        if update != nil || !announcement.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if let update {
                    Label(update, systemImage: "arrow.down.circle.fill")
                        .font(TutorType.body.weight(.semibold))
                    Text("Install the new package with Sileo. Your learners and data are kept.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                if !announcement.isEmpty {
                    Label(announcement, systemImage: "megaphone.fill")
                        .font(TutorType.body)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TutorPalette.paleRed, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityIdentifier("cloud.notice")
        }
    }
}

// MARK: - About, credits and licences

struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mandarin Tutor").font(TutorType.title)
                    Text("Version \(AppInfo.version) (build \(AppInfo.build))")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
            }
            Section("Credit") {
                Text("The Mandarin Tutor idea and concept: Arthur.")
                Text("© 2026 Arthur (art-ship-it). The app’s source code is released under the MIT Licence.")
                    .font(TutorType.caption)
            }
            Section("Data and licences") {
                Text("Dictionary: CC-CEDICT and wordfreq, licensed CC BY-SA 4.0. The bundled dictionary database is shared under the same licence.")
                Text("Stroke order: Make Me a Hanzi, derived from Arphic PL fonts, under the Arphic Public License.")
                Text("Speech: Apple’s on-device and system speech services. AI replies: your own OpenRouter account.")
            }
            Section("Privacy") {
                Text("Learners are stored on this iPad. Nothing is sent to the cloud unless you sign in and switch sync on for a learner. PINs and OpenRouter keys never leave the device.")
                    .font(TutorType.caption)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
