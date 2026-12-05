import Foundation

/// Reads and triages mail over IMAP. Fetches use BODY.PEEK so scanning never marks mail as read.
/// Commands run one at a time over a single connection, which reconnects once if it drops.
public actor IMAPMailService: MailService {
    private let account: MailAccount
    private let credentials: any IMAPCredentialProvider
    private var connection: IMAPConnection?
    private var selectedMailbox: String?
    private var queueTail: Task<Void, Never>?

    /// Per-command timeout. Fetching 200 messages over a slow link can take a while.
    private let timeout: Duration = .seconds(90)

    public init(account: MailAccount, credentials: any IMAPCredentialProvider) {
        self.account = account
        self.credentials = credentials
    }

    public init(account: MailAccount, password: String) {
        self.init(account: account, credentials: PasswordCredentialProvider(password: password))
    }

    /// Logs in and out once. Used by the setup assistant before saving an account.
    public static func testConnection(account: MailAccount, credentials: any IMAPCredentialProvider) async throws {
        let service = IMAPMailService(account: account, credentials: credentials)
        try await service.serialized { try await service.withConnection { _ in } }
        await service.disconnect()
    }

    public static func testConnection(account: MailAccount, password: String) async throws {
        try await testConnection(account: account, credentials: PasswordCredentialProvider(password: password))
    }

    public func disconnect() async {
        if let connection {
            _ = try? await connection.run("LOGOUT")
            await connection.cancel()
        }
        connection = nil
        selectedMailbox = nil
    }

    // MARK: - MailService

    public func fetchRecent(mailbox: String, limit: Int) async throws -> [MailboxItem] {
        try await serialized {
            try await self.withConnection { connection in
                let exists = try await self.select(mailbox, on: connection, force: true)
                guard exists > 0, limit > 0 else { return [] }
                let low = max(1, exists - limit + 1)
                let result = try await self.check(
                    connection.run("FETCH \(low):\(exists) (UID FLAGS INTERNALDATE BODY.PEEK[]<0.\(IMAP.fetchByteLimit)>)"),
                    command: "FETCH")
                return self.items(from: result.untagged)
            }
        }
    }

    public func setRead(_ read: Bool, uid: UInt32, mailbox: String) async throws {
        try await store(flag: "\\Seen", on: read, uid: uid, mailbox: mailbox)
    }

    public func setFlagged(_ flagged: Bool, uid: UInt32, mailbox: String) async throws {
        try await store(flag: "\\Flagged", on: flagged, uid: uid, mailbox: mailbox)
    }

    public func move(uid: UInt32, from mailbox: String, to destination: String) async throws {
        guard let target = IMAP.quoted(destination) else { throw IMAPError.invalidInput("The folder name") }
        try await serialized {
            try await self.withConnection { connection in
                _ = try await self.select(mailbox, on: connection)
                var result = try await connection.run("UID MOVE \(uid) \(target)")
                // The SideEye Quarantine folder doesn't exist until the first time it's used.
                if result.status == .no, result.text.uppercased().contains("TRYCREATE") {
                    _ = try await self.check(connection.run("CREATE \(target)"), command: "CREATE")
                    result = try await connection.run("UID MOVE \(uid) \(target)")
                }
                _ = try self.check(result, command: "MOVE")
            }
        }
    }

    // MARK: - Internals

    private func store(flag: String, on: Bool, uid: UInt32, mailbox: String) async throws {
        try await serialized {
            try await self.withConnection { connection in
                _ = try await self.select(mailbox, on: connection)
                _ = try await self.check(
                    connection.run("UID STORE \(uid) \(on ? "+" : "-")FLAGS.SILENT (\(flag))"),
                    command: "STORE")
            }
        }
    }

    /// Runs operations strictly one after another, so two commands never share the connection at once.
    private func serialized<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let previous = queueTail
        let task = Task { () async throws -> T in
            await previous?.value
            return try await operation()
        }
        queueTail = Task { _ = await task.result }
        return try await task.value
    }

    /// Gets a logged-in connection, runs `body` with a timeout, and retries once on a fresh
    /// connection if the old one dropped.
    private func withConnection<T: Sendable>(_ body: @escaping @Sendable (IMAPConnection) async throws -> T) async throws -> T {
        do {
            return try await withTimeout { try await body(self.loggedIn()) }
        } catch let error as IMAPError where error == .closed || error.isConnectionFailure {
            await reset()
            return try await withTimeout { try await body(self.loggedIn()) }
        }
    }

    private func withTimeout<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        let timeout = self.timeout
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await body() }
            group.addTask {
                try await Task.sleep(for: timeout)
                // Cancelling the connection unblocks any pending read in `body`.
                await self.reset()
                throw IMAPError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw IMAPError.timedOut }
            return first
        }
    }

    private func reset() async {
        await connection?.cancel()
        connection = nil
        selectedMailbox = nil
    }

    private func loggedIn() async throws -> IMAPConnection {
        if let connection { return connection }
        // An OAuth rejection gets exactly one more try, with a freshly refreshed token.
        let new = try await withOAuthRetry(credentials) { credential in
            try await self.logIn(with: credential)
        }
        connection = new
        return new
    }

    /// Opens a connection and logs in with LOGIN (app password) or AUTHENTICATE XOAUTH2 (Microsoft).
    private func logIn(with credential: IMAPCredential) async throws -> IMAPConnection {
        let command: String
        switch credential {
        case .password(let password):
            guard let user = IMAP.quoted(account.emailAddress) else { throw IMAPError.invalidInput("The email address") }
            guard let pass = IMAP.quoted(password) else { throw IMAPError.invalidInput("The app password") }
            command = "LOGIN \(user) \(pass)"
        case .oauthAccessToken(let token):
            // Control characters would let the address break out of its SASL field.
            guard !account.emailAddress.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
                throw IMAPError.invalidInput("The email address")
            }
            command = IMAP.authenticateXOAUTH2Command(user: account.emailAddress, accessToken: token)
        }

        let new = IMAPConnection(host: account.preset.imapHost, port: account.preset.imapPort)
        try await new.open()
        let result = try await new.run(command)
        guard result.status == .ok else {
            await new.cancel()
            if case .oauthAccessToken = credential { throw IMAPError.oauthRejected }
            throw IMAPError.authenticationFailed(result.text)
        }
        return new
    }

    /// SELECTs `mailbox` (read-write, so flags and moves work) and returns its message count.
    private func select(_ mailbox: String, on connection: IMAPConnection, force: Bool = false) async throws -> Int {
        guard force || selectedMailbox != mailbox else { return 0 }
        guard let name = IMAP.quoted(mailbox) else { throw IMAPError.invalidInput("The folder name") }
        let result = try check(await connection.run("SELECT \(name)"), command: "SELECT")
        selectedMailbox = mailbox
        return result.untagged.reduce(0) { count, response in
            if case .exists(let n) = response { n } else { count }
        }
    }

    @discardableResult
    nonisolated private func check(_ result: IMAPConnection.Result, command: String) throws -> IMAPConnection.Result {
        guard result.status == .ok else { throw IMAPError.commandFailed(command: command, message: result.text) }
        return result
    }

    nonisolated private func items(from responses: [IMAP.Response]) -> [MailboxItem] {
        let options = MessageParser.Options(trustedAuthServIDs: account.preset.trustedAuthServIDs)
        let items: [MailboxItem] = responses.compactMap { response in
            guard case .fetch(_, let attrs) = response, let uid = attrs.uid, let body = attrs.body else { return nil }
            let message = MessageParser.parse(body, fallbackID: "uid-\(uid)", options: options)
            return MailboxItem(uid: uid, message: message,
                               isRead: attrs.flags.contains { $0.caseInsensitiveCompare("\\Seen") == .orderedSame },
                               isFlagged: attrs.flags.contains { $0.caseInsensitiveCompare("\\Flagged") == .orderedSame },
                               receivedAt: attrs.receivedAt)
        }
        return items.sorted { $0.uid > $1.uid }
    }
}

private extension IMAPError {
    var isConnectionFailure: Bool {
        if case .connectionFailed = self { true } else { false }
    }
}
