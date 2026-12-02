import Foundation

/// The three verdicts SideEye shows the user.
public enum SusLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case notSus
    case kindaSus
    case totallySus

    public var label: String {
        switch self {
        case .notSus: "Not sus"
        case .kindaSus: "Kinda sus"
        case .totallySus: "Totally sus"
        }
    }

    private var rank: Int {
        switch self {
        case .notSus: 0
        case .kindaSus: 1
        case .totallySus: 2
        }
    }

    public static func < (lhs: SusLevel, rhs: SusLevel) -> Bool { lhs.rank < rhs.rank }
}

public enum Severity: Int, Codable, Sendable, Comparable, CaseIterable {
    case info = 0
    case low = 1
    case medium = 2
    case high = 3
    case critical = 4

    public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Points this severity contributes to the overall sus score.
    public var weight: Int {
        switch self {
        case .info: 0
        case .low: 5
        case .medium: 15
        case .high: 30
        case .critical: 50
        }
    }
}

public enum FindingSource: String, Codable, Sendable {
    case authentication
    case sender
    case link
    case attachment
    case reputation
    case llm
    case system
}

/// One reason an email is (or isn't) sus. Shown to the user in the "Why it's sus" card.
public struct Finding: Codable, Sendable, Hashable, Identifiable {
    /// Stable machine-readable code, e.g. `auth.dmarc.fail`. Unique per message.
    public var id: String
    public var source: FindingSource
    public var severity: Severity
    public var title: String
    public var detail: String
    /// A hard hit forces the verdict to "Totally sus" no matter what the LLM says.
    public var isHardHit: Bool

    /// Marks mail proven to come from a known brand's own domain. See `SusScorer`.
    public static let verifiedSenderID = "sender.verified_brand"

    public init(id: String, source: FindingSource, severity: Severity, title: String, detail: String, isHardHit: Bool = false) {
        self.id = id
        self.source = source
        self.severity = severity
        self.title = title
        self.detail = detail
        self.isHardHit = isHardHit
    }
}

public struct Verdict: Codable, Sendable, Hashable {
    public var level: SusLevel
    /// 0–100. Higher is more sus.
    public var score: Int
    public var findings: [Finding]
    public var llm: LLMVerdict?
    public var analyzedAt: Date

    public init(level: SusLevel, score: Int, findings: [Finding], llm: LLMVerdict?, analyzedAt: Date = .now) {
        self.level = level
        self.score = score
        self.findings = findings
        self.llm = llm
        self.analyzedAt = analyzedAt
    }
}
