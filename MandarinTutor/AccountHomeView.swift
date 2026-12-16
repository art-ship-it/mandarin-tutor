import SwiftUI

struct AccountHomeView: View {
    /// Coming back after longer than this asks for the PIN again.
    static let backgroundLockDelay: TimeInterval = 5 * 60

    static func shouldLock(backgroundedAt: Date?, now: Date) -> Bool {
        guard let backgroundedAt else { return false }
        return now.timeIntervalSince(backgroundedAt) >= backgroundLockDelay
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var backgroundedAt: Date?
    @ObservedObject var accounts: AccountRepository
    @ObservedObject var sessions: AccountSessionCoordinator
    @State private var editor: EditorRoute?
    @State private var accountToUnlock: Account?
    @State private var accountToDelete: Account?
    @State private var isShowingDeleteConfirmation = false

    private let columns = [GridItem(.adaptive(minimum: 290), spacing: 18)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    masthead
                    if let message = accounts.loadError {
                        Label("Profiles could not be loaded: \(message)", systemImage: "exclamationmark.triangle")
                            .font(TutorType.body)
                            .foregroundStyle(TutorPalette.cinnabar)
                            .paperCard()
                    } else {
                        accountContent
                    }
                }
                .frame(maxWidth: 1050, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 30)
                .frame(maxWidth: .infinity)
            }
            .background(TutorPalette.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .task { TemporaryExports.removeAll() }
            .onChange(of: sessions.activeAccountID) { _, _ in
                TemporaryExports.removeAll()
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    backgroundedAt = Date()
                case .active:
                    if Self.shouldLock(backgroundedAt: backgroundedAt, now: Date()) {
                        sessions.activate(accountID: nil)
                    }
                    backgroundedAt = nil
                default:
                    break
                }
            }
            .sheet(item: $editor) { route in
                AccountProfileSheet(
                    accounts: accounts,
                    account: route.account(in: accounts.accounts),
                    onSave: { account in
                        if route.isNew {
                            sessions.activate(accountID: account.id)
                        }
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(item: $accountToUnlock) { account in
                PINGateSheet(account: account) {
                    sessions.activate(accountID: account.id)
                }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .confirmationDialog(
                "Delete \(accountToDelete?.displayName ?? "this profile")?",
                isPresented: $isShowingDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete profile and its data", role: .destructive) {
                    guard let accountToDelete else { return }
                    do {
                        sessions.activate(accountID: nil)
                        try OpenRouterKeyStore().delete(for: accountToDelete.id)
                        AIAvailabilityStore().removeAll(for: accountToDelete.id)
                        try accounts.deleteAccount(accountToDelete.id)
                    } catch {
                        accountsError = error.localizedDescription
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently removes the profile and all of its saved sessions.")
            }
            .alert("Could not update profiles", isPresented: Binding(
                get: { accountsError != nil },
                set: { if !$0 { accountsError = nil } }
            )) {
                Button("OK") { accountsError = nil }
            } message: {
                Text(accountsError ?? "")
            }
        }
    }

    @State private var accountsError: String?

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center) {
                Text("文")
                    .font(.system(size: 22, weight: .medium, design: .serif))
                    .foregroundStyle(TutorPalette.cinnabar)
                    .frame(width: 46, height: 46)
                    .overlay(Circle().stroke(TutorPalette.cinnabar.opacity(0.5), lineWidth: 1))
                Spacer()
                if let activeID = sessions.activeAccountID,
                   let active = accounts.accounts.first(where: { $0.id == activeID }) {
                    Button {
                        sessions.activate(accountID: nil)
                    } label: {
                        Label("Lock \(active.displayName)", systemImage: "lock")
                            .font(TutorType.caption)
                            .foregroundStyle(TutorPalette.ink)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Mandarin, made personal.")
                .font(TutorType.display)
                .foregroundStyle(TutorPalette.ink)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
            Text("A quiet place to build a lasting practice.")
                .font(TutorType.body)
                .foregroundStyle(TutorPalette.mutedInk)
            Rectangle()
                .fill(TutorPalette.rule)
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private var accountContent: some View {
        if let activeID = sessions.activeAccountID,
           let active = accounts.accounts.first(where: { $0.id == activeID }) {
            VStack(alignment: .leading, spacing: 18) {
                Text("YOUR STUDY SPACE")
                    .font(TutorType.caption)
                    .tracking(1.6)
                    .foregroundStyle(TutorPalette.cinnabar)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Welcome,")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.mutedInk)
                    Text(active.displayName)
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                }
                Text("Your profile is unlocked on this device. Lock it before you step away or choose another learner below.")
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                profileGrid
                TutorStudyDashboard(accounts: accounts, sessions: sessions, account: active)
                    .id(active.id)
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                Text("A PRIVATE PRACTICE")
                    .font(TutorType.caption)
                    .tracking(1.6)
                    .foregroundStyle(TutorPalette.cinnabar)
                Text(accounts.accounts.isEmpty ? "Begin with a profile." : "Who is learning today?")
                    .font(TutorType.title)
                    .foregroundStyle(TutorPalette.ink)
                Text("Each learner has a separate, PIN-protected space on this iPad.")
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.mutedInk)
                profileGrid
            }
        }
    }

    private var profileGrid: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(accounts.accounts, id: \.id) { account in
                profileCard(account)
            }
            Button {
                editor = .create
            } label: {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(TutorPalette.cinnabar)
                        .frame(width: 42, height: 42)
                        .background(TutorPalette.paleRed, in: Circle())
                    Text("Add a learner")
                        .font(TutorType.title)
                        .foregroundStyle(TutorPalette.ink)
                    Text("Create a personal profile and PIN")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                .frame(maxWidth: .infinity, minHeight: 155, alignment: .leading)
                .paperCard()
                .contentShape(RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Create a separate PIN-protected learning profile")
        }
    }

    private func profileCard(_ account: Account) -> some View {
        let isActive = sessions.activeAccountID == account.id
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(String(account.displayName.prefix(1)).uppercased())
                    .font(.system(size: 18, weight: .medium, design: .serif))
                    .foregroundStyle(TutorPalette.cinnabar)
                    .frame(width: 42, height: 42)
                    .background(TutorPalette.paleRed, in: Circle())
                Spacer()
                if isActive {
                    Label("UNLOCKED", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .tracking(0.7)
                        .foregroundStyle(TutorPalette.cinnabar)
                }
            }
            Text(account.displayName)
                .font(TutorType.title)
                .foregroundStyle(TutorPalette.ink)
            HStack(spacing: 16) {
                Button(isActive ? "Current learner" : "Unlock profile") {
                    if !isActive { accountToUnlock = account }
                }
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.cinnabar)
                .disabled(isActive)
                if isActive {
                    Button("Edit") { editor = .edit(account.id) }
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    Button("Delete") {
                        accountToDelete = account
                        isShowingDeleteConfirmation = true
                    }
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 155, alignment: .leading)
        .paperCard()
    }
}

private enum EditorRoute: Identifiable {
    case create
    case edit(UUID)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let id): return id.uuidString
        }
    }

    var isNew: Bool {
        if case .create = self { return true }
        return false
    }

    func account(in accounts: [Account]) -> Account? {
        guard case .edit(let id) = self else { return nil }
        return accounts.first { $0.id == id }
    }
}

private struct AccountProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var accounts: AccountRepository
    let account: Account?
    let onSave: (Account) -> Void

    @State private var name: String
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var errorMessage: String?

    init(accounts: AccountRepository, account: Account?, onSave: @escaping (Account) -> Void) {
        self.account = account
        self.onSave = onSave
        _name = State(initialValue: account?.displayName ?? "")
        _accounts = ObservedObject(wrappedValue: accounts)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Learner") {
                    TextField("Name", text: $name)
                        .textContentType(.name)
                        .autocorrectionDisabled()
                }
                Section(account == nil ? "Create a PIN" : "Change PIN") {
                    SecureField(account == nil ? "4–8 digits" : "New PIN (optional)", text: $pin)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    SecureField("Confirm PIN", text: $confirmation)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(TutorPalette.cinnabar)
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .navigationTitle(account == nil ? "New profile" : "Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            let saved: Account
            if let account {
                let newPIN: String? = pin.isEmpty ? nil : pin
                if newPIN != nil && pin != confirmation {
                    errorMessage = "The PIN entries do not match."
                    return
                }
                saved = try accounts.updateAccount(account.id, name: name, newPIN: newPIN)
            } else {
                guard !pin.isEmpty, pin == confirmation else {
                    errorMessage = "Enter and confirm the same PIN."
                    return
                }
                saved = try accounts.createAccount(name: name, pin: pin)
            }
            onSave(saved)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct PINGateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let account: Account
    let onUnlock: () -> Void

    @State private var pin = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Enter \(account.displayName)’s PIN to open their private study space.")
                    .font(TutorType.body)
                    .foregroundStyle(TutorPalette.mutedInk)
                SecureField("4–8 digit PIN", text: $pin)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.system(size: 22, design: .rounded))
                    .padding(14)
                    .background(TutorPalette.card, in: RoundedRectangle(cornerRadius: 12))
                if let errorMessage {
                    Text(errorMessage)
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                Button("Unlock profile", action: unlock)
                    .font(TutorType.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(14)
                    .background(TutorPalette.cinnabar, in: RoundedRectangle(cornerRadius: 12))
                Spacer(minLength: 0)
            }
            .padding(24)
            .background(TutorPalette.paper.ignoresSafeArea())
            .navigationTitle("Private profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func unlock() {
        guard let context = account.managedObjectContext else {
            errorMessage = AccountError.accountNotFound.localizedDescription
            return
        }
        do {
            guard try AccountRepository(context: context).authenticate(accountID: account.id, pin: pin) else {
                errorMessage = "That PIN did not match. Try again."
                return
            }
            onUnlock()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
