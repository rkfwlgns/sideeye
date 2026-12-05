import CryptoKit
import Foundation
import Security

/// Access and refresh tokens for one Microsoft mailbox. Stored only in the Keychain.
public struct MicrosoftTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }
}

public enum MicrosoftAuthError: Error, Equatable, LocalizedError {
    case cancelled
    case stateMismatch
    case badResponse
    case signInRequired
    case microsoftError(code: String, description: String)

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return ""
        case .stateMismatch, .badResponse:
            return "Microsoft sign-in didn't finish. Try again."
        case .signInRequired:
            return "Your Microsoft sign-in expired. Sign in again to keep checking your mail."
        case .microsoftError(let code, let description):
            let said = "(Microsoft said: \(code))"
            switch Self.reason(code: code, description: description) {
            case .notPersonalAccount:
                return "SideEye works with personal Microsoft accounts like Outlook.com and Hotmail. Work and school accounts aren't supported yet. \(said)"
            case .microsoftBusy:
                return "Microsoft is having trouble right now. Try again in a few minutes. \(said)"
            case .sideEyeSetup:
                return "This is a problem with SideEye's Microsoft setup, not your account. Please report it at github.com/rkfwlgns/sideeye/issues. \(said)"
            case .other:
                return "Microsoft sign-in didn't finish. Try again. \(said)"
            }
        }
    }

    /// What a Microsoft error means for the user, so the message says what they can do about it.
    enum Reason: Equatable { case notPersonalAccount, microsoftBusy, sideEyeSetup, other }

    /// Sorts Microsoft's OAuth `error` codes and AADSTS codes (from `error_description`).
    /// Sources: learn.microsoft.com, "Microsoft identity platform and OAuth 2.0 authorization code flow"
    /// (authorize and token endpoint error tables) and "Microsoft Entra authentication and authorization
    /// error codes", checked 2026-12-05. Microsoft documents no specific code for a work account on a
    /// personal-accounts-only app (its sign-in page usually stops those itself), so only AADSTS50020,
    /// "user account does not exist in tenant", is read as the wrong kind of account.
    static func reason(code: String, description: String) -> Reason {
        func mentions(_ ids: String...) -> Bool { ids.contains { description.contains($0) } }
        if mentions("AADSTS50020") { return .notPersonalAccount }
        if ["server_error", "temporarily_unavailable"].contains(code) { return .microsoftBusy }
        // A wrong redirect address (50011), an unknown app (700016), or the app's registration
        // refusing this request: nothing the user can fix.
        if mentions("AADSTS50011", "AADSTS700016")
            || ["unauthorized_client", "invalid_client", "unsupported_response_type",
                "unsupported_grant_type", "invalid_scope", "invalid_resource"].contains(code) {
            return .sideEyeSetup
        }
        return .other
    }
}

/// Pure OAuth 2.0 (authorization code + PKCE) logic for personal Microsoft accounts.
/// No networking here; callers post the returned form fields and pass the response back.
public enum MicrosoftOAuth {
    public static let authority = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0")!
    public static let redirectURI = "io.github.rkfwlgns.sideeye://oauth/microsoft"
    public static let callbackScheme = "io.github.rkfwlgns.sideeye"
    public static let scopes = "openid profile offline_access https://outlook.office.com/IMAP.AccessAsUser.All"

    public static var tokenURL: URL { authority.appending(path: "token") }

    public struct PKCE: Sendable {
        public let verifier: String
        public let challenge: String

        init(verifier: String, challenge: String) {
            self.verifier = verifier
            self.challenge = challenge
        }

        public static func make() -> PKCE {
            var bytes = [UInt8](repeating: 0, count: 32)
            let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
            let verifier = Data(bytes).base64URLEncodedString()
            return PKCE(verifier: verifier, challenge: challenge(for: verifier))
        }

        public static func challenge(for verifier: String) -> String {
            Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
        }
    }

    public static func authorizeURL(pkce: PKCE, state: String, loginHint: String?) -> URL {
        var components = URLComponents(url: authority.appending(path: "authorize"), resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: MicrosoftOAuthConfig.clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_mode", value: "query"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "select_account"),
        ]
        if let loginHint, !loginHint.isEmpty {
            items.append(URLQueryItem(name: "login_hint", value: loginHint))
        }
        components.queryItems = items
        return components.url!
    }

    /// Reads the authorization code from the redirect. The state is checked before anything else.
    public static func authorizationCode(from callback: URL, expectedState: String) throws(MicrosoftAuthError) -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard value("state") == expectedState else { throw .stateMismatch }
        if let error = value("error") {
            if error == "access_denied" { throw .cancelled }
            throw .microsoftError(code: error, description: value("error_description") ?? "")
        }
        guard let code = value("code"), !code.isEmpty else { throw .badResponse }
        return code
    }

    public static func tokenRequestFields(code: String, verifier: String) -> [String: String] {
        [
            "client_id": MicrosoftOAuthConfig.clientID,
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "code_verifier": verifier,
            "scope": scopes,
        ]
    }

    public static func refreshRequestFields(refreshToken: String) -> [String: String] {
        [
            "client_id": MicrosoftOAuthConfig.clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "scope": scopes,
        ]
    }

    private struct TokenResponse: Decodable {
        var access_token: String?
        var refresh_token: String?
        var expires_in: Double?
        var id_token: String?
        var error: String?
        var error_description: String?
    }

    /// Decodes a token-endpoint response. Keeps `previousRefreshToken` when Microsoft doesn't send a new one.
    public static func decodeTokens(_ data: Data, status: Int, previousRefreshToken: String?, now: Date)
        throws(MicrosoftAuthError) -> (tokens: MicrosoftTokens, username: String?)
    {
        let response: TokenResponse
        do {
            response = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            throw .badResponse
        }
        guard status == 200 else {
            if response.error == "invalid_grant" { throw .signInRequired }
            guard let code = response.error else { throw .badResponse }
            throw .microsoftError(code: code, description: response.error_description ?? "")
        }
        guard let access = response.access_token, !access.isEmpty,
              let refresh = response.refresh_token ?? previousRefreshToken, !refresh.isEmpty
        else { throw .badResponse }

        let tokens = MicrosoftTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: now.addingTimeInterval(response.expires_in ?? 3600)
        )
        return (tokens, response.id_token.flatMap(preferredUsername(fromIDToken:)))
    }

    /// What the Setup Assistant shows when sign-in or the first connection fails; nil means stay quiet.
    /// Right after a fresh sign-in, a refused IMAP login almost always means IMAP is turned off.
    public static func setupErrorMessage(for error: any Error, address: String) -> String? {
        if error as? MicrosoftAuthError == .cancelled { return nil }
        if error as? IMAPError == .oauthRejected {
            // A Microsoft account made with another provider's address (say Gmail) has no mailbox at all.
            if !isMicrosoftMailAddress(address) {
                return "\(address) is a Microsoft account, but it has no Outlook.com mailbox for SideEye to open. Sign in with your Outlook.com or Hotmail address instead."
            }
            return "Microsoft signed you in, but your mailbox didn't let SideEye in. In Outlook.com, open Settings → Mail → Forwarding and IMAP, turn on \"Let devices and apps use IMAP\", then sign in again."
        }
        return error.localizedDescription
    }

    /// Whether `address` is on a Microsoft consumer mail domain (outlook.com, hotmail.co.uk, live.com.au, msn.com…).
    /// Only chooses which error text to show; never used for trust decisions.
    public static func isMicrosoftMailAddress(_ address: String) -> Bool {
        guard let at = address.lastIndex(of: "@") else { return false }
        let labels = address[address.index(after: at)...].lowercased().split(separator: ".", omittingEmptySubsequences: false)
        guard let first = labels.first,
              ["outlook", "hotmail", "live", "msn", "windowslive", "passport"].contains(first)
        else { return false }
        let suffix = labels.dropFirst()
        return (1...2).contains(suffix.count)
            && suffix.allSatisfy { (2...3).contains($0.count) && $0.allSatisfy(\.isLetter) }
    }

    /// The signed-in address, used only to fill in the account's address. Never used for trust decisions.
    static func preferredUsername(fromIDToken idToken: String) -> String? {
        let parts = idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2,
              let payload = Data(base64URLEncoded: String(parts[1])),
              let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any]
        else { return nil }
        return object["preferred_username"] as? String
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        self.init(base64Encoded: base64)
    }
}

/// Why a connected Microsoft mailbox stopped working, so the inbox banner can say what to do.
public enum MicrosoftAccessProblem: Sendable, Equatable {
    /// Microsoft no longer accepts the saved sign-in (expired, revoked, or the password changed). Fix: sign in again.
    case signInExpired
    /// The sign-in is fine, but the mailbox refuses it: almost always IMAP is turned off in Outlook.com. Fix: turn IMAP on.
    case imapTurnedOff

    /// Classifies an error from loading mail; nil for anything that isn't a Microsoft access problem.
    public init?(_ error: any Error) {
        if error as? MicrosoftAuthError == .signInRequired {
            self = .signInExpired
        } else if error as? IMAPError == .oauthRejected {
            // `oauthRejected` only surfaces after `withOAuthRetry` got a freshly refreshed token and the
            // mailbox still said no. Had the refresh failed, the error would be `signInRequired` instead.
            // So the sign-in itself is valid, and the mailbox is refusing it.
            self = .imapTurnedOff
        } else {
            return nil
        }
    }
}
