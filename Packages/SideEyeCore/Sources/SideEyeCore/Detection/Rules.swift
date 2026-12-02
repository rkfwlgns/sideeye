import Foundation

// The quick checks. Each rule looks at one part of an email (sender authentication, sender,
// links, attachments) and returns findings with a severity. Rules are deterministic, instant,
// and never touch the network. Point values and verdict thresholds live in SusAnalyzer.swift.

/// Context shared by all rules for one analysis run.
public struct RuleContext: Sendable {
    public var lookalikes: LookalikeDetector

    public init(lookalikes: LookalikeDetector = LookalikeDetector()) {
        self.lookalikes = lookalikes
    }
}

/// A deterministic check. Rules are fast, local, and never touch the network.
public protocol DetectionRule: Sendable {
    func evaluate(_ message: EmailMessage, context: RuleContext) -> [Finding]
}

public enum DefaultRules {
    public static let all: [any DetectionRule] = [
        AuthenticationRule(),
        SenderRule(),
        LinkRule(),
        AttachmentRule(),
    ]
}

// MARK: - Authentication

public struct AuthenticationRule: DetectionRule {
    public init() {}

    public func evaluate(_ message: EmailMessage, context: RuleContext) -> [Finding] {
        guard let auth = message.authResults else {
            return [Finding(id: "auth.missing", source: .authentication, severity: .info,
                            title: "No sender check on record",
                            detail: "Your mail provider didn't record whether this sender is genuine.")]
        }
        var findings: [Finding] = []
        if auth.dmarc == .fail {
            findings.append(Finding(id: "auth.dmarc.fail", source: .authentication, severity: .high,
                                    title: "Sender couldn't be verified",
                                    detail: "\(message.from?.domain ?? "The sender's domain") says it didn't send this, or it couldn't be confirmed (DMARC failed)."))
        }
        let spfBad = auth.spf == .fail || auth.spf == .permerror
        let dkimBad = auth.dkim == .fail || auth.dkim == .permerror
        if spfBad && dkimBad {
            findings.append(Finding(id: "auth.spf_dkim.fail", source: .authentication, severity: .high,
                                    title: "Failed both sender checks",
                                    detail: "It wasn't sent from an approved server, and its digital signature doesn't match (SPF and DKIM failed)."))
        } else if spfBad || auth.spf == .softfail {
            findings.append(Finding(id: "auth.spf.weak", source: .authentication, severity: .low,
                                    title: "Sent from an unexpected server",
                                    detail: "The server that sent this isn't clearly approved by the sender's domain (SPF didn't pass)."))
        }
        return findings
    }
}

// MARK: - Sender

public struct SenderRule: DetectionRule {
    public init() {}

    public func evaluate(_ message: EmailMessage, context: RuleContext) -> [Finding] {
        guard let from = message.from else {
            return [Finding(id: "sender.missing", source: .sender, severity: .medium,
                            title: "No sender address", detail: "The From line is missing or unreadable.")]
        }
        var findings: [Finding] = []
        let fromDomain = from.domain

        if let replyTo = message.replyTo.first, !replyTo.domain.isEmpty,
           !Domains.sameOrganization(replyTo.domain, fromDomain) {
            findings.append(Finding(id: "sender.reply_to_mismatch", source: .sender, severity: .medium,
                                    title: "Replies go somewhere else",
                                    detail: "It's from \(fromDomain), but replying sends your answer to \(replyTo.domain)."))
        }

        if let displayName = from.displayName {
            // "PayPal Support <x@random.biz>" or "ceo@yourcompany.com <x@gmail.com>"
            if let embedded = HeaderParser.parseAddress(displayName.replacingOccurrences(of: " ", with: "")),
               !embedded.domain.isEmpty, !Domains.sameOrganization(embedded.domain, fromDomain) {
                findings.append(Finding(id: "sender.display_name_address", source: .sender, severity: .high,
                                        title: "Fake address in the sender name",
                                        detail: "The name shows \(embedded.address), but it was really sent from \(from.address).",
                                        isHardHit: true))
            } else {
                let nameSkeleton = LookalikeDetector.skeleton(of: displayName)
                for brand in context.lookalikes.protectedDomains.keys.sorted() where brand.count >= 4 {
                    let legit = context.lookalikes.protectedDomains[brand] ?? []
                    if nameSkeleton.contains(LookalikeDetector.skeleton(of: brand)), !legit.contains(Domains.registrableDomain(fromDomain)) {
                        findings.append(Finding(id: "sender.brand_impersonation", source: .sender, severity: .medium,
                                                title: "Uses a brand name it doesn't own",
                                                detail: "The sender calls itself \"\(displayName)\" but the address is at \(fromDomain)."))
                        break
                    }
                }
            }
        }

        // A known brand's own domain that passed DMARC really sent this. That earns trust in SusScorer,
        // but not immunity: scammers abuse real services too (e.g. fake invoices through PayPal).
        if message.authResults?.dmarc == .pass, let brand = context.lookalikes.brand(owning: fromDomain) {
            findings.append(Finding(id: Finding.verifiedSenderID, source: .sender, severity: .info,
                                    title: "Verified sender",
                                    detail: "This really came from \(Domains.registrableDomain(fromDomain)) (\(brand.capitalized)). It passed the sender checks."))
        }

        if let match = context.lookalikes.check(host: fromDomain) {
            let dmarcFailed = message.authResults?.dmarc == .fail
            findings.append(Finding(id: "sender.lookalike_domain", source: .sender, severity: .high,
                                    title: "Look-alike sender domain",
                                    detail: "\(fromDomain) \(match.reason).",
                                    isHardHit: dmarcFailed))
        }
        return findings
    }
}

// MARK: - Links

public struct LinkRule: DetectionRule {
    public static let shorteners: Set<String> = [
        "bit.ly", "tinyurl.com", "t.co", "goo.gl", "ow.ly", "is.gd", "buff.ly", "rebrand.ly", "cutt.ly", "shorturl.at", "rb.gy", "t.ly",
    ]

    public init() {}

    public func evaluate(_ message: EmailMessage, context: RuleContext) -> [Finding] {
        var findings: [Finding] = []
        var seen = Set<String>()

        func add(_ finding: Finding) {
            if seen.insert(finding.id).inserted { findings.append(finding) }
        }

        for link in message.links {
            let scheme = link.url.scheme?.lowercased() ?? ""
            if scheme == "javascript" || scheme == "data" || scheme == "file" {
                add(Finding(id: "link.dangerous_scheme", source: .link, severity: .critical,
                            title: "Link runs code or opens a local file",
                            detail: "A link uses \(scheme): instead of a normal web address.", isHardHit: true))
                continue
            }
            guard let host = link.url.host?.lowercased() else { continue }

            if let text = link.displayText, let shownHost = Domains.hostMentioned(in: text),
               !Domains.sameOrganization(shownHost, host) {
                add(Finding(id: "link.text_mismatch", source: .link, severity: .high,
                            title: "Link goes somewhere other than it says",
                            detail: "It shows \(shownHost) but actually opens \(host)."))
            }
            if Domains.isIPAddress(host) {
                add(Finding(id: "link.ip_address", source: .link, severity: .medium,
                            title: "Link points to a raw IP address",
                            detail: "Legit companies almost never link to \(host) directly."))
            }
            if host.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) {
                add(Finding(id: "link.punycode", source: .link, severity: .medium,
                            title: "Link may use look-alike letters",
                            detail: "\(host) may use foreign characters that look like normal letters."))
            }
            if Self.shorteners.contains(Domains.registrableDomain(host)) {
                add(Finding(id: "link.shortener", source: .link, severity: .low,
                            title: "Shortened link",
                            detail: "\(host) hides where the link really goes."))
            }
            if link.url.user != nil {
                add(Finding(id: "link.userinfo", source: .link, severity: .high,
                            title: "Link hides its real destination",
                            detail: "The link uses an @ trick so the real site is \(host)."))
            }
            if let match = context.lookalikes.check(host: host) {
                add(Finding(id: "link.lookalike_domain", source: .link, severity: .high,
                            title: "Look-alike link domain",
                            detail: "\(host) \(match.reason)."))
            }
        }
        return findings
    }
}

// MARK: - Attachments

public struct AttachmentRule: DetectionRule {
    public static let executableExtensions: Set<String> = [
        "exe", "scr", "com", "pif", "bat", "cmd", "ps1", "vbs", "vbe", "js", "jse", "wsf", "wsh", "hta",
        "msi", "msix", "jar", "lnk", "reg", "cpl", "app", "pkg", "dmg", "command", "sh", "scpt",
    ]
    public static let containerExtensions: Set<String> = ["iso", "img", "vhd", "vhdx", "zip", "rar", "7z", "cab"]
    public static let macroExtensions: Set<String> = ["docm", "xlsm", "pptm", "dotm", "xltm", "xlam", "one"]
    public static let webExtensions: Set<String> = ["html", "htm", "shtml", "svg", "xhtml", "mht"]
    public static let decoyExtensions: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "jpg", "jpeg", "png", "txt"]

    public init() {}

    public func evaluate(_ message: EmailMessage, context: RuleContext) -> [Finding] {
        var findings: [Finding] = []
        for (index, attachment) in message.attachments.enumerated() {
            let name = attachment.filename.lowercased()
            let parts = name.split(separator: ".").map(String.init)
            guard let ext = parts.last, parts.count > 1 else { continue }
            let previous = parts.count > 2 ? parts[parts.count - 2] : nil

            if let previous, Self.decoyExtensions.contains(previous),
               Self.executableExtensions.contains(ext) || Self.webExtensions.contains(ext) {
                findings.append(Finding(id: "attachment.double_extension.\(index)", source: .attachment, severity: .critical,
                                        title: "Disguised attachment",
                                        detail: "\(attachment.filename) pretends to be a .\(previous) but is really a .\(ext).",
                                        isHardHit: true))
            } else if Self.executableExtensions.contains(ext) {
                findings.append(Finding(id: "attachment.executable.\(index)", source: .attachment, severity: .high,
                                        title: "Program attached",
                                        detail: "\(attachment.filename) can run code on your Mac."))
            } else if Self.macroExtensions.contains(ext) {
                findings.append(Finding(id: "attachment.macro.\(index)", source: .attachment, severity: .high,
                                        title: "Document with macros",
                                        detail: "\(attachment.filename) can contain macros, a common malware trick."))
            } else if Self.webExtensions.contains(ext) {
                findings.append(Finding(id: "attachment.html.\(index)", source: .attachment, severity: .medium,
                                        title: "Web page attached",
                                        detail: "\(attachment.filename) opens a web page, often a fake login form."))
            } else if Self.containerExtensions.contains(ext) {
                findings.append(Finding(id: "attachment.container.\(index)", source: .attachment, severity: .low,
                                        title: "Archive or disk image attached",
                                        detail: "\(attachment.filename) can hide files from scanners."))
            }
        }
        return findings
    }
}
