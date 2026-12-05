import Foundation
import SideEyeCore

/// Persists the mail account. Non-secret details (address, provider) go to UserDefaults;
/// the app password or Microsoft tokens go to the Keychain only.
enum AccountStore {
    private static let accountKey = "mail.account"

    static func passwordKeychainAccount(for account: MailAccount) -> String {
        "mail.\(account.id.uuidString).appPassword"
    }

    /// Microsoft OAuth tokens (JSON), kept apart from any app password.
    static func tokenKeychainAccount(for account: MailAccount) -> String {
        "mail.\(account.id.uuidString).oauth"
    }

    static func load() -> MailAccount? {
        guard let data = UserDefaults.standard.data(forKey: accountKey) else { return nil }
        return try? JSONDecoder().decode(MailAccount.self, from: data)
    }

    /// Saves the account. A nil or empty `password` keeps whatever is already in the Keychain.
    static func save(_ account: MailAccount, password: String?) throws {
        if let password, !password.isEmpty {
            try KeychainStore.set(password, for: passwordKeychainAccount(for: account))
        }
        // Switching provider leaves the other kind of secret behind; delete it.
        switch account.preset.auth {
        case .appPassword: try KeychainStore.set(nil, for: tokenKeychainAccount(for: account))
        case .oauth2: try KeychainStore.set(nil, for: passwordKeychainAccount(for: account))
        }
        let data = try JSONEncoder().encode(account)
        UserDefaults.standard.set(data, forKey: accountKey)
    }

    /// Disconnect. Marks the account disconnected and erases its secrets in one step, so a Microsoft
    /// token refresh that is still in flight can't save tokens again (see SideEyeCore/Auth/Disconnect.swift).
    static func remove(_ account: MailAccount) throws {
        try DisconnectedAccounts.shared.disconnect(account.id) {
            try KeychainStore.set(nil, for: passwordKeychainAccount(for: account))
            try KeychainStore.set(nil, for: tokenKeychainAccount(for: account))
        }
        UserDefaults.standard.removeObject(forKey: accountKey)
    }

    /// Whether the account can sign in: an app password or Microsoft tokens, depending on the provider.
    static func hasCredentials(for account: MailAccount) -> Bool {
        switch account.preset.auth {
        case .appPassword: KeychainStore.has(passwordKeychainAccount(for: account))
        case .oauth2: KeychainStore.has(tokenKeychainAccount(for: account))
        }
    }
}
