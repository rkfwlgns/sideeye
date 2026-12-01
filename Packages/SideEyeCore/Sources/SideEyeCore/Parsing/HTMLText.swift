import Foundation

/// Converts email HTML to plain text without ever loading it in a web engine.
public enum HTMLText {

    public static func plainText(from html: String) -> String {
        var text = html
        // Drop content that is never visible text.
        text = replacing(#"(?is)<(script|style|head|title)\b.*?</\1\s*>"#, in: text, with: " ")
        text = replacing(#"(?is)<!--.*?-->"#, in: text, with: " ")
        // Preserve basic line structure.
        text = replacing(#"(?i)<br\s*/?>"#, in: text, with: "\n")
        text = replacing(#"(?i)</(p|div|tr|li|h[1-6]|table|blockquote)\s*>"#, in: text, with: "\n")
        text = replacing(#"(?i)<li\b[^>]*>"#, in: text, with: "• ")
        // Strip all remaining tags.
        text = replacing(#"(?s)<[^>]+>"#, in: text, with: "")
        text = decodeEntities(text)
        // Collapse runs of spaces and blank lines.
        text = replacing(#"[ \t\x{00A0}]+"#, in: text, with: " ")
        text = replacing(#"\n\s*\n\s*\n+"#, in: text, with: "\n\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func decodeEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
            "copy": "©", "reg": "®", "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–",
            "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "zwnj": "", "zwj": "",
        ]
        guard let regex = try? NSRegularExpression(pattern: #"&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);"#) else { return input }
        var output = ""
        var cursor = input.startIndex
        for match in regex.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
            guard let whole = Range(match.range, in: input),
                  let bodyRange = Range(match.range(at: 1), in: input) else { continue }
            output += input[cursor..<whole.lowerBound]
            let body = String(input[bodyRange])
            var replacement: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                replacement = UInt32(body.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else if body.hasPrefix("#") {
                replacement = UInt32(body.dropFirst()).flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
            } else {
                replacement = named[body.lowercased()]
            }
            output += replacement ?? String(input[whole])
            cursor = whole.upperBound
        }
        output += input[cursor...]
        return output
    }

    static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
}

enum LinkExtractor {

    static func links(fromHTML html: String) -> [EmailLink] {
        guard !html.isEmpty,
              let regex = try? NSRegularExpression(
                pattern: #"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))[^>]*>(.*?)</a\s*>"#,
                options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }

        var links: [EmailLink] = []
        for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            var href: String?
            for group in 1...3 {
                if let range = Range(match.range(at: group), in: html) {
                    href = String(html[range])
                    break
                }
            }
            guard let rawHref = href else { continue }
            let decodedHref = HTMLText.decodeEntities(rawHref).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = makeURL(decodedHref) else { continue }
            if url.scheme?.lowercased() == "mailto" { continue }

            var text: String?
            if let textRange = Range(match.range(at: 4), in: html) {
                let plain = HTMLText.plainText(from: String(html[textRange]))
                text = plain.isEmpty ? nil : plain
            }
            links.append(EmailLink(displayText: text, url: url))
        }
        return links
    }

    static func links(fromText text: String) -> [EmailLink] {
        guard !text.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, url.scheme?.lowercased() != "mailto" else { return nil }
            return EmailLink(displayText: nil, url: url)
        }
    }

    static func deduplicated(_ links: [EmailLink]) -> [EmailLink] {
        var seen = Set<EmailLink>()
        return links.filter { seen.insert($0).inserted }
    }

    static func makeURL(_ string: String) -> URL? {
        if let url = URL(string: string), url.scheme != nil { return url }
        if let escaped = string.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
           let url = URL(string: escaped), url.scheme != nil {
            return url
        }
        return nil
    }
}
