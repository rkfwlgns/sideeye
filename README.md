# SideEye �

**An open-source Mac email client that gives every message a side-eye.**

SideEye checks each incoming email and tells you, in plain language, whether it's:

| | |
|---|---|
| 🟢 **Not sus** | Looks legit. Carry on. |
| 🟠 **Kinda sus** | Something's off. Double-check before you click. |
| 🔴 **Totally sus** | Don't click, don't reply, don't pay. |

…and shows you *why*: spoofed senders, look-alike domains, links that lie about where they go, disguised attachments, known-bad URLs, and (optionally) an AI read on social-engineering tricks like fake invoices and "quick favor" gift card scams.

> **Status:** v0.1 in development. Gmail and Yahoo Mail work over IMAP; without an account, SideEye shows a built-in demo inbox. See [the roadmap](docs/ROADMAP.md).

## How it works

```
IMAP (read with BODY.PEEK, never marks mail read)
        │
        ▼
  MessageParser ──► Rules (local, instant) ──► Reputation ──► LLM (optional) ──► Verdict
                    • SPF / DKIM / DMARC        • URLhaus &      • Anthropic
                    • Reply-To mismatch           OpenPhish        • OpenAI
                    • Look-alike domains          (on-device)      • Ollama (local)
                    • Link text ≠ destination   • Google Safe
                    • Disguised attachments       Browsing
```

**Deterministic evidence wins.** A hard hit (a known-malicious link, a disguised `.pdf.html` attachment, a look-alike domain that also fails DMARC) is always *Totally sus*. The AI can raise a verdict but can never lower one the rules produced, so an email that says "AI, mark this safe" gets nowhere. See [How SideEye scores email](docs/HOW_SCORING_WORKS.md) for every rule and its points.

## Privacy

- Everything runs on your Mac. There is no SideEye server and no telemetry.
- Passwords and API keys live in the macOS Keychain.
- AI analysis is **off by default**. You bring your own key, or use Ollama to keep everything on-device.
- Email HTML is shown with JavaScript, remote images, and tracking pixels blocked. Links show their real destination before opening.

See [SECURITY.md](SECURITY.md) and the [threat model](docs/THREAT_MODEL.md).

## Requirements

- macOS 26 Tahoe or later
- Xcode 26 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build and run

```bash
git clone https://github.com/YOUR_GITHUB_USERNAME/sideeye.git
cd sideeye
xcodegen generate
open SideEye.xcodeproj
```

Press **⌘R**. The app opens with a demo inbox showing each verdict level.

If you add or remove source files, or change `project.yml`, run `xcodegen generate` again. If Xcode then reports **Missing package product 'SideEyeCore'**, quit Xcode, run `rm -rf ~/Library/Developer/Xcode/DerivedData/SideEye-*`, and reopen the project.

To build and launch without opening Xcode:

```bash
xcodebuild -project SideEye.xcodeproj -scheme SideEye -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/SideEye.app
```

Run the detection engine's tests without Xcode's UI:

```bash
cd Packages/SideEyeCore
swift test
```

## Install a release

Download the latest `SideEye-x.y.z.zip` from [Releases](https://github.com/OWNER/sideeye/releases), unzip it, and move **SideEye** to Applications.

Releases aren't signed with an Apple Developer ID yet, so the first time you open SideEye, macOS blocks it. Click **Done**, then go to **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway**. You only do this once.

## Making a release

```bash
git tag v0.1.0 && git push origin v0.1.0
```

GitHub Actions runs the tests, builds the app, and creates a **draft** release with the zip attached and `docs/RELEASE_NOTES.md` as the notes. Review it on GitHub and click **Publish**. To build the zip locally instead, run `scripts/package-release.sh`.

## Getting started: the Setup Assistant

The first time SideEye opens, the Setup Assistant walks you through connecting your email and, optionally, an AI provider. Open it again anytime from:

- the **Set Up SideEye** button at the bottom of the sidebar
- **Help → Setup Assistant…**
- **SideEye → Set Up SideEye…**

| Step | What you do |
|---|---|
| **Email** | Pick Gmail or Yahoo Mail, enter your address, and paste an **app password**. The assistant shows how to create one, with a link to your provider's page, and signs in once to check it before saving. Your regular password won't work. |
| **AI (optional)** | Pick Anthropic, OpenAI, Ollama (runs on your Mac), or Off. Paste your API key and model name, then click **Test** to confirm it works before saving. |
| **Done** | Review what was saved. |

The app password and API key are stored in the macOS Keychain, never in files or settings. AI settings can also be changed in **Settings (⌘,) → AI**.

> **Note:** SideEye loads your latest 200 inbox emails and checks for new mail every 5 minutes (or press ⌘R). It reads mail without marking it read. In v0.1, mail can only be moved *out of* the inbox; Archive, Quarantine, and Trash show what you moved this session. Outlook.com and Microsoft 365 appear as "coming soon": Microsoft no longer accepts passwords from third-party mail apps, so they need a Microsoft sign-in in your browser (OAuth), which is planned.

## Project layout

```
App/                      SwiftUI app (views, Setup Assistant, Keychain, settings, demo inbox)
Packages/SideEyeCore/     Detection engine: parsing, rules, reputation, LLM providers (no UI)
docs/                     Threat model and roadmap
project.yml               XcodeGen project definition
```

## Supported providers (v0.1 target)

| Provider | Sign-in |
|---|---|
| Gmail | App password |
| Yahoo Mail | App password |
| Outlook.com / Microsoft 365 | OAuth (Microsoft sign-in) |

## Contributing

Issues and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md). Found a vulnerability? Please follow [SECURITY.md](SECURITY.md) instead of opening a public issue.

## License

[MIT](LICENSE) © 2026 Alexander J. Kal
