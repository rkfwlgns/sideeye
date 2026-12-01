import CryptoKit
import Foundation

/// Turns raw RFC 5322 message bytes (as fetched over IMAP) into an `EmailMessage`.
///
/// This is deliberately a small, defensive parser: it never executes or renders anything,
/// caps recursion depth, and treats every part as untrusted.
public enum MessageParser {

    public static let maxMIMEDepth = 16

    public struct Options: Sendable {
        /// If set, only `Authentication-Results` headers written by these servers are trusted
        /// (e.g. `["mx.google.com"]`). Attackers can add their own fake headers further down.
        public var trustedAuthServIDs: Set<String>?

        public init(trustedAuthServIDs: Set<String>? = nil) {
            self.trustedAuthServIDs = trustedAuthServIDs
        }
    }

    public static func parse(_ data: Data, fallbackID: String = UUID().uuidString, options: Options = .init()) -> EmailMessage {
        // Latin-1 maps every byte to one character, so nothing is lost before charset decoding.
        let raw = (String(data: data, encoding: .isoLatin1) ?? String(decoding: data, as: UTF8.self))
            .replacingOccurrences(of: "\r\n", with: "\n")

        let (headerBlock, body) = HeaderParser.splitHeadersAndBody(raw)
        let headers = HeaderParser.parseHeaders(headerBlock)

        func first(_ name: String) -> String? {
            headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
        func all(_ name: String) -> [String] {
            headers.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map(\.value)
        }

        var collector = PartCollector()
        collector.walk(headers: headers, body: body, depth: 0)

        var links = LinkExtractor.links(fromHTML: collector.html ?? "")
        links += LinkExtractor.links(fromText: collector.text ?? "")
        links = LinkExtractor.deduplicated(links)

        let messageID = first("Message-ID")?
            .trimmingCharacters(in: CharacterSet(charactersIn: "<> "))

        return EmailMessage(
            id: (messageID?.isEmpty == false ? messageID : nil) ?? fallbackID,
            headers: headers,
            from: first("From").flatMap { HeaderParser.parseAddressList($0).first },
            replyTo: first("Reply-To").map(HeaderParser.parseAddressList) ?? [],
            to: first("To").map(HeaderParser.parseAddressList) ?? [],
            returnPath: first("Return-Path")?.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")),
            subject: HeaderParser.decodeEncodedWords(first("Subject") ?? ""),
            date: first("Date").flatMap(parseDate),
            textBody: collector.text,
            htmlBody: collector.html,
            links: links,
            attachments: collector.attachments,
            authResults: AuthResultsParser.parse(all("Authentication-Results"), trustedAuthServIDs: options.trustedAuthServIDs)
        )
    }

    public static func parse(_ string: String, fallbackID: String = UUID().uuidString, options: Options = .init()) -> EmailMessage {
        parse(Data(string.utf8), fallbackID: fallbackID, options: options)
    }

    static func parseDate(_ value: String) -> Date? {
        // Drop trailing comments like "(UTC)".
        var cleaned = value
        if let paren = cleaned.firstIndex(of: "(") { cleaned = String(cleaned[..<paren]) }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm Z", "EEE, d MMM yy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: cleaned) { return date }
        }
        return nil
    }
}

/// Walks the MIME tree and collects the first text/plain part, first text/html part, and attachments.
struct PartCollector {
    var text: String?
    var html: String?
    var attachments: [AttachmentInfo] = []

    mutating func walk(headers: [EmailHeader], body: String, depth: Int) {
        guard depth <= MessageParser.maxMIMEDepth else { return }

        func first(_ name: String) -> String? {
            headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }

        let (type, typeParams) = HeaderParser.valueAndParameters(first("Content-Type") ?? "text/plain")
        let (disposition, dispositionParams) = HeaderParser.valueAndParameters(first("Content-Disposition") ?? "")
        let encoding = (first("Content-Transfer-Encoding") ?? "7bit").lowercased().trimmingCharacters(in: .whitespaces)
        let filename = dispositionParams["filename"] ?? typeParams["name"]

        if type.hasPrefix("multipart/"), let boundary = typeParams["boundary"], !boundary.isEmpty {
            for part in Self.splitMultipart(body, boundary: boundary) {
                let (partHeaderBlock, partBody) = HeaderParser.splitHeadersAndBody(part)
                // A part that starts with a blank line has no headers.
                let partHeaders = part.hasPrefix("\n") ? [] : HeaderParser.parseHeaders(partHeaderBlock)
                walk(headers: partHeaders, body: part.hasPrefix("\n") ? String(part.dropFirst()) : partBody, depth: depth + 1)
            }
            return
        }

        let isAttachment = disposition == "attachment" || (filename != nil && !type.hasPrefix("text/"))
        let bytes = Self.decodeBody(body, transferEncoding: encoding)

        if isAttachment || type == "message/rfc822" {
            let name = filename ?? (type == "message/rfc822" ? "attached-message.eml" : "attachment")
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            attachments.append(AttachmentInfo(filename: name, mimeType: type, size: bytes.count, sha256: digest))
            return
        }

        if type == "text/plain", text == nil {
            text = Charset.decode(bytes, charset: typeParams["charset"])
        } else if type == "text/html", html == nil {
            html = Charset.decode(bytes, charset: typeParams["charset"])
        }
    }

    static func decodeBody(_ body: String, transferEncoding: String) -> Data {
        switch transferEncoding {
        case "base64":
            let compact = body.filter { !$0.isWhitespace }
            return Data(base64Encoded: compact, options: .ignoreUnknownCharacters) ?? Data()
        case "quoted-printable":
            return QuotedPrintable.decode(body)
        default:
            return body.data(using: .isoLatin1) ?? Data(body.utf8)
        }
    }

    static func splitMultipart(_ body: String, boundary: String) -> [String] {
        let delimiter = "--" + boundary
        let closing = delimiter + "--"
        var parts: [String] = []
        var current: [Substring]?

        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == closing {
                if let current { parts.append(current.joined(separator: "\n")) }
                current = nil
                break
            }
            if trimmed == delimiter {
                if let current { parts.append(current.joined(separator: "\n")) }
                current = []
                continue
            }
            current?.append(line)
        }
        // Tolerate a missing closing delimiter.
        if let current, !current.isEmpty { parts.append(current.joined(separator: "\n")) }
        return parts
    }
}

enum AuthResultsParser {
    /// Parses `Authentication-Results` header values. The topmost header is the one your
    /// provider added; lower ones may have been forged by the sender, so only the first
    /// trusted header is used.
    static func parse(_ values: [String], trustedAuthServIDs: Set<String>?) -> AuthResults? {
        let candidates = values.filter { value in
            guard let trusted = trustedAuthServIDs else { return true }
            return trusted.contains(authServID(of: value))
        }
        guard let header = candidates.first else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"\b(spf|dkim|dmarc)\s*=\s*([a-zA-Z]+)"#, options: .caseInsensitive) else { return nil }

        var spf: AuthOutcome?
        var dkimResults: [AuthOutcome] = []
        var dmarc: AuthOutcome?
        for match in regex.matches(in: header, range: NSRange(header.startIndex..., in: header)) {
            guard let mechRange = Range(match.range(at: 1), in: header),
                  let resultRange = Range(match.range(at: 2), in: header) else { continue }
            let outcome = AuthOutcome(rawValue: header[resultRange].lowercased()) ?? .unknown
            switch header[mechRange].lowercased() {
            case "spf": if spf == nil { spf = outcome }
            case "dkim": dkimResults.append(outcome)
            case "dmarc": if dmarc == nil { dmarc = outcome }
            default: break
            }
        }
        // A message can carry several DKIM signatures; one passing signature is enough.
        let dkim: AuthOutcome? = dkimResults.contains(.pass) ? .pass : dkimResults.first
        return AuthResults(authServID: authServID(of: header), spf: spf, dkim: dkim, dmarc: dmarc)
    }

    static func authServID(of value: String) -> String {
        let beforeSemicolon = value.split(separator: ";", maxSplits: 1).first ?? ""
        let token = beforeSemicolon.split(whereSeparator: \.isWhitespace).first ?? ""
        return token.lowercased()
    }
}
