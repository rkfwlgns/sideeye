import SwiftUI
import SideEyeCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.personality) private var personality

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } content: {
            MessageListView()
                .navigationSplitViewColumnWidth(min: 320, ideal: 380)
                .safeAreaInset(edge: .top) {
                    if let problem = model.microsoftProblem { MicrosoftAccessBanner(problem: problem) }
                }
        } detail: {
            if let item = model.selectedItem {
                MessageDetailView(item: item)
                    .id(item.id) // Fresh view state per email, so each one opens in the Formatted view.
            } else {
                VStack(spacing: 14) {
                    SideEyeMascot(level: .notSus, behavior: .watching, animated: personality.isFun)
                        .frame(width: 100)
                    Text(personality.noSelectionTitle)
                        .font(.title2.bold())
                    Text(personality.noSelectionMessage)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .searchable(text: $model.searchText, placement: .sidebar, prompt: "Search mail")
        .sheet(isPresented: $model.isShowingSetup) {
            SetupAssistantView()
        }
        .onAppear { model.showSetupIfFirstLaunch() }
        .alert("Something went wrong", isPresented: .constant(model.errorMessage != nil)) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.personality) private var personality

    /// The worst verdict in the inbox, so the sidebar mascot reacts to what's waiting.
    private var inboxMood: SusLevel {
        if model.count(for: .totallySus) > 0 { return .totallySus }
        if model.count(for: .kindaSus) > 0 { return .kindaSus }
        return .notSus
    }

    var body: some View {
        let folderSelection = Binding<AppModel.Folder?>(
            get: { model.folder },
            set: { if let folder = $0 { model.folder = folder } })

        List(selection: folderSelection) {
            Section("Mail") {
                row(.inbox)
                row(.flagged)
                row(.archive)
                row(.trash)
            }
            Section("SideEye") {
                row(.totallySus)
                row(.kindaSus)
                row(.quarantine)
            }
        }
        .safeAreaInset(edge: .top) {
            HStack(spacing: 10) {
                SideEyeMascot(level: inboxMood, animated: personality.isFun)
                    .frame(width: 48)
                VStack(alignment: .leading, spacing: 0) {
                    Text("SideEye")
                        .font(.system(.title3, design: .rounded, weight: .heavy))
                    Text(sidebarStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .help(sidebarStatus)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if let account = model.account {
                    Label(account.emailAddress, systemImage: "envelope")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if model.isDemo {
                    Label("Demo inbox", systemImage: "theatermasks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button {
                    model.isShowingSetup = true
                } label: {
                    Label("Set Up SideEye", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(model.account == nil ? .accentColor : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private var sidebarStatus: String {
        let total = model.count(for: .totallySus)
        let kinda = model.count(for: .kindaSus)
        switch (personality.isFun, total, kinda) {
        case (true, 0, 0): return "All clear. For now."
        case (true, 0, _): return "\(kinda) giving us pause"
        case (true, _, _): return "\(total) we don't trust"
        case (false, 0, 0): return "Nothing suspicious"
        case (false, 0, _): return "\(kinda) kinda sus"
        case (false, _, _): return "\(total) totally sus"
        }
    }

    @ViewBuilder
    private func row(_ folder: AppModel.Folder) -> some View {
        let count = model.count(for: folder)
        if personality.isFun {
            HStack {
                Label(folder.title, systemImage: folder.systemImage)
                    .font(.system(.body, design: .rounded, weight: .medium))
                Spacer()
                if count > 0 { CountPill(count: count, tint: tint(for: folder)) }
            }
            .tag(folder)
        } else {
            Label(folder.title, systemImage: folder.systemImage)
                .badge(count)
                .tag(folder)
        }
    }

    private func tint(for folder: AppModel.Folder) -> Color {
        switch folder {
        case .totallySus: SusLevel.totallySus.color
        case .kindaSus: SusLevel.kindaSus.color
        case .quarantine: .purple
        default: .gray
        }
    }
}

struct MessageListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.personality) private var personality

    var body: some View {
        @Bindable var model = model

        List(model.visibleItems, selection: $model.selection) { item in
            MessageRow(item: item, verdict: model.verdicts[item.id], scanning: model.deepScanInProgress.contains(item.id))
                .tag(item.id)
                .contextMenu { MessageActions(item: item) }
        }
        .scrollContentBackground(personality.isFun ? .hidden : .automatic)
        .background(personality.isFun ? Theme.warmBackground : .clear)
        .overlay {
            if model.visibleItems.isEmpty && !model.isLoading {
                ContentUnavailableView {
                    Label(personality.emptyFolderTitle(model.folder), systemImage: model.folder.systemImage)
                } description: {
                    if let message = personality.emptyFolderMessage(model.folder) { Text(message) }
                }
            }
        }
        .navigationTitle(model.folder.title)
        .toolbar {
            ToolbarItem {
                Button { Task { await model.load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(model.isLoading)
            }
        }
        .onChange(of: model.selection) { _, newValue in
            if let id = newValue, let item = model.items.first(where: { $0.id == id }) {
                model.markRead(item)
            }
        }
    }
}

struct MessageRow: View {
    @Environment(\.personality) private var personality
    let item: MailboxItem
    let verdict: Verdict?
    let scanning: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.isRead ? Color.clear : Color.accentColor)
                .overlay(Circle().strokeBorder(personality.isFun && !item.isRead ? Theme.ink : .clear, lineWidth: 1.5))
                .frame(width: personality.isFun ? 10 : 8, height: personality.isFun ? 10 : 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.message.from?.displayName ?? item.message.from?.address ?? "Unknown sender")
                        .font(Theme.titleFont(.body, fun: personality.isFun, weight: item.isRead ? .medium : .bold))
                        .lineLimit(1)
                    Spacer()
                    if item.isFlagged { Image(systemName: "flag.fill").foregroundStyle(.orange).font(.caption) }
                    if let date = item.message.date {
                        Text(date, format: .relative(presentation: .named))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.message.subject.isEmpty ? "(no subject)" : item.message.subject)
                    .lineLimit(1)
                Text(item.message.readableBody.replacingOccurrences(of: "\n", with: " "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let verdict { SusBadge(level: verdict.level) }
                    if scanning { ProgressView().controlSize(.mini) }
                }
            }
        }
        .padding(.vertical, 4)
        .overlay(alignment: .leading) {
            if let level = verdict?.level, level != .notSus {
                Capsule()
                    .fill(level.color.gradient)
                    .frame(width: 3)
                    .padding(.vertical, 6)
                    .offset(x: -8)
            }
        }
    }
}

struct MessageActions: View {
    @Environment(AppModel.self) private var model
    let item: MailboxItem

    var body: some View {
        Button(item.isRead ? "Mark as Unread" : "Mark as Read") { model.markRead(item, !item.isRead) }
        Button(item.isFlagged ? "Unflag" : "Flag") { model.toggleFlag(item) }
        Divider()
        Button("Archive") { model.move(item, to: .archive) }
        Button("Quarantine") { model.move(item, to: .quarantine) }
        Button("Move to Inbox") { model.move(item, to: .inbox) }
        Divider()
        Button("Delete", role: .destructive) { model.move(item, to: .trash) }
    }
}

/// Shown above the inbox when a Microsoft mailbox stops working. Says which problem it is
/// and offers the one action that fixes it.
struct MicrosoftAccessBanner: View {
    let problem: MicrosoftAccessProblem
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: problem == .signInExpired ? "person.badge.key" : "envelope.badge.shield.half.filled")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                switch problem {
                case .signInExpired:
                    Text("Your Microsoft sign-in expired.")
                        .font(.callout.weight(.medium))
                case .imapTurnedOff:
                    Text("Outlook.com isn't letting SideEye read your mail.")
                        .font(.callout.weight(.medium))
                    Text("Turn on IMAP in Outlook.com: Settings → Mail → Forwarding and IMAP → \"Let devices and apps use IMAP\".")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            switch problem {
            case .signInExpired:
                Button("Sign in again") { model.signInAgain() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            case .imapTurnedOff:
                Button("Try again") { model.retryMicrosoftMailbox() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }
}
