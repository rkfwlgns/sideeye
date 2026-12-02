import SwiftUI
import SideEyeCore

/// How much attitude SideEye has. "Side-eye" is the default; "Professional" keeps the same
/// information and colors but uses plain wording and a calm, still mascot. Good for work Macs.
enum Personality: String, CaseIterable, Identifiable {
    case sideEye, professional

    static let storageKey = "ui.personality"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sideEye: "Full side-eye"
        case .professional: "Professional"
        }
    }

    var isFun: Bool { self == .sideEye }

    // MARK: - Verdict copy

    /// A one-liner for the verdict card. `seed` keeps the line stable for a given email.
    func tagline(for level: SusLevel, seed: String) -> String {
        guard isFun else { return level.tagline }
        let lines: [String] = switch level {
        case .notSus: [
            "Checks out. We'll allow it.",
            "No notes. Carry on.",
            "Clean. You may proceed.",
            "Nothing to side-eye here.",
        ]
        case .kindaSus: [
            "Hmm. We have questions.",
            "We're side-eyeing this one.",
            "Something about this is… giving off.",
            "Not a fan of this energy. Double-check first.",
        ]
        case .totallySus: [
            "Absolutely not.",
            "The audacity. Don't click, don't reply, don't pay.",
            "This is a scam wearing a trench coat.",
            "We've seen enough. Hands off.",
        ]
        }
        return lines[Self.stableIndex(seed, count: lines.count)]
    }

    var scanningLabel: String { isFun ? "Squinting…" : "Checking…" }

    func findingsTitle(for level: SusLevel) -> String {
        switch (isFun, level) {
        case (true, .notSus): "For the record"
        case (true, _): "The receipts"
        case (false, .notSus): "Worth knowing"
        case (false, _): "Why it's sus"
        }
    }

    var noAIHint: String {
        isFun ? "Rules only. Add an AI sidekick in Setup for sharper eyes."
              : "Rules only. Add an AI provider in Setup for deeper checks."
    }

    // MARK: - Empty states

    var noSelectionTitle: String { isFun ? "Go on, pick one" : "Pick an email" }
    var noSelectionMessage: String { isFun ? "We're already looking." : "SideEye will tell you if it's sus." }

    func emptyFolderTitle(_ folder: AppModel.Folder) -> String {
        guard isFun else { return "Nothing here" }
        return switch folder {
        case .inbox: "Inbox zero. Respect."
        case .totallySus: "Nothing totally sus"
        case .kindaSus: "Nothing kinda sus"
        case .quarantine: "Quarantine's empty"
        case .flagged: "Nothing flagged"
        case .archive: "Archive's empty"
        case .trash: "Trash is clean"
        }
    }

    func emptyFolderMessage(_ folder: AppModel.Folder) -> String? {
        guard isFun else { return nil }
        return switch folder {
        case .totallySus, .kindaSus: "For now. We're watching."
        case .quarantine: "Suspiciously quiet."
        default: nil
        }
    }

    // MARK: - Links

    func linkWarning(for level: SusLevel) -> String {
        switch (isFun, level) {
        case (_, .notSus): ""
        case (true, .kindaSus): "We're side-eyeing the email this came from. Be sure before you open it."
        case (true, .totallySus): "We would not. This email is totally sus, and its links are the usual trap."
        case (false, _): "SideEye thinks this email is \(level.label.lowercased()). Opening links from it is risky."
        }
    }

    /// Deterministic across launches (unlike `hashValue`), so a message always gets the same line.
    private static func stableIndex(_ seed: String, count: Int) -> Int {
        var hash: UInt64 = 5381
        for byte in seed.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return Int(hash % UInt64(count))
    }
}

private struct PersonalityKey: EnvironmentKey {
    static let defaultValue: Personality = .sideEye
}

extension EnvironmentValues {
    var personality: Personality {
        get { self[PersonalityKey.self] }
        set { self[PersonalityKey.self] = newValue }
    }
}
