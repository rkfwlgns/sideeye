import Foundation

/// Combines rule findings, reputation hits, and the LLM's opinion into one verdict.
///
/// Policy: deterministic evidence wins. A hard hit always means "Totally sus", and the LLM
/// can raise a verdict but never lower one the rules produced.
public enum SusScorer {
    public static let kindaThreshold = 20
    public static let totallyThreshold = 60
    /// How sure the AI must be to flag a verified brand sender at all.
    public static let verifiedSenderAIConfidence = 0.9

    public static func verdict(findings: [Finding], llm: LLMVerdict?, at date: Date = .now) -> Verdict {
        let score = min(100, findings.reduce(0) { $0 + $1.severity.weight })

        var level: SusLevel
        if findings.contains(where: \.isHardHit) || score >= totallyThreshold {
            level = .totallySus
        } else if score >= kindaThreshold {
            level = .kindaSus
        } else {
            level = .notSus
        }

        if let llm {
            var aiLevel = llm.suggestedLevel
            // Verified big-brand senders: the AI alone can't flag them unless it's very sure, and never
            // past Kinda sus. Hard evidence from the rules (bad links, disguised files) still counts in full.
            if findings.contains(where: { $0.id == Finding.verifiedSenderID }) {
                aiLevel = llm.confidence >= verifiedSenderAIConfidence ? min(aiLevel, .kindaSus) : .notSus
            }
            level = max(level, aiLevel)
        }
        return Verdict(level: level, score: score, findings: findings.sorted { $0.severity > $1.severity }, llm: llm, analyzedAt: date)
    }
}

public struct SusAnalyzer: Sendable {
    public var rules: [any DetectionRule]
    public var context: RuleContext
    public var reputation: [any ReputationProvider]
    public var llm: (any LLMProvider)?

    public init(
        rules: [any DetectionRule] = DefaultRules.all,
        context: RuleContext = RuleContext(),
        reputation: [any ReputationProvider] = [],
        llm: (any LLMProvider)? = nil
    ) {
        self.rules = rules
        self.context = context
        self.reputation = reputation
        self.llm = llm
    }

    /// Runs only the local rules. Instant; use it to badge messages before slower checks finish.
    public func quickVerdict(for message: EmailMessage) -> Verdict {
        SusScorer.verdict(findings: rules.flatMap { $0.evaluate(message, context: context) }, llm: nil)
    }

    /// Runs rules, reputation lookups, and the LLM. Network failures become info findings, never crashes.
    public func analyze(_ message: EmailMessage) async -> Verdict {
        var findings = rules.flatMap { $0.evaluate(message, context: context) }

        for provider in reputation {
            do {
                findings += try await provider.check(message)
            } catch {
                findings.append(Finding(id: "system.reputation_error.\(provider.name)", source: .system, severity: .info,
                                        title: "\(provider.name) check unavailable",
                                        detail: "Couldn't reach \(provider.name): \(error.localizedDescription)"))
            }
        }

        var llmVerdict: LLMVerdict?
        if let llm {
            do {
                let prompt = PromptBuilder.build(message: message, ruleFindings: findings)
                let raw = try await llm.complete(system: prompt.system, user: prompt.user)
                llmVerdict = try LLMVerdict.decode(fromModelOutput: raw)
            } catch {
                findings.append(Finding(id: "system.llm_error", source: .system, severity: .info,
                                        title: "AI check unavailable",
                                        detail: "\(llm.name) didn't return a usable answer: \(error.localizedDescription)"))
            }
        }

        if let llmVerdict {
            findings += llmVerdict.asFindings()
        }
        return SusScorer.verdict(findings: findings, llm: llmVerdict)
    }
}
