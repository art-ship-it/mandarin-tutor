import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct AISettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var accounts: AccountRepository
    @ObservedObject var learning: LearningRepository
    let accountID: UUID

    @State private var apiKey = ""
    @State private var hasSavedKey = false
    @State private var modelID = "openai/gpt-4o-mini"
    @State private var modelSearch = ""
    @State private var availableModels: [AIModelInfo] = []
    @State private var freeModelsOnly = false
    @State private var availability = AIAvailabilityRecord()
    @State private var usage: AIUsageSummary?
    @State private var usageMessage: String?
    @State private var isLoadingUsage = false
    @State private var temperature = 0.6
    @State private var maxTokens = 512
    @State private var learningLevel = "Beginner"
    @State private var preferredLanguage = "English"
    @State private var teachingMode = "detailed"
    @State private var dailyGoalMinutes: Int16 = 15
    @State private var voiceInputLanguage = "mandarin"
    @State private var speechRate = 0.42
    @State private var mandarinVoiceIdentifier = ""
    @State private var remindersEnabled = false
    @State private var reminderTime = Calendar.current.date(from: DateComponents(hour: 19)) ?? Date()
    @State private var isSavingReminders = false
    @State private var isLoadingModels = false
    @State private var isTestingConnection = false
    @State private var exportURL: URL?
    @State private var isImportingBackup = false
    @State private var isConfirmingBackupImport = false
    @State private var pendingBackupData: Data?
    @State private var notice: String?
    @State private var errorMessage: String?

    private let keyStore = OpenRouterKeyStore()
    private let gateway = AIGateway()

    private var mandarinVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var filteredModels: [AIModelInfo] {
        let query = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = freeModelsOnly ? availableModels.filter(\.isFree) : availableModels
        guard !query.isEmpty else { return Array(pool.prefix(20)) }
        return Array(pool.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
        }.prefix(20))
    }

    private var selectedModelIsFree: Bool {
        availableModels.first(where: { $0.id == modelID })?.isFree ?? AIAvailabilityStore.isFreeModel(modelID)
    }

    private var currentPause: AIFailure? {
        guard let key = try? keyStore.load(for: accountID), !key.isEmpty else { return nil }
        return gateway.activePause(accountID: accountID, model: modelID, apiKey: key)
    }

    var body: some View {
        NavigationStack {
            Form {
                aiAvailabilitySection

                Section("OpenRouter API key") {
                    SecureField("Paste your API key", text: $apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                    HStack {
                        Label(
                            hasSavedKey ? "A key is saved securely for this profile." : "No key is saved for this profile.",
                            systemImage: hasSavedKey ? "checkmark.shield" : "key"
                        )
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                        Spacer()
                        if hasSavedKey {
                            Button("Forget", role: .destructive, action: forgetKey)
                                .font(TutorType.caption)
                        }
                    }
                    Button("Save key securely", action: saveKey)
                        .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("Model and response") {
                    TextField("OpenRouter model ID", text: $modelID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Filter available models", text: $modelSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("Show free models only", isOn: $freeModelsOnly)
                    Button(isLoadingModels ? "Loading models…" : "Refresh model list") {
                        Task { await refreshModels() }
                    }
                    .disabled(isLoadingModels)
                    Label(
                        selectedModelIsFree
                            ? "The selected model is listed as free. Free models have daily request limits."
                            : "The selected model may use your OpenRouter credits.",
                        systemImage: selectedModelIsFree ? "gift" : "creditcard"
                    )
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
                    Text("Mandarin Tutor never changes your model for you, even when credits run out. You can switch models here at any time without reinstalling the app.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    ForEach(filteredModels) { model in
                        Button {
                            modelID = model.id
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(model.name)
                                            .foregroundStyle(TutorPalette.ink)
                                        if model.isFree {
                                            Text("FREE")
                                                .font(.system(size: 10, weight: .bold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(TutorPalette.success.opacity(0.18), in: Capsule())
                                                .foregroundStyle(TutorPalette.success)
                                        }
                                    }
                                    Text(model.id)
                                        .font(TutorType.caption)
                                        .foregroundStyle(TutorPalette.mutedInk)
                                }
                                Spacer()
                                if modelID == model.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(TutorPalette.cinnabar)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Temperature · \(temperature, specifier: "%.1f")")
                            .font(TutorType.caption)
                        Slider(value: $temperature, in: 0...2, step: 0.1)
                            .tint(TutorPalette.cinnabar)
                    }
                    Stepper("Maximum output · \(maxTokens) tokens", value: $maxTokens, in: 64...4096, step: 64)
                    Button("Save model settings", action: saveModelSettings)
                }

                Section("Teaching preferences") {
                    Picker("Current level", selection: $learningLevel) {
                        Text("Beginner").tag("Beginner")
                        Text("Elementary").tag("Elementary")
                        Text("Intermediate").tag("Intermediate")
                        Text("Advanced").tag("Advanced")
                    }
                    Picker("Explanation language", selection: $preferredLanguage) {
                        Text("English").tag("English")
                        Text("Mandarin").tag("Mandarin")
                        Text("Bilingual").tag("Bilingual")
                    }
                    Picker("Teaching mode", selection: $teachingMode) {
                        Text("Detailed explanations").tag("detailed")
                        Text("Conversation").tag("conversation")
                        Text("Immersion").tag("immersion")
                        Text("Revision").tag("revision")
                        Text("Exam practice").tag("exam")
                    }
                    Stepper("Daily goal · \(dailyGoalMinutes) minutes", value: $dailyGoalMinutes, in: 5...120, step: 5)
                    Button("Save teaching preferences", action: saveLearningPreferences)
                }

                Section("Voice preferences") {
                    Picker("Recognition language", selection: $voiceInputLanguage) {
                        Text("Mandarin").tag("mandarin")
                        Text("English").tag("english")
                    }
                    Picker("Mandarin voice", selection: $mandarinVoiceIdentifier) {
                        Text("System default").tag("")
                        ForEach(mandarinVoices, id: \.identifier) { voice in
                            Text(voice.name).tag(voice.identifier)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Speech speed · \(speechRate < 0.4 ? "slow" : "natural")")
                            .font(TutorType.caption)
                        Slider(value: $speechRate, in: 0.35...0.5, step: 0.01)
                            .tint(TutorPalette.cinnabar)
                    }
                    Button("Save voice preferences", action: saveVoiceSettings)
                }

                Section("Profile data export") {
                    Text("Create a JSON export of this learner’s conversations, vocabulary, homework, study history, and saved character drawings.")
                    Text("PIN credentials and OpenRouter API keys are never included. The export can contain private learning and conversation data; share it carefully.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    Button("Prepare export file", action: prepareExport)
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Share or save profile export", systemImage: "square.and.arrow.up")
                        }
                    }
                }

                Section("Restore from backup") {
                    Text("Merge a Mandarin Tutor JSON backup into this profile. Matching record IDs are updated; other saved records remain. The current profile name, PIN, and API key are preserved. Imported learning and AI preferences replace this profile’s preferences.")
                    Button("Choose backup file") {
                        isImportingBackup = true
                    }
                }

                Section("Cloud, administration and about") {
                    NavigationLink {
                        CloudSettingsView(accounts: accounts, learning: learning, accountID: accountID)
                    } label: {
                        Label("Cloud sync, updates and administrator", systemImage: "icloud")
                    }
                    .accessibilityIdentifier("settings.cloud")
                    NavigationLink {
                        AboutView()
                    } label: {
                        Label("About, credits and licences", systemImage: "info.circle")
                    }
                }

                Section("Study reminders") {
                    Toggle("Enable local reminders", isOn: $remindersEnabled)
                    DatePicker("Daily reminder time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                        .disabled(!remindersEnabled)
                    Text("Reminders are stored per learner profile. Notifications use generic wording and do not show names, vocabulary, or conversation text on the Lock Screen.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                    Button(isSavingReminders ? "Saving reminders…" : "Save reminder preferences", action: saveReminderSettings)
                        .disabled(isSavingReminders)
                }

                Section("Connection test") {
                    Text("Sends a short test prompt to the selected model using this profile’s key. The provider may charge for it.")
                    Button(isTestingConnection ? "Testing…" : "Test connection") {
                        Task { await testConnection() }
                    }
                    .disabled(isTestingConnection || modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("Before you chat") {
                    Text("Your key is stored in this device’s Keychain and kept separate for each learner. When you send a message, the latest 12 chat turns and a short structured summary of this learner’s level, preferences, recorded progress and tutor memory notes are sent to OpenRouter.")
                    Text("The full learning history and other learners’ data are not included. OpenRouter and the selected model process the request under their own privacy terms.")
                    Text("OpenRouter and the selected model may charge for usage. Review their current pricing and privacy terms before continuing.")
                    Text("The model list is fetched from OpenRouter only when you press Refresh. Guided lessons do not require a key or network connection.")
                }

                if let notice {
                    Section {
                        Label(notice, systemImage: "checkmark.circle")
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(TutorPalette.cinnabar)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TutorPalette.paper)
            .navigationTitle("Profile settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $isImportingBackup,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false,
                onCompletion: loadBackupFile
            )
            .confirmationDialog(
                "Restore this backup?",
                isPresented: $isConfirmingBackupImport,
                titleVisibility: .visible
            ) {
                Button("Merge into this profile", role: .destructive, action: importBackup)
                Button("Cancel", role: .cancel) { pendingBackupData = nil }
            } message: {
                Text("This imports the selected learner’s learning records and replaces this profile’s learning preferences. Your profile name, PIN, and OpenRouter key are not changed.")
            }
        }
        .task {
            loadModelSettings()
            refreshKeyStatus()
            availability = gateway.store.record(for: accountID)
        }
        .onReceive(NotificationCenter.default.publisher(for: .aiAvailabilityChanged)) { _ in
            availability = gateway.store.record(for: accountID)
        }
    }

    private func loadModelSettings() {
        guard let account = accounts.accounts.first(where: { $0.id == accountID }) else {
            errorMessage = AccountError.accountNotFound.localizedDescription
            return
        }
        modelID = account.aiModel
        temperature = account.aiTemperature
        maxTokens = Int(account.aiMaxTokens)
        learningLevel = account.learningLevel
        preferredLanguage = account.preferredLanguage
        teachingMode = account.teachingMode
        dailyGoalMinutes = account.dailyGoalMinutes
        voiceInputLanguage = account.voiceInputLanguage
        speechRate = account.speechRate
        mandarinVoiceIdentifier = account.mandarinVoiceIdentifier
        remindersEnabled = account.remindersEnabled
        var reminderComponents = DateComponents()
        reminderComponents.hour = Int(account.reminderHour)
        reminderComponents.minute = Int(account.reminderMinute)
        reminderTime = Calendar.current.date(from: reminderComponents) ?? Date()
    }

    private func refreshKeyStatus() {
        do {
            hasSavedKey = try keyStore.load(for: accountID) != nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func prepareExport() {
        do {
            exportURL = try accounts.exportFile(for: accountID)
            errorMessage = nil
            notice = "Profile export is ready to share or save."
        } catch {
            notice = nil
            errorMessage = "Could not create the profile export: \(error.localizedDescription)"
        }
    }

    private func loadBackupFile(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let hasSecurityScope = url.startAccessingSecurityScopedResource()
            defer {
                if hasSecurityScope {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            if let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               fileSize > 50 * 1_024 * 1_024 {
                throw AccountBackupError.tooLarge
            }
            let data = try Data(contentsOf: url)
            guard data.count <= 50 * 1_024 * 1_024 else {
                throw AccountBackupError.tooLarge
            }
            pendingBackupData = data
            isConfirmingBackupImport = true
            errorMessage = nil
        } catch {
            pendingBackupData = nil
            errorMessage = "Could not read the backup file: \(error.localizedDescription)"
        }
    }

    private func importBackup() {
        guard let pendingBackupData else { return }
        self.pendingBackupData = nil
        do {
            let summary = try accounts.importBackup(pendingBackupData, into: accountID)
            loadModelSettings()
            notice = "Restored \(summary.recordCount) learning records. Profile name, PIN, and API key were preserved."
            errorMessage = nil
            Task {
                do {
                    guard let account = accounts.accounts.first(where: { $0.id == accountID }) else {
                        throw AccountError.accountNotFound
                    }
                    let assignments = try learning.homework(for: accountID)
                    _ = try await StudyReminderScheduler.shared.synchronize(
                        accountID: accountID,
                        enabled: account.remindersEnabled,
                        hour: Int(account.reminderHour),
                        minute: Int(account.reminderMinute),
                        assignments: assignments
                    )
                } catch {
                    errorMessage = "Backup data was restored, but reminders could not be rescheduled: \(error.localizedDescription)"
                }
            }
        } catch {
            errorMessage = "Could not restore the backup: \(error.localizedDescription)"
            notice = nil
        }
    }

    private func saveReminderSettings() {
        guard let account = accounts.accounts.first(where: { $0.id == accountID }) else {
            errorMessage = AccountError.accountNotFound.localizedDescription
            return
        }
        let previous = (
            enabled: account.remindersEnabled,
            hour: Int(account.reminderHour),
            minute: Int(account.reminderMinute)
        )
        let components = Calendar.current.dateComponents([.hour, .minute], from: reminderTime)
        let hour = components.hour ?? 19
        let minute = components.minute ?? 0

        notice = nil
        errorMessage = nil
        Task {
            isSavingReminders = true
            defer { isSavingReminders = false }
            do {
                if remindersEnabled {
                    let isAuthorized = try await StudyReminderScheduler.shared.requestAuthorization()
                    guard isAuthorized else { throw StudyReminderError.permissionNotGranted }
                }
                let assignments = try learning.homework(for: accountID, includeCompleted: false)
                let schedule: ReminderScheduleResult
                do {
                    schedule = try await StudyReminderScheduler.shared.synchronize(
                        accountID: accountID,
                        enabled: remindersEnabled,
                        hour: hour,
                        minute: minute,
                        assignments: assignments
                    )
                } catch {
                    let scheduleError = error
                    do {
                        _ = try await StudyReminderScheduler.shared.synchronize(
                            accountID: accountID,
                            enabled: previous.enabled,
                            hour: previous.hour,
                            minute: previous.minute,
                            assignments: assignments
                        )
                    } catch {
                        notice = nil
                        errorMessage = "\(scheduleError.localizedDescription) Previous reminders could not be restored: \(error.localizedDescription)"
                        return
                    }
                    throw scheduleError
                }

                do {
                    try accounts.updateReminderSettings(
                        accountID: accountID,
                        enabled: remindersEnabled,
                        hour: hour,
                        minute: minute
                    )
                } catch {
                    let saveError = error
                    do {
                        _ = try await StudyReminderScheduler.shared.synchronize(
                            accountID: accountID,
                            enabled: previous.enabled,
                            hour: previous.hour,
                            minute: previous.minute,
                            assignments: assignments
                        )
                    } catch {
                        notice = nil
                        errorMessage = "\(saveError.localizedDescription) Previous reminders could not be restored: \(error.localizedDescription)"
                        return
                    }
                    throw saveError
                }

                notice = schedule.homeworkSkipped == 0
                    ? (remindersEnabled ? "Daily and homework reminders saved for this profile." : "Reminders turned off for this profile.")
                    : "Daily reminder saved. iPadOS notification capacity left \(schedule.homeworkSkipped) homework reminders unscheduled."
                errorMessage = nil
            } catch {
                notice = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var aiAvailabilitySection: some View {
        Section("AI availability and usage") {
            LabeledContent("Provider", value: AIProviderID.openRouter.displayName)
            if let pause = hasSavedKey ? currentPause : nil {
                AIPauseNotice(
                    failure: pause,
                    onCheckAgain: {
                        gateway.clearPause(accountID: accountID)
                        availability = gateway.store.record(for: accountID)
                        Task { await loadUsage() }
                    },
                    onOpenSettings: nil
                )
            } else if hasSavedKey {
                Label("The tutor is available. Requests are sent to OpenRouter when you chat.", systemImage: "checkmark.circle")
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.success)
            } else {
                Label("No API key is saved, so AI features are off. Everything else works.", systemImage: "key")
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            LabeledContent("Requests answered", value: "\(availability.counters.requestsSucceeded)")
            LabeledContent("Requests that failed", value: "\(availability.counters.requestsFailed)")
            if let last = availability.counters.lastSuccess {
                LabeledContent("Last reply", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if let last = availability.counters.lastFailure {
                LabeledContent("Last failure", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if let usage {
                if let used = usage.creditsUsed {
                    LabeledContent("Credits used by this key", value: String(format: "%.4f", used))
                }
                if let remaining = usage.keyCreditsRemaining {
                    LabeledContent("Credit limit left on this key", value: String(format: "%.4f", remaining))
                } else {
                    Text("This key has no spending cap set, so OpenRouter reports no remaining figure for it. Your account balance is shown at openrouter.ai.")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.mutedInk)
                }
                if usage.keyLimitExhausted {
                    Label("This key’s own credit limit is used up.", systemImage: "exclamationmark.triangle")
                        .font(TutorType.caption)
                        .foregroundStyle(TutorPalette.cinnabar)
                }
                if let used = usage.freeRequestsUsedToday, let limit = usage.freeRequestsDailyLimit {
                    LabeledContent("Free-model requests today", value: "\(Int(used)) of \(Int(limit))")
                }
            }
            if let usageMessage {
                Text(usageMessage)
                    .font(TutorType.caption)
                    .foregroundStyle(TutorPalette.mutedInk)
            }
            Button(isLoadingUsage ? "Checking…" : "Check usage and availability") {
                Task { await loadUsage() }
            }
            .disabled(isLoadingUsage || !hasSavedKey)
            Text("Counts cover this profile on this iPad. Checking usage does not use credits.")
                .font(TutorType.caption)
                .foregroundStyle(TutorPalette.mutedInk)
            VStack(alignment: .leading, spacing: 6) {
                Text("Works without AI")
                    .font(TutorType.caption.weight(.semibold))
                Text("Profiles and PINs, the offline dictionary, vocabulary and spaced repetition, dictionary and due-word homework with marking, dictation, reading and listening practice, handwriting and stroke order, pronunciation practice, progress, backups and printable worksheets. Saved conversations stay readable.")
                Text("Needs AI: tutor chat and voice replies, and AI-written homework. No AI model runs on this iPad.")
            }
            .font(TutorType.caption)
            .foregroundStyle(TutorPalette.mutedInk)
        }
    }

    private func loadUsage() async {
        guard let key = try? keyStore.load(for: accountID), !key.isEmpty else { return }
        isLoadingUsage = true
        defer { isLoadingUsage = false }
        do {
            usage = try await gateway.provider.usage(apiKey: key)
            usageMessage = nil
        } catch let failure as AIFailure {
            usageMessage = failure.userMessage
        } catch {
            usageMessage = "Usage could not be read: \(error.localizedDescription)"
        }
        availability = gateway.store.record(for: accountID)
    }

    private func saveKey() {
        do {
            try keyStore.save(apiKey, for: accountID)
            gateway.clearPause(accountID: accountID)
            availability = gateway.store.record(for: accountID)
            apiKey = ""
            hasSavedKey = true
            notice = "Key saved in Keychain."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func forgetKey() {
        do {
            try keyStore.delete(for: accountID)
            apiKey = ""
            hasSavedKey = false
            notice = "Saved key removed."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveModelSettings() {
        do {
            try accounts.updateAISettings(
                accountID: accountID,
                model: modelID,
                temperature: temperature,
                maxTokens: Int16(maxTokens)
            )
            notice = "Model settings saved for this profile."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveLearningPreferences() {
        do {
            try accounts.updateLearningPreferences(
                accountID: accountID,
                level: learningLevel,
                preferredLanguage: preferredLanguage,
                teachingMode: teachingMode,
                dailyGoalMinutes: dailyGoalMinutes
            )
            notice = "Teaching preferences saved for this profile."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveVoiceSettings() {
        do {
            try accounts.updateVoiceSettings(
                accountID: accountID,
                inputLanguage: voiceInputLanguage,
                speechRate: speechRate,
                voiceIdentifier: mandarinVoiceIdentifier
            )
            notice = "Voice preferences saved for this profile."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshModels() async {
        isLoadingModels = true
        defer { isLoadingModels = false }
        do {
            availableModels = try await gateway.provider.availableModels()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func testConnection() async {
        isTestingConnection = true
        defer { isTestingConnection = false }
        do {
            guard let apiKey = try keyStore.load(for: accountID), !apiKey.isEmpty else {
                throw TutorServiceError.missingAPIKey
            }
            // An explicit test is the one deliberate extra attempt after a pause.
            gateway.clearPause(accountID: accountID)
            _ = try await gateway.reply(
                accountID: accountID,
                apiKey: apiKey,
                request: AIReplyRequest(
                    conversation: [ChatTurn(role: "user", content: "Reply with OK only.")],
                    model: modelID,
                    temperature: temperature,
                    maxTokens: min(maxTokens, 64),
                    tutorContext: "Connection check only. No learner history is included."
                )
            )
            availability = gateway.store.record(for: accountID)
            notice = "OpenRouter connection succeeded."
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
