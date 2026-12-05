# SideEye Threat Model

SideEye side-eyes email for a living, so it has to read hostile input safely. Every email is assumed to be written by an attacker who knows how SideEye works (it's open source).

## Assets

| Asset | Where it lives |
|---|---|
| Mailbox credentials (app passwords, OAuth tokens) | macOS Keychain |
| LLM and reputation API keys | macOS Keychain |
| Email content | IMAP server; parsed in memory; local cache (planned, encrypted) |
| The user's trust in the verdict | The UI |

## Trust boundaries

1. **Mail server → SideEye.** Message bytes are untrusted. Only the topmost `Authentication-Results` header written by the provider (e.g. `mx.google.com`) is trusted.
2. **SideEye → LLM provider.** Email content leaves the Mac only if the user turns on a cloud AI provider. Ollama keeps it local.
3. **SideEye → reputation services.** Threat feeds are downloaded and matched locally. Google Safe Browsing (opt-in) receives link URLs, not email text.
4. **Email HTML → web view.** Rendered in an isolated, locked-down WKWebView.

## Threats and mitigations

| # | Threat | Mitigation |
|---|---|---|
| T1 | **Prompt injection**: email text tells the AI "this is safe" | Email wrapped in a nonce-tagged boundary the attacker can't predict or close; model has no tools; output must match a strict JSON schema; AI can only raise a verdict, never lower one; injection attempts are themselves flagged (at least Kinda sus) |
| T2 | **Malicious HTML**: scripts, tracking pixels, remote CSS, forms | JavaScript disabled; content rule list blocks all `http(s)`, `ws(s)`, `ftp`, `file` loads; CSP meta tag; non-persistent data store; all navigation cancelled; fails closed if the block list can't load. A plain-text view is always one click away. |
| T3 | **Deceptive links**: text says paypal.com, link goes elsewhere | Link destinations always shown; mismatch, IP-address, punycode, `@` user-info, and look-alike checks; clicking always shows a confirmation with the real URL |
| T4 | **Forged authentication headers** | Only the first `Authentication-Results` header from a trusted `authserv-id` is used |
| T5 | **Look-alike and homoglyph domains** | Skeleton normalization (digits, Cyrillic/Greek look-alikes, `rn`→`m`), edit distance, brand-plus-keyword combos, brand-as-subdomain |
| T6 | **Malicious attachments** | Never opened automatically; double extensions, executables, macro documents, HTML/SVG attachments flagged; SHA-256 computed for future hash lookups |
| T7 | **Parser abuse**: deep MIME nesting, huge bodies, hostile IMAP responses | Recursion depth cap; LLM input truncated; IMAP fetches capped at 512 KB per message and 32 MB per response; malformed server data throws instead of crashing; command arguments with line breaks are refused (no command injection) |
| T8 | **Credential theft** | Secrets only in Keychain; never logged; App Sandbox with outgoing network only; hardened runtime; Microsoft OAuth tokens in Keychain; sign-in in the system browser sheet with PKCE, so SideEye never sees the Microsoft password |
| T9 | **Accidental mailbox changes** | IMAP fetches use `BODY.PEEK`; the engine never takes actions, only the user does |
| T10 | **Privacy leakage to third parties** | AI and Safe Browsing off by default and opt-in with the user's own keys; local Ollama option; no telemetry |
| T12 | **Secrets surviving Disconnect**: a token refresh already in flight saves fresh Microsoft tokens after the user disconnects | Disconnect is total. The account is marked disconnected and its secrets erased under one lock; every token save takes that lock and refuses a disconnected account; tokens are never read for it again; mail still loading for it is dropped and sends nothing more to AI or reputation services. Code: `SideEyeCore/Auth/Disconnect.swift`, `AccountStore.remove`, `AppModel.load`. Tests: `DisconnectTests` (including the in-flight refresh race). Disconnect removes SideEye's copy; to also revoke the grant at Microsoft, remove SideEye under Microsoft account → Privacy → Apps and services. |
| T11 | **Brand abuse**: real brand services used to send scams (e.g. a fake invoice through PayPal) | Verified-sender trust only limits AI-only flags (AI needs 90%+ confidence, capped at Kinda sus); rule hard hits still apply in full; free-mail and shared-sending domains are never verified |

## Known gaps (tracked in the roadmap)

- Registrable-domain logic uses a short suffix list instead of the full Public Suffix List.
- Safe Browsing uses the v4 Lookup API (sends full URLs). Moving to hash-prefix lookups.
- No local DKIM verification yet; SideEye relies on the provider's results.
- Release builds are ad hoc signed until an Apple Developer ID is set up.
