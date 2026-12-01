import Foundation
import SideEyeCore

/// Persists the mail account. Non-secret details (address, provider) go to UserDefaults;
/// the app password goes to the Keychain only.
enum AccountStore {
    private static let accountKey = "mail.account"

    static func passwordKeychainAccount(for account: MailAccount) -> String {
        "mail.\(account.id.uuidString).appPassword"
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
        let data = try JSONEncoder().encode(account)
        UserDefaults.standard.set(data, forKey: accountKey)
    }

    static func remove(_ account: MailAccount) throws {
        try KeychainStore.set(nil, for: passwordKeychainAccount(for: account))
        UserDefaults.standard.removeObject(forKey: accountKey)
    }

    static func hasPassword(for account: MailAccount) -> Bool {
        KeychainStore.has(passwordKeychainAccount(for: account))
    }
}
