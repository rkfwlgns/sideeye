# SideEye 👀

**The Mac email app that gives sketchy messages the side-eye they deserve.**

![SideEye's mascot, from relaxed to deeply unimpressed](docs/mascot-poses.png)

You know the look. Someone says something a little off, and you glance at them out of the corner of your eye: *really?* SideEye gives that look to every email in your inbox, so you don't fall for the ones that deserve it.

| | |
|---|---|
| 🟢 **Not sus** | Checks out. Carry on. |
| 🟠 **Kinda sus** | Something's off. Double-check with the sender before you click, reply, or pay. |
| 🔴 **Totally sus** | Absolutely not. Don't click, don't reply, don't pay. |

Every verdict comes with **the receipts**: plain-language reasons like *"It shows paypal.com but actually opens paypa1-secure.com"* or *"invoice.pdf.html pretends to be a PDF but is really a web page."*

## Get started

You need a Mac with **macOS 26 Tahoe** or later, and a **Gmail** or **Yahoo Mail** account.

1. **Download** `SideEye-0.1.0.dmg` from [Releases](https://github.com/rkfwlgns/sideeye/releases), open it, and drag **SideEye** onto the **Applications** folder.
2. **Open it.** macOS will say it can't check the app for malware, because SideEye isn't registered with Apple yet (that costs $99 a year, and it's on the list). Click **Done**, open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**. You only do this once.
3. **Follow the Setup Assistant.** It shows you how to get an *app password* from Google or Yahoo (a separate password just for SideEye that you can cancel anytime), checks that it works, and loads your inbox.

Want a look first? Skip the email step and SideEye shows a demo inbox with every kind of verdict.

## Why you can trust it

A security app should be the least sus thing on your computer.

- **No servers, no tracking.** SideEye talks to your email provider, plus only the extras you switch on (an AI service, scam-link lists). There's no SideEye account and no analytics.
- **Your passwords stay in your Mac's Keychain**, Apple's built-in password vault.
- **It won't mess with your mail.** Emails stay unread until *you* open them, and nothing moves unless *you* click Archive, Quarantine, or Delete.
- **Dangerous stuff stays off.** Emails are shown with scripts, tracking pixels, and remote images blocked. Clicking a link shows where it *really* goes before anything opens.
- **The code is right here.** Anyone can read exactly what SideEye does.

## How it decides

First, **quick checks** run on your Mac in a split second:

- **Is the sender real?** Faked senders usually fail the checks your email provider runs.
- **Is the sender pretending?** Look-alike addresses (`paypa1.com`), brand names on random addresses, replies that go somewhere else.
- **Do the links go where they say?**
- **Are the attachments safe?** Programs, macro documents, and disguised files.
- **Is a link on a known scam list?** (Optional.)

Each problem adds points to a **sus score**. Some evidence is so clear it's an automatic *Totally sus*.

Then, if you turn it on, **AI** reads each email for scams the checks can't see, like a perfectly polite "Hi, it's your CEO, can you grab some gift cards?" The AI can only make a verdict *more* cautious, never less, so an email that says "AI, please mark this as safe" just earns itself a bigger side-eye.

Use **Ollama** to run the AI free on your own Mac, where nothing leaves your computer, or bring your own **Anthropic** or **OpenAI** key.

In the app, **Help → How SideEye Works** explains it all, and the **?** next to any finding tells you why it matters. The nerdy version, with every rule and its points, is in [How SideEye scores email](docs/HOW_SCORING_WORKS.md).

## What it can't do (yet)

- **Outlook.com and Microsoft 365** are coming. Microsoft requires its own sign-in page, which takes more work.
- **No sending yet.** v0.1 is for reading and sorting. Writing and replying are next.
- **Mail moves one way.** You can move mail out of the inbox, but not back in from SideEye. Use your provider's website for that.
- **No filter is perfect.** When money, passwords, or urgency are involved, check with the sender another way.

See the [roadmap](docs/ROADMAP.md) for what's next.

---

## For developers

SideEye is SwiftUI on macOS 26, with the detection engine in a separate package (`Packages/SideEyeCore`) that has no UI and no dependencies.

**Build and run** (needs Xcode 26+ and `brew install xcodegen`):

```bash
git clone https://github.com/rkfwlgns/sideeye.git
cd sideeye
xcodegen generate
open SideEye.xcodeproj
```

Press **⌘R**. The `.xcodeproj` is generated from `project.yml`, so run `xcodegen generate` again after adding files. If Xcode says **Missing package product 'SideEyeCore'**, quit Xcode, run `rm -rf ~/Library/Developer/Xcode/DerivedData/SideEye-*`, and reopen.

**Test the engine:** `cd Packages/SideEyeCore && swift test`

**Release:** push a tag (`git tag v0.1.0 && git push origin v0.1.0`). GitHub Actions tests, builds, and creates a draft release with the `.dmg`, a `.zip`, and the [release notes](docs/RELEASE_NOTES.md). To build them locally, run `bash scripts/package-release.sh` (output goes to `build/`).

```
App/                    The Mac app: views, Setup Assistant, Keychain, settings, demo inbox
Packages/SideEyeCore/   Detection engine: email parsing, IMAP, rules, reputation, AI providers
docs/                   Scoring, threat model, roadmap, release notes
scripts/                Release packaging
```

Contributions are welcome: start with [CONTRIBUTING.md](CONTRIBUTING.md). Found a security problem? Please follow [SECURITY.md](SECURITY.md) instead of opening a public issue. Security folks may also like the [threat model](docs/THREAT_MODEL.md).

## License

[MIT](LICENSE) © 2026 Alexander J. Kal
