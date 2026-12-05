import Foundation

// What the app needs from a mailbox, plus server settings for supported providers.
// Implemented by IMAPMailService (real mail) and MockMailService (the demo inbox).

public enum AuthMethod: String, Codable, Sendable {
    /// App-specific password (Gmail, Yahoo, iCloud).
    case appPassword
    /// OAuth 2.0 with SASL XOAUTH2 (required by Outlook.com / Microsoft 365).
    case oauth2
}

/// Connection settings for well-known providers.
public struct MailProviderPreset: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var displayName: String
    public var imapHost: String
    public var imapPort: Int
    public var auth: AuthMethod
    /// Authentication-Results headers written by these servers are trusted; nil means trust the topmost.
    public var trustedAuthServIDs: Set<String>?
    public var archiveMailbox: String?
    public var trashMailbox: String

    public static let gmail = MailProviderPreset(
        id: "gmail", displayName: "Gmail", imapHost: "imap.gmail.com", imapPort: 993, auth: .appPassword,
        trustedAuthServIDs: ["mx.google.com"], archiveMailbox: "[Gmail]/All Mail", trashMailbox: "[Gmail]/Trash")

    public static let yahoo = MailProviderPreset(
        id: "yahoo", displayName: "Yahoo Mail", imapHost: "imap.mail.yahoo.com", imapPort: 993, auth: .appPassword,
        trustedAuthServIDs: nil, archiveMailbox: "Archive", trashMailbox: "Trash")

    public static let outlook = MailProviderPreset(
        id: "outlook", displayName: "Outlook.com / Hotmail", imapHost: "outlook.office365.com", imapPort: 993, auth: .oauth2,
        trustedAuthServIDs: nil, archiveMailbox: "Archive", trashMailbox: "Deleted Items")

    public static let all: [MailProviderPreset] = [.gmail, .yahoo, .outlook]
}

public struct MailAccount: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var emailAddress: String
    public var preset: MailProviderPreset
    /// Extra domains the user owns, protected by the look-alike detector.
    public var protectedDomains: [String]

    public init(id: UUID = UUID(), emailAddress: String, preset: MailProviderPreset, protectedDomains: [String] = []) {
        self.id = id
        self.emailAddress = emailAddress
        self.preset = preset
        self.protectedDomains = protectedDomains
    }
}

/// A message as listed in the inbox: IMAP UID plus parsed content and flags.
public struct MailboxItem: Sendable, Hashable, Identifiable {
    public var uid: UInt32
    public var message: EmailMessage
    public var isRead: Bool
    public var isFlagged: Bool
    /// When the mail server received it. Nil for the demo inbox.
    public var receivedAt: Date?

    public var id: String { message.id }

    public init(uid: UInt32, message: EmailMessage, isRead: Bool, isFlagged: Bool, receivedAt: Date? = nil) {
        self.uid = uid
        self.message = message
        self.isRead = isRead
        self.isFlagged = isFlagged
        self.receivedAt = receivedAt
    }
}

/// What the UI needs from a mail backend. v0.1 ships a mock; the IMAP implementation
/// (swift-nio-imap) conforms to this next. Fetches must use BODY.PEEK so scanning never marks mail as read.
public protocol MailService: Sendable {
    func fetchRecent(mailbox: String, limit: Int) async throws -> [MailboxItem]
    func setRead(_ read: Bool, uid: UInt32, mailbox: String) async throws
    func setFlagged(_ flagged: Bool, uid: UInt32, mailbox: String) async throws
    func move(uid: UInt32, from mailbox: String, to destination: String) async throws
}
