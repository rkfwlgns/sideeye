import Foundation
import Observation
import SideEyeCore

@Observable
@MainActor
final class AppModel {

    enum Folder: String, CaseIterable, Identifiable, Hashable {
        case inbox, totallySus, kindaSus, flagged, quarantine, archive, trash

        var id: String { rawValue }

        var title: String {
            switch self {
            case .inbox: "Inbox"
            case .totallySus: "Totally sus"
            case .kindaSus: "Kinda sus"
            case .flagged: "Flagged"
            case .quarantine: "Quarantine"
            case .archive: "Archive"
            case .trash: "Trash"
            }
        }

        var systemImage: String {
            switch self {
            case .inbox: "tray"
            case .totallySus: "exclamationmark.octagon"
            case .kindaSus: "eye.trianglebadge.exclamationmark"
            case .flagged: "flag"
            case .quarantine: "lock.shield"
            case .archive: "archivebox"
            case .trash: "trash"
            }
        }
    }

    /// Where a message currently lives. Mirrors the IMAP mailbox it will be moved to.
    enum Location: Hashable { case inbox, quarantine, archive, trash }

    var items: [MailboxItem] = []
    var verdicts: [String: Verdict] = [:]
    var deepScanInProgress: Set<String> = []
    var locations: [String: Location] = [:]
    var folder: Folder = .inbox
    var selection: MailboxItem.ID?
    var searchText = ""
    var isLoading = false
    var errorMessage: String?
    var feedStatus: String?

    /// The user's mail account, set up through the setup assistant. Mail still comes from the
    /// demo inbox until the IMAP service exists.
    private(set) var account: MailAccount? = AccountStore.load()
    var isShowingSetup = false

    private static let setupSeenKey = "setup.hasBeenShown"

    /// Opens the setup assistant on first launch only.
    func showSetupIfFirstLaunch() {
        guard account == nil, !UserDefaults.standard.bool(forKey: Self.setupSeenKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.setupSeenKey)
        isShowingSetup = true
    }

    func saveAccount(_ account: MailAccount, password: String?) throws {
        try AccountStore.save(account, password: password)
        self.account = account
    }

    func removeAccount() throws {
        guard let account else { return }
        try AccountStore.remove(account)
        self.account = nil
    }

    /// v0.1 ships with a demo inbox. The IMAP service replaces this once accounts are wired up.
    private let service: any MailService = MockMailService()
    private let mailbox = "INBOX"

    var isDemo: Bool { service is MockMailService }

    // MARK: - Derived state

    var visibleItems: [MailboxItem] { messages(in: folder, matching: searchText) }

    func messages(in folder: Folder, matching search: String = "") -> [MailboxItem] {
        let filtered = items.filter { item in
            let location = locations[item.id] ?? .inbox
            switch folder {
            case .inbox: return location == .inbox
            case .totallySus: return location == .inbox && verdicts[item.id]?.level == .totallySus
            case .kindaSus: return location == .inbox && verdicts[item.id]?.level == .kindaSus
            case .flagged: return item.isFlagged && location != .trash
            case .quarantine: return location == .quarantine
            case .archive: return location == .archive
            case .trash: return location == .trash
            }
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return filtered }
        return filtered.filter { item in
            let m = item.message
            return m.subject.localizedCaseInsensitiveContains(query)
                || (m.from?.formatted.localizedCaseInsensitiveContains(query) ?? false)
                || m.readableBody.localizedCaseInsensitiveContains(query)
        }
    }

    var selectedItem: MailboxItem? {
        guard let selection else { return nil }
        return items.first { $0.id == selection }
    }

    func count(for folder: Folder) -> Int { messages(in: folder).count }

    // MARK: - Loading and analysis

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await service.fetchRecent(mailbox: mailbox, limit: 200)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        // Instant local verdicts first, so every row gets a badge immediately.
        let analyzer = ProviderFactory.makeAnalyzer(account: account)
        for item in items {
            verdicts[item.id] = analyzer.quickVerdict(for: item.message)
        }

        // Then reputation + LLM, which may hit the network.
        guard analyzer.llm != nil || !analyzer.reputation.isEmpty else { return }
        for item in items {
            deepScanInProgress.insert(item.id)
            let verdict = await analyzer.analyze(item.message)
            verdicts[item.id] = verdict
            deepScanInProgress.remove(item.id)
        }
    }

    func rescan(_ item: MailboxItem) async {
        let analyzer = ProviderFactory.makeAnalyzer(account: account)
        deepScanInProgress.insert(item.id)
        verdicts[item.id] = await analyzer.analyze(item.message)
        deepScanInProgress.remove(item.id)
    }

    func refreshThreatFeeds() async {
        feedStatus = "Updating…"
        let results = await FeedUpdater.update(into: ProviderFactory.feedsDirectory)
        let ok = results.values.filter { if case .success = $0 { true } else { false } }.count
        feedStatus = "\(ok) of \(results.count) feeds updated \(Date.now.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: - Inbox actions (always user-initiated)

    func markRead(_ item: MailboxItem, _ read: Bool = true) {
        guard let index = items.firstIndex(where: { $0.id == item.id }), items[index].isRead != read else { return }
        items[index].isRead = read
        Task { try? await service.setRead(read, uid: item.uid, mailbox: mailbox) }
    }

    func toggleFlag(_ item: MailboxItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isFlagged.toggle()
        let flagged = items[index].isFlagged
        Task { try? await service.setFlagged(flagged, uid: item.uid, mailbox: mailbox) }
    }

    func move(_ item: MailboxItem, to location: Location) {
        locations[item.id] = location
        if selection == item.id { selection = nil }
        Task { try? await service.move(uid: item.uid, from: mailbox, to: Self.mailboxName(for: location)) }
    }

    static func mailboxName(for location: Location) -> String {
        switch location {
        case .inbox: "INBOX"
        case .quarantine: "SideEye Quarantine"
        case .archive: "Archive"
        case .trash: "Trash"
        }
    }
}
