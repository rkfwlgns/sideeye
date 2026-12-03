# Microsoft Sign-In (Outlook.com / Hotmail) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let people connect a personal Microsoft mailbox (Outlook.com, Hotmail, Live, MSN) to SideEye with "Sign in with Microsoft", with no app password.

**Architecture:** The OAuth logic is pure and testable, and lives in `SideEyeCore/Auth`:
- PKCE
- URLs
- callback parsing
- token decoding and refresh

`IMAPMailService` takes a credential provider instead of a raw password. It authenticates with `LOGIN` or `AUTHENTICATE XOAUTH2`, and retries once with a forced refresh. The app layer supplies the Keychain token store, the `ASWebAuthenticationSession` sign-in, and the Setup Assistant UI.

**Tech Stack:** Swift 6.2, SwiftUI, Swift Testing, Network.framework (existing IMAP client), CryptoKit (SHA-256), AuthenticationServices (`ASWebAuthenticationSession`). No new third-party dependencies.

**Spec:** `docs/superpowers/specs/2026-12-03-sideeye-1.0-design.md`. This plan covers §3 (Microsoft sign-in) and its tests from §9. Other sections get their own plans.

**Branch:** `feature/microsoft-sign-in`. Open a PR when done; CI must pass.

## Global Constraints

- Personal Microsoft accounts only. Authority: `https://login.microsoftonline.com/consumers`. Work and school accounts are not supported.
- Scopes, exactly: `openid profile offline_access https://outlook.office.com/IMAP.AccessAsUser.All`
- IMAP host: `outlook.office365.com:993`, with `AUTHENTICATE XOAUTH2` (SASL-IR, a single line).
- Authorization code + PKCE (`S256`), through Apple's `ASWebAuthenticationSession`. No embedded web view, and no client secret.
- Redirect URI: `io.github.rkfwlgns.sideeye://oauth/microsoft`. Callback scheme: `io.github.rkfwlgns.sideeye`.
- Tokens live only in the Keychain, through `KeychainStore`. Never log tokens, XOAUTH2 strings or IMAP command text.
- No new third-party dependencies. App Sandbox and hardened runtime stay on.
- Existing Gmail and Yahoo app-password behavior is unchanged.
- The preset `id` stays `"outlook"`. Only its display name changes, to `Outlook.com / Hotmail`.
- Copy follows the existing voice in `Personality.swift`. Exact strings that this plan fixes appear in quotes below.

## Review Focus

1. **A refresh token rotates during a session.** Microsoft often returns a new refresh token, and it must be saved or the next launch fails. *Test in Task 2.*
2. **The Mac was asleep for days, so the access token expired before reconnecting.** Refresh before connecting, not after a failure. *Test in Task 2.*
3. **Microsoft rejects the token mid-session (revoked, or the password changed).** Force exactly one refresh, then show "Sign in again". Never loop. *Test in Task 2. The IMAP continuation is checked by hand in Task 3.*
4. **The user closes the sign-in sheet.** Go back to the email step quietly, with no red error. *Test in Task 1.*
5. **A work or school address.** Microsoft's `/consumers` endpoint returns an error, and SideEye shows the plain "work and school accounts" message. *Test in Task 1.*

---

### Task 0: Register the Microsoft app (manual, Alex)

**Files:**
- Modify: `Packages/SideEyeCore/Sources/SideEyeCore/Auth/MicrosoftOAuthConfig.swift` (created in Task 1; fill in the ID afterwards)

- [ ] **Step 1:** Go to Azure portal → Microsoft Entra ID → App registrations → New registration. Sign in with a personal Microsoft account; that's enough.
  - Name: `SideEye`
  - Supported account types: **Personal Microsoft accounts only**
  - Redirect URI: platform **Public client/native (mobile & desktop)**, value `io.github.rkfwlgns.sideeye://oauth/microsoft`
- [ ] **Step 2:** In API permissions, add the delegated permission `IMAP.AccessAsUser.All` from **Office 365 Exchange Online**, plus `offline_access`, `openid` and `profile`. Don't create a client secret.
- [ ] **Step 3:** Copy the **Application (client) ID** and give it to the implementer. It's public by design and gets committed.

Tasks 1–5 can be done before the ID arrives. The Outlook option stays disabled until it's set (see `isConfigured`).

---

### Task 1: OAuth core: PKCE, URLs, callback parsing, token decoding

**Files:**
- Create: `Packages/SideEyeCore/Sources/SideEyeCore/Auth/MicrosoftOAuthConfig.swift`
- Create: `Packages/SideEyeCore/Sources/SideEyeCore/Auth/MicrosoftOAuth.swift`
- Test: `Packages/SideEyeCore/Tests/SideEyeCoreTests/MicrosoftOAuthTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public enum MicrosoftOAuthConfig {
      public static let clientID: String              // "" until Task 0
      public static var isConfigured: Bool { !clientID.isEmpty }
  }
  public struct MicrosoftTokens: Codable, Sendable, Equatable {
      public var accessToken: String
      public var refreshToken: String
      public var expiresAt: Date
  }
  public enum MicrosoftAuthError: Error, Equatable, LocalizedError {
      case cancelled, stateMismatch, badResponse, signInRequired
      case microsoftError(code: String, description: String)
  }
  public enum MicrosoftOAuth {
      public static let authority: URL   // https://login.microsoftonline.com/consumers/oauth2/v2.0
      public static let redirectURI: String
      public static let callbackScheme: String
      public static let scopes: String
      public struct PKCE: Sendable { public let verifier: String; public let challenge: String
          public static func make() -> PKCE
          public static func challenge(for verifier: String) -> String }
      public static func authorizeURL(pkce: PKCE, state: String, loginHint: String?) -> URL
      public static func authorizationCode(from callback: URL, expectedState: String) throws(MicrosoftAuthError) -> String
      public static func tokenRequestFields(code: String, verifier: String) -> [String: String]
      public static func refreshRequestFields(refreshToken: String) -> [String: String]
      /// Decodes a token-endpoint response. Keeps `previousRefreshToken` when Microsoft doesn't send a new one.
      public static func decodeTokens(_ data: Data, status: Int, previousRefreshToken: String?, now: Date)
          throws(MicrosoftAuthError) -> (tokens: MicrosoftTokens, username: String?)
  }
  ```

- [ ] **Step 1: Write the failing tests** (`@Suite("Microsoft OAuth")`):

```swift
@Test func pkceMatchesRFC7636Vector() {
    #expect(MicrosoftOAuth.PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
}
@Test func pkceVerifierIsLongAndURLSafe() {
    let v = MicrosoftOAuth.PKCE.make().verifier
    #expect((43...128).contains(v.count))
    #expect(v.allSatisfy { $0.isLetter || $0.isNumber || "-._~".contains($0) })
}
@Test func authorizeURLHasEveryParameter() throws {
    let pkce = MicrosoftOAuth.PKCE(verifier: "v", challenge: "c")   // memberwise init internal for tests
    let url = MicrosoftOAuth.authorizeURL(pkce: pkce, state: "s1", loginHint: "me@hotmail.com")
    let items = Dictionary(uniqueKeysWithValues: try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems).map { ($0.name, $0.value ?? "") })
    #expect(url.host() == "login.microsoftonline.com")
    #expect(url.path() == "/consumers/oauth2/v2.0/authorize")
    #expect(items["response_type"] == "code")
    #expect(items["redirect_uri"] == "io.github.rkfwlgns.sideeye://oauth/microsoft")
    #expect(items["scope"] == "openid profile offline_access https://outlook.office.com/IMAP.AccessAsUser.All")
    #expect(items["code_challenge"] == "c" && items["code_challenge_method"] == "S256")
    #expect(items["state"] == "s1" && items["login_hint"] == "me@hotmail.com")
    #expect(items["prompt"] == "select_account")
    #expect(items["client_id"] == MicrosoftOAuthConfig.clientID)
}
@Test func callbackReturnsCode() throws {
    let url = URL(string: "io.github.rkfwlgns.sideeye://oauth/microsoft?code=abc&state=s1")!
    #expect(try MicrosoftOAuth.authorizationCode(from: url, expectedState: "s1") == "abc")
}
@Test func callbackRejectsWrongState() {
    let url = URL(string: "io.github.rkfwlgns.sideeye://oauth/microsoft?code=abc&state=evil")!
    #expect(throws: MicrosoftAuthError.stateMismatch) { try MicrosoftOAuth.authorizationCode(from: url, expectedState: "s1") }
}
@Test func callbackAccessDeniedIsCancelled() {   // Review Focus 4
    let url = URL(string: "io.github.rkfwlgns.sideeye://oauth/microsoft?error=access_denied&state=s1")!
    #expect(throws: MicrosoftAuthError.cancelled) { try MicrosoftOAuth.authorizationCode(from: url, expectedState: "s1") }
}
@Test func callbackOtherErrorCarriesCode() {     // Review Focus 5
    let url = URL(string: "io.github.rkfwlgns.sideeye://oauth/microsoft?error=invalid_request&error_description=AADSTS50020%3A%20work&state=s1")!
    #expect(throws: MicrosoftAuthError.microsoftError(code: "invalid_request", description: "AADSTS50020: work")) {
        try MicrosoftOAuth.authorizationCode(from: url, expectedState: "s1") }
}
@Test func microsoftErrorMessageExplainsPersonalAccounts() {
    let text = MicrosoftAuthError.microsoftError(code: "invalid_request", description: "x").errorDescription ?? ""
    #expect(text.hasPrefix("SideEye works with personal Microsoft accounts like Outlook.com and Hotmail. Work and school accounts aren't supported yet."))
}
@Test func decodesTokensAndUsername() throws {
    // id_token payload {"preferred_username":"me@hotmail.com"}, unsigned test token
    let idToken = "e30." + Data(#"{"preferred_username":"me@hotmail.com"}"#.utf8).base64URLEncodedString() + "."
    let json = #"{"access_token":"A","refresh_token":"R","expires_in":3600,"id_token":"\#(idToken)"}"#
    let now = Date(timeIntervalSince1970: 1_000)
    let (tokens, user) = try MicrosoftOAuth.decodeTokens(Data(json.utf8), status: 200, previousRefreshToken: nil, now: now)
    #expect(tokens == MicrosoftTokens(accessToken: "A", refreshToken: "R", expiresAt: Date(timeIntervalSince1970: 4_600)))
    #expect(user == "me@hotmail.com")
}
@Test func keepsPreviousRefreshTokenWhenNoneReturned() throws {
    let (tokens, _) = try MicrosoftOAuth.decodeTokens(Data(#"{"access_token":"A2","expires_in":60}"#.utf8),
                                                      status: 200, previousRefreshToken: "R1", now: .now)
    #expect(tokens.refreshToken == "R1")
}
@Test func invalidGrantMeansSignInRequired() {
    #expect(throws: MicrosoftAuthError.signInRequired) {
        try MicrosoftOAuth.decodeTokens(Data(#"{"error":"invalid_grant"}"#.utf8), status: 400, previousRefreshToken: "R", now: .now) }
}
```

- [ ] **Step 2: Run them and confirm they fail.**
  Run: `cd Packages/SideEyeCore && swift test --filter "Microsoft OAuth"`
  Expected: build failure, `cannot find 'MicrosoftOAuth' in scope`.

- [ ] **Step 3: Implement both files.**
  - Generate the verifier from 32 `SecRandomCopyBytes` bytes, base64url-encoded without padding.
  - The challenge is base64url(SHA-256(verifier)), using CryptoKit.
  - Add `Data.base64URLEncodedString()` and a decoding counterpart as internal helpers in `MicrosoftOAuth.swift`.
  - In `decodeTokens`:
    - `status != 200` with `error == "invalid_grant"` → `.signInRequired`
    - any other non-200 → `.microsoftError(code:description:)`, using `error` and `error_description`
    - missing `access_token` → `.badResponse`
  - The username comes from the id_token payload's `preferred_username`. It's used only to fill in the address, never for trust decisions.
  - `errorDescription` copy:
    - `.microsoftError`: "SideEye works with personal Microsoft accounts like Outlook.com and Hotmail. Work and school accounts aren't supported yet. (Microsoft said: \(code))"
    - `.signInRequired`: "Your Microsoft sign-in expired. Sign in again to keep checking your mail."
    - `.stateMismatch` / `.badResponse`: "Microsoft sign-in didn't finish. Try again."
    - `.cancelled`: ""
  - Set `clientID` to `""` with a comment pointing to Task 0.

- [ ] **Step 4: Run the tests and confirm they pass.** Same command. Expected: all `Microsoft OAuth` tests pass.

- [ ] **Step 5: Commit.**
  `git add Packages/SideEyeCore && git commit -m "Add Microsoft OAuth core: PKCE, authorize URL, callback and token parsing"`

---

### Task 2: Credentials, token refresh, XOAUTH2 and a single retry

**Files:**
- Create: `Packages/SideEyeCore/Sources/SideEyeCore/Auth/IMAPCredential.swift`
- Create: `Packages/SideEyeCore/Sources/SideEyeCore/Auth/MicrosoftTokenProvider.swift`
- Test: `Packages/SideEyeCore/Tests/SideEyeCoreTests/MicrosoftTokenProviderTests.swift`

**Interfaces:**
- Consumes: `MicrosoftTokens`, `MicrosoftAuthError`, `MicrosoftOAuth.refreshRequestFields`, `MicrosoftOAuth.decodeTokens`, all from Task 1.
- Produces:
  ```swift
  public enum IMAPCredential: Sendable, Equatable {
      case password(String)
      case oauthAccessToken(String)
      /// base64("user=<email>\u{1}auth=Bearer <token>\u{1}\u{1}")
      public static func xoauth2(user: String, accessToken: String) -> String
  }
  public protocol IMAPCredentialProvider: Sendable {
      func credential(forceRefresh: Bool) async throws -> IMAPCredential
  }
  public struct PasswordCredentialProvider: IMAPCredentialProvider { public init(password: String) }
  public protocol MicrosoftTokenStore: Sendable {
      func load() -> MicrosoftTokens?
      func save(_ tokens: MicrosoftTokens) throws
  }
  public protocol FormPoster: Sendable {   // URLSession conforms via extension in this file
      func postForm(_ url: URL, fields: [String: String]) async throws -> (Data, Int)
  }
  public actor MicrosoftTokenProvider: IMAPCredentialProvider {
      public init(store: any MicrosoftTokenStore, poster: any FormPoster = URLSession.shared, now: @escaping @Sendable () -> Date = Date.init)
  }
  /// Runs `attempt`. If it throws IMAPError.oauthRejected, asks for a forced refresh and tries exactly once more.
  public func withOAuthRetry<T: Sendable>(_ provider: any IMAPCredentialProvider,
      _ attempt: (IMAPCredential) async throws -> T) async throws -> T
  ```
  Add `case oauthRejected` to `IMAPError` in `IMAPConnection.swift`, with the description "Microsoft didn't accept SideEye's sign-in."

- [ ] **Step 1: Write the failing tests.** Use a `FakeStore` (a `final class` guarded by a `Mutex` from Synchronization, so it can meet the synchronous `MicrosoftTokenStore` requirement, which records saves in `saved`) and a `FakePoster` (returns canned `(Data, Int)` and counts calls).

```swift
@Test func xoauth2StringIsExact() {
    #expect(IMAPCredential.xoauth2(user: "me@hotmail.com", accessToken: "tok")
            == Data("user=me@hotmail.com\u{1}auth=Bearer tok\u{1}\u{1}".utf8).base64EncodedString())
}
@Test func freshTokenIsReusedWithoutNetwork() async throws {
    let now = Date(timeIntervalSince1970: 1_000)
    let store = FakeStore(MicrosoftTokens(accessToken: "A", refreshToken: "R", expiresAt: now.addingTimeInterval(600)))
    let poster = FakePoster(json: "{}", status: 200)
    let provider = MicrosoftTokenProvider(store: store, poster: poster, now: { now })
    #expect(try await provider.credential(forceRefresh: false) == .oauthAccessToken("A"))
    #expect(await poster.calls == 0)
}
@Test func tokenNearExpiryIsRefreshedAndRotationSaved() async throws {   // Review Focus 1 & 2
    let now = Date(timeIntervalSince1970: 1_000)
    let store = FakeStore(MicrosoftTokens(accessToken: "A", refreshToken: "R1", expiresAt: now.addingTimeInterval(30)))
    let poster = FakePoster(json: #"{"access_token":"A2","refresh_token":"R2","expires_in":3600}"#, status: 200)
    let provider = MicrosoftTokenProvider(store: store, poster: poster, now: { now })
    #expect(try await provider.credential(forceRefresh: false) == .oauthAccessToken("A2"))
    #expect(store.saved.last?.refreshToken == "R2")
    #expect(await poster.lastFields?["grant_type"] == "refresh_token")
}
@Test func revokedRefreshTokenMeansSignInRequired() async {
    let store = FakeStore(MicrosoftTokens(accessToken: "A", refreshToken: "R", expiresAt: .distantPast))
    let provider = MicrosoftTokenProvider(store: store, poster: FakePoster(json: #"{"error":"invalid_grant"}"#, status: 400))
    await #expect(throws: MicrosoftAuthError.signInRequired) { try await provider.credential(forceRefresh: false) }
}
@Test func noStoredTokensMeansSignInRequired() async {
    let provider = MicrosoftTokenProvider(store: FakeStore(nil), poster: FakePoster(json: "{}", status: 200))
    await #expect(throws: MicrosoftAuthError.signInRequired) { try await provider.credential(forceRefresh: false) }
}
@Test func retriesExactlyOnceOnRejection() async throws {          // Review Focus 3
    let provider = CountingProvider()   // records forceRefresh values
    var attempts = 0
    await #expect(throws: IMAPError.oauthRejected) {
        try await withOAuthRetry(provider) { _ in attempts += 1; throw IMAPError.oauthRejected }
    }
    #expect(attempts == 2)
    #expect(await provider.requests == [false, true])
}
@Test func nonAuthErrorsAreNotRetried() async {
    let provider = CountingProvider()
    var attempts = 0
    await #expect(throws: IMAPError.timedOut) { try await withOAuthRetry(provider) { _ in attempts += 1; throw IMAPError.timedOut } }
    #expect(attempts == 1)
}
```

- [ ] **Step 2: Run them and confirm they fail.**
  Run: `swift test --filter MicrosoftTokenProvider`
  Expected: build failure on the missing types.

- [ ] **Step 3: Implement.**
  - `MicrosoftTokenProvider.credential(forceRefresh:)` returns the stored access token when `!forceRefresh` and it expires more than **60 seconds** after `now()`.
  - Otherwise it POSTs `refreshRequestFields` to `authority/token`, decodes with `previousRefreshToken`, saves, and returns the new token.
  - Concurrent callers share a single in-flight refresh. Keep an optional `Task` inside the actor.
  - `URLSession: FormPoster` sends `application/x-www-form-urlencoded`, with fields percent-encoded using `.urlQueryAllowed` minus `&+=`.

- [ ] **Step 4: Run the tests and confirm they pass.** Same command, then the full suite with `swift test`. Expected: everything passes.

- [ ] **Step 5: Commit.**
  `git commit -am "Add IMAP credentials, Microsoft token refresh, and one-shot OAuth retry"` (also `git add` the new files)

---

### Task 3: IMAP authenticates with either credential

**Files:**
- Modify: `Packages/SideEyeCore/Sources/SideEyeCore/Mail/IMAPMailService.swift` (`init`, `testConnection`, `loggedIn()` around lines 12–25 and 133–147)
- Modify: `Packages/SideEyeCore/Sources/SideEyeCore/Mail/IMAPConnection.swift` (`run`, around line 77)
- Modify: `Packages/SideEyeCore/Sources/SideEyeCore/Mail/MailService.swift` (`.outlook` display name)
- Test: `Packages/SideEyeCore/Tests/SideEyeCoreTests/IMAPTests.swift`

**Interfaces:**
- Consumes: `IMAPCredential`, `IMAPCredentialProvider`, `PasswordCredentialProvider`, `withOAuthRetry`, `IMAPError.oauthRejected` (Task 2).
- Produces:
  ```swift
  public init(account: MailAccount, credentials: any IMAPCredentialProvider)
  public init(account: MailAccount, password: String)            // kept; wraps PasswordCredentialProvider
  public static func testConnection(account: MailAccount, credentials: any IMAPCredentialProvider) async throws
  ```

- [ ] **Step 1: Write the failing tests.**

```swift
@Test func outlookPresetIsPersonalOnly() {
    #expect(MailProviderPreset.outlook.displayName == "Outlook.com / Hotmail")
    #expect(MailProviderPreset.outlook.id == "outlook")
    #expect(MailProviderPreset.outlook.auth == .oauth2)
}
@Test func authenticateCommandIsSingleLineSASLIR() {
    let cmd = IMAP.authenticateXOAUTH2Command(user: "me@hotmail.com", accessToken: "tok")
    #expect(cmd == "AUTHENTICATE XOAUTH2 " + IMAPCredential.xoauth2(user: "me@hotmail.com", accessToken: "tok"))
    #expect(!cmd.contains("\r") && !cmd.contains("\n"))
}
```

- [ ] **Step 2: Run them and confirm they fail.** Run: `swift test --filter "IMAP protocol"`. Expected: build failure, plus the display-name mismatch.

- [ ] **Step 3: Implement.**
  - Add `static func authenticateXOAUTH2Command(user:accessToken:) -> String` to the `IMAP` namespace.
  - In `IMAPConnection.run`, when a `.continuation` arrives, send an empty line (`"\r\n"`) and keep reading. On a failed XOAUTH2, the server sends a base64 JSON error as a continuation and waits. Without this, SideEye would hang until the timeout.
  - In `loggedIn()`, call `withOAuthRetry(credentials)`:
    - `.password` → the existing `LOGIN` path
    - `.oauthAccessToken` → the `AUTHENTICATE` command; a `NO` maps to `IMAPError.oauthRejected`
  - Rename `.outlook`'s `displayName` to `Outlook.com / Hotmail`.

- [ ] **Step 4: Run the tests and confirm they pass.** Run: `swift test`. Expected: the whole suite passes, including the existing IMAP and Gmail/Yahoo tests.

- [ ] **Step 5: Check the continuation handling by hand** once Task 0's client ID exists. Sign in with a Hotmail test account, then revoke SideEye at account.live.com → Privacy → Apps and services. On the next refresh, the app must show "Sign in again" within the command timeout and must not hang.

- [ ] **Step 6: Commit.** `git commit -am "IMAP: authenticate with app password or XOAUTH2, retry once on rejection"`

---

### Task 4: App plumbing: Keychain tokens, sign-in session, service creation

**Files:**
- Create: `App/Model/MicrosoftSignIn.swift`
- Create: `App/Model/KeychainMicrosoftTokenStore.swift`
- Modify: `App/Model/AccountStore.swift`
- Modify: `App/Model/AppModel.swift` (`makeService` around line 90, `report` around line 115)

**Interfaces:**
- Consumes: `MicrosoftOAuth`, `MicrosoftTokens`, `MicrosoftTokenStore`, `MicrosoftTokenProvider`, `MicrosoftAuthError` (Tasks 1–2) and `IMAPMailService.init(account:credentials:)` (Task 3).
- Produces:
  ```swift
  struct KeychainMicrosoftTokenStore: MicrosoftTokenStore { init(account: MailAccount) }   // JSON under AccountStore.tokenKeychainAccount
  extension AccountStore {
      static func tokenKeychainAccount(for account: MailAccount) -> String  // "mail.<uuid>.oauth"
      static func hasCredentials(for account: MailAccount) -> Bool          // password or tokens, by preset.auth
  }
  @MainActor enum MicrosoftSignIn {
      /// Opens Microsoft sign-in, exchanges the code, returns tokens and the signed-in address.
      static func run(loginHint: String?) async throws -> (tokens: MicrosoftTokens, username: String?)
  }
  // AppModel
  var needsMicrosoftSignIn: Bool { get }   // true after MicrosoftAuthError.signInRequired
  ```

- [ ] **Step 1: Implement `KeychainMicrosoftTokenStore` and the `AccountStore` additions.**
  - `remove(_:)` also deletes the token item.
  - `hasPassword` callers switch to `hasCredentials`.

- [ ] **Step 2: Implement `MicrosoftSignIn.run`.**
  - Use `ASWebAuthenticationSession(url: authorizeURL, callback: .customScheme(MicrosoftOAuth.callbackScheme))` with `prefersEphemeralWebBrowserSession = true`, and a presentation anchor from the key window.
  - `ASWebAuthenticationSessionError.canceledLogin` → `MicrosoftAuthError.cancelled`.
  - Parse the code with `authorizationCode(from:expectedState:)`, POST `tokenRequestFields` through `URLSession.shared.postForm`, then call `decodeTokens`.
  - Use a fresh random `state` (UUID string) and a fresh PKCE for every call.

- [ ] **Step 3: Update `AppModel.makeService`.**
  - `.appPassword` → unchanged.
  - `.oauth2` with stored tokens → `IMAPMailService(account:credentials: MicrosoftTokenProvider(store: KeychainMicrosoftTokenStore(account:)))`.
  - No tokens → `MockMailService()`.
  - In `report`, `MicrosoftAuthError.signInRequired` sets `needsMicrosoftSignIn = true`.
  - Add a banner above the inbox (in `RootView`): "Your Microsoft sign-in expired." with one button, **Sign in again**, that opens the Setup Assistant on the email step through its existing open action.

- [ ] **Step 4: Build.**
  Run: `xcodegen generate && xcodebuild -project SideEye.xcodeproj -scheme SideEye -configuration Debug -derivedDataPath build build`
  Expected: `** BUILD SUCCEEDED **`. Then run `swift test` in `Packages/SideEyeCore`; all tests should pass.

- [ ] **Step 5: Commit.** `git add App && git commit -m "App: Keychain Microsoft tokens, sign-in session, OAuth mail service"`

---

### Task 5: Setup Assistant: "Sign in with Microsoft"

**Files:**
- Modify: `App/Views/SetupAssistantView.swift` (`emailStep` around lines 107–160, `saveEmail()` around line 366, `loadExisting()`)
- Create: `App/Views/MicrosoftSignInCard.swift`
- Modify: `README.md`, `docs/ROADMAP.md`, `docs/THREAT_MODEL.md`, `App/Views/HowItWorksView.swift` (wherever it lists providers)

**Interfaces:**
- Consumes: `MicrosoftSignIn.run`, `KeychainMicrosoftTokenStore`, `IMAPMailService.testConnection(account:credentials:)`, `MicrosoftOAuthConfig.isConfigured`, `MicrosoftAuthError`.

- [ ] **Step 1: Make the Outlook option selectable** when `MicrosoftOAuthConfig.isConfigured`, and labeled `Outlook.com / Hotmail`. While the client ID is still empty, keep the existing "(coming soon)" disabled state.

- [ ] **Step 2: Build `MicrosoftSignInCard`** in the same `stickerCard` style as `AppPasswordInstructions`. Exact copy:
  - Title: "Sign in with your Microsoft account"
  - Body: "No app password needed. Microsoft asks you to approve SideEye, and you can remove it anytime. Works with Outlook.com, Hotmail, Live, and MSN. Work and school accounts aren't supported yet."
  - Button: "Sign in with Microsoft"
  - After success: status row "✓ Signed in", with the address from `username`, or what the user typed.

- [ ] **Step 3: Wire up `emailStep`.**
  - When `preset.auth == .oauth2`, show the card in place of the app-password instructions and field. The email-address field stays and is passed along as `loginHint`.
  - Pressing the button:
    1. Run `MicrosoftSignIn.run`.
    2. Build the `MailAccount` from `username ?? emailAddress`.
    3. Save the tokens through `KeychainMicrosoftTokenStore`.
    4. Run `testConnection` with a `MicrosoftTokenProvider`.
  - `.cancelled` → no error text. Any other error → `emailError = error.localizedDescription`.
  - **Continue** is enabled only after the sign-in and connection test succeed.
  - In `saveEmail()`, the `.oauth2` branch saves the account with `password: nil`; the tokens were already stored.

- [ ] **Step 4: Build.** Same `xcodebuild` command as Task 4. Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 5: Test by hand on the Mac**, with Task 0's client ID set:
  - [ ] A Hotmail or Outlook.com account signs in, the inbox loads, and the verdicts show.
  - [ ] Closing the Microsoft sheet → back on the email step, with no error.
  - [ ] Entering a work or school address → the personal-accounts message appears.
  - [ ] Quitting and relaunching → the inbox loads with no new sign-in.
  - [ ] Gmail and Yahoo setup still work exactly as before.

- [ ] **Step 6: Update the docs.**
  - `README.md`: add Outlook.com/Hotmail to "Get started" and remove it from "Not yet".
  - `docs/ROADMAP.md`: tick the Outlook item and change its text to "Outlook.com / Hotmail (personal Microsoft accounts) via OAuth".
  - `docs/THREAT_MODEL.md` T8: add "Microsoft OAuth tokens in Keychain; sign-in in the system browser sheet with PKCE, so SideEye never sees the Microsoft password".

- [ ] **Step 7: Commit and open the PR.**
  `git add -A && git commit -m "Setup Assistant: Sign in with Microsoft for Outlook.com and Hotmail"`, then push the branch and open a PR to `main`. CI must pass.
