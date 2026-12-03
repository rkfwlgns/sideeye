import Foundation
import Synchronization
import Testing
@testable import SideEyeCore

private final class FakeStore: MicrosoftTokenStore {
    private let state: Mutex<(current: MicrosoftTokens?, saved: [MicrosoftTokens])>

    init(_ tokens: MicrosoftTokens?) { state = Mutex((tokens, [])) }

    var saved: [MicrosoftTokens] { state.withLock { $0.saved } }

    func load() -> MicrosoftTokens? { state.withLock { $0.current } }

    func save(_ tokens: MicrosoftTokens) throws {
        state.withLock {
            $0.current = tokens
            $0.saved.append(tokens)
        }
    }
}

private actor FakePoster: FormPoster {
    private let data: Data
    private let status: Int
    private(set) var calls = 0
    private(set) var lastFields: [String: String]?

    init(json: String, status: Int) {
        data = Data(json.utf8)
        self.status = status
    }

    func postForm(_ url: URL, fields: [String: String]) async throws -> (Data, Int) {
        calls += 1
        lastFields = fields
        return (data, status)
    }
}

private actor CountingProvider: IMAPCredentialProvider {
    private(set) var requests: [Bool] = []

    func credential(forceRefresh: Bool) async throws -> IMAPCredential {
        requests.append(forceRefresh)
        return .oauthAccessToken("T\(requests.count)")
    }
}

@Suite("Microsoft token provider")
struct MicrosoftTokenProviderTests {

    @Test func xoauth2StringIsExact() {
        #expect(IMAPCredential.xoauth2(user: "me@hotmail.com", accessToken: "tok")
                == Data("user=me@hotmail.com\u{1}auth=Bearer tok\u{1}\u{1}".utf8).base64EncodedString())
    }

    @Test func freshTokenIsReusedWithoutNetwork() async throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let store = FakeStore(MicrosoftTokens(accessToken: "A", refreshToken: "R", expiresAt: now.addingTimeInterval(600)))
        let poster = FakePoster(json: "{}", status: 200)
        let provider = MicrosoftTokenProvider(store: store, poster: poster, now: { now })
        #expect(try await provider.credential(forceRefresh: false) == .oauthAccessToken("A"))
        #expect(await poster.calls == 0)
    }

    @Test func tokenNearExpiryIsRefreshedAndRotationSaved() async throws {   // Review Focus 1 & 2
        let now = Date(timeIntervalSince1970: 1_000)
        let store = FakeStore(MicrosoftTokens(accessToken: "A", refreshToken: "R1", expiresAt: now.addingTimeInterval(30)))
        let poster = FakePoster(json: #"{"access_token":"A2","refresh_token":"R2","expires_in":3600}"#, status: 200)
        let provider = MicrosoftTokenProvider(store: store, poster: poster, now: { now })
        #expect(try await provider.credential(forceRefresh: false) == .oauthAccessToken("A2"))
        #expect(store.saved.last?.refreshToken == "R2")
        #expect(await poster.lastFields?["grant_type"] == "refresh_token")
    }

    @Test func revokedRefreshTokenMeansSignInRequired() async {
        let store = FakeStore(MicrosoftTokens(accessToken: "A", refreshToken: "R", expiresAt: .distantPast))
        let provider = MicrosoftTokenProvider(store: store, poster: FakePoster(json: #"{"error":"invalid_grant"}"#, status: 400))
        await #expect(throws: MicrosoftAuthError.signInRequired) { try await provider.credential(forceRefresh: false) }
    }

    @Test func noStoredTokensMeansSignInRequired() async {
        let provider = MicrosoftTokenProvider(store: FakeStore(nil), poster: FakePoster(json: "{}", status: 200))
        await #expect(throws: MicrosoftAuthError.signInRequired) { try await provider.credential(forceRefresh: false) }
    }

    @Test func retriesExactlyOnceOnRejection() async throws {          // Review Focus 3
        let provider = CountingProvider()
        var attempts = 0
        await #expect(throws: IMAPError.oauthRejected) {
            try await withOAuthRetry(provider) { (_: IMAPCredential) -> Void in attempts += 1; throw IMAPError.oauthRejected }
        }
        #expect(attempts == 2)
        #expect(await provider.requests == [false, true])
    }

    @Test func nonAuthErrorsAreNotRetried() async {
        let provider = CountingProvider()
        var attempts = 0
        await #expect(throws: IMAPError.timedOut) {
            try await withOAuthRetry(provider) { (_: IMAPCredential) -> Void in attempts += 1; throw IMAPError.timedOut }
        }
        #expect(attempts == 1)
    }
}
