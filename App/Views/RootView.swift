import SwiftUI
import SideEyeCore

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } content: {
            MessageListView()
                .navigationSplitViewColumnWidth(min: 320, ideal: 380)
        } detail: {
            if let item = model.selectedItem {
                MessageDetailView(item: item)
            } else {
                ContentUnavailableView {
                    Label("Pick an email", systemImage: "eye")
                } description: {
                    Text("SideEye will tell you if it's sus.")
                }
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

    private func row(_ folder: AppModel.Folder) -> some View {
        Label(folder.title, systemImage: folder.systemImage)
            .badge(model.count(for: folder))
            .tag(folder)
    }
}

struct MessageListView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        List(model.visibleItems, selection: $model.selection) { item in
            MessageRow(item: item, verdict: model.verdicts[item.id], scanning: model.deepScanInProgress.contains(item.id))
                .tag(item.id)
                .contextMenu { MessageActions(item: item) }
        }
        .overlay {
            if model.visibleItems.isEmpty && !model.isLoading {
                ContentUnavailableView("Nothing here", systemImage: model.folder.systemImage)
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
    let item: MailboxItem
    let verdict: Verdict?
    let scanning: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.isRead ? Color.clear : Color.accentColor)
                .frame(width: 8, height: 8)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.message.from?.displayName ?? item.message.from?.address ?? "Unknown sender")
                        .fontWeight(item.isRead ? .regular : .semibold)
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
