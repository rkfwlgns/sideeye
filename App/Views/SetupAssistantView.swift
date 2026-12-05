import SwiftUI
import SideEyeCore

/// Guided first-run setup: connect an email account, then (optionally) an AI provider.
/// Shown as a sheet on first launch and from the "Set Up SideEye" button.
struct SetupAssistantView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.personality) private var personality
    @AppStorage(Personality.storageKey) private var personalityRaw = Personality.sideEye.rawValue

    enum Step: Int, CaseIterable {
        case welcome, email, ai, done

        var title: String {
            switch self {
            case .welcome: "Welcome"
            case .email: "Email"
            case .ai: "AI"
            case .done: "Done"
            }
        }
    }

    @State private var step: Step = .welcome

    // Email drafts
    @State private var presetID = MailProviderPreset.gmail.id
    @State private var emailAddress = ""
    @State private var appPassword = ""
    @State private var emailSkipped = false
    @State private var emailError: String?
    @State private var testingConnection = false
    /// The Microsoft account whose tokens are saved and whose connection test passed.
    @State private var microsoftAccount: MailAccount?

    // AI drafts (committed to settings and the Keychain on Continue)
    @State private var aiKind: LLMProviderKind = .none
    @State private var apiKey = ""
    @State private var aiModel = ""
    @State private var ollamaURL = "http://localhost:11434"
    @State private var testState: TestState = .idle
    @State private var aiError: String?
    @State private var ollama: OllamaStatus = .checking

    enum OllamaStatus: Equatable {
        case checking, notRunning, running(models: [String])
    }

    enum TestState: Equatable {
        case idle, testing, passed, failed(String)
    }

    private var preset: MailProviderPreset {
        MailProviderPreset.all.first { $0.id == presetID } ?? .gmail
    }

    var body: some View {
        VStack(spacing: 0) {
            StepIndicator(current: step)
                .padding(.vertical, 14)
            Divider()
            ScrollView {
                Group {
                    switch step {
                    case .welcome: welcomeStep
                    case .email: emailStep
                    case .ai: aiStep
                    case .done: doneStep
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            Divider()
            footer
                .padding(16)
        }
        .frame(width: 600, height: 580)
        .onAppear(perform: loadExisting)
        .onDisappear { discardUnsavedMicrosoftTokens(for: microsoftAccount) }
    }

    // MARK: - Steps

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            SideEyeMascot(level: .kindaSus, animated: personality.isFun)
                .frame(width: 88)
            Text(personality.isFun ? "Let's get you some side-eye" : "Let's set up SideEye")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
            Text(personality.isFun
                 ? "SideEye looks at every email so you don't have to squint. Two quick steps:"
                 : "Two quick steps:")
            Label("Connect your email account", systemImage: "envelope")
            Label("Optionally, add an AI provider to catch scams written in plain language", systemImage: "sparkles")
            Text("Passwords and API keys are stored in your Mac's Keychain. SideEye has no server, and nothing is sent anywhere until you turn it on.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 8)

            if let account = model.account {
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Connected as \(account.emailAddress) (\(account.preset.displayName))",
                              systemImage: "person.crop.circle.badge.checkmark")
                            .font(.headline)
                        Text("Continue signs you out of this account so you can set up again. Your mail stays where it is; SideEye only forgets the sign-in.")
                            .foregroundStyle(.secondary)
                        Button("Keep this account, just change AI settings") { step = .ai }
                            .buttonStyle(.link)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
            }

            Toggle("Keep it professional (plain wording, still mascot). Good for work Macs.", isOn: Binding(
                get: { personalityRaw == Personality.professional.rawValue },
                set: { personalityRaw = ($0 ? Personality.professional : .sideEye).rawValue }))
                .toggleStyle(.checkbox)
                .padding(.top, 4)
        }
    }

    private var emailStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connect your email").font(.title2.bold())

            Picker("Provider", selection: $presetID) {
                ForEach(MailProviderPreset.all) { preset in
                    let comingSoon = preset.auth == .oauth2 && !MicrosoftOAuthConfig.isConfigured
                    Text(comingSoon ? "\(preset.displayName) (coming soon)" : preset.displayName)
                        .tag(preset.id)
                        .selectionDisabled(comingSoon)
                }
            }
            .pickerStyle(.radioGroup)

            if preset.auth == .oauth2 {
                MicrosoftSignInCard(signedInAddress: microsoftAccount?.emailAddress, isBusy: testingConnection) {
                    Task { await signInWithMicrosoft() }
                }
            } else {
                AppPasswordInstructions(preset: preset)
            }

            Form {
                TextField("Email address", text: $emailAddress, prompt: Text("you@example.com"))
                    .textContentType(.emailAddress)
                if preset.auth == .appPassword {
                    SecureField("\(preset.displayName) app password", text: $appPassword, prompt: Text(passwordPrompt))
                }
            }
            .formStyle(.grouped)
            .padding(.horizontal, -20)

            if let emailError {
                Label(emailError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }

            if let account = model.account {
                // Removes the saved address and deletes the app password from the Keychain. SideEye goes back to the demo inbox.
                Button("Disconnect \(account.emailAddress)", systemImage: "xmark.circle", role: .destructive) {
                    do {
                        try model.removeAccount()
                        emailAddress = ""
                        appPassword = ""
                        microsoftAccount = nil
                    } catch {
                        emailError = error.localizedDescription
                    }
                }
                .buttonStyle(.borderless)
            }

            if testingConnection {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Signing in to \(preset.displayName)…")
                }
            }

            Label("SideEye reads mail without marking it read, and only changes things when you click Archive, Flag, Quarantine, or Delete.",
                  systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .onChange(of: presetID) {
            emailError = nil
            // The saved address belongs to the saved provider. Don't carry it to another provider,
            // where it would also be sent to Microsoft as the sign-in hint.
            if let account = model.account {
                if account.preset.id != presetID, emailAddress == account.emailAddress {
                    emailAddress = ""
                } else if account.preset.id == presetID, emailAddress.isEmpty {
                    emailAddress = account.emailAddress
                }
            }
        }
    }

    private var passwordPrompt: String {
        if let account = model.account, account.preset.id == presetID, AccountStore.hasCredentials(for: account) {
            return "Saved in Keychain"
        }
        return preset.id == "gmail" ? "16 letters from Google" : "From \(preset.displayName)"
    }

    private var aiStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add an AI provider (optional)").font(.title2.bold())
            Text("SideEye's built-in rules catch spoofed senders, look-alike domains, and dangerous links and attachments. An AI model also catches scams that are just persuasive writing, like fake invoices and \"quick favor\" requests.")
                .foregroundStyle(.secondary)

            Picker("Provider", selection: $aiKind) {
                ForEach(LLMProviderKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .onChange(of: aiKind) {
                loadAIDrafts(); testState = .idle; aiError = nil
                if aiKind == .ollama { Task { await checkOllama() } }
            }

            if aiKind == .ollama {
                ollamaSetup
            }

            if aiKind != .none && !(aiKind == .ollama && ollama == .notRunning) {
                Form {
                    if aiKind.needsAPIKey {
                        SecureField("API key", text: $apiKey,
                                    prompt: Text(KeychainStore.has(aiKind.keychainAccount) ? "Saved in Keychain" : "Paste your key"))
                    }
                    if aiKind == .ollama, case .running(let models) = ollama, !models.isEmpty {
                        Picker("Model", selection: $aiModel) {
                            if !models.contains(aiModel) { Text("Choose a model").tag(aiModel) }
                            ForEach(models, id: \.self) { Text($0).tag($0) }
                        }
                    } else {
                        TextField("Model", text: $aiModel, prompt: Text(modelPrompt))
                    }
                    if aiKind == .ollama {
                        TextField("Server", text: $ollamaURL)
                            .onSubmit { Task { await checkOllama() } }
                    }
                }
                .formStyle(.grouped)
                .padding(.horizontal, -20)
                .onChange(of: apiKey) { testState = .idle }
                .onChange(of: aiModel) { testState = .idle }

                HStack {
                    Button("Test") { Task { await runTest() } }
                        .disabled(draftLLM == nil || testState == .testing)
                    switch testState {
                    case .idle: EmptyView()
                    case .testing: ProgressView().controlSize(.small)
                    case .passed: Label("It works", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failed(let message): Label(message, systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    }
                }

                if aiKind.needsAPIKey, let link = keyHelpURL {
                    Link("Where do I get an API key?", destination: link)
                }
                Text(privacyNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let aiError {
                Label(aiError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
        }
    }

    /// Ollama needs no key: it's a free app that runs models on this Mac. Detect it and guide setup.
    @ViewBuilder
    private var ollamaSetup: some View {
        switch ollama {
        case .checking:
            HStack { ProgressView().controlSize(.small); Text("Looking for Ollama on this Mac…") }
        case .running(let models) where !models.isEmpty:
            Label("Ollama is running. No API key needed. Pick a model below.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .running, .notRunning:
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    if ollama == .notRunning {
                        Label("Ollama isn't running on this Mac", systemImage: "exclamationmark.circle")
                            .font(.headline)
                        Text("Ollama is a free app that runs AI models on your Mac. No API key or account needed, and your email never leaves your computer.")
                            .foregroundStyle(.secondary)
                        Text("1. Download Ollama, open it, and leave it running.")
                    } else {
                        Label("Ollama is running, but has no models yet", systemImage: "exclamationmark.circle")
                            .font(.headline)
                    }
                    Text("\(ollama == .notRunning ? "2" : "1"). In Terminal, download a model (a few GB):")
                    Text("ollama pull llama3.2")
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    Text("\(ollama == .notRunning ? "3" : "2"). Click Check again.")
                    HStack {
                        if ollama == .notRunning {
                            Link(destination: URL(string: "https://ollama.com/download")!) {
                                Label("Download Ollama", systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button("Check again") { Task { await checkOllama() } }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        }
    }

    private func checkOllama() async {
        ollama = .checking
        guard let base = URL(string: ollamaURL.trimmingCharacters(in: .whitespaces)) else { ollama = .notRunning; return }
        struct Tags: Decodable { struct Model: Decodable { var name: String }; var models: [Model] }
        do {
            var request = URLRequest(url: base.appending(path: "api/tags"), timeoutInterval: 3)
            request.httpMethod = "GET"
            let (data, _) = try await URLSession.shared.data(for: request)
            let names = try JSONDecoder().decode(Tags.self, from: data).models.map(\.name).sorted()
            ollama = .running(models: names)
            if aiModel.isEmpty, let first = names.first { aiModel = first }
        } catch {
            ollama = .notRunning
        }
    }

    private var doneStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            SideEyeMascot(level: .notSus, behavior: .watching, animated: personality.isFun)
                .frame(width: 88)
            Text(personality.isFun ? "Eyes open. You're all set." : "You're all set")
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))

            if let account = model.account {
                Label("\(account.emailAddress) (\(account.preset.displayName))", systemImage: "envelope")
            } else {
                Label("No email account yet. You can add one anytime with Set Up SideEye.", systemImage: "envelope")
                    .foregroundStyle(.secondary)
            }
            Label(aiSummary, systemImage: "sparkles")

            Text("You can change any of this later with the Set Up SideEye button in the sidebar, or in Settings (⌘,).")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }
    }

    // MARK: - Footer and navigation

    private var footer: some View {
        HStack {
            if step == .welcome || step == .email || step == .ai {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            Spacer()
            if step == .email || step == .ai {
                Button("Back") { go(-1) }
            }
            if step == .email {
                Button("Skip") { emailSkipped = true; emailError = nil; go(1) }
            }
            Button(step == .done ? (personality.isFun ? "Start Side-Eyeing" : "Start Using SideEye") : "Continue") { advance() }
                .keyboardShortcut(.defaultAction)
                .disabled(testingConnection || (step == .email && preset.auth == .oauth2 && microsoftAccount == nil))
                .buttonStyle(.borderedProminent)
        }
    }

    private func go(_ delta: Int) {
        if let next = Step(rawValue: step.rawValue + delta) { step = next }
    }

    private func advance() {
        switch step {
        case .welcome:
            signOutForFreshSetup()
            go(1)
        case .email:
            Task {
                if await saveEmail() { emailSkipped = false; go(1) }
            }
        case .ai:
            if saveAI() { go(1) }
        case .done:
            dismiss()
        }
    }

    // MARK: - Saving

    private func saveEmail() async -> Bool {
        let address = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        // Google shows app passwords in groups of four separated by spaces; the spaces aren't part of it.
        let password = appPassword.filter { !$0.isWhitespace }

        if preset.auth == .oauth2 {
            // Sign-in already saved the tokens and tested the connection.
            guard let account = microsoftAccount else {
                emailError = "Sign in with Microsoft first, or Skip."
                return false
            }
            do {
                try model.saveAccount(account, password: nil)
                emailError = nil
                return true
            } catch {
                emailError = "Couldn't save to the Keychain: \(error.localizedDescription)"
                return false
            }
        }
        guard Self.looksLikeEmail(address) else {
            emailError = "That doesn't look like an email address."
            return false
        }

        var account = model.account ?? MailAccount(emailAddress: address, preset: preset)
        let switchingProvider = account.preset.id != preset.id
        account.emailAddress = address
        account.preset = preset

        let hasSavedPassword = !switchingProvider && AccountStore.hasCredentials(for: account)
        guard !password.isEmpty || hasSavedPassword else {
            emailError = "Paste the app password from \(preset.displayName)."
            return false
        }

        // Sign in once before saving, so a typo shows up here instead of as an empty inbox.
        let passwordToTest = password.isEmpty ? KeychainStore.get(AccountStore.passwordKeychainAccount(for: account)) ?? "" : password
        testingConnection = true
        emailError = nil
        defer { testingConnection = false }
        do {
            try await IMAPMailService.testConnection(account: account, password: passwordToTest)
        } catch {
            emailError = error.localizedDescription
            return false
        }

        do {
            try model.saveAccount(account, password: password)
            appPassword = ""
            emailError = nil
            return true
        } catch {
            emailError = "Couldn't save to the Keychain: \(error.localizedDescription)"
            return false
        }
    }

    /// Running setup again starts from a clean slate: sign out of the saved account (its app password
    /// or Microsoft tokens are deleted from the Keychain). "Keep this account" skips this.
    private func signOutForFreshSetup() {
        guard model.account != nil else { return }
        do {
            try model.removeAccount()
            emailAddress = ""
            appPassword = ""
            microsoftAccount = nil
            emailError = nil
        } catch {
            emailError = "Couldn't sign out: \(error.localizedDescription)"
        }
    }

    /// Opens Microsoft's sign-in sheet, stores the tokens, and checks that the mailbox opens.
    private func signInWithMicrosoft() async {
        let typed = emailAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        emailError = nil
        testingConnection = true
        defer { testingConnection = false }
        var address = typed
        var tokensSavedFor: MailAccount?
        do {
            let (tokens, username) = try await MicrosoftSignIn.run(loginHint: typed.isEmpty ? nil : typed)
            address = (username?.isEmpty == false ? username : nil) ?? typed
            guard Self.looksLikeEmail(address) else {
                emailError = "That doesn't look like an email address."
                return
            }
            // Reuse the id from an earlier sign-in in this session, so a second try overwrites
            // the same Keychain item instead of leaving the first refresh token behind.
            var account = microsoftAccount ?? model.account ?? MailAccount(emailAddress: address, preset: preset)
            account.emailAddress = address
            account.preset = preset
            let store = KeychainMicrosoftTokenStore(account: account)
            try store.save(tokens)
            tokensSavedFor = account
            try await IMAPMailService.testConnection(account: account, credentials: MicrosoftTokenProvider(store: store))
            emailAddress = address
            microsoftAccount = account
        } catch {
            if tokensSavedFor != nil, tokensSavedFor != microsoftAccount {
                discardUnsavedMicrosoftTokens(for: tokensSavedFor)
            }
            // Closing the sheet gives nil: stay on this step quietly.
            emailError = MicrosoftOAuth.setupErrorMessage(for: error, address: address)
        }
    }

    /// Deletes tokens from a sign-in that never became the saved account, so no refresh token is left
    /// where "Disconnect" can't reach it. The saved Outlook account's own tokens are never touched.
    private func discardUnsavedMicrosoftTokens(for account: MailAccount?) {
        guard let account else { return }
        if let saved = model.account, saved.id == account.id, saved.preset.auth == .oauth2 { return }
        try? KeychainStore.set(nil, for: AccountStore.tokenKeychainAccount(for: account))
    }

    private func saveAI() -> Bool {
        let defaults = UserDefaults.standard
        if aiKind.needsAPIKey && apiKey.isEmpty && !KeychainStore.has(aiKind.keychainAccount) {
            aiError = "Paste an API key, or choose Off to skip AI for now."
            return false
        }
        if aiKind == .openAI || aiKind == .ollama, aiModel.trimmingCharacters(in: .whitespaces).isEmpty {
            aiError = "Enter a model name."
            return false
        }
        do {
            if aiKind.needsAPIKey, !apiKey.isEmpty {
                try KeychainStore.set(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: aiKind.keychainAccount)
                apiKey = ""
            }
        } catch {
            aiError = "Couldn't save to the Keychain: \(error.localizedDescription)"
            return false
        }
        defaults.set(aiKind.rawValue, forKey: SettingsKey.llmProvider)
        let model = aiModel.trimmingCharacters(in: .whitespaces)
        switch aiKind {
        case .none: break
        case .anthropic: defaults.set(model.isEmpty ? "claude-haiku-5-5" : model, forKey: SettingsKey.anthropicModel)
        case .openAI: defaults.set(model, forKey: SettingsKey.openAIModel)
        case .ollama:
            defaults.set(model, forKey: SettingsKey.ollamaModel)
            defaults.set(ollamaURL, forKey: SettingsKey.ollamaURL)
        }
        aiError = nil
        return true
    }

    // MARK: - Loading existing settings

    private func loadExisting() {
        if let account = model.account {
            presetID = account.preset.id
            emailAddress = account.emailAddress
            if account.preset.auth == .oauth2, AccountStore.hasCredentials(for: account), !model.needsMicrosoftSignIn {
                microsoftAccount = account
            }
        }
        if model.setupOpensOnEmail {
            model.setupOpensOnEmail = false
            step = .email
        }
        aiKind = LLMProviderKind(rawValue: UserDefaults.standard.string(forKey: SettingsKey.llmProvider) ?? "") ?? .none
        loadAIDrafts()
        if aiKind == .ollama { Task { await checkOllama() } }
    }

    private func loadAIDrafts() {
        let defaults = UserDefaults.standard
        apiKey = ""
        switch aiKind {
        case .none: aiModel = ""
        case .anthropic: aiModel = defaults.string(forKey: SettingsKey.anthropicModel) ?? "claude-haiku-5-5"
        case .openAI: aiModel = defaults.string(forKey: SettingsKey.openAIModel) ?? ""
        case .ollama:
            aiModel = defaults.string(forKey: SettingsKey.ollamaModel) ?? ""
            ollamaURL = defaults.string(forKey: SettingsKey.ollamaURL) ?? "http://localhost:11434"
        }
    }

    // MARK: - AI helpers

    /// The provider built from what's typed, falling back to the saved key.
    private var draftLLM: (any LLMProvider)? {
        let key = apiKey.isEmpty ? KeychainStore.get(aiKind.keychainAccount) : apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return ProviderFactory.makeLLM(kind: aiKind, apiKey: key, model: aiModel, ollamaURL: ollamaURL)
    }

    private func runTest() async {
        guard let llm = draftLLM else { return }
        testState = .testing
        if let failure = await ProviderFactory.testLLM(llm) {
            testState = .failed(failure)
        } else {
            testState = .passed
        }
    }

    private var modelPrompt: String {
        switch aiKind {
        case .anthropic: "claude-haiku-5-5"
        case .openAI: "Model name"
        case .ollama: "A model you've pulled with ollama pull"
        case .none: ""
        }
    }

    private var keyHelpURL: URL? {
        switch aiKind {
        case .anthropic: URL(string: "https://console.anthropic.com/settings/keys")
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .ollama: URL(string: "https://ollama.com/download")
        case .none: nil
        }
    }

    private var privacyNote: String {
        aiKind == .ollama
            ? "Runs entirely on this Mac. No email content leaves your computer."
            : "Email content is sent to \(aiKind.title) for analysis. Your key is stored in the macOS Keychain."
    }

    private var aiSummary: String {
        let kind = LLMProviderKind(rawValue: UserDefaults.standard.string(forKey: SettingsKey.llmProvider) ?? "") ?? .none
        return kind == .none ? "AI analysis is off (rules only)" : "AI analysis with \(kind.title)"
    }

    static func looksLikeEmail(_ text: String) -> Bool {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !text.contains(" ") else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }
}

// MARK: - Pieces

private struct StepIndicator: View {
    let current: SetupAssistantView.Step

    var body: some View {
        HStack(spacing: 8) {
            ForEach(SetupAssistantView.Step.allCases, id: \.self) { step in
                HStack(spacing: 6) {
                    Image(systemName: step.rawValue < current.rawValue ? "checkmark.circle.fill"
                          : step == current ? "\(step.rawValue + 1).circle.fill" : "\(step.rawValue + 1).circle")
                        .foregroundStyle(step.rawValue <= current.rawValue ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Text(step.title)
                        .fontWeight(step == current ? .semibold : .regular)
                        .foregroundStyle(step == current ? .primary : .secondary)
                }
                if step != SetupAssistantView.Step.allCases.last {
                    Rectangle().fill(.separator).frame(width: 24, height: 1)
                }
            }
        }
    }
}

/// Provider-specific steps for creating an app password.
private struct AppPasswordInstructions: View {
    let preset: MailProviderPreset

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                switch preset.id {
                case "gmail":
                    Label("First, get an app password from Google", systemImage: "key.fill")
                        .font(.headline)
                    Text("Your regular Gmail password won't work here. Google makes a separate 16-letter password just for SideEye, which you can revoke anytime.")
                        .foregroundStyle(.secondary)
                    Text("1. Click the button below and sign in to Google.")
                    Text("2. If asked, turn on 2-Step Verification first.")
                    Text("3. Name it \"SideEye\", click **Create**, and copy the 16-letter password.")
                    Text("4. Paste it into **App password** below.")
                    Link(destination: URL(string: "https://myaccount.google.com/apppasswords")!) {
                        Label("Create a Google app password", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                case "yahoo":
                    Label("First, get an app password from Yahoo", systemImage: "key.fill")
                        .font(.headline)
                    Text("Your regular Yahoo password won't work here. Yahoo makes a separate password just for SideEye, which you can revoke anytime.")
                        .foregroundStyle(.secondary)
                    Text("1. Open Yahoo Account security.")
                    Text("2. Choose Generate app password, name it \"SideEye\", and click Generate.")
                    Text("3. Copy the password and paste it below.")
                    Link("Open Yahoo Account security", destination: URL(string: "https://login.yahoo.com/account/security")!)
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}
