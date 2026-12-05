# Roadmap

## v0.1: Read and triage

- [x] Detection engine (`SideEyeCore`): MIME parsing, auth results, sender, link, and attachment rules
- [x] Look-alike domain detector
- [x] Sus scoring with "rules win" policy
- [x] LLM providers: Anthropic, OpenAI, Ollama, with injection-resistant prompt and strict JSON
- [x] Reputation: local URLhaus/OpenPhish matching, Google Safe Browsing
- [x] SwiftUI shell: inbox, sus badges, verdict card with mascot, "why it's sus", safe HTML viewer, link confirmation
- [x] Settings with Keychain-backed keys
- [x] Demo inbox
- [x] **IMAP service**: small built-in client on Network.framework (TLS, `BODY.PEEK`, LOGIN, FETCH, UID STORE/MOVE), parser tests, 5-minute refresh
- [ ] IMAP IDLE for instant new mail
- [ ] Browse Archive/Quarantine/Trash on the server, and move mail back to the inbox
- [x] Setup Assistant: first-run guided setup for email (Gmail, Yahoo app passwords) and AI provider, with key test; opens from the sidebar and Help menu
- [x] Account setup: verify Gmail and Yahoo credentials with a live IMAP connection test
- [x] Outlook.com / Hotmail (personal Microsoft accounts) via OAuth
- [x] Inbox actions over IMAP: read/unread, flag, archive, move, delete to Trash, Quarantine folder (created on first use)
- [ ] Local cache (SQLite + full-text search) and search over it
- [ ] Automatic threat feed refresh every few hours
- [x] CI with GitHub Actions: engine tests and app build on every push
- [x] Help → How SideEye Works, and a ? explanation on every finding
- [ ] Unit tests for the app layer

## v0.2: Polish

- Compose, reply, forward over SMTP
- Multiple accounts and a unified inbox
- Notifications for Totally sus mail
- "Report a false verdict" flow that exports a sanitized sample
- Full Public Suffix List
- Safe Browsing hash-prefix lookups (privacy)
- Domain age via RDAP

## v0.3 and beyond

- Gmail OAuth (bring-your-own client ID, then verification if adoption warrants)
- [x] Developer ID signing and notarization (signed on the maintainer's Mac; keys never leave it)
- Sparkle updates
- Evaluation harness (Python) with a labeled corpus to measure detection quality per release
- Windows/Linux exploration
