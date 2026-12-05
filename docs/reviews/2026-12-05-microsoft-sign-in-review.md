# Code review: Microsoft sign-in (PR #1)

**Reviewed:** [rkfwlgns/sideeye#1](https://github.com/rkfwlgns/sideeye/pull/1), merged as `9560fe5` on 2026-12-05
**Scope:** 17 source files, +768 / −37 lines. Covers OAuth (PKCE, tokens, refresh), IMAP XOAUTH2, Keychain storage, the Setup Assistant, the "sign in again" banner, and the scan-policy change that shipped in the same PR.
**Method:** I read every changed source file by hand and traced each finding through the code. I didn't run the app against a real Outlook.com account.

## Verdict

**The sign-in is built safely.** I found no security bugs in the OAuth flow itself. There are four smaller issues to fix, one of them a bandwidth problem that is worse than before, plus manual testing that never happened.

## What's done right

- **Standard secure OAuth for desktop apps:**
  - authorization code with PKCE (S256)
  - a verifier made from 32 random bytes by `SecRandomCopyBytes`
  - a fresh `state` on every sign-in, checked before anything else in the callback
  - no client secret
- **SideEye never sees the Microsoft password.** Sign-in happens in Apple's `ASWebAuthenticationSession` sheet with `prefersEphemeralWebBrowserSession`, so no cookies carry over between sign-ins.
- **Personal accounts only.** The `/consumers` authority keeps work and school tenants out by design.
- **Tokens stay in the Keychain.** They're never logged, and the XOAUTH2 string is documented as never-log.
- **Renewal is solid:**
  - Tokens are renewed *before* connecting when they have less than 60 s left, which covers a Mac that slept for days.
  - When Microsoft sends a new renewal token, it's saved; if Microsoft sends none, the old one is kept.
  - If several connections need a new token at once, they share one renewal request.
- **No retry loops.** When a token is refused, SideEye renews it and tries exactly once more (`withOAuthRetry`), and tests prove it.
- **No command injection.** Control characters in the address are refused before they go into the XOAUTH2 command, which is a single line by construction.
- **Abandoned sign-ins are cleaned up.** Setup deletes tokens from a sign-in that never became the saved account, so no live renewal token is left where Disconnect can't reach it.
- **Each review focus in the plan has a unit test:** token rotation, sleep, revocation, cancel, and work accounts.

## Findings

| # | Severity | Finding | Status |
|---|---|---|---|
| 1 | Medium | Every refresh downloads up to 365 full emails again | Reduced: Outlook.com now loads the newest 100. Fetching only new mail is planned for v0.2 |
| 2 | Medium | Disconnecting during a token refresh can bring the token back | **Fixed** (see below) |
| 3 | Low | "Sign-in expired" banner shows when the real problem is IMAP being off | **Fixed** (see below) |
| 4 | Low | Unrelated Microsoft errors are reported as "work and school accounts" | **Fixed** (see below) |
| 5 | Nit | Keychain items could be device-only | Open |
| 6 | Process | The manual checks never happened | Partly done: Hotmail sign-in tested by hand on 2026-12-05. Revoke-while-connected not yet tested |

### 1. Every refresh downloads up to 365 full emails again (Medium)

`AppModel.load()` runs every 5 minutes. Each time, it fetches the newest `ScanPolicy.inboxLimit` messages with their bodies, up to 512 KB each, even when it already has them. This PR raised the limit from 200 to 365.

- **Cost:** a large inbox can pull up to about 180 MB every 5 minutes.
- **Failure mode:** on a slow connection, that one command can run past the 90 s timeout and fail on every refresh.
- **Note:** this isn't sign-in code, but it shipped in this PR and makes an existing cost about 80% bigger.

**Fix:** remember the highest UID already loaded, and fetch only newer messages (`UID FETCH <last+1>:*`). Fetch flags alone for the rest.

### 2. Disconnecting during a token refresh can bring the token back (Medium)

**What goes wrong:** a background refresh is renewing a token when the user clicks Disconnect (`AppModel.removeAccount`).
1. Disconnect deletes the Keychain item.
2. The old service's `MicrosoftTokenProvider` finishes its renewal request.
3. It calls `store.save(tokens)`, which writes the item again.

**Result:** a live renewal token sits in the Keychain after the user "disconnected", and nothing in the app will ever remove it. For a security app, Disconnect should be absolute.

**Fix (either works):**
- Have `removeAccount` stop the old service and wait for it before deleting.
- Have `KeychainMicrosoftTokenStore.save` do nothing once the account is no longer the saved account.

### 3. "Sign-in expired" banner shows when the real problem is IMAP being off (Low)

When Microsoft refuses a token that was just renewed (`IMAPError.oauthRejected` after the retry), the inbox shows "Your Microsoft sign-in expired." The usual cause is that IMAP access was turned off in Outlook.com settings, so signing in again won't help. The Setup Assistant already has the right message (`MicrosoftOAuth.setupErrorMessage`); the banner doesn't use it.

**Fix:** keep "Sign in again" for `signInRequired`. For `oauthRejected`, show the "turn on IMAP" text.

### 4. Unrelated Microsoft errors are reported as "work and school accounts" (Low)

`MicrosoftAuthError.isAccountTypeError` treats any `invalid_request` or `unauthorized_client` as a work or school account. Microsoft also uses those codes for setup mistakes, such as a redirect URI mismatch (`AADSTS50011`). Those would wrongly tell a Hotmail user their account type isn't supported.

**Fix:** match only the specific `AADSTS` codes for work and school accounts. Everything else gets "try again" with the code.

### 5. Keychain items could be device-only (Nit)

`KeychainStore` uses `kSecAttrAccessibleWhenUnlocked`. With `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, app passwords and Microsoft renewal tokens can't move to another Mac through an encrypted backup or migration. This doesn't change anything day to day.

### 6. The manual checks never happened (Process)

The plan asked for real-account tests before merging, and none were confirmed:
- Task 3 step 5: revoke SideEye's access while it's connected.
- Task 5 step 5: sign in, cancel, try a work address, relaunch, and confirm Gmail and Yahoo still work.

Until those run, Outlook.com support hasn't been tried by a person. Run them before announcing Outlook.com support. This takes about 10 minutes with any Hotmail or Outlook.com account.

## Fixes made after review (2026-12-05)

### #2 Disconnect is total

- **How it works:** `Disconnect.swift` in `SideEyeCore/Auth` marks the account disconnected and erases its secrets in one locked step. Every Microsoft token save goes through `DisconnectAwareTokenStore`, which takes the same lock and refuses a disconnected account. A save can only land before the erase (and is erased) or after it (and is refused). Tokens are also never read for a disconnected account.
- **Covered in the app:**
  - `AccountStore.remove` uses this lock.
  - `AppModel` drops any mail still loading for the old account, so it doesn't reappear and isn't sent to the AI or reputation services.
- **Tests:** `DisconnectTests` reproduces the race: it holds a token refresh mid-flight, disconnects, then lets Microsoft answer, and checks nothing is saved. With the guard removed, this test fails (checked by hand).
- **Threat model:** listed as T12.

### #3 The banner says which problem it is

- `MicrosoftAccessProblem` classifies the error.
  - **"Your Microsoft sign-in expired"** comes with a **Sign in again** button.
  - **"Outlook.com isn't letting SideEye read your mail"** gives the steps to turn on IMAP, with a **Try again** button.
- The reasoning: an IMAP refusal only reaches the banner after a freshly refreshed token was refused too. That means the sign-in itself is valid and the mailbox is the problem.
- **Tests:** `MicrosoftAccessProblemTests`.

### #4 Microsoft errors say what the user can do

`MicrosoftAuthError.reason` sorts Microsoft's errors into four groups. The codes come from Microsoft's published error tables, checked 2026-12-05.

| Group | Codes | Message |
|---|---|---|
| Wrong kind of account | only `AADSTS50020` | "Work and school accounts aren't supported yet" |
| Microsoft outage | `server_error`, `temporarily_unavailable` | "Try again in a few minutes" |
| SideEye's own setup is broken | wrong redirect, unknown app, refused client or scope | "Not your account, please report it" |
| Anything else | everything not listed above | "Try again", with Microsoft's error code |

Microsoft documents no specific code for a work account on a personal-only app, so SideEye no longer guesses one. Tested by a table-driven test in `MicrosoftOAuthTests`.

## Suggested order

1. Run the manual checks (#6).
2. Fix #2 and #1 (small, contained changes).
3. Fix #3 and #4 (wording and logic only).
4. #5 whenever convenient. Changing the Keychain setting only affects newly saved items.
