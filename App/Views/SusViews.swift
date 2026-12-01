import AppKit
import SwiftUI
import SideEyeCore

extension SusLevel {
    var color: Color {
        switch self {
        case .notSus: .green
        case .kindaSus: .orange
        case .totallySus: .red
        }
    }

    var tagline: String {
        switch self {
        case .notSus: "Looks legit. Carry on."
        case .kindaSus: "Something's off. Double-check before you click."
        case .totallySus: "Don't click, don't reply, don't pay."
        }
    }
}

struct SusBadge: View {
    let level: SusLevel

    var body: some View {
        Label(level.label, systemImage: level == .notSus ? "eye" : "eye.trianglebadge.exclamationmark")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(level.color)
            .background(level.color.opacity(0.15), in: Capsule())
            .accessibilityLabel("Verdict: \(level.label)")
    }
}

/// SideEye's mascot: one eye whose mood follows the verdict.
/// Relaxed when it's fine, a narrowed side-eye when it's kinda sus, wide and alarmed when it's totally sus.
struct SideEyeMascot: View {
    let level: SusLevel
    @State private var jitter = false

    private var lidCover: CGFloat {
        switch level {
        case .notSus: 0.28
        case .kindaSus: 0.52
        case .totallySus: 0.0
        }
    }

    private var pupilOffset: CGFloat {
        switch level {
        case .notSus: 0
        case .kindaSus: 0.2
        case .totallySus: 0
        }
    }

    private var irisScale: CGFloat { level == .totallySus ? 0.30 : 0.36 }
    private var pupilScale: CGFloat { level == .totallySus ? 0.08 : 0.15 }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                EyeShape().fill(.white)
                Circle()
                    .fill(level.color.gradient)
                    .frame(width: w * irisScale, height: w * irisScale)
                    .overlay(Circle().fill(.black).frame(width: w * pupilScale, height: w * pupilScale))
                    .overlay(alignment: .topLeading) {
                        Circle().fill(.white.opacity(0.85))
                            .frame(width: w * 0.05, height: w * 0.05)
                            .offset(x: w * 0.07, y: w * 0.06)
                    }
                    .offset(x: pupilOffset * w)
                Rectangle()
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .frame(height: h * lidCover)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .clipShape(EyeShape())
            .overlay(EyeShape().stroke(.primary.opacity(0.75), lineWidth: max(2, w * 0.035)))
            .overlay(alignment: .top) {
                // The lid's edge, so the narrowed eye reads as a "side-eye".
                if lidCover > 0 {
                    Capsule()
                        .fill(.primary.opacity(0.75))
                        .frame(width: w * 0.78, height: max(2, w * 0.03))
                        .offset(y: h * lidCover - 1)
                }
            }
        }
        .aspectRatio(1.9, contentMode: .fit)
        .rotationEffect(.degrees(level == .totallySus && jitter ? 2.5 : 0))
        .scaleEffect(level == .totallySus ? 1.06 : 1)
        .animation(.spring(duration: 0.45, bounce: 0.35), value: level)
        .onChange(of: level, initial: true) { _, newLevel in
            jitter = false
            guard newLevel == .totallySus else { return }
            withAnimation(.easeInOut(duration: 0.09).repeatCount(6, autoreverses: true)) { jitter = true }
        }
        .accessibilityHidden(true)
    }
}

struct EyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY),
                          control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.45))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY),
                          control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.45))
        path.closeSubpath()
        return path
    }
}

/// The big verdict card at the top of a message.
struct SusMeterCard: View {
    let verdict: Verdict?
    let scanning: Bool
    let aiConfigured: Bool
    var onRescan: () -> Void

    var body: some View {
        let level = verdict?.level ?? .notSus
        HStack(alignment: .center, spacing: 20) {
            SideEyeMascot(level: level)
                .frame(width: 130)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(verdict == nil ? "Checking…" : level.label)
                        .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                        .foregroundStyle(level.color)
                    if scanning { ProgressView().controlSize(.small) }
                }
                Text(verdict?.llm?.summary ?? level.tagline)
                    .font(.headline)

                SusScoreBar(score: verdict?.score ?? 0, color: level.color)
                    .frame(height: 8)

                HStack(spacing: 12) {
                    if let verdict {
                        Text("Score \(verdict.score)/100")
                        if let llm = verdict.llm {
                            Text("AI: \(llm.classification.rawValue) (\(Int(llm.confidence * 100))%)")
                        } else if !aiConfigured {
                            Text("Rules only. Add an AI provider in Settings for deeper checks.")
                        }
                    }
                    Spacer()
                    Button("Rescan", systemImage: "arrow.clockwise", action: onRescan)
                        .buttonStyle(.borderless)
                        .disabled(scanning)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(level.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(level.color.opacity(0.3)))
    }
}

struct SusScoreBar: View {
    let score: Int
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color.gradient)
                    .frame(width: max(8, geo.size.width * CGFloat(score) / 100))
            }
        }
        .animation(.spring, value: score)
        .accessibilityLabel("Sus score \(score) out of 100")
    }
}

struct FindingRow: View {
    let finding: Finding

    private var icon: String {
        switch finding.source {
        case .authentication: "checkmark.shield"
        case .sender: "person.crop.circle.badge.questionmark"
        case .link: "link"
        case .attachment: "paperclip"
        case .reputation: "globe"
        case .llm: "sparkles"
        case .system: "info.circle"
        }
    }

    private var color: Color {
        switch finding.severity {
        case .critical, .high: .red
        case .medium: .orange
        case .low: .yellow
        case .info: .secondary
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.title).fontWeight(.semibold)
                Text(finding.detail).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}
