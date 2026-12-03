import SwiftUI

/// Shown in the Setup Assistant in place of the app-password steps when the provider is Outlook.com / Hotmail.
struct MicrosoftSignInCard: View {
    /// The signed-in address once sign-in and the connection test have both worked.
    let signedInAddress: String?
    let isBusy: Bool
    let signIn: () -> Void

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label("Sign in with your Microsoft account", systemImage: "person.badge.key.fill")
                    .font(.headline)
                Text("No app password needed. Microsoft asks you to approve SideEye, and you can remove it anytime. Works with Outlook.com, Hotmail, Live, and MSN. Work and school accounts aren't supported yet.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Sign in with Microsoft", action: signIn)
                        .buttonStyle(.borderedProminent)
                        .disabled(isBusy)
                    if let signedInAddress {
                        Text("✓ Signed in as \(signedInAddress)")
                            .foregroundStyle(.green)
                    }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        }
    }
}
