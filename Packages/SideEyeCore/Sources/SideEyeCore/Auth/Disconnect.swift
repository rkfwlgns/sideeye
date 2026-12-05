import Foundation
import Synchronization

// Disconnect is total.
//
// When the user disconnects an account, SideEye deletes its app password or Microsoft tokens from
// the Keychain. The risk is a Microsoft token refresh that is already in flight: without a guard,
// it would finish a moment later and save fresh tokens again, leaving a live refresh token on the
// Mac that the user believes is gone and that nothing in the app would ever remove.
//
// The guard: disconnecting marks the account and erases its secrets under one lock, and every
// token save takes the same lock and refuses a disconnected account. So a save either lands
// before the erase (and is erased) or comes after it (and is refused). There is no third order.
// Account ids are random UUIDs and never reused, so a later sign-in always gets a fresh one.
//
// Tests: DisconnectTests in Tests/SideEyeCoreTests/DisconnectTests.swift.

/// Accounts disconnected during this run of the app.
public final class DisconnectedAccounts: Sendable {
    public static let shared = DisconnectedAccounts()

    private let ids = Mutex<Set<UUID>>([])

    public init() {}

    /// Marks the account disconnected and runs `erase` (delete its secrets) while holding the lock,
    /// so no token save can slip in between.
    public func disconnect(_ id: UUID, erase: () throws -> Void) throws {
        try ids.withLock { ids in
            ids.insert(id)
            try erase()
        }
    }

    public func isDisconnected(_ id: UUID) -> Bool {
        ids.withLock { $0.contains(id) }
    }

    /// Runs `body` only if the account is still connected, holding the lock throughout.
    /// Returns false, without running `body`, for a disconnected account.
    func ifConnected(_ id: UUID, _ body: () throws -> Void) throws -> Bool {
        try ids.withLock { ids in
            guard !ids.contains(id) else { return false }
            try body()
            return true
        }
    }
}

/// Wraps an account's token store so its tokens can never be read or written after Disconnect.
public struct DisconnectAwareTokenStore: MicrosoftTokenStore {
    private let base: any MicrosoftTokenStore
    private let accountID: UUID
    private let registry: DisconnectedAccounts

    public init(_ base: any MicrosoftTokenStore, accountID: UUID, registry: DisconnectedAccounts = .shared) {
        self.base = base
        self.accountID = accountID
        self.registry = registry
    }

    public func load() -> MicrosoftTokens? {
        registry.isDisconnected(accountID) ? nil : base.load()
    }

    /// Refuses with `signInRequired` once the account is disconnected; nothing is written.
    public func save(_ tokens: MicrosoftTokens) throws {
        guard try registry.ifConnected(accountID, { try base.save(tokens) }) else {
            throw MicrosoftAuthError.signInRequired
        }
    }
}
