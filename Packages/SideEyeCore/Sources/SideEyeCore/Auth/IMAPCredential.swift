import Foundation

/// What SideEye proves itself with when it logs in to a mailbox.
public enum IMAPCredential: Sendable, Equatable {
    case password(String)
    case oauthAccessToken(String)

    /// The SASL XOAUTH2 initial response: base64("user=<email>\u{1}auth=Bearer <token>\u{1}\u{1}").
    /// Carries a live token, so it is never logged.
    public static func xoauth2(user: String, accessToken: String) -> String {
        Data("user=\(user)\u{1}auth=Bearer \(accessToken)\u{1}\u{1}".utf8).base64EncodedString()
    }
}

/// Supplies the credential for each connection. OAuth providers refresh when asked to.
public protocol IMAPCredentialProvider: Sendable {
    func credential(forceRefresh: Bool) async throws -> IMAPCredential
}

/// An app password, as used by Gmail and Yahoo. Refreshing doesn't apply.
public struct PasswordCredentialProvider: IMAPCredentialProvider {
    private let password: String

    public init(password: String) { self.password = password }

    public func credential(forceRefresh: Bool) async throws -> IMAPCredential {
        .password(password)
    }
}

/// Runs `attempt`. If it throws `IMAPError.oauthRejected`, asks for a forced refresh and tries exactly once more.
nonisolated(nonsending)
public func withOAuthRetry<T: Sendable>(
    _ provider: any IMAPCredentialProvider,
    _ attempt: (IMAPCredential) async throws -> T
) async throws -> T {
    do {
        return try await attempt(try await provider.credential(forceRefresh: false))
    } catch IMAPError.oauthRejected {
        return try await attempt(try await provider.credential(forceRefresh: true))
    }
}
