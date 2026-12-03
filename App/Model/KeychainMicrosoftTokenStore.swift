import Foundation
import SideEyeCore

/// Keeps one account's Microsoft tokens in the Keychain, as JSON, under `AccountStore.tokenKeychainAccount`.
/// Tokens are never written anywhere else and never logged.
struct KeychainMicrosoftTokenStore: MicrosoftTokenStore {
    private let keychainAccount: String

    init(account: MailAccount) {
        keychainAccount = AccountStore.tokenKeychainAccount(for: account)
    }

    func load() -> MicrosoftTokens? {
        guard let json = KeychainStore.get(keychainAccount) else { return nil }
        return try? JSONDecoder().decode(MicrosoftTokens.self, from: Data(json.utf8))
    }

    func save(_ tokens: MicrosoftTokens) throws {
        let data = try JSONEncoder().encode(tokens)
        try KeychainStore.set(String(decoding: data, as: UTF8.self), for: keychainAccount)
    }
}
