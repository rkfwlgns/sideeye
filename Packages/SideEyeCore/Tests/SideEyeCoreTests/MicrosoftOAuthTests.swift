import Foundation
import Testing
@testable import SideEyeCore

@Suite("Microsoft OAuth")
struct MicrosoftOAuthTests {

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
        let pkce = MicrosoftOAuth.PKCE(verifier: "v", challenge: "c")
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
            try MicrosoftOAuth.authorizationCode(from: url, expectedState: "s1")
        }
    }

    @Test func microsoftErrorMessageExplainsPersonalAccounts() {
        let text = MicrosoftAuthError.microsoftError(code: "invalid_request", description: "AADSTS50020: does not exist in tenant").errorDescription ?? ""
        #expect(text.hasPrefix("SideEye works with personal Microsoft accounts like Outlook.com and Hotmail. Work and school accounts aren't supported yet."))
    }

    @Test(arguments: [
        ("invalid_request", "AADSTS50020: User account does not exist in tenant", MicrosoftAuthError.Reason.notPersonalAccount),
        ("temporarily_unavailable", "busy", .microsoftBusy),
        ("server_error", "", .microsoftBusy),
        ("invalid_request", "AADSTS50011: The redirect URI does not match", .sideEyeSetup),
        ("unauthorized_client", "AADSTS700016: Application not found", .sideEyeSetup),
        ("invalid_client", "", .sideEyeSetup),
        ("invalid_scope", "", .sideEyeSetup),
        ("invalid_request", "AADSTS90002: tenant not found", .other),   // a plain protocol error is not "wrong account type"
        ("interaction_required", "", .other),
    ])
    func microsoftErrorsAreSortedByWhatTheUserCanDo(code: String, description: String, expected: MicrosoftAuthError.Reason) {
        #expect(MicrosoftAuthError.reason(code: code, description: description) == expected)
    }

    @Test func transientMicrosoftErrorSaysTryLater() {
        let text = MicrosoftAuthError.microsoftError(code: "temporarily_unavailable", description: "busy").errorDescription ?? ""
        #expect(text.hasPrefix("Microsoft is having trouble right now. Try again in a few minutes."))
        #expect(!text.contains("Work and school"))
    }

    @Test func setupProblemAsksForABugReport() {
        let text = MicrosoftAuthError.microsoftError(code: "invalid_request", description: "AADSTS50011: reply URL mismatch").errorDescription ?? ""
        #expect(text.contains("not your account"))
        #expect(text.contains("github.com/rkfwlgns/sideeye/issues"))
    }

    @Test func workAccountErrorCodeInDescriptionExplainsPersonalAccounts() {
        let text = MicrosoftAuthError.microsoftError(code: "invalid_grant", description: "AADSTS50020: User account from identity provider does not exist in tenant").errorDescription ?? ""
        #expect(text.contains("Work and school accounts aren't supported yet."))
    }

    @Test func setupMessageExplainsIMAPTurnedOff() {
        #expect(MicrosoftOAuth.setupErrorMessage(for: IMAPError.oauthRejected, address: "me@hotmail.co.uk")
                == "Microsoft signed you in, but your mailbox didn't let SideEye in. In Outlook.com, open Settings → Mail → Forwarding and IMAP, turn on \"Let devices and apps use IMAP\", then sign in again.")
        #expect(MicrosoftOAuth.setupErrorMessage(for: MicrosoftAuthError.cancelled, address: "me@hotmail.com") == nil)
        #expect(MicrosoftOAuth.setupErrorMessage(for: IMAPError.timedOut, address: "me@hotmail.com") == IMAPError.timedOut.localizedDescription)
    }

    @Test func setupMessageExplainsNonMicrosoftAddressHasNoMailbox() {
        #expect(MicrosoftOAuth.setupErrorMessage(for: IMAPError.oauthRejected, address: "me@gmail.com")
                == "me@gmail.com is a Microsoft account, but it has no Outlook.com mailbox for SideEye to open. Sign in with your Outlook.com or Hotmail address instead.")
    }

    @Test func recognizesMicrosoftMailDomains() {
        for address in ["a@outlook.com", "a@hotmail.com", "a@hotmail.co.uk", "a@live.com", "a@live.com.au", "a@msn.com", "A@Outlook.FR"] {
            #expect(MicrosoftOAuth.isMicrosoftMailAddress(address), "\(address)")
        }
        for address in ["a@gmail.com", "a@scarletmail.rutgers.edu", "a@notoutlook.com", "a@outlook.com.evil.example", "nope"] {
            #expect(!MicrosoftOAuth.isMicrosoftMailAddress(address), "\(address)")
        }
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
            try MicrosoftOAuth.decodeTokens(Data(#"{"error":"invalid_grant"}"#.utf8), status: 400, previousRefreshToken: "R", now: .now)
        }
    }
}

@Suite("Microsoft access problems")
struct MicrosoftAccessProblemTests {
    @Test func expiredSignInAsksToSignInAgain() {
        #expect(MicrosoftAccessProblem(MicrosoftAuthError.signInRequired) == .signInExpired)
    }

    @Test func mailboxRefusingAFreshTokenMeansIMAPIsOff() {
        #expect(MicrosoftAccessProblem(IMAPError.oauthRejected) == .imapTurnedOff)
    }

    @Test func otherErrorsAreNotAccessProblems() {
        #expect(MicrosoftAccessProblem(IMAPError.timedOut) == nil)
        #expect(MicrosoftAccessProblem(MicrosoftAuthError.badResponse) == nil)
    }
}
