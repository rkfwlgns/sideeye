import Foundation

/// The small slice of IMAP4rev1 (RFC 3501) SideEye needs, as pure functions so it can be tested
/// without a server. Everything here treats server bytes as untrusted: sizes are capped and
/// malformed input produces errors, never crashes.
public enum IMAP {

    /// Largest single literal we accept. Fetches are already capped at `fetchByteLimit`.
    static let maxLiteral = 32 * 1024 * 1024
    /// SideEye only needs the start of each message to analyze it.
    public static let fetchByteLimit = 512 * 1024

    public enum ProtocolError: Error, LocalizedError, Equatable {
        case malformed(String)
        case literalTooLarge(Int)

        public var errorDescription: String? {
            switch self {
            case .malformed(let what): "The mail server sent something SideEye couldn't read (\(what))."
            case .literalTooLarge(let size): "The mail server sent an unexpectedly large response (\(size) bytes)."
            }
        }
    }

    // MARK: - Framing

    /// Finds the first complete response in `buffer`, including any `{n}` literals it contains.
    /// Returns its length in bytes, or nil if more data is needed.
    static func completeResponseLength(in buffer: [UInt8]) throws -> Int? {
        var index = 0
        while true {
            guard let crlf = findCRLF(in: buffer, from: index) else { return nil }
            if let literal = try literalLength(endingAt: crlf, in: buffer) {
                let next = crlf + 2 + literal
                guard next <= buffer.count else { return nil }
                index = next
            } else {
                return crlf + 2
            }
        }
    }

    private static func findCRLF(in buffer: [UInt8], from start: Int) -> Int? {
        var i = start
        while i + 1 < buffer.count {
            if buffer[i] == 13, buffer[i + 1] == 10 { return i }
            i += 1
        }
        return nil
    }

    /// If the line ending at `crlf` ends with `{123}` (or `{123+}`), returns 123.
    private static func literalLength(endingAt crlf: Int, in buffer: [UInt8]) throws -> Int? {
        guard crlf > 0, buffer[crlf - 1] == UInt8(ascii: "}") else { return nil }
        var i = crlf - 2
        if i >= 0, buffer[i] == UInt8(ascii: "+") { i -= 1 }
        var digits: [UInt8] = []
        while i >= 0, buffer[i] >= 48, buffer[i] <= 57 {
            digits.insert(buffer[i], at: 0)
            i -= 1
        }
        guard i >= 0, buffer[i] == UInt8(ascii: "{"), !digits.isEmpty, digits.count <= 10,
              let length = Int(String(decoding: digits, as: UTF8.self)) else { return nil }
        guard length <= maxLiteral else { throw ProtocolError.literalTooLarge(length) }
        return length
    }

    // MARK: - Responses

    public enum Status: String, Sendable { case ok = "OK", no = "NO", bad = "BAD", bye = "BYE", preauth = "PREAUTH" }

    public enum Response: Sendable, Equatable {
        /// `TAG OK text`
        case tagged(tag: String, status: Status, text: String)
        /// `* OK text`, `* BYE text`
        case untaggedStatus(Status, text: String)
        /// `* 12 EXISTS`
        case exists(Int)
        /// `* 12 FETCH (...)`
        case fetch(sequence: Int, FetchAttributes)
        /// `+ text`
        case continuation(String)
        /// Anything else (CAPABILITY, FLAGS, SEARCH, …), which SideEye doesn't need.
        case other(String)
    }

    public struct FetchAttributes: Sendable, Equatable {
        public var uid: UInt32?
        public var flags: [String] = []
        public var body: Data?
        /// When the server received the message (INTERNALDATE). Unlike the Date header, the sender can't set it.
        public var receivedAt: Date?
    }

    /// Parses an IMAP date-time such as `17-Jul-1996 02:44:25 -0700` (RFC 3501; the day may be space-padded).
    static func parseInternalDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        return formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    static func parseResponse(_ bytes: [UInt8]) throws -> Response {
        let firstLineEnd = findCRLF(in: bytes, from: 0) ?? bytes.count
        let line = String(decoding: bytes[..<firstLineEnd], as: UTF8.self)
        let words = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let first = words.first, !first.isEmpty else { throw ProtocolError.malformed("empty response") }

        if first == "+" {
            return .continuation(words.dropFirst().joined(separator: " "))
        }
        if first == "*" {
            guard words.count >= 2 else { throw ProtocolError.malformed("short untagged response") }
            if let status = Status(rawValue: words[1].uppercased()) {
                return .untaggedStatus(status, text: words.count > 2 ? words[2] : "")
            }
            if let number = Int(words[1]), words.count >= 3 {
                let kind = words[2].split(separator: " ").first.map { $0.uppercased() } ?? ""
                switch kind {
                case "EXISTS": return .exists(number)
                case "FETCH":
                    guard let open = firstIndex(of: UInt8(ascii: "("), in: bytes) else {
                        throw ProtocolError.malformed("FETCH without attributes")
                    }
                    var tokenizer = Tokenizer(bytes: bytes, position: open)
                    guard case .list(let items) = try tokenizer.next() else {
                        throw ProtocolError.malformed("FETCH attributes")
                    }
                    return .fetch(sequence: number, fetchAttributes(items))
                default: return .other(line)
                }
            }
            return .other(line)
        }
        // Tagged
        guard words.count >= 2, let status = Status(rawValue: words[1].uppercased()) else {
            throw ProtocolError.malformed("tagged response")
        }
        return .tagged(tag: first, status: status, text: words.count > 2 ? words[2] : "")
    }

    private static func firstIndex(of byte: UInt8, in bytes: [UInt8]) -> Int? {
        bytes.firstIndex(of: byte)
    }

    static func fetchAttributes(_ items: [Token]) -> FetchAttributes {
        var result = FetchAttributes()
        var i = 0
        while i + 1 < items.count {
            guard case .atom(let rawKey) = items[i] else { i += 1; continue }
            let key = rawKey.uppercased()
            let value = items[i + 1]
            if key == "UID", case .atom(let text) = value {
                result.uid = UInt32(text)
            } else if key == "INTERNALDATE", case .quoted(let text) = value {
                result.receivedAt = parseInternalDate(text)
            } else if key == "FLAGS", case .list(let flags) = value {
                result.flags = flags.compactMap { if case .atom(let f) = $0 { f } else { nil } }
            } else if key.hasPrefix("BODY[") || key.hasPrefix("RFC822") && key != "RFC822.SIZE" {
                switch value {
                case .literal(let data): result.body = data
                case .quoted(let text): result.body = Data(text.utf8)
                default: break
                }
            }
            i += 2
        }
        return result
    }

    // MARK: - Tokens

    indirect enum Token: Equatable {
        case atom(String)
        case quoted(String)
        case literal(Data)
        case list([Token])
        case nilValue
    }

    struct Tokenizer {
        let bytes: [UInt8]
        var position: Int
        private var depth = 0

        init(bytes: [UInt8], position: Int = 0) {
            self.bytes = bytes
            self.position = position
        }

        private var current: UInt8? { position < bytes.count ? bytes[position] : nil }

        mutating func next() throws -> Token? {
            while current == UInt8(ascii: " ") { position += 1 }
            guard let byte = current, byte != 13 else { return nil }
            switch byte {
            case UInt8(ascii: "("):
                position += 1
                depth += 1
                guard depth < 32 else { throw ProtocolError.malformed("lists nested too deeply") }
                var items: [Token] = []
                while true {
                    while current == UInt8(ascii: " ") { position += 1 }
                    guard let c = current else { throw ProtocolError.malformed("unterminated list") }
                    if c == UInt8(ascii: ")") { position += 1; break }
                    guard let item = try next() else { throw ProtocolError.malformed("unterminated list") }
                    items.append(item)
                }
                depth -= 1
                return .list(items)
            case UInt8(ascii: ")"):
                throw ProtocolError.malformed("unexpected )")
            case UInt8(ascii: "\""):
                position += 1
                var out: [UInt8] = []
                while let c = current, c != UInt8(ascii: "\"") {
                    if c == UInt8(ascii: "\\") { position += 1 }
                    guard let escaped = current else { break }
                    out.append(escaped)
                    position += 1
                }
                guard current == UInt8(ascii: "\"") else { throw ProtocolError.malformed("unterminated string") }
                position += 1
                return .quoted(String(decoding: out, as: UTF8.self))
            case UInt8(ascii: "{"):
                guard let close = bytes[position...].firstIndex(of: UInt8(ascii: "}")),
                      let length = Int(String(decoding: bytes[(position + 1)..<close], as: UTF8.self).replacingOccurrences(of: "+", with: "")),
                      length >= 0, length <= maxLiteral else { throw ProtocolError.malformed("literal") }
                let start = close + 3 // skip "}\r\n"
                guard start + length <= bytes.count else { throw ProtocolError.malformed("short literal") }
                position = start + length
                return .literal(Data(bytes[start..<(start + length)]))
            default:
                var out: [UInt8] = []
                while let c = current, c != UInt8(ascii: " "), c != UInt8(ascii: "("), c != UInt8(ascii: ")"), c != 13 {
                    out.append(c)
                    position += 1
                    // Section specs like BODY[HEADER.FIELDS (FROM)] contain spaces and parens: read to "]".
                    if c == UInt8(ascii: "[") {
                        while let inner = current, inner != UInt8(ascii: "]") { out.append(inner); position += 1 }
                        if let inner = current { out.append(inner); position += 1 }
                    }
                }
                let atom = String(decoding: out, as: UTF8.self)
                return atom.uppercased() == "NIL" ? .nilValue : .atom(atom)
            }
        }
    }

    // MARK: - Writing commands

    /// `AUTHENTICATE XOAUTH2` with the SASL initial response on the same line (RFC 4959).
    /// Base64 can't contain line breaks, so this is always a single line. Never logged: it carries a token.
    static func authenticateXOAUTH2Command(user: String, accessToken: String) -> String {
        "AUTHENTICATE XOAUTH2 " + IMAPCredential.xoauth2(user: user, accessToken: accessToken)
    }

    /// Quotes a string for use in a command. Returns nil for values IMAP can't carry in a quoted string.
    public static func quoted(_ value: String) -> String? {
        // Check scalars, not Characters: "\r\n" is a single Character in Swift.
        guard !value.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else { return nil }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
