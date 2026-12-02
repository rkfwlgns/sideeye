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
    @Environment(\.personality) private var personality
    let level: SusLevel

    var body: some View {
        let label = Label(level.label, systemImage: level == .notSus ? "eye" : "eye.trianglebadge.exclamationmark")
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .accessibilityLabel("Verdict: \(level.label)")
        if personality.isFun {
            label
                .font(.system(.caption, design: .rounded, weight: .heavy))
                .foregroundStyle(level.color.mix(with: .black, by: 0.25))
                .background(Capsule().fill(level.color.mix(with: .white, by: 0.7)))
                .overlay(Capsule().strokeBorder(Theme.ink, lineWidth: 1.5))
                .background(Capsule().fill(Theme.ink).offset(x: 1.5, y: 1.5))
        } else {
            label
                .font(.caption.weight(.semibold))
                .foregroundStyle(level.color)
                .background(level.color.opacity(0.15), in: Capsule())
        }
    }
}

/// A folder count pill for the sidebar, tinted for the sus folders.
struct CountPill: View {
    let count: Int
    var tint: Color = .secondary

    var body: some View {
        Text("\(count)")
            .font(.system(.caption, design: .rounded, weight: .heavy))
            .monospacedDigit()
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(Capsule().fill(tint.mix(with: .white, by: 0.75)))
            .overlay(Capsule().strokeBorder(Theme.ink, lineWidth: 1.2))
            .foregroundStyle(.black.opacity(0.8))
    }
}

/// SideEye's mascot: a pair of eyes with eyebrows that act out the verdict.
/// - Not sus: relaxed, the occasional blink.
/// - Kinda sus: a slow, deliberate glance sideways at the email, one brow raised.
/// - Totally sus: a wide-eyed double-take, then a narrowed glare, then an awkward look away and back.
/// With `animated` off (Professional mode) or Reduce Motion on, it holds a still pose.
struct SideEyeMascot: View {
    enum Behavior { case verdict, watching }

    let level: SusLevel
    var behavior: Behavior = .verdict
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pose = Pose.calm

    struct Brow: Equatable {
        /// Degrees; positive turns clockwise.
        var angle: Double = 0
        /// -1 (lowered) ... 1 (raised)
        var lift: CGFloat = 0
    }

    struct Pose: Equatable {
        /// -1 (looking left) ... 1 (looking right, toward the email)
        var gaze: CGFloat = 0
        /// How much of the eye the upper and lower lids cover, 0 ... 1.
        var upperLid: CGFloat = 0
        var lowerLid: CGFloat = 0
        var leftBrow = Brow()
        var rightBrow = Brow()
        /// Head tilt in degrees.
        var tilt: Double = 0
        /// Happy cheeks: curved lower lids, 0 ... 1.
        var cheek: CGFloat = 0

        static let calm = Pose(leftBrow: Brow(angle: -6, lift: 0.7), rightBrow: Brow(angle: 4, lift: 0.7),
                               tilt: 2, cheek: 0.42)
        static let sideEye = Pose(gaze: 0.75, upperLid: 0.4, lowerLid: 0.08,
                                  leftBrow: Brow(angle: -10, lift: 0.6), rightBrow: Brow(angle: 6, lift: -0.2), tilt: -2)
        static let glare = Pose(gaze: 0.8, upperLid: 0.42, lowerLid: 0.16,
                                leftBrow: Brow(angle: 14, lift: -0.6), rightBrow: Brow(angle: -8, lift: -0.6), tilt: -4)
        static let wide = Pose(gaze: 0, upperLid: 0, lowerLid: 0,
                               leftBrow: Brow(lift: 1), rightBrow: Brow(lift: 1))
        static let lookAway = Pose(gaze: -0.85, upperLid: 0.28, lowerLid: 0.04,
                                   leftBrow: Brow(angle: -4, lift: 0.3), rightBrow: Brow(angle: 4, lift: 0.3), tilt: 3)

        static func resting(_ level: SusLevel) -> Pose {
            switch level {
            case .notSus: .calm
            case .kindaSus: .sideEye
            case .totallySus: .glare
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let eyeW = w * 0.44
            let eyeH = eyeW * 1.45
            let browH = w * 0.24
            ZStack(alignment: .topLeading) {
                // Back eye, then the slightly larger front eye overlapping it.
                eye(width: eyeW, height: eyeH, browHeight: browH, brow: pose.leftBrow, browArc: -1)
                    .offset(x: w * 0.08, y: eyeH * 0.06)
                eye(width: eyeW * 1.08, height: eyeH * 1.08, browHeight: browH, brow: pose.rightBrow, browArc: 1)
                    .offset(x: w * 0.44)
            }
            .frame(width: w, height: geo.size.height, alignment: .topLeading)
            // The head turns slightly away from where the eyes look. That's the side-eye.
            .offset(x: -pose.gaze * w * 0.03)
            .rotationEffect(.degrees(pose.tilt))
        }
        .aspectRatio(1.05, contentMode: .fit)
        .task(id: "\(level)-\(behavior)-\(animated && !reduceMotion)") { await perform() }
        .accessibilityHidden(true)
    }

    private func eye(width: CGFloat, height: CGFloat, browHeight: CGFloat, brow: Brow, browArc: CGFloat) -> some View {
        let line = max(1.5, width * 0.055)
        let pupil = width * 0.42
        return VStack(spacing: 0) {
            BrowArc()
                .stroke(.primary.opacity(0.9), style: StrokeStyle(lineWidth: max(1.5, width * 0.06), lineCap: .round))
                .frame(width: width * 0.9, height: browHeight * 0.4)
                .rotationEffect(.degrees(brow.angle))
                .offset(y: browHeight * 0.25 - brow.lift * browHeight * 0.3)
                .frame(height: browHeight)

            ZStack {
                Ellipse().fill(.white)
                Circle()
                    .fill(.black)
                    .frame(width: pupil, height: pupil)
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(.white)
                            .frame(width: pupil * 0.3, height: pupil * 0.3)
                            .offset(x: -pupil * 0.12, y: pupil * 0.14)
                    }
                    .offset(x: pose.gaze * width * 0.3, y: height * (0.08 - pose.cheek * 0.45))
                // Lids: flat cuts across the oval, so a squint reads at a glance.
                VStack(spacing: 0) {
                    Rectangle().fill(Color(white: 0.88)).frame(height: height * pose.upperLid)
                    Rectangle().fill(.black).frame(height: pose.upperLid > 0.02 ? line : 0)
                    Spacer(minLength: 0)
                    Rectangle().fill(.black.opacity(0.6)).frame(height: pose.lowerLid > 0.02 ? line * 0.8 : 0)
                    Rectangle().fill(Color(white: 0.88)).frame(height: height * pose.lowerLid)
                }
                // Cheeks: a big circle rising from below gives a curved, smiling lower lid.
                Circle()
                    .fill(Color(white: 0.88))
                    .overlay(Circle().stroke(.black, lineWidth: line))
                    .frame(width: width * 1.6, height: width * 1.6)
                    .offset(y: height * 0.5 + width * 0.8 - height * pose.cheek)
                    .opacity(pose.cheek > 0.01 ? 1 : 0)
            }
            .frame(width: width, height: height)
            .clipShape(Ellipse())
            .overlay(Ellipse().stroke(.black, lineWidth: line))
            // The verdict color, as a soft glow behind the eye.
            .background(Ellipse().fill(.white).shadow(color: level.color.opacity(0.8), radius: width * 0.1))
        }
    }

    // MARK: - Choreography

    private func set(_ new: Pose, _ animation: Animation) { withAnimation(animation) { pose = new } }

    private func pause(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    private func blink() async throws {
        let open = pose
        var shut = open
        shut.upperLid = 1
        set(shut, .easeIn(duration: 0.07))
        try await pause(0.11)
        set(open, .easeOut(duration: 0.12))
    }

    private func perform() async {
        let resting: Pose = behavior == .watching ? .calm : .resting(level)
        guard animated, !reduceMotion else {
            set(resting, .spring(duration: 0.4))
            return
        }
        do {
            switch (behavior, level) {
            case (.watching, _):
                set(.calm, .spring(duration: 0.4))
                while true {
                    try await pause(1.6)
                    set(Pose(gaze: 0.8, upperLid: 0.3), .easeInOut(duration: 0.7))
                    try await pause(1.4)
                    try await blink()
                    set(Pose(gaze: -0.8, upperLid: 0.3), .easeInOut(duration: 0.9))
                    try await pause(1.4)
                    set(.calm, .easeInOut(duration: 0.6))
                }

            case (.verdict, .notSus):
                set(.calm, .spring(duration: 0.5))
                while true {
                    try await pause(.random(in: 2.5...5))
                    try await blink()
                }

            case (.verdict, .kindaSus):
                set(.calm, .spring(duration: 0.3))
                try await pause(0.5)
                while true {
                    // The slow, unimpressed glance over at the email.
                    set(.sideEye, .easeInOut(duration: 1.1))
                    try await pause(2.6)
                    try await blink()
                    try await pause(0.8)
                    var settle = Pose.sideEye
                    settle.gaze = 0.15
                    set(settle, .easeInOut(duration: 0.7))
                    try await pause(1.6)
                }

            case (.verdict, .totallySus):
                // Double-take: wide eyes, then snap into a glare.
                set(.wide, .spring(duration: 0.25, bounce: 0.5))
                try await pause(0.55)
                set(.glare, .spring(duration: 0.3, bounce: 0.3))
                while true {
                    try await pause(2.4)
                    // The awkward look away…
                    set(.lookAway, .easeInOut(duration: 0.35))
                    try await pause(1.0)
                    // …and the slow look back.
                    set(.glare, .easeInOut(duration: 0.9))
                    try await pause(1.8)
                    try await blink()
                }
            }
        } catch {
            // Cancelled: the verdict changed or the view went away.
        }
    }
}

/// The big verdict card at the top of a message.
struct SusMeterCard: View {
    @Environment(\.personality) private var personality
    @Environment(\.openWindow) private var openWindow
    let verdict: Verdict?
    let scanning: Bool
    let aiConfigured: Bool
    /// Picks which one-liner this email gets, so it doesn't change between visits.
    let seed: String
    var onRescan: () -> Void

    var body: some View {
        let level = verdict?.level ?? .notSus
        HStack(alignment: .center, spacing: 14) {
            SideEyeMascot(level: level, animated: personality.isFun)
                .frame(width: 64)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(verdict == nil ? personality.scanningLabel : level.label)
                        .font(.system(.title, design: .rounded, weight: .heavy))
                        .foregroundStyle(level.color)
                    if scanning { ProgressView().controlSize(.small) }
                }
                Text(verdict?.llm?.summary ?? personality.tagline(for: level, seed: seed))
                    .font(.headline)

                SusScoreBar(score: verdict?.score ?? 0, color: level.color)
                    .frame(height: 8)

                HStack(spacing: 12) {
                    if let verdict {
                        Text("Sus score \(verdict.score)/100")
                        if let llm = verdict.llm {
                            Text("AI: \(llm.classification.rawValue) (\(Int(llm.confidence * 100))%)")
                        } else if !aiConfigured {
                            Text(personality.noAIHint)
                        }
                    }
                    Spacer()
                    Button("How is this scored?") { openWindow(id: HowItWorksView.windowID) }
                        .buttonStyle(.link)
                    Button(personality.isFun ? "Look again" : "Rescan", systemImage: "arrow.clockwise", action: onRescan)
                        .buttonStyle(BouncyButtonStyle())
                        .disabled(scanning)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .stickerCard(tint: level.color, corner: 18)
        .animation(.spring(duration: 0.4), value: level)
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
    @State private var showingHelp = false

    /// Why this kind of finding matters, in plain language.
    static func explanation(for id: String) -> String? {
        let prefixes: [(String, String)] = [
            ("auth.", "Email services check that a message really comes from the company in the From line. Scammers who fake a sender usually fail these checks. Real companies rarely do."),
            ("sender.verified", "This email passed the checks proving it came from the brand's real servers, so SideEye trusts it more. Scammers can still misuse real services (like a fake invoice sent through PayPal), so links and attachments are still checked."),
            ("sender.reply_to", "Scammers often fake the From line but quietly send your replies to their own inbox."),
            ("sender.display_name", "Anyone can type any name or address as their display name. What matters is the real address it was sent from."),
            ("sender.brand", "Anyone can call themselves \"PayPal\" or \"Apple Support\". Real companies send from their own domain."),
            ("sender.lookalike", "Scammers register addresses that look right at a glance, like paypa1.com instead of paypal.com."),
            ("sender.missing", "Every legitimate email has a sender. A missing one usually means the message was tampered with."),
            ("link.dangerous", "This kind of link can run code or open files on your computer instead of a web page."),
            ("link.text_mismatch", "The words of a link can say anything. SideEye checks where it really goes."),
            ("link.userinfo", "Everything before an @ in a web address is ignored, so paypal.com@evil.net really opens evil.net."),
            ("link.lookalike", "The link goes to a site whose name imitates a well-known brand."),
            ("link.ip", "Real companies link to their website by name, not a string of numbers."),
            ("link.punycode", "Some letters from other alphabets look identical to English ones, so a fake site can look like the real name."),
            ("link.shortener", "Short links hide where they go. Often harmless in newsletters, but a favorite way to hide a scam site."),
            ("attachment.double", "The file is named to look like a document, but it's really a program or web page."),
            ("attachment.", "Files that can run code or open fake login pages are the most common way malware arrives by email."),
            ("reputation.", "This link is on a public list of known scam or malware sites."),
            ("llm.injection", "The email contains hidden instructions aimed at AI assistants, a trick to make AI tools call it safe."),
            ("llm.", "An AI model read the email for scam tactics like urgency, pressure, or unusual payment requests."),
        ]
        return prefixes.first { id.hasPrefix($0.0) }?.1
    }

    private var isVerified: Bool { finding.id == Finding.verifiedSenderID }

    private var icon: String {
        if isVerified { return "checkmark.seal.fill" }
        return switch finding.source {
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
        if isVerified { return .green }
        return switch finding.severity {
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
            if let help = Self.explanation(for: finding.id) {
                Button { showingHelp.toggle() } label: {
                    Image(systemName: "questionmark.circle")
                }
                .buttonStyle(.borderless)
                .help("What does this mean?")
                .popover(isPresented: $showingHelp, arrowEdge: .trailing) {
                    Text(help)
                        .frame(width: 280, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A thin arched eyebrow.
struct BrowArc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY * 0.7),
                          control: CGPoint(x: rect.midX, y: rect.minY - rect.height * 0.6))
        return path
    }
}
