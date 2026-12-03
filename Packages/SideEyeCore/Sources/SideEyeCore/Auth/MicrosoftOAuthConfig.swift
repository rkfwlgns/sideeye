import Foundation

/// The SideEye app registration with Microsoft (personal accounts only).
public enum MicrosoftOAuthConfig {
    /// The Application (client) ID from the Entra app registration.
    /// Public by design (no secret). Audience: personal Microsoft accounts only.
    /// Clearing it disables the Outlook option.
    public static let clientID: String = "7d331574-646f-4abb-a42a-43f05e6da6c0"

    public static var isConfigured: Bool { !clientID.isEmpty }
}
