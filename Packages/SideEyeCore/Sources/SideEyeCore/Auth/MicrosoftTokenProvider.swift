import Foundation

/// Where one account's Microsoft tokens are kept (the Keychain, in the app).
public protocol MicrosoftTokenStore: Sendable {
    func load() -> MicrosoftTokens?
    func save(_ tokens: MicrosoftTokens) throws
}

/// Posts an `application/x-www-form-urlencoded` body and returns the body and HTTP status.
public protocol FormPoster: Sendable {
    func postForm(_ url: URL, fields: [String: String]) async throws -> (Data, Int)
}

extension URLSession: FormPoster {
    public func postForm(_ url: URL, fields: [String: String]) async throws -> (Data, Int) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(fields).utf8)
        let (data, response) = try await data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=")
        func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return fields.sorted { $0.key < $1.key }
            .map { "\(encode($0.key))=\(encode($0.value))" }
            .joined(separator: "&")
    }
}

/// Hands out a valid Microsoft access token, refreshing it before it expires.
/// Saves rotated refresh tokens. Concurrent callers share one refresh.
public actor MicrosoftTokenProvider: IMAPCredentialProvider {
    /// Refresh when the access token has this little time left.
    static let refreshMargin: TimeInterval = 60

    private let store: any MicrosoftTokenStore
    private let poster: any FormPoster
    private let now: @Sendable () -> Date
    private var inFlight: Task<MicrosoftTokens, any Error>?

    public init(store: any MicrosoftTokenStore,
                poster: any FormPoster = URLSession.shared,
                now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.poster = poster
        self.now = now
    }

    public func credential(forceRefresh: Bool) async throws -> IMAPCredential {
        if let inFlight {
            return .oauthAccessToken(try await inFlight.value.accessToken)
        }
        guard let stored = store.load() else { throw MicrosoftAuthError.signInRequired }
        if !forceRefresh, stored.expiresAt.timeIntervalSince(now()) > Self.refreshMargin {
            return .oauthAccessToken(stored.accessToken)
        }

        let task = Task { [store, poster, now] () async throws -> MicrosoftTokens in
            let (data, status) = try await poster.postForm(
                MicrosoftOAuth.tokenURL,
                fields: MicrosoftOAuth.refreshRequestFields(refreshToken: stored.refreshToken))
            let tokens = try MicrosoftOAuth.decodeTokens(
                data, status: status, previousRefreshToken: stored.refreshToken, now: now()).tokens
            try store.save(tokens)
            return tokens
        }
        inFlight = task
        defer { inFlight = nil }
        return .oauthAccessToken(try await task.value.accessToken)
    }
}
