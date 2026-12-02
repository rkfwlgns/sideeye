SideEye is an open-source Mac email client that gives every message a side-eye: **Not sus**, **Kinda sus**, or **Totally sus**, with plain-language reasons.

## What's in v0.1
- Gmail and Yahoo Mail over IMAP (with an app password). Mail is read without being marked as read.
- Built-in rules for spoofed senders, look-alike domains, lying links, and disguised attachments. See [how scoring works](https://github.com/OWNER/sideeye/blob/main/docs/HOW_SCORING_WORKS.md).
- Optional AI analysis with Anthropic, OpenAI, or Ollama (fully on-device). Off by default.
- Setup Assistant, safe HTML viewer, Quarantine folder, and a Professional mode for work Macs.

## Install
1. Download `SideEye-0.1.0.zip`, unzip it, and drag **SideEye** to Applications.
2. Open it. macOS will say it can't verify the app, because this release isn't signed with an Apple Developer ID yet. Click **Done**.
3. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to SideEye. Confirm with your password.

You only need to do this once. Requires macOS 26 or later.

## Known limitations
- Outlook.com / Microsoft 365 isn't supported yet (it needs Microsoft sign-in).
- Mail can only be moved out of the inbox, not back in.
- New mail appears on refresh (every 5 minutes, or ⌘R), not instantly.
