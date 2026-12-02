import Foundation

// Domain helpers for the look-alike checks: finding a domain's registrable part
// (mail.paypal.com -> paypal.com), and spotting imitations of known brands through swapped
// characters, small misspellings, punycode, and brand names glued onto other domains.

public enum Domains {

    /// Common multi-label public suffixes. A full Public Suffix List is on the roadmap;
    /// this covers the cases phishing analysis hits most often.
    static let multiLabelSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "com.au", "net.au", "org.au", "co.nz", "co.jp",
        "co.in", "co.za", "com.br", "com.mx", "com.cn", "com.tr", "com.sg", "com.hk", "co.kr",
    ]

    /// Approximates the registrable domain: `login.mail.example.co.uk` → `example.co.uk`.
    public static func registrableDomain(_ host: String) -> String {
        let cleaned = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if isIPAddress(cleaned) { return cleaned }
        let labels = cleaned.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return cleaned }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        if multiLabelSuffixes.contains(lastTwo) {
            return labels.suffix(3).joined(separator: ".")
        }
        return lastTwo
    }

    /// The label a brand would live in: `paypal` for `www.paypal.com`.
    public static func brandLabel(_ host: String) -> String {
        let registrable = registrableDomain(host)
        return String(registrable.split(separator: ".").first ?? Substring(registrable))
    }

    public static func isIPAddress(_ host: String) -> Bool {
        let stripped = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if stripped.contains(":") { return stripped.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." } }
        let parts = stripped.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    public static func sameOrganization(_ a: String, _ b: String) -> Bool {
        registrableDomain(a) == registrableDomain(b)
    }

    /// Pulls a hostname out of link text like "www.paypal.com/login" or "https://paypal.com".
    public static func hostMentioned(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), trimmed.contains(".") else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let host = URL(string: candidate)?.host?.lowercased(),
              host.contains("."),
              let tld = host.split(separator: ".").last,
              tld.count >= 2, tld.allSatisfy(\.isLetter) else { return nil }
        return host
    }
}

/// Detects domains that imitate well-known brands or the user's own domains.
public struct LookalikeDetector: Sendable {

    /// Registrable domains that legitimately belong to each brand label.
    public var protectedDomains: [String: Set<String>]

    public static let defaultProtected: [String: Set<String>] = [
        "google": ["google.com", "gmail.com", "googlemail.com", "youtube.com", "googleusercontent.com", "googleapis.com", "gstatic.com", "googlegroups.com"],
        "microsoft": ["microsoft.com", "office.com", "live.com", "outlook.com", "microsoftonline.com", "office365.com"],
        "outlook": ["outlook.com", "microsoft.com", "office.com", "live.com"],
        "apple": ["apple.com", "icloud.com", "me.com"],
        "icloud": ["icloud.com", "apple.com"],
        "paypal": ["paypal.com", "paypal.me"],
        "amazon": ["amazon.com", "amazon.co.uk", "amazonaws.com", "amazon.de"],
        "netflix": ["netflix.com"],
        "docusign": ["docusign.com", "docusign.net"],
        "dropbox": ["dropbox.com", "dropboxmail.com"],
        "yahoo": ["yahoo.com", "yahoo.net"],
        "chase": ["chase.com", "jpmorgan.com"],
        "wellsfargo": ["wellsfargo.com"],
        "bankofamerica": ["bankofamerica.com", "bofa.com"],
        "coinbase": ["coinbase.com"],
        "linkedin": ["linkedin.com"],
        "facebook": ["facebook.com", "facebookmail.com", "meta.com"],
        "instagram": ["instagram.com", "facebookmail.com"],
        "fedex": ["fedex.com"],
        "ups": ["ups.com"],
        "usps": ["usps.com"],
        "dhl": ["dhl.com"],
        "irs": ["irs.gov"],
        "zoom": ["zoom.us", "zoom.com"],
        "adobe": ["adobe.com"],
    ]

    /// Brand domains where anyone can get an address or send through the brand's servers
    /// (free email, Google Groups, AWS). Mail from these proves nothing about who wrote it.
    public static let openDomains: Set<String> = [
        "gmail.com", "googlemail.com", "googlegroups.com", "googleusercontent.com",
        "outlook.com", "live.com", "icloud.com", "me.com", "yahoo.com", "amazonaws.com",
    ]

    /// The brand that really owns `senderDomain`, if it's one of the known brands' own domains.
    public func brand(owning senderDomain: String) -> String? {
        let registrable = Domains.registrableDomain(senderDomain.lowercased())
        guard !Self.openDomains.contains(registrable) else { return nil }
        return protectedDomains.keys.sorted().first { protectedDomains[$0]?.contains(registrable) == true }
    }

    public init(protectedDomains: [String: Set<String>] = LookalikeDetector.defaultProtected, userDomains: [String] = []) {
        var merged = protectedDomains
        for domain in userDomains {
            let registrable = Domains.registrableDomain(domain)
            merged[Domains.brandLabel(registrable), default: []].insert(registrable)
        }
        self.protectedDomains = merged
    }

    public struct Match: Sendable, Hashable {
        public var brand: String
        public var reason: String
    }

    /// Returns a match if `host` imitates a protected brand without belonging to it.
    public func check(host: String) -> Match? {
        let lowered = host.lowercased()
        let registrable = Domains.registrableDomain(lowered)
        let label = Domains.brandLabel(lowered)

        for legit in protectedDomains.values where legit.contains(registrable) {
            return nil
        }

        if lowered.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }),
           let brand = protectedDomains.keys.first(where: { Self.skeleton(of: label).contains(Self.skeleton(of: $0)) }) {
            return Match(brand: brand, reason: "uses an internationalized (punycode) domain that resembles \(brand)")
        }

        let labelSkeleton = Self.skeleton(of: label)
        for brand in protectedDomains.keys.sorted() {
            // Compare normalized forms on both sides (e.g. "icloud" normalizes to "idoud").
            let target = Self.skeleton(of: brand)
            guard brand.count >= 4 else {
                // Short brands (ups, dhl, irs) only match exactly after normalization, to avoid noise.
                if labelSkeleton == target, label != brand {
                    return Match(brand: brand, reason: "uses look-alike characters to spell \(brand)")
                }
                continue
            }
            if labelSkeleton == target, label != brand {
                return Match(brand: brand, reason: "uses look-alike characters to spell \(brand)")
            }
            if label != brand, brand.count >= 5 {
                let distance = Self.levenshtein(labelSkeleton, target)
                if distance > 0, distance <= (brand.count >= 8 ? 2 : 1) {
                    return Match(brand: brand, reason: "is one or two letters off from \(brand)")
                }
            }
            // e.g. paypal-secure-login.com, microsoft365support.net
            if label != brand, Self.isBrandCombo(label: label, skeleton: labelSkeleton, brand: target) {
                return Match(brand: brand, reason: "combines the name \(brand) with other words but isn't a \(brand) domain")
            }
        }
        // Brand name used as a subdomain of an unrelated domain: paypal.com.account-verify.io
        let subdomainLabels = lowered.split(separator: ".").dropLast(registrable.split(separator: ".").count)
        for sub in subdomainLabels {
            let subSkeleton = Self.skeleton(of: String(sub))
            if let brand = protectedDomains.keys.first(where: { $0.count >= 4 && subSkeleton == Self.skeleton(of: $0) }) {
                return Match(brand: brand, reason: "puts \(brand) in front of an unrelated domain (\(registrable))")
            }
        }
        return nil
    }

    static let comboKeywords: Set<String> = [
        "support", "secure", "security", "login", "signin", "verify", "verification", "account", "accounts",
        "billing", "service", "services", "help", "helpdesk", "update", "alert", "alerts", "team", "online",
        "mail", "docs", "auth", "id", "wallet", "pay", "payment", "payments", "notice", "notification", "center",
        "renewal", "invoice", "refund", "recovery", "reset", "confirm", "unlock", "access", "portal", "sso",
        "customer", "care", "delivery", "tracking", "notify", "review", "safety", "protect", "protection",
    ]

    static func isKeyword(_ word: String) -> Bool {
        comboKeywords.contains(word) || (word.hasSuffix("s") && comboKeywords.contains(String(word.dropLast())))
    }

    /// `paypal-secure-login`, `microsoft365support`, `appleid-verify` → true.
    /// `pineapple`, `zoominfo`, `apple-pie-recipes` → false.
    static func isBrandCombo(label: String, skeleton: String, brand: String) -> Bool {
        let tokens = label.split(separator: "-").map { Self.skeleton(of: String($0)) }

        // Brand as its own hyphenated word next to a phishing keyword: paypal-secure-login.
        if tokens.count > 1, tokens.contains(brand),
           tokens.contains(where: { $0 != brand && isKeyword($0.filter(\.isLetter)) }) {
            return true
        }
        // Whole label: digits mapped to letters (paypa1support) or removed (microsoft365).
        let withoutDigits = Self.skeleton(of: String(label.filter { !$0.isNumber }))
        for candidate in [skeleton, withoutDigits] where candidate.contains(brand) {
            let remainder = candidate.replacingOccurrences(of: brand, with: "").filter(\.isLetter)
            if remainder.isEmpty || isKeyword(remainder) { return true }
        }
        // A single token that fuses brand and keyword: appleid-verify.
        for token in tokens where token != brand && token.contains(brand) {
            if isKeyword(token.replacingOccurrences(of: brand, with: "").filter(\.isLetter)) { return true }
        }
        return false
    }

    /// Normalizes common homoglyph tricks so `paypa1`, `rnicrosoft`, and Cyrillic `аpple` compare equal to the brand.
    public static func skeleton(of label: String) -> String {
        let confusables: [Character: String] = [
            "0": "o", "1": "l", "3": "e", "4": "a", "5": "s", "7": "t", "8": "b", "@": "a", "$": "s",
            // Cyrillic and Greek look-alikes
            "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "х": "x", "у": "y", "і": "i", "ј": "j",
            "ӏ": "l", "ԁ": "d", "ɡ": "g", "ο": "o", "α": "a", "ν": "v", "κ": "k", "ı": "i",
        ]
        var result = ""
        for ch in label.lowercased() {
            if let mapped = confusables[ch] {
                result += mapped
            } else if ch.isLetter || ch.isNumber {
                result.append(ch)
            }
            // Hyphens and other punctuation are dropped.
        }
        // Multi-character tricks.
        result = result.replacingOccurrences(of: "rn", with: "m")
        result = result.replacingOccurrences(of: "vv", with: "w")
        result = result.replacingOccurrences(of: "cl", with: "d")
        return result
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
