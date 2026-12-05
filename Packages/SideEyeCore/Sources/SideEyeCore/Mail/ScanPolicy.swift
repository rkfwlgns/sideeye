import Foundation

/// How much mail SideEye looks at, chosen to keep bandwidth, memory and AI spend low.
/// Every loaded message gets the free local rules; only recent mail gets the deep scan
/// (reputation lookups and AI), since old mail is far less likely to be acted on.
public enum ScanPolicy {
    /// The newest messages loaded from the inbox.
    public static let inboxLimit = 365
    /// Outlook.com is slower to serve large fetches, so it loads fewer.
    public static let outlookInboxLimit = 100

    /// How many of the newest inbox messages to load for this provider.
    public static func inboxLimit(for preset: MailProviderPreset?) -> Int {
        preset?.id == MailProviderPreset.outlook.id ? outlookInboxLimit : inboxLimit
    }
    /// Mail received within this window gets reputation and AI checks.
    public static let deepScanWindow: TimeInterval = 7 * 24 * 60 * 60

    /// Uses the server's receive time, which the sender can't backdate. Unknown times are scanned.
    public static func wantsDeepScan(_ item: MailboxItem, now: Date) -> Bool {
        guard let receivedAt = item.receivedAt else { return true }
        return now.timeIntervalSince(receivedAt) <= deepScanWindow
    }
}
