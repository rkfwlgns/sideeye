import Foundation

/// The SideEye app registration with Microsoft (personal accounts only).
public enum MicrosoftOAuthConfig {
    /// The Application (client) ID from the Entra app registration.
    /// Public by design (no secret). Empty until the app is registered
    /// (plan Task 0); while empty, the Outlook option stays disabled.
    public static let clientID: String = ""

    public static var isConfigured: Bool { !clientID.isEmpty }
}
