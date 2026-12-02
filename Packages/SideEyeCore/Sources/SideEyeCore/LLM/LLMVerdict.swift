import Foundation

/// The structured answer the model must return. Anything that doesn't decode into this is rejected.
public struct LLMVerdict: Codable, Sendable, Hashable {
    public enum Classification: String, Codable, Sendable, CaseIterable {
        case benign, marketing, spam, suspicious, phishing, bec, malware
    }

    public var classification: Classification
    /// 0.0–1.0
    public var confidence: Double
    /// One or two plain-language sentences for the user.
    public var summary: String
    public var reasons: [String]
    /// True if the email contains text that tries to instruct an AI.
    public var injectionAttempt: Bool

    enum CodingKeys: String, CodingKey {
        case classification, confidence, summary, reasons
        case injectionAttempt = "injection_attempt"
    }

    public init(classification: Classification, confidence: Double, summary: String, reasons: [String], injectionAttempt: Bool) {
        self.classification = classification
        self.confidence = confidence
        self.summary = summary
        self.reasons = reasons
        self.injectionAttempt = injectionAttempt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        classification = try c.decode(Classification.self, forKey: .classification)
        let rawConfidence = try c.decode(Double.self, forKey: .confidence)
        confidence = min(1, max(0, rawConfidence))
        let rawSummary = try c.decode(String.self, forKey: .summary)
        summary = String(rawSummary.prefix(500))
        let rawReasons = try c.decodeIfPresent([String].self, forKey: .reasons) ?? []
        reasons = rawReasons.prefix(8).map { String($0.prefix(300)) }
        injectionAttempt = try c.decodeIfPresent(Bool.self, forKey: .injectionAttempt) ?? false
    }

    /// How sus the model thinks this is, on SideEye's three-level scale.
    public var suggestedLevel: SusLevel {
        // Text aimed at AI tools is odd, but newsletters and small models trip it too, so on its own it's only Kinda sus.
        max(injectionAttempt ? .kindaSus : .notSus, classificationLevel)
    }

    private var classificationLevel: SusLevel {
        switch classification {
        case .benign, .marketing:
            return .notSus
        case .spam:
            return .kindaSus
        case .suspicious:
            return confidence >= 0.85 ? .totallySus : .kindaSus
        case .phishing, .bec, .malware:
            return confidence >= 0.7 ? .totallySus : .kindaSus
        }
    }

    /// LLM reasons are shown to the user but don't add to the rule score; the level is applied separately.
    func asFindings() -> [Finding] {
        var findings: [Finding] = []
        if injectionAttempt {
            findings.append(Finding(id: "llm.injection_attempt", source: .llm, severity: .medium,
                                    title: "Tries to manipulate AI tools",
                                    detail: "The email contains hidden instructions aimed at AI assistants. Legit senders don't do that."))
        }
        for (index, reason) in reasons.enumerated() {
            findings.append(Finding(id: "llm.reason.\(index)", source: .llm, severity: .info, title: "AI analysis", detail: reason))
        }
        return findings
    }

    public enum DecodeError: Error, LocalizedError {
        case noJSONObject
        case invalid(String)

        public var errorDescription: String? {
            switch self {
            case .noJSONObject: "The model's reply didn't contain a JSON object."
            case .invalid(let detail): "The model's reply didn't match the expected format (\(detail))."
            }
        }
    }

    /// Extracts and validates the JSON object from a model reply. Tolerates code fences and stray prose.
    public static func decode(fromModelOutput output: String) throws -> LLMVerdict {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else {
            throw DecodeError.noJSONObject
        }
        let json = Data(output[start...end].utf8)
        do {
            return try JSONDecoder().decode(LLMVerdict.self, from: json)
        } catch {
            throw DecodeError.invalid(String(describing: error).prefix(200).description)
        }
    }

    /// JSON Schema for providers that support structured output.
    public static let jsonSchema: String = """
    {
      "type": "object",
      "additionalProperties": false,
      "required": ["classification", "confidence", "summary", "reasons", "injection_attempt"],
      "properties": {
        "classification": {"type": "string", "enum": ["benign", "marketing", "spam", "suspicious", "phishing", "bec", "malware"]},
        "confidence": {"type": "number", "minimum": 0, "maximum": 1},
        "summary": {"type": "string"},
        "reasons": {"type": "array", "items": {"type": "string"}, "maxItems": 8},
        "injection_attempt": {"type": "boolean"}
      }
    }
    """
}
