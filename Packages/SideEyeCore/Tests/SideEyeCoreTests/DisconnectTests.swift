import Foundation
import Synchronization
import Testing
@testable import SideEyeCore

// Proves "Disconnect is total" (see Sources/SideEyeCore/Auth/Disconnect.swift):
// once an account is disconnected, its Microsoft tokens can't be read or written again,
// including by a token refresh that was already talking to Microsoft at the time.

/// An in-memory stand-in for the Keychain item.
private final class MemoryStore: MicrosoftTokenStore {
    private let current: Mutex<MicrosoftTokens?>

    init(_ tokens: MicrosoftTokens?) { current = Mutex(tokens) }

    func load() -> MicrosoftTokens? { current.withLock { $0 } }
    func save(_ tokens: MicrosoftTokens) throws { current.withLock { $0 = tokens } }
    func erase() { current.withLock { $0 = nil } }
}

/// A token endpoint that holds its answer until the test releases it,
/// so the test can disconnect while a refresh is mid-flight.
private actor HeldPoster: FormPoster {
    private var release: CheckedContinuation<Void, Never>?
    private var arrived: CheckedContinuation<Void, Never>?
    private var hasArrived = false

    func postForm(_ url: URL, fields: [String: String]) async throws -> (Data, Int) {
        hasArrived = true
        arrived?.resume()
        await withCheckedContinuation { release = $0 }
        return (Data(#"{"access_token":"NEW","refresh_token":"NEW-R","expires_in":3600}"#.utf8), 200)
    }

    /// Waits until a refresh request has reached the endpoint.
    func waitForRequest() async {
        if hasArrived { return }
        await withCheckedContinuation { arrived = $0 }
    }

    func answer() { release?.resume() }
}

private let expired = MicrosoftTokens(accessToken: "OLD", refreshToken: "OLD-R", expiresAt: .distantPast)
private let fresh = MicrosoftTokens(accessToken: "A", refreshToken: "R", expiresAt: .distantFuture)

@Suite("Disconnect is total")
struct DisconnectTests {
    @Test func savingAfterDisconnectIsRefusedAndWritesNothing() throws {
        let registry = DisconnectedAccounts()
        let id = UUID()
        let keychain = MemoryStore(fresh)
        let store = DisconnectAwareTokenStore(keychain, accountID: id, registry: registry)

        try registry.disconnect(id) { keychain.erase() }

        #expect(throws: MicrosoftAuthError.signInRequired) { try store.save(fresh) }
        #expect(keychain.load() == nil)
        #expect(store.load() == nil)
    }

    @Test func tokensLeftInTheKeychainAreIgnoredAfterDisconnect() throws {
        let registry = DisconnectedAccounts()
        let id = UUID()
        let keychain = MemoryStore(fresh)
        let store = DisconnectAwareTokenStore(keychain, accountID: id, registry: registry)

        try registry.disconnect(id) {}   // even if erasing had failed

        #expect(store.load() == nil)
    }

    @Test func refreshInFlightDuringDisconnectLeavesNoTokens() async throws {
        let registry = DisconnectedAccounts()
        let id = UUID()
        let keychain = MemoryStore(expired)
        let poster = HeldPoster()
        let provider = MicrosoftTokenProvider(
            store: DisconnectAwareTokenStore(keychain, accountID: id, registry: registry), poster: poster)

        // A background refresh starts and is waiting on Microsoft...
        let refresh = Task { try await provider.credential(forceRefresh: false) }
        await poster.waitForRequest()

        // ...the user clicks Disconnect...
        try registry.disconnect(id) { keychain.erase() }

        // ...then Microsoft answers with brand-new tokens.
        await poster.answer()

        await #expect(throws: MicrosoftAuthError.signInRequired) { try await refresh.value }
        #expect(keychain.load() == nil, "the new refresh token must not be written back")
    }

    @Test func otherAccountsAreUnaffected() throws {
        let registry = DisconnectedAccounts()
        let gone = UUID(), kept = UUID()
        let keychain = MemoryStore(nil)
        let store = DisconnectAwareTokenStore(keychain, accountID: kept, registry: registry)

        try registry.disconnect(gone) {}
        try store.save(fresh)

        #expect(store.load() == fresh)
    }
}
