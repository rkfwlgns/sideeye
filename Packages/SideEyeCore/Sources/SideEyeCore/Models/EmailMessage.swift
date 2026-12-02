import Foundation

public struct EmailHeader: Codable, Sendable, Hashable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public struct EmailAddress: Codable, Sendable, Hashable {
    public var displayName: String?
    public var address: String

    public init(displayName: String?, address: String) {
        self.displayName = displayName
        self.address = address
    }

    /// Lowercased domain part, or an empty string if the address has no `@`.
    public var domain: String {
        guard let at = address.lastIndex(of: "@") else { return "" }
        return address[address.index(after: at)...].lowercased()
    }

    public var formatted: String {
        if let displayName, !displayName.isEmpty { return "\(displayName) <\(address)>" }
        return address
    }
}

public struct EmailLink: Codable, Sendable, Hashable {
    /// The text the user sees (for HTML links), or nil for bare URLs in text.
    public var displayText: String?
    public var url: URL

    public init(displayText: String?, url: URL) {
        self.displayText = displayText
        self.url = url
    }
}

public struct AttachmentInfo: Codable, Sendable, Hashable {
    public var filename: String
    public var mimeType: String
    public var size: Int
    /// Hex SHA-256 of the decoded attachment bytes.
    public var sha256: String?

    public init(filename: String, mimeType: String, size: Int, sha256: String?) {
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        self.sha256 = sha256
    }
}

public enum AuthOutcome: String, Codable, Sendable {
    case pass, fail, softfail, neutral, none, temperror, permerror, policy, unknown
}

public struct AuthResults: Codable, Sendable, Hashable {
    /// The `authserv-id` that wrote this header, e.g. `mx.google.com`.
    public var authServID: String?
    public var spf: AuthOutcome?
    public var dkim: AuthOutcome?
    public var dmarc: AuthOutcome?

    public init(authServID: String? = nil, spf: AuthOutcome? = nil, dkim: AuthOutcome? = nil, dmarc: AuthOutcome? = nil) {
        self.authServID = authServID
        self.spf = spf
        self.dkim = dkim
        self.dmarc = dmarc
    }
}

/// A parsed email, ready for analysis. Built by `MessageParser` from raw RFC 5322 data.
public struct EmailMessage: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var headers: [EmailHeader]
    public var from: EmailAddress?
    public var replyTo: [EmailAddress]
    public var to: [EmailAddress]
    public var returnPath: String?
    public var subject: String
    public var date: Date?
    public var textBody: String?
    public var htmlBody: String?
    public var links: [EmailLink]
    public var attachments: [AttachmentInfo]
    public var authResults: AuthResults?

    public init(
        id: String,
        headers: [EmailHeader] = [],
        from: EmailAddress? = nil,
        replyTo: [EmailAddress] = [],
        to: [EmailAddress] = [],
        returnPath: String? = nil,
        subject: String = "",
        date: Date? = nil,
        textBody: String? = nil,
        htmlBody: String? = nil,
        links: [EmailLink] = [],
        attachments: [AttachmentInfo] = [],
        authResults: AuthResults? = nil
    ) {
        self.id = id
        self.headers = headers
        self.from = from
        self.replyTo = replyTo
        self.to = to
        self.returnPath = returnPath
        self.subject = subject
        self.date = date
        self.textBody = textBody
        self.htmlBody = htmlBody
        self.links = links
        self.attachments = attachments
        self.authResults = authResults
    }

    /// Best plain-text representation of the body, used for previews and the LLM prompt.
    public var readableBody: String {
        let text: String
        if let textBody, !textBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // Some senders stuff HTML or entities like &zwnj; into the "plain text" version too.
            text = textBody.range(of: #"<(html|head|body|div|table|link|style|meta|p|br|span)\b"#,
                                  options: [.regularExpression, .caseInsensitive]) != nil
                ? HTMLText.plainText(from: textBody)
                : HTMLText.decodeEntities(textBody)
        } else if let htmlBody {
            text = HTMLText.plainText(from: htmlBody)
        } else {
            return ""
        }
        // Drop invisible padding characters marketers use to pad inbox previews.
        let invisible: Set<Unicode.Scalar> = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{034F}", "\u{00AD}"]
        return String(String.UnicodeScalarView(text.unicodeScalars.filter { !invisible.contains($0) }))
    }
}
