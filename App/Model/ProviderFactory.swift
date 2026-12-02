import Foundation
import SideEyeCore

// Builds the detection pipeline from the user's settings: which AI provider (if any) and which
// reputation checks are on. Settings live in UserDefaults; keys come from the Keychain.

enum LLMProviderKind: String, CaseIterable, Identifiable {
    case none, anthropic, openAI, ollama

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Off (rules only)"
        case .anthropic: "Anthropic"
        case .openAI: "OpenAI"
        case .ollama: "Ollama (on this Mac)"
        }
    }

    var needsAPIKey: Bool { self == .anthropic || self == .openAI }
    var keychainAccount: String { "llm.\(rawValue).apiKey" }
}

/// UserDefaults keys for non-secret settings. Secrets live in the Keychain only.
enum SettingsKey {
    static let llmProvider = "llm.provider"
    static let anthropicModel = "llm.anthropic.model"
    static let openAIModel = "llm.openai.model"
    static let ollamaModel = "llm.ollama.model"
    static let ollamaURL = "llm.ollama.url"
    static let safeBrowsingEnabled = "reputation.safeBrowsing.enabled"
    static let safeBrowsingKeychainAccount = "reputation.safeBrowsing.apiKey"
    static let localFeedsEnabled = "reputation.localFeeds.enabled"
}

enum ProviderFactory {

    static var feedsDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "SideEye/Feeds", directoryHint: .isDirectory)
    }

    static func makeAnalyzer(account: MailAccount? = nil) -> SusAnalyzer {
        SusAnalyzer(
            context: RuleContext(lookalikes: LookalikeDetector(userDomains: account?.protectedDomains ?? [])),
            reputation: makeReputation(),
            llm: makeLLM())
    }

    static func makeLLM() -> (any LLMProvider)? {
        let defaults = UserDefaults.standard
        let kind = LLMProviderKind(rawValue: defaults.string(forKey: SettingsKey.llmProvider) ?? "") ?? .none
        let model: String? = switch kind {
        case .none: nil
        case .anthropic: defaults.string(forKey: SettingsKey.anthropicModel)
        case .openAI: defaults.string(forKey: SettingsKey.openAIModel)
        case .ollama: defaults.string(forKey: SettingsKey.ollamaModel)
        }
        return makeLLM(kind: kind,
                       apiKey: KeychainStore.get(kind.keychainAccount),
                       model: model,
                       ollamaURL: defaults.string(forKey: SettingsKey.ollamaURL))
    }

    /// Builds a provider from explicit values. Used by the setup assistant to test a key before saving it.
    static func makeLLM(kind: LLMProviderKind, apiKey: String?, model: String?, ollamaURL: String?) -> (any LLMProvider)? {
        switch kind {
        case .none:
            return nil
        case .anthropic:
            guard let key = apiKey.nonEmpty else { return nil }
            return AnthropicProvider(apiKey: key, model: model.nonEmpty ?? "claude-haiku-5-5")
        case .openAI:
            guard let key = apiKey.nonEmpty, let model = model.nonEmpty else { return nil }
            return OpenAIProvider(apiKey: key, model: model)
        case .ollama:
            guard let model = model.nonEmpty else { return nil }
            let fallback = URL(string: "http://localhost:11434")!
            return OllamaProvider(model: model, baseURL: URL(string: ollamaURL.nonEmpty ?? "") ?? fallback)
        }
    }

    /// Sends one tiny request to confirm the provider, key, and model all work.
    /// Returns nil on success, or a plain-language error.
    static func testLLM(_ llm: any LLMProvider) async -> String? {
        do {
            _ = try await llm.complete(
                system: "This is a connectivity check. Reply with the JSON object {\"ok\": true} and nothing else.",
                user: "Return the JSON now.")
            return nil
        } catch LLMError.http(let status, _) where status == 401 || status == 403 {
            return "\(llm.name) rejected the key. Check that you copied all of it."
        } catch LLMError.http(let status, _) where status == 404 {
            return "\(llm.name) doesn't recognize that model name."
        } catch LLMError.http(let status, _) where status == 429 {
            return "\(llm.name) says the account is rate-limited or out of credit."
        } catch {
            return error.localizedDescription
        }
    }

    static func makeReputation() -> [any ReputationProvider] {
        let defaults = UserDefaults.standard
        var providers: [any ReputationProvider] = []

        if defaults.object(forKey: SettingsKey.localFeedsEnabled) as? Bool ?? true {
            let files = (try? FileManager.default.contentsOfDirectory(at: feedsDirectory, includingPropertiesForKeys: nil)) ?? []
            let feedFiles = files.filter { $0.pathExtension == "txt" }
            if !feedFiles.isEmpty, let feeds = try? LocalFeedProvider(feedFiles: feedFiles), feeds.entryCount > 0 {
                providers.append(feeds)
            }
        }
        if defaults.bool(forKey: SettingsKey.safeBrowsingEnabled),
           let key = KeychainStore.get(SettingsKey.safeBrowsingKeychainAccount) {
            providers.append(SafeBrowsingProvider(apiKey: key))
        }
        return providers
    }
}

extension Optional where Wrapped == String {
    /// nil for nil, empty, or whitespace-only strings.
    var nonEmpty: String? {
        guard let value = self?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}
