import AppKit
import AuthenticationServices
import Foundation
import SideEyeCore

/// "Sign in with Microsoft": Apple's secure sign-in sheet, authorization code + PKCE.
/// SideEye never sees the Microsoft password; it only receives tokens, which go straight to the Keychain.
@MainActor
enum MicrosoftSignIn {

    /// Opens Microsoft sign-in, exchanges the code, returns tokens and the signed-in address.
    static func run(loginHint: String?) async throws -> (tokens: MicrosoftTokens, username: String?) {
        let pkce = MicrosoftOAuth.PKCE.make()
        let state = UUID().uuidString
        let url = MicrosoftOAuth.authorizeURL(pkce: pkce, state: state, loginHint: loginHint)

        let callback = try await SignInSheet().present(url)
        let code = try MicrosoftOAuth.authorizationCode(from: callback, expectedState: state)
        let (data, status) = try await URLSession.shared.postForm(
            MicrosoftOAuth.tokenURL,
            fields: MicrosoftOAuth.tokenRequestFields(code: code, verifier: pkce.verifier))
        return try MicrosoftOAuth.decodeTokens(data, status: status, previousRefreshToken: nil, now: .now)
    }
}

/// Runs one ASWebAuthenticationSession and stays alive until it finishes.
@MainActor
private final class SignInSheet: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func present(_ url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, any Error>) in
            let session = ASWebAuthenticationSession(
                url: url,
                callback: .customScheme(MicrosoftOAuth.callbackScheme)
            ) { @Sendable callbackURL, error in
                // Called on a background queue. @Sendable keeps this closure from inheriting the
                // main-actor isolation of `present`, which Swift 6 enforces with a crash.
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: MicrosoftAuthError.cancelled)
                } else {
                    continuation.resume(throwing: error ?? MicrosoftAuthError.badResponse)
                }
            }
            session.presentationContextProvider = self
            // Don't reuse cookies from other sign-ins: every connection starts from a clean slate.
            session.prefersEphemeralWebBrowserSession = true
            self.session = session
            if !session.start() {
                continuation.resume(throwing: MicrosoftAuthError.badResponse)
            }
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}
