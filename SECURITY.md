# Security Policy

SideEye reads untrusted email all day, so a bug that slips past it deserves the biggest side-eye of all. We take reports seriously.

## Reporting a vulnerability

**Please don't open a public issue.** Use GitHub's private vulnerability reporting:
**Security** tab → **Report a vulnerability**.

Include what you found, steps to reproduce (a sample `.eml` is ideal), and the impact. You'll get an acknowledgment within 7 days.

## In scope

- Anything in an email that causes SideEye to run code, load remote content, or leak data
- Bypasses of the safe HTML viewer (script execution, remote loads, navigation)
- Prompt injection that **lowers** a verdict or makes the AI do anything besides return a verdict
- Detection bypasses for a whole class of phishing (for example, a look-alike technique the detector misses)
- Exposure of credentials, API keys, or tokens (Keychain, logs, crash reports, network)
- Parser crashes or hangs on malformed mail

## Out of scope

- A single phishing email that gets a lower verdict than you'd like. Please open a normal issue with a sanitized sample so it can be added to the test set.
- Issues in third-party LLM or reputation services themselves

## Supported versions

Only the latest release gets security fixes until v1.0.
