import Foundation
import Observation
import SideEyeCore

// The app's brain. Loads mail from the account (or the demo inbox), gives every message an
// instant verdict from the local rules, then upgrades it with reputation and AI checks in the
// background. Inbox actions update the screen first and undo themselves if the server refuses.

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
    /// Set when the setup assistant should open straight on the email step (to sign in again).
    var setupOpensOnEmail = false
    /// Set when a Microsoft mailbox stops working: the sign-in expired, or IMAP is turned off.
    /// The inbox shows a banner that says which, and what to do.
    private(set) var microsoftProblem: MicrosoftAccessProblem?
    /// True when Microsoft no longer accepts the saved sign-in.
    var needsMicrosoftSignIn: Bool { microsoftProblem == .signInExpired }

    /// Tries the mailbox again, after the user turned IMAP back on.
    func retryMicrosoftMailbox() {
        microsoftProblem = nil
        Task { await load() }
    }

    /// Opens the setup assistant on the email step so the user can sign in to Microsoft again.
    func signInAgain() {
        setupOpensOnEmail = true
        isShowingSetup = true
    }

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
        switchService()
    }

    /// Disconnect is total: secrets are erased and can't come back (see SideEyeCore/Auth/Disconnect.swift),
    /// the connection is closed, and any mail still loading for this account is dropped (see `load`).
    func removeAccount() throws {
        guard let account else { return }
        try AccountStore.remove(account)
        self.account = nil
        switchService()
    }

    /// Real mail for a saved account (a Microsoft account with no tokens asks to sign in again); the demo inbox otherwise.
    private var service: any MailService = AppModel.makeService(for: AccountStore.load())
    /// Bumped whenever the account changes, so work started for the old account can tell it's stale.
    private var serviceGeneration = 0
    private let mailbox = "INBOX"

    var isDemo: Bool { service is MockMailService }

    private static func makeService(for account: MailAccount?) -> any MailService {
        guard let account else { return MockMailService() }
        switch account.preset.auth {
        case .appPassword:
            guard let password = KeychainStore.get(AccountStore.passwordKeychainAccount(for: account)) else {
                return MockMailService()
            }
            return IMAPMailService(account: account, credentials: PasswordCredentialProvider(password: password))
        case .oauth2:
            // Even with no tokens, connect: the provider throws signInRequired and the
            // "Sign in again" banner appears, instead of silently showing the demo inbox.
            let store = KeychainMicrosoftTokenStore.guarded(for: account)
            return IMAPMailService(account: account, credentials: MicrosoftTokenProvider(store: store))
        }
    }

    /// Drops the old mailbox's state and loads the new one.
    private func switchService() {
        if let old = service as? IMAPMailService { Task { await old.disconnect() } }
        service = Self.makeService(for: account)
        serviceGeneration += 1
        microsoftProblem = nil
        items = []
        verdicts = [:]
        locations = [:]
        selection = nil
        Task { await load() }
    }

    /// Checks for new mail every few minutes while connected to a real account.
    func autoRefresh() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(300))
            // While a Microsoft mailbox is refusing SideEye, polling would only repeat the same refused login.
            if !isDemo, !isLoading, microsoftProblem == nil { await load() }
        }
    }

    private func report(_ error: any Error) {
        // A refused Microsoft mailbox gets a banner that says why, instead of an alert.
        if let problem = MicrosoftAccessProblem(error) {
            microsoftProblem = problem
            return
        }
        errorMessage = error.localizedDescription
    }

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
        // If the account is disconnected or switched while this runs, its results are dropped:
        // no old mail reappears, and no more of it goes to the AI or reputation services.
        let generation = serviceGeneration
        do {
            let fetched = try await service.fetchRecent(mailbox: mailbox, limit: ScanPolicy.inboxLimit(for: account?.preset))
            guard generation == serviceGeneration else { return }
            // Keep messages moved out of the inbox this session, so Archive/Quarantine/Trash still show them.
            let fetchedIDs = Set(fetched.map(\.id))
            let moved = items.filter { (locations[$0.id] ?? .inbox) != .inbox && !fetchedIDs.contains($0.id) }
            for item in fetched where locations[item.id] != nil && locations[item.id] != .inbox {
                locations[item.id] = .inbox
            }
            items = fetched + moved
            errorMessage = nil
            microsoftProblem = nil
        } catch {
            guard generation == serviceGeneration else { return }
            report(error)
            return
        }

        // Instant local verdicts first, so every row gets a badge immediately. Already-analyzed mail keeps its verdict.
        let analyzer = ProviderFactory.makeAnalyzer(account: account)
        let new = items.filter { verdicts[$0.id] == nil }
        for item in new {
            verdicts[item.id] = analyzer.quickVerdict(for: item.message)
        }

        // Then reputation + LLM, which may hit the network and cost money: only for the past week's mail.
        // Older mail keeps its local verdict and can still be rescanned by hand.
        guard analyzer.llm != nil || !analyzer.reputation.isEmpty else { return }
        let now = Date.now
        for item in new where ScanPolicy.wantsDeepScan(item, now: now) {
            guard generation == serviceGeneration else { return }
            deepScanInProgress.insert(item.id)
            let verdict = await analyzer.analyze(item.message)
            guard generation == serviceGeneration else { deepScanInProgress.remove(item.id); return }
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
        Task {
            do { try await service.setRead(read, uid: item.uid, mailbox: mailbox) } catch { report(error) }
        }
    }

    func toggleFlag(_ item: MailboxItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isFlagged.toggle()
        let flagged = items[index].isFlagged
        Task {
            do { try await service.setFlagged(flagged, uid: item.uid, mailbox: mailbox) } catch { report(error) }
        }
    }

    func move(_ item: MailboxItem, to location: Location) {
        let from = mailboxName(for: locations[item.id] ?? .inbox)
        let to = mailboxName(for: location)
        guard from != to else { return }
        // A message gets a new server ID when it changes folders, so v0.1 can only move mail out of the inbox.
        if !isDemo, (locations[item.id] ?? .inbox) != .inbox {
            errorMessage = "For now, SideEye can only move mail out of the inbox. Use your mail provider's website to move this one back."
            return
        }
        let previous = locations[item.id]
        locations[item.id] = location
        if selection == item.id { selection = nil }
        Task {
            do {
                try await service.move(uid: item.uid, from: from, to: to)
            } catch {
                locations[item.id] = previous
                report(error)
            }
        }
    }

    /// The server folder for each location, using the provider's own names (e.g. Gmail's "[Gmail]/Trash").
    func mailboxName(for location: Location) -> String {
        switch location {
        case .inbox: "INBOX"
        case .quarantine: "SideEye Quarantine"
        case .archive: account?.preset.archiveMailbox ?? "Archive"
        case .trash: account?.preset.trashMailbox ?? "Trash"
        }
    }
}
