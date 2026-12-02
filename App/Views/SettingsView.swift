import SwiftUI
import SideEyeCore

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "eye") }
            AISettingsView()
                .tabItem { Label("AI", systemImage: "sparkles") }
            ReputationSettingsView()
                .tabItem { Label("Reputation", systemImage: "globe") }
        }
        .frame(width: 520)
        .scenePadding()
    }
}

struct GeneralSettingsView: View {
    @AppStorage(Personality.storageKey) private var personalityRaw = Personality.sideEye.rawValue

    var body: some View {
        Form {
            Picker("Personality", selection: $personalityRaw) {
                ForEach(Personality.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.radioGroup)

            HStack(spacing: 16) {
                SideEyeMascot(level: .kindaSus, animated: personalityRaw == Personality.sideEye.rawValue)
                    .frame(width: 90)
                Text(personalityRaw == Personality.sideEye.rawValue
                     ? "Sassy one-liners and a mascot that gives sus email the side-eye it deserves."
                     : "Same checks and colors, plain wording, and a mascot that holds still. Good for work Macs and screen sharing.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AISettingsView: View {
    @AppStorage(SettingsKey.llmProvider) private var providerRaw = LLMProviderKind.none.rawValue
    @AppStorage(SettingsKey.anthropicModel) private var anthropicModel = "claude-haiku-5-5"
    @AppStorage(SettingsKey.openAIModel) private var openAIModel = ""
    @AppStorage(SettingsKey.ollamaModel) private var ollamaModel = ""
    @AppStorage(SettingsKey.ollamaURL) private var ollamaURL = "http://localhost:11434"

    @State private var apiKeyDraft = ""
    @State private var status: String?

    private var provider: LLMProviderKind { LLMProviderKind(rawValue: providerRaw) ?? .none }

    var body: some View {
        Form {
            Picker("Provider", selection: $providerRaw) {
                ForEach(LLMProviderKind.allCases) { Text($0.title).tag($0.rawValue) }
            }

            switch provider {
            case .none:
                Text("SideEye uses only its built-in rules. They catch spoofing, look-alike domains, and dangerous links and attachments, but not scams written in plain language.")
                    .foregroundStyle(.secondary)
            case .anthropic:
                TextField("Model", text: $anthropicModel)
                apiKeyField
            case .openAI:
                TextField("Model", text: $openAIModel, prompt: Text("Model name"))
                apiKeyField
            case .ollama:
                TextField("Model", text: $ollamaModel, prompt: Text("e.g. a model you've pulled with ollama pull"))
                TextField("Server", text: $ollamaURL)
                Text("Runs entirely on this Mac. No email content leaves your computer.")
                    .foregroundStyle(.secondary)
            }

            if provider.needsAPIKey {
                Text("Email content is sent to \(provider.title) for analysis. Your key is stored in the macOS Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let status {
                Text(status).font(.caption)
            }
        }
        .formStyle(.grouped)
        .onChange(of: providerRaw) { apiKeyDraft = ""; status = nil }
    }

    private var apiKeyField: some View {
        HStack {
            SecureField("API key", text: $apiKeyDraft,
                        prompt: Text(KeychainStore.has(provider.keychainAccount) ? "Saved in Keychain" : "Paste your key"))
            Button("Save") {
                do {
                    try KeychainStore.set(apiKeyDraft, for: provider.keychainAccount)
                    apiKeyDraft = ""
                    status = "Saved to Keychain."
                } catch {
                    status = error.localizedDescription
                }
            }
            .disabled(apiKeyDraft.isEmpty)
            Button("Remove", role: .destructive) {
                try? KeychainStore.set(nil, for: provider.keychainAccount)
                status = "Removed."
            }
            .disabled(!KeychainStore.has(provider.keychainAccount))
        }
    }
}

struct ReputationSettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsKey.localFeedsEnabled) private var localFeedsEnabled = true
    @AppStorage(SettingsKey.safeBrowsingEnabled) private var safeBrowsingEnabled = false
    @State private var keyDraft = ""
    @State private var status: String?

    var body: some View {
        Form {
            Section("Threat feeds (on-device)") {
                Toggle("Check links against URLhaus and OpenPhish", isOn: $localFeedsEnabled)
                HStack {
                    Button("Update feeds now") { Task { await model.refreshThreatFeeds() } }
                    if let feedStatus = model.feedStatus {
                        Text(feedStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Feeds are downloaded to your Mac and matched locally. Your email is never uploaded.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Google Safe Browsing") {
                Toggle("Check links with Google Safe Browsing", isOn: $safeBrowsingEnabled)
                HStack {
                    SecureField("API key", text: $keyDraft,
                                prompt: Text(KeychainStore.has(SettingsKey.safeBrowsingKeychainAccount) ? "Saved in Keychain" : "Paste your key"))
                    Button("Save") {
                        do {
                            try KeychainStore.set(keyDraft, for: SettingsKey.safeBrowsingKeychainAccount)
                            keyDraft = ""
                            status = "Saved to Keychain."
                        } catch {
                            status = error.localizedDescription
                        }
                    }
                    .disabled(keyDraft.isEmpty)
                }
                Text("Link URLs (not email text) are sent to Google when this is on.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let status { Text(status).font(.caption) }
            }
        }
        .formStyle(.grouped)
    }
}
