import AppKit
import SwiftUI
import SideEyeCore

struct MessageDetailView: View {
    @Environment(AppModel.self) private var model
    let item: MailboxItem

    enum BodyMode: String, CaseIterable, Identifiable {
        case text = "Plain text"
        case html = "Formatted (safe)"
        var id: String { rawValue }
    }

    @State private var bodyMode: BodyMode = .text
    @State private var pendingLink: URL?

    private var message: EmailMessage { item.message }
    private var verdict: Verdict? { model.verdicts[item.id] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                SusMeterCard(
                    verdict: verdict,
                    scanning: model.deepScanInProgress.contains(item.id),
                    aiConfigured: ProviderFactory.makeLLM() != nil,
                    onRescan: { Task { await model.rescan(item) } })

                findings
                links
                attachments

                Divider()

                Picker("View", selection: $bodyMode) {
                    ForEach(BodyMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(message.htmlBody == nil)
                .frame(maxWidth: 300)

                if bodyMode == .html, let html = message.htmlBody {
                    SafeHTMLView(html: html) { url in pendingLink = url }
                        .frame(minHeight: 420)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Label("Images, scripts, and remote content are blocked.", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(message.readableBody)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .toolbar { toolbar }
        .confirmationDialog(
            "Open this link?",
            isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }),
            presenting: pendingLink
        ) { url in
            Button("Open \(url.host ?? "link") in browser", role: (verdict?.level ?? .notSus) == .notSus ? nil : .destructive) {
                NSWorkspace.shared.open(url)
            }
            Button("Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
            Button("Cancel", role: .cancel) {}
        } message: { url in
            Text("This link really goes to:\n\(url.absoluteString)\n\n\((verdict?.level ?? .notSus) == .notSus ? "" : "SideEye thinks this email is \(verdict?.level.label.lowercased() ?? "sus"). Opening links from it is risky.")")
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message.subject.isEmpty ? "(no subject)" : message.subject)
                .font(.title2.weight(.semibold))
                .textSelection(.enabled)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 3) {
                GridRow {
                    Text("From").foregroundStyle(.secondary)
                    Text(message.from?.formatted ?? "Unknown").textSelection(.enabled)
                }
                if let replyTo = message.replyTo.first {
                    GridRow {
                        Text("Reply-To").foregroundStyle(.secondary)
                        Text(replyTo.address).textSelection(.enabled)
                    }
                }
                if !message.to.isEmpty {
                    GridRow {
                        Text("To").foregroundStyle(.secondary)
                        Text(message.to.map(\.address).joined(separator: ", "))
                    }
                }
                if let date = message.date {
                    GridRow {
                        Text("Date").foregroundStyle(.secondary)
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private var findings: some View {
        let shown = (verdict?.findings ?? []).filter { $0.severity > .info || $0.source == .llm }
        if !shown.isEmpty {
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(shown) { FindingRow(finding: $0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label(verdict?.level == .notSus ? "Worth knowing" : "Why it's sus", systemImage: "eye.trianglebadge.exclamationmark")
            }
        }
    }

    @ViewBuilder
    private var links: some View {
        if !message.links.isEmpty {
            DisclosureGroup("Links (\(message.links.count)) — where they really go") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(message.links, id: \.self) { link in
                        HStack(alignment: .firstTextBaseline) {
                            Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                            VStack(alignment: .leading) {
                                if let text = link.displayText { Text("Shows: \(text)").foregroundStyle(.secondary) }
                                Button(link.url.absoluteString) { pendingLink = link.url }
                                    .buttonStyle(.link)
                                    .lineLimit(2)
                            }
                        }
                        .font(.callout)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var attachments: some View {
        if !message.attachments.isEmpty {
            GroupBox("Attachments") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(message.attachments, id: \.self) { attachment in
                        HStack {
                            Image(systemName: "paperclip")
                            Text(attachment.filename)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.size), countStyle: .file))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    Text("SideEye never opens attachments automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { model.move(item, to: .archive) } label: { Label("Archive", systemImage: "archivebox") }
            Button { model.toggleFlag(item) } label: { Label("Flag", systemImage: item.isFlagged ? "flag.fill" : "flag") }
            Button { model.move(item, to: .quarantine) } label: { Label("Quarantine", systemImage: "lock.shield") }
                .help("Move to the SideEye Quarantine folder")
            Button(role: .destructive) { model.move(item, to: .trash) } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
