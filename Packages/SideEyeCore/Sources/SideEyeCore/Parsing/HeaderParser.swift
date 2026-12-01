import Foundation

/// Parses RFC 5322 header blocks, addresses, and RFC 2047 encoded words.
///
/// Raw messages are handled as ISO Latin-1 strings internally so that every byte maps to
/// exactly one character. That keeps 8-bit bodies byte-exact until we decode them with the
/// charset the part actually declares.
enum HeaderParser {

    /// Splits a raw message (already `\n`-normalized) into its header block and body.
    static func splitHeadersAndBody(_ raw: String) -> (headers: String, body: String) {
        if let range = raw.range(of: "\n\n") {
            return (String(raw[..<range.lowerBound]), String(raw[range.upperBound...]))
        }
        return (raw, "")
    }

    /// Parses a header block into headers, unfolding continuation lines.
    static func parseHeaders(_ block: String) -> [EmailHeader] {
        var headers: [EmailHeader] = []
        var currentName: String?
        var currentValue = ""

        func flush() {
            if let name = currentName {
                let value = reinterpretLatin1AsUTF8(currentValue.trimmingCharacters(in: .whitespaces))
                headers.append(EmailHeader(name: name, value: value))
            }
            currentName = nil
            currentValue = ""
        }

        for line in block.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = line.first, first == " " || first == "\t" {
                // Folded continuation of the previous header.
                currentValue += " " + line.trimmingCharacters(in: .whitespaces)
                continue
            }
            flush()
            guard let colon = line.firstIndex(of: ":") else { continue }
            currentName = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            currentValue = String(line[line.index(after: colon)...])
        }
        flush()
        return headers
    }

    /// Splits a header value like `text/html; charset="utf-8"` into a lowercased main value and parameters.
    /// Supports basic RFC 2231 extended parameters (`filename*=UTF-8''na%20me`).
    static func valueAndParameters(_ value: String) -> (value: String, params: [String: String]) {
        let pieces = splitOutsideQuotes(value, separator: ";")
        let main = (pieces.first ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        var params: [String: String] = [:]
        for piece in pieces.dropFirst() {
            guard let eq = piece.firstIndex(of: "=") else { continue }
            var key = piece[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var val = piece[piece.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                val = String(val.dropFirst().dropLast())
            }
            if key.hasSuffix("*") {
                key.removeLast()
                // charset'language'percent-encoded-value
                let parts = val.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count == 3 {
                    val = String(parts[2]).removingPercentEncoding ?? String(parts[2])
                }
            }
            params[key] = decodeEncodedWords(val)
        }
        return (main, params)
    }

    // MARK: - Addresses

    /// Parses an address list such as `"Jane Doe" <jane@example.com>, bob@example.com`.
    static func parseAddressList(_ value: String) -> [EmailAddress] {
        splitOutsideQuotes(value, separator: ",").compactMap(parseAddress)
    }

    static func parseAddress(_ raw: String) -> EmailAddress? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        if let open = trimmed.lastIndex(of: "<"),
           let close = trimmed.lastIndex(of: ">"),
           open < close {
            let address = trimmed[trimmed.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            var name = trimmed[..<open].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 {
                name = String(name.dropFirst().dropLast())
            }
            name = decodeEncodedWords(name).replacingOccurrences(of: "\\\"", with: "\"")
            return EmailAddress(displayName: name.isEmpty ? nil : name, address: address)
        }

        // Bare address, possibly with a trailing (comment).
        var address = trimmed
        if let paren = address.firstIndex(of: "(") {
            address = address[..<paren].trimmingCharacters(in: .whitespaces)
        }
        guard address.contains("@") else { return nil }
        return EmailAddress(displayName: nil, address: address)
    }

    // MARK: - RFC 2047 encoded words

    /// Decodes `=?charset?B?...?=` and `=?charset?Q?...?=` encoded words.
    static func decodeEncodedWords(_ input: String) -> String {
        guard input.contains("=?") else { return input }
        guard let regex = try? NSRegularExpression(pattern: #"=\?([^?\s]+)\?([bBqQ])\?([^?\s]*)\?="#) else { return input }

        // Whitespace between two adjacent encoded words is not significant.
        let collapsed: String
        if let gap = try? NSRegularExpression(pattern: #"(\?=)\s+(=\?)"#) {
            collapsed = gap.stringByReplacingMatches(
                in: input, range: NSRange(input.startIndex..., in: input), withTemplate: "$1$2")
        } else {
            collapsed = input
        }

        var output = ""
        var cursor = collapsed.startIndex
        let nsRange = NSRange(collapsed.startIndex..., in: collapsed)
        for match in regex.matches(in: collapsed, range: nsRange) {
            guard let whole = Range(match.range, in: collapsed),
                  let charsetRange = Range(match.range(at: 1), in: collapsed),
                  let modeRange = Range(match.range(at: 2), in: collapsed),
                  let textRange = Range(match.range(at: 3), in: collapsed) else { continue }
            output += collapsed[cursor..<whole.lowerBound]
            let charset = String(collapsed[charsetRange])
            let text = String(collapsed[textRange])
            let data: Data?
            if collapsed[modeRange].uppercased() == "B" {
                data = Data(base64Encoded: text, options: .ignoreUnknownCharacters)
            } else {
                data = QuotedPrintable.decode(text.replacingOccurrences(of: "_", with: " "))
            }
            if let data {
                output += Charset.decode(data, charset: charset)
            } else {
                output += collapsed[whole]
            }
            cursor = whole.upperBound
        }
        output += collapsed[cursor...]
        return output
    }

    // MARK: - Helpers

    /// Splits on `separator` while ignoring separators inside double quotes or angle brackets.
    static func splitOutsideQuotes(_ value: String, separator: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var angleDepth = 0
        var escaped = false
        for ch in value {
            if escaped { current.append(ch); escaped = false; continue }
            switch ch {
            case "\\": escaped = true; current.append(ch)
            case "\"": inQuotes.toggle(); current.append(ch)
            case "<" where !inQuotes: angleDepth += 1; current.append(ch)
            case ">" where !inQuotes: angleDepth = max(0, angleDepth - 1); current.append(ch)
            case separator where !inQuotes && angleDepth == 0:
                result.append(current)
                current = ""
            default: current.append(ch)
            }
        }
        result.append(current)
        return result
    }

    /// Header values were read as Latin-1. If the bytes are valid UTF-8 (SMTPUTF8 mail), re-decode them.
    static func reinterpretLatin1AsUTF8(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: { $0.value > 0x7F }),
              let bytes = value.data(using: .isoLatin1),
              let utf8 = String(data: bytes, encoding: .utf8) else { return value }
        return utf8
    }
}

enum Charset {
    static func encoding(for name: String) -> String.Encoding {
        let cf = CFStringConvertIANACharSetNameToEncoding(name.trimmingCharacters(in: .whitespaces) as CFString)
        guard cf != kCFStringEncodingInvalidId else { return .utf8 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    static func decode(_ data: Data, charset: String?) -> String {
        if let charset, let string = String(data: data, encoding: encoding(for: charset)) { return string }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        return String(decoding: data, as: UTF8.self)
    }
}

enum QuotedPrintable {
    /// `input` is expected to be a Latin-1-space string (one character per byte).
    static func decode(_ input: String) -> Data {
        var bytes: [UInt8] = []
        let scalars = [UInt8](input.data(using: .isoLatin1) ?? Data(input.utf8))
        var i = 0
        while i < scalars.count {
            let byte = scalars[i]
            if byte == UInt8(ascii: "=") {
                // Soft line break: "=\n" (input is already \n-normalized).
                if i + 1 < scalars.count, scalars[i + 1] == UInt8(ascii: "\n") {
                    i += 2
                    continue
                }
                if i + 2 < scalars.count,
                   let hi = hexValue(scalars[i + 1]),
                   let lo = hexValue(scalars[i + 2]) {
                    bytes.append(hi << 4 | lo)
                    i += 3
                    continue
                }
            }
            bytes.append(byte)
            i += 1
        }
        return Data(bytes)
    }

    private static func hexValue(_ c: UInt8) -> UInt8? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): c - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): c - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): c - UInt8(ascii: "A") + 10
        default: nil
        }
    }
}
