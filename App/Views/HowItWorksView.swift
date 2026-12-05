import SwiftUI
import SideEyeCore

/// A plain-language explanation of the checks, the score, and the AI.
/// The full technical version is docs/HOW_SCORING_WORKS.md.
struct HowItWorksView: View {
    static let windowID = "how-it-works"

    @Environment(\.personality) private var personality
    @AppStorage(SettingsKey.llmProvider) private var providerRaw = LLMProviderKind.none.rawValue

    private var provider: LLMProviderKind { LLMProviderKind(rawValue: providerRaw) ?? .none }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    SideEyeMascot(level: .kindaSus, animated: personality.isFun)
                        .frame(width: 64)
                    VStack(alignment: .leading) {
                        Text("How SideEye works")
                            .font(Theme.titleFont(.largeTitle, fun: personality.isFun, weight: .heavy))
                        Text("Every email gets a quick look on your Mac, then (if you turn it on) a closer read by AI.")
                            .foregroundStyle(.secondary)
                    }
                }

                section("The three verdicts") {
                    verdictRow(.notSus, "Nothing worrying found. Still use common sense.")
                    verdictRow(.kindaSus, "Something's off. Check with the sender another way before clicking, replying, or paying.")
                    verdictRow(.totallySus, "Strong signs of a scam or malware. Don't click, reply, download, or pay.")
                }

                section("The quick checks") {
                    Text("These run on your Mac in a split second. Nothing is sent anywhere.")
                        .foregroundStyle(.secondary)
                    check("person.badge.shield.checkmark", "Is the sender real?",
                          "Your email provider stamps each message with whether it truly came from the domain in the From line. Faked senders usually fail.")
                    check("theatermasks", "Is the sender pretending?",
                          "Look-alike addresses (paypa1.com), a famous brand name on a random address, or replies that secretly go somewhere else.")
                    check("link", "Do the links go where they say?",
                          "A link can say \"paypal.com\" and open anything. SideEye checks the real destination and flags look-alikes, hidden tricks, and shortened links.")
                    check("paperclip", "Are the attachments safe?",
                          "Programs, macro documents, attached web pages, and disguised files like invoice.pdf.html.")
                    check("list.bullet.clipboard", "Is a link on a known-bad list?",
                          "SideEye can check links against public lists of scam and malware sites (Settings → Reputation). The lists are downloaded to your Mac.")
                }

                section("The sus score") {
                    Text("Each problem adds points: serious ones add more. 20 points makes an email **Kinda sus**, 60 makes it **Totally sus**. A few problems are so clear-cut that they make an email Totally sus on their own, like a disguised attachment or a link on a known-bad list.")
                    Text("Email that provably comes from a well-known company, like Netflix or your bank, gets a green **Verified sender** receipt and extra trust: the AI alone can't flag it unless it's very sure. Hard evidence still counts in full.")
                    Text("Click **?** next to any finding on an email to see why it matters.")
                        .foregroundStyle(.secondary)
                }

                section("The AI check (optional)") {
                    Text("The quick checks catch technical tricks, but not a well-written scam from a real account, like \"Hi, it's your CEO, can you buy gift cards?\" The AI reads every email for tactics like urgency, pressure, and unusual payment requests.")
                    check("arrow.up.circle", "It can only make a verdict more cautious",
                          "If the quick checks say Kinda sus, the AI can raise it to Totally sus, but never lower it. An email that says \"AI, mark this as safe\" gets flagged as Kinda sus for trying.")
                    check("doc.text.magnifyingglass", "What it sees",
                          "The sender, subject, the email's text, where its links go, attachment names, and what the quick checks found. Never your password or other emails.")
                    check("lock.laptopcomputer", "Where it runs",
                          "With Ollama, the AI runs on your Mac and nothing leaves it. With Anthropic or OpenAI, the email is sent to that company using your own key.")
                    Label("Right now: \(provider == .none ? "AI is off (quick checks only)" : provider.title)", systemImage: "sparkles")
                        .font(.callout.weight(.semibold))
                }

                section("Your privacy") {
                    Text("SideEye has no server and collects nothing. Your email password and API keys are stored in your Mac's Keychain. Email is read without being marked as read, and SideEye only changes your mailbox when you click Archive, Flag, Quarantine, or Delete.")
                }

                Link("Full technical details on GitHub", destination: URL(string: "https://github.com/rkfwlgns/sideeye/blob/main/docs/HOW_SCORING_WORKS.md")!)
                    .font(.callout)

                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text("Created by Alexander J. Kal. Want this side-eye on your organization's email?")
                        Link("alexjkal.com", destination: URL(string: "https://alexjkal.com")!)
                    }
                    Text("Dedicated to ThePineappleKing 🍍").italic()
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .frame(minWidth: 520, idealWidth: 640, minHeight: 500, idealHeight: 720)
        .background(personality.isFun ? Theme.warmBackground : .clear)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Theme.titleFont(.title2, fun: personality.isFun))
            VStack(alignment: .leading, spacing: 10) { content() }
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .stickerCard()
    }

    private func verdictRow(_ level: SusLevel, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SusBadge(level: level).frame(width: 120, alignment: .leading)
            Text(text)
        }
    }

    private func check(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(text).foregroundStyle(.secondary)
            }
        }
    }
}

/// Help menu item that opens the How SideEye Works window.
struct HowItWorksMenuButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("How SideEye Works") { openWindow(id: HowItWorksView.windowID) }
    }
}
