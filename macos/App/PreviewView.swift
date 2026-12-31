import ServiceManagement
import SwiftUI

private extension WindowPage {
    var title: LocalizedStringKey {
        switch self {
        case .sync: "Sync"
        case .bookmarks: "Bookmarks"
        case .history: "History"
        case .backups: "Backups"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .sync: "arrow.triangle.2.circlepath"
        case .bookmarks: "book"
        case .history: "clock"
        case .backups: "archivebox"
        case .settings: "gearshape"
        }
    }
}

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    @Binding var appearance: AppAppearance
    @State private var page = WindowPage.sync
    // Kept here so the comparison settings survive switching to another page and back.
    @State private var differencesOnly = false
    @State private var base = BrowserSource.safari

    var body: some View {
        if #available(macOS 26.0, *) {
            navigation
                .containerBackground(.clear, for: .window)
                // A second blur softens edges behind the window. A thicker material alone mostly dims them.
                .background(.thickMaterial)
                .background(.ultraThinMaterial)
        } else {
            navigation
        }
    }

    private var navigation: some View {
        NavigationSplitView {
            List(WindowPage.allCases, id: \.self, selection: $page) { page in
                Label(page.title, systemImage: page.icon)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
        } detail: {
            VStack(spacing: 0) {
                ActionErrorBar(model: model)
                switch page {
                case .sync: SyncPage(model: model)
                case .bookmarks: BookmarksPage(model: model, differencesOnly: $differencesOnly, base: $base)
                case .history: HistoryPage(model: model)
                case .backups: BackupsPage(model: model)
                case .settings: SettingsPage(model: model, appearance: $appearance)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle(page.title)
        }
        .onReceive(model.pageRequests) { page = $0 }
        .sheet(item: $model.sheet) { SyncSheetView(model: model, sheet: $0) }
        // Every page but Bookmarks shows the saved plans or scope, so reload them whenever one of those opens.
        .task(id: page) {
            guard page != .bookmarks else { return }
            await model.restoreApplyState()
        }
    }
}

private struct ActionErrorBar: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        if let error = model.actionError {
            HStack(alignment: .firstTextBaseline) {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                Spacer()
                Button { model.actionError = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Dismiss"))
            }
            .font(.callout)
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
        }
    }
}

private extension SourceViewState {
    var summaryIcon: String {
        switch phase {
        case .fresh: return "checkmark.circle"
        case .waiting, .saved, .loading: return "clock"
        case .failed: return "exclamationmark.triangle"
        }
    }

    var summaryColor: Color {
        switch phase {
        case .fresh: return .green
        case .waiting, .saved, .loading: return .secondary
        case .failed: return pendingDrop == nil ? .red : .orange
        }
    }
}

private struct BookmarksPage: View {
    @ObservedObject var model: PreviewModel
    @Binding var differencesOnly: Bool
    @Binding var base: BrowserSource

    var body: some View {
        let comparing = Binding(get: { model.hasFreshReads && differencesOnly }, set: { differencesOnly = $0 })
        VStack(spacing: 0) {
            if let waiting = model.waitingSafariEdit {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(waiting.summary)
                        Text(waiting.editBlocker).foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    Spacer()
                    if model.canRequestSafariQuit {
                        Button("Quit Safari…") { model.confirmSafariQuit() }
                    }
                    Button("Cancel Change") { model.cancelWaitingSafariEdit() }
                        .disabled(model.busyApplying)
                }
                .padding()
                Divider()
            }
            if comparing.wrappedValue,
               let safari = model.safari.observation?.current, let chrome = model.chrome.observation?.current {
                let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
                if diff.safari.isEmpty && diff.chrome.isEmpty {
                    ContentUnavailableView("No differences", systemImage: "checkmark.circle")
                } else {
                    panes(diff: diff)
                }
            } else {
                panes(diff: nil)
            }
        }
        .toolbar {
            ToolbarItem {
                Toggle(isOn: comparing) {
                    Label("Differences Only", systemImage: "line.3.horizontal.decrease")
                }
                .labelStyle(.titleAndIcon)
                .toggleStyle(.button)
                .disabled(!model.hasFreshReads)
            }
            if comparing.wrappedValue {
                ToolbarItem {
                    ToolbarControl(title: "Base") { title in
                        Picker(title, selection: $base) {
                            ForEach(BrowserSource.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
        }
    }

    private func panes(diff: CrossBrowserDiff?) -> some View {
        HSplitView {
            BrowserPane(model: model, source: .safari, diff: diff, base: base)
            BrowserPane(model: model, source: .chrome, diff: diff, base: base)
        }
        .scrollContentBackground(.hidden)
    }
}

/// Toolbars hide control labels. Keep the name visible and let the control announce it once.
private struct ToolbarControl<Control: View>: View {
    let title: LocalizedStringKey
    let control: (LocalizedStringKey) -> Control

    var body: some View {
        HStack(spacing: 8) {
            Text(title).accessibilityHidden(true)
            control(title).labelsHidden()
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .fixedSize()
    }
}

/// Keep both trees level even when one browser has a long status message.
private struct SourceHeader: View {
    let source: BrowserSource
    let state: SourceViewState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(source.label).font(.title2.weight(.semibold))
            Label {
                Text(state.summary)
            } icon: {
                Image(systemName: state.summaryIcon).foregroundStyle(state.summaryColor)
            }
            .font(.callout)
            .help(state.summary)
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

private struct TreeItem: Identifiable {
    let node: BookmarkNode
    let children: [TreeItem]?
    var id: UUID { node.id }

    static func roots(_ snapshot: BrowserSnapshot, keeping visible: Set<UUID>) -> [TreeItem] {
        let grouped = Dictionary(grouping: snapshot.nodes.filter { visible.contains($0.id) }, by: \.parentID)
        func items(_ parent: UUID?) -> [TreeItem] {
            (grouped[parent] ?? []).sorted { $0.position < $1.position }.map {
                TreeItem(node: $0, children: $0.url == nil ? items($0.id) : nil)
            }
        }
        return items(nil)
    }
}

private struct BrowserPane: View {
    @ObservedObject var model: PreviewModel
    let source: BrowserSource
    /// When set, only the differing items of this browser and their ancestors are shown.
    let diff: CrossBrowserDiff?
    let base: BrowserSource
    /// The open folders of the full tree. Until the person opens or closes one, only the browser's own folder is open.
    @State private var expanded: Set<UUID>?
    @State private var deletion: BookmarkDeletion?
    @State private var newFolderParent: BookmarkNode?
    @State private var showingEditReason = false

    var body: some View {
        let state = source == .safari ? model.safari : model.chrome
        let blocker = model.editBlocker(source)
        let bothBlocked = model.editBlocker(.safari) != nil || model.editBlocker(.chrome) != nil
        let exclusions = model.excludingRules(in: source)
        VStack(alignment: .leading) {
            HStack {
                SourceHeader(source: source, state: state)
                Spacer()
                if state.observation != nil {
                    if let blocker, model.waitingSafariEdit == nil {
                        Button(state.canPreview ? LocalizedStringKey("Read Only") : "Saved Copy", systemImage: "info.circle") {
                            showingEditReason = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .help(blocker)
                        .accessibilityHint(blocker)
                        .popover(isPresented: $showingEditReason) {
                            Text(blocker)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(width: 280, alignment: .leading)
                                .padding()
                        }
                    } else if !state.canPreview {
                        Text("Saved Copy").foregroundStyle(.orange).fixedSize()
                    }
                }
            }
            Divider()
            if let snapshot = state.observation?.current {
                let editable = snapshot.editableIDs()
                if let diff {
                    let differing = source == .safari ? diff.safari : diff.chrome
                    if differing.isEmpty {
                        ContentUnavailableView("No differing items in \(source.label)", systemImage: "checkmark.circle")
                    } else {
                        // Some siblings are hidden here, so a drop could not show where an item lands. The menu still works.
                        List(TreeItem.roots(snapshot, keeping: diff.visibleNodeIDs(in: snapshot))) { item in
                            DifferenceTreeRow(item: item, source: source, differing: differing, excluded: Set(exclusions.keys), base: base) { node in
                                editMenu(node, snapshot: snapshot, editable: editable, blocker: blocker, bothBlocked: bothBlocked, exclusions: exclusions[node.externalID])
                            }
                        }
                    }
                } else {
                    let open = expanded ?? BookmarkTreeRow.initiallyExpanded(snapshot)
                    let rows = BookmarkTreeRow.rows(snapshot, expanded: open)
                    List {
                        ForEach(rows) { row in
                            outlineRow(row, open: open, excluded: exclusions[row.node.externalID] != nil).contextMenu {
                                editMenu(row.node, snapshot: snapshot, editable: editable, blocker: blocker, bothBlocked: bothBlocked, exclusions: exclusions[row.node.externalID])
                            }
                        }
                        .onMove(perform: blocker == nil ? { from, to in
                            Task { await model.move(rows, from: from.first!, to: to, in: source) }
                        } : nil)
                    }
                }
            } else {
                ContentUnavailableView {
                    Label(source.label, systemImage: "book.closed")
                } description: {
                    Text(source == .chrome ? String(localized: "Use the Chrome extension to read and send bookmarks to the app.") : String(localized: "Read Safari again."))
                }
            }
        }
        .padding().frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $deletion) { DeletionSheet(model: model, deletion: $0) }
        .sheet(item: $newFolderParent) { parent in
            NewFolderSheet(parent: parent.displayTitle(in: source)) { name in
                Task { await model.edit(.createFolder(parentID: parent.externalID, title: name), in: source) }
            }
        }
    }

    private func outlineRow(_ row: BookmarkTreeRow, open: Set<UUID>, excluded: Bool) -> some View {
        HStack(spacing: 4) {
            if row.node.url == nil {
                Button {
                    expanded = row.expanded ? open.subtracting([row.node.id]) : open.union([row.node.id])
                } label: {
                    Image(systemName: row.expanded ? "chevron.down" : "chevron.right").frame(width: 12)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(row.expanded ? String(localized: "Collapse") : String(localized: "Expand"))
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            TreeRow(node: row.node, source: source, counts: nil, excluded: excluded, base: base)
        }
        .padding(.leading, CGFloat(row.depth) * 16)
    }

    /// `exclusions` are the rules that leave `node` out of sync, nil when none does.
    @ViewBuilder private func editMenu(_ node: BookmarkNode, snapshot: BrowserSnapshot, editable: EditableNodes, blocker: String?, bothBlocked: Bool,
                                       exclusions: [ItemExclusion]?) -> some View {
        let target = BookmarkDeletion.Target(node: node, snapshot: snapshot)
        Button("Delete from \(source.label)…") { deletion = .one(target) }
            .disabled(blocker != nil || !editable.items.contains(node.id))
        if let other = model.counterpart(of: node, in: source),
           let otherSnapshot = (source == .safari ? model.chrome : model.safari).observation?.current {
            Button("Delete from Both Browsers…") {
                let copy = BookmarkDeletion.Target(node: other, snapshot: otherSnapshot)
                deletion = source == .safari ? .both(safari: target, chrome: copy) : .both(safari: copy, chrome: target)
            }
            .disabled(bothBlocked || !editable.items.contains(node.id))
        }
        if node.url == nil {
            Button("New Folder…") { newFolderParent = node }
                .disabled(blocker != nil || !editable.folders.contains(node.id))
        }
        if let exclusions {
            Divider()
            ForEach(exclusions, id: \.rule) { exclusion in
                Button {
                    Task { await model.editIgnoreRule(exclusion.rule, adding: false) }
                } label: {
                    exclusion.direct ? Text("Sync Again") : Text("Sync “\(exclusion.rule.label)” Again")
                }
                .disabled(!model.canEditIgnoreRules)
            }
        } else if let rule = model.exclusionRule(for: node, in: source) {
            let unavailable = model.exclusionBlocker(for: node, in: source)
            Divider()
            Button("Don’t Sync") { Task { await model.editIgnoreRule(rule, adding: true) } }
                .disabled(!model.canEditIgnoreRules || unavailable != nil)
            if let unavailable { Text(unavailable) }
        }
    }
}

private struct DeletionSheet: View {
    @ObservedObject var model: PreviewModel
    let deletion: BookmarkDeletion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Confirm Deletion", systemImage: "trash").font(.title2.weight(.semibold))
            if deletion.versionsDiffer {
                Label("The titles or URLs differ. Both versions will be deleted.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            ViewThatFits(in: .vertical) {
                details.fixedSize(horizontal: false, vertical: true)
                ScrollView { details }
            }
            .frame(maxHeight: 340)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    dismiss()
                    Task { await model.delete(deletion) }
                } label: {
                    switch deletion {
                    case .one(let target): Text("Delete from \(target.browser.label)")
                    case .both: Text("Delete from Both Browsers")
                    }
                }
                .disabled(model.busyApplying)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(deletion.targets, id: \.browser) { target in
                GroupBox {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(target.browser.label).font(.headline)
                        Text(target.path.displayPath(for: target.browser))
                        if let url = target.node.url {
                            Text(verbatim: url).foregroundStyle(.secondary)
                        } else {
                            let count = ChromePlanner.descendants(target.node, in: target.snapshot).count
                            Text("This deletes the folder and the \(count) items in it.").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                }
            }
            if case .one(let target) = deletion, model.counterpart(of: target.node, in: target.browser) != nil {
                let other: BrowserSource = target.browser == .safari ? .chrome : .safari
                if model.syncStarted {
                    Text("The next sync asks whether to delete it from \(other.label) too.")
                } else {
                    Text("\(other.label) also has this item, so it comes back to \(target.browser.label) at the first sync.")
                }
            }
        }
        .textSelection(.enabled)
    }
}

private struct NewFolderSheet: View {
    let parent: String
    let create: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Folder").font(.headline)
            Text("An empty folder is added at the end of “\(parent)”.").foregroundStyle(.secondary)
            TextField("Name", text: $name).onSubmit(submit)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: submit).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
            }
        }
        .padding(20).frame(width: 380)
    }

    private func submit() {
        guard !trimmed.isEmpty else { return }
        create(trimmed)
        dismiss()
    }
}

// OutlineGroup cannot take expansion state from outside, so the filtered tree is drawn recursively to start fully expanded.
private struct DifferenceTreeRow<Menu: View>: View {
    let item: TreeItem
    let source: BrowserSource
    let differing: [UUID: CrossBrowserDiff.Counts]
    /// External IDs of the items the saved rules leave out.
    let excluded: Set<String>
    let base: BrowserSource
    let menu: (BookmarkNode) -> Menu
    @State private var expanded = true
    var body: some View {
        if let children = item.children {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(children) { DifferenceTreeRow(item: $0, source: source, differing: differing, excluded: excluded, base: base, menu: menu) }
            } label: {
                TreeRow(node: item.node, source: source, counts: differing[item.id], excluded: excluded.contains(item.node.externalID), base: base)
                    .contextMenu { menu(item.node) }
            }
        } else {
            TreeRow(node: item.node, source: source, counts: differing[item.id], excluded: excluded.contains(item.node.externalID), base: base)
                .contextMenu { menu(item.node) }
        }
    }
}

extension BookmarkNode {
    /// The title the tree shows: the browser's name for the top level, and Safari's own names for its root folders.
    func displayTitle(in source: BrowserSource) -> String {
        if title.isEmpty { return source.label }
        return source == .safari && protectedRoot ? title.safariDisplayPath() : title
    }
}

private struct TreeRow: View {
    let node: BookmarkNode
    let source: BrowserSource
    let counts: CrossBrowserDiff.Counts?
    /// A saved rule leaves the item out of sync.
    let excluded: Bool
    let base: BrowserSource
    var body: some View {
        let mark = counts?.mark(base: base)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if let mark, let symbol = mark.symbol {
                    Image(systemName: symbol).font(.caption.weight(.bold)).foregroundStyle(mark.tint)
                }
                Label(node.displayTitle(in: source), systemImage: node.url == nil ? "folder" : "bookmark")
                    .foregroundStyle(excluded ? .secondary : .primary)
                if let counts, let mark {
                    Group {
                        switch (counts.safari, counts.chrome) {
                        case (_, 0): Text("Safari only")
                        case (0, _): Text("Chrome only")
                        default: Text("Safari \(counts.safari) / Chrome \(counts.chrome)")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(mark.tint.opacity(0.20), in: Capsule())
                }
                if excluded {
                    Text("Not Synced")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(.orange.opacity(0.20), in: Capsule())
                }
            }
            if let url = node.url { Text(url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .padding(.vertical, 3)
        // The tint spans the whole row, so its right edge lines up from row to row instead of ending with each title.
        .frame(maxWidth: .infinity, alignment: .leading)
        // Negative padding lets the tint reach past the content without shifting differing rows against their uncolored ancestors.
        .background {
            if let mark { RoundedRectangle(cornerRadius: 5).fill(mark.tint.opacity(0.09)).padding(.horizontal, -6) }
        }
    }
}

private extension DiffMark {
    var tint: Color {
        switch self {
        case .removed: .red
        case .added: .green
        case .changed: .yellow
        }
    }

    var symbol: String? {
        switch self {
        case .removed: "minus"
        case .added: "plus"
        case .changed: nil
        }
    }
}

private struct HistoryPage: View {
    @ObservedObject var model: PreviewModel
    @State private var tab = Tab.syncLog
    @State private var entries: [SyncLogEntry]?
    @State private var loadFailed = false
    @State private var retry = 0
    /// The sync whose record is open in a sheet. Kept here rather than on its row, which the lazy list may drop.
    @State private var shownSync: UUID?

    private enum Tab { case syncLog, browserChanges }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                switch tab {
                case .syncLog: list
                case .browserChanges:
                    HStack(alignment: .top, spacing: 24) {
                        ChangesPane(source: .safari, state: model.safari)
                        ChangesPane(source: .chrome, state: model.chrome)
                    }
                }
            }
            .padding(24)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("History", selection: $tab) {
                    Text("Sync Log").tag(Tab.syncLog)
                    Text("Browser Changes").tag(Tab.browserChanges)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        .sheet(isPresented: Binding(get: { shownSync != nil }, set: { if !$0 { shownSync = nil } })) {
            if let shownSync {
                SyncHistorySheet(model: model, planID: shownSync) { self.shownSync = nil }
            }
        }
        // The log keeps loading on every tab, so switching back shows it without waiting.
        .task(id: retry) {
            guard let log = model.syncEvents else { return }
            loadFailed = false
            do {
                for try await value in log.updates() { entries = value }
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }

    /// Syncs stay listed from the saved plans when the event log cannot be read, only without their steps.
    @ViewBuilder private var list: some View {
        if model.syncEvents == nil {
            Label("Could not open History. Check the app storage location.", systemImage: "exclamationmark.circle").foregroundStyle(.red)
        } else if loadFailed {
            HStack {
                Label("Could not load History", systemImage: "exclamationmark.circle").foregroundStyle(.red)
                Button("Reload") { retry += 1 }.buttonStyle(.linearSecondary)
            }
        }
        if entries == nil, model.syncEvents != nil, !loadFailed {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else {
            let rows = model.historyRows(entries ?? [])
            // With the log unreadable, an empty list does not mean nothing has synced.
            if rows.isEmpty, model.syncEvents != nil, !loadFailed {
                ContentUnavailableView("No syncs yet.", systemImage: "clock")
            }
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(days(rows), id: \.day) { day in
                    TitledSection(title: Text(title(of: day.day))) {
                        SurfaceCard {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(day.rows.enumerated()), id: \.element.id) { index, row in
                                    if index > 0 { HairlineDivider() }
                                    switch row {
                                    case .sync(let planID, let date, let status, _):
                                        if let run = model.applyHistory.first(where: { $0.id == planID }) {
                                            SyncHistoryRowView(run: run, date: date, status: status) { shownSync = planID }
                                        }
                                    case .event(let entry, let count, let firstAt): HistoryEventRow(entry: entry, count: count, firstAt: firstAt)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Rows are already newest first, so each day's rows follow one another.
    private func days(_ rows: [HistoryRow]) -> [(day: Date, rows: [HistoryRow])] {
        var days: [(day: Date, rows: [HistoryRow])] = []
        for row in rows {
            let day = Calendar.current.startOfDay(for: row.date)
            if days.last?.day == day { days[days.count - 1].rows.append(row) }
            else { days.append((day, [row])) }
        }
        return days
    }

    private func title(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(date: .complete, time: .omitted)
    }
}

private extension SyncHistoryStatus {
    @MainActor var badge: StatusBadge {
        switch self {
        case .synced: StatusBadge(String(localized: "Sync finished"), icon: "checkmark.circle", color: .green)
        case .waiting: StatusBadge(String(localized: "Waiting to sync"), icon: "clock", color: .blue)
        case .stopped: StatusBadge(String(localized: "Stopped"), icon: "exclamationmark.triangle", color: .orange)
        case .cancelled: StatusBadge(String(localized: "Cancelled"), icon: "xmark.circle", color: .secondary)
        case .closedForReview: StatusBadge(String(localized: "Checked and closed"), icon: "checkmark.circle", color: .secondary)
        }
    }
}

private struct SyncHistoryRowView: View {
    let run: ApplyPlan
    let date: Date
    let status: SyncHistoryStatus
    let showDetails: () -> Void

    var body: some View {
        let detailsButton = Button("Show Details…", action: showDetails)
            .buttonStyle(.linearSmallSecondary)
            .fixedSize()
        // With many change kinds the badges do not fit on one line, so they go on lines of their own.
        InteractiveRow {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(date.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.secondary)
                    status.badge
                    HStack(spacing: 12) { destinations }
                    Spacer()
                    detailsButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text(date.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.secondary)
                        status.badge
                        Spacer()
                        detailsButton
                    }
                    destinations
                }
            }
        }
    }

    @ViewBuilder private var destinations: some View {
        if let batch = run.sync {
            destinationSummary(batch.safariEdits, .safari)
            destinationSummary(batch.chromeEdits, .chrome)
            if batch.safariEdits.isEmpty && batch.chromeEdits.isEmpty { Text("No changes").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func destinationSummary(_ edits: [SyncEdit], _ destination: BrowserSource) -> some View {
        if !edits.isEmpty {
            HStack(spacing: 5) {
                // An HStack splits the width left over among its flexible children, the Spacer included. Without this
                // the name shrinks first and wraps to one character per line.
                Text("To \(destination.label)").foregroundStyle(.secondary).fixedSize()
                ChangeSummary(kinds: edits.map(\.kind))
            }
        }
    }
}

/// The record of one sync, opened from its row or from the backup made before it. It looks the sync up each time, so a sync
/// still waiting shows its latest steps, and the sheet stays empty rather than stale if the record is pruned meanwhile.
private struct SyncHistorySheet: View {
    @ObservedObject var model: PreviewModel
    let planID: UUID
    let close: () -> Void
    @State private var entries: [SyncLogEntry] = []

    var body: some View {
        let run = model.applyHistory.first { $0.id == planID }
        let row = model.historyRows(entries).first { if case .sync(planID, _, _, _) = $0 { true } else { false } }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if case let .sync(_, date, status, _)? = row {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).font(.title3.weight(.semibold))
                    status.badge
                }
            }
            .padding(20)
            Divider()
            ScrollView {
                if let run, case let .sync(_, _, _, events)? = row {
                    record(run, events: events).frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(minWidth: 620, idealWidth: 760, minHeight: 360, idealHeight: 560)
        .task {
            guard let log = model.syncEvents else { return }
            do {
                for try await value in log.updates() { entries = value }
            } catch {
                // The record still shows from the saved plan, only without its steps.
            }
        }
    }

    private func record(_ run: ApplyPlan, events: [SyncLogEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let message = run.statusDetail { Text(message).foregroundStyle(.secondary) }
            if let batch = run.sync {
                ForEach(BrowserSource.allCases, id: \.self) { destination in
                    let edits = destination == .safari ? batch.safariEdits : batch.chromeEdits
                    if !edits.isEmpty {
                        Text("To \(destination.label)").font(.headline)
                        EditList(changes: edits, destination: destination)
                    }
                }
            }
            if !events.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(events) { entry in
                        let text = entry.event.text
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(entry.date.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.secondary)
                            Text(text.title)
                            if let detail = text.detail { Text(detail).foregroundStyle(.secondary) }
                        }
                    }
                }.font(.callout)
            }
            Button("Export Backup") { Task { await model.exportBackup(.beforeSync(run.id)) } }
            Text("Details").font(.headline).padding(.top, 8)
            details(run)
        }
    }

    private func details(_ run: ApplyPlan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(run.held.enumerated()), id: \.offset) { _, reason in Text(reason.label).foregroundStyle(.orange) }
            if let batch = run.sync {
                if let review = run.createReview, let command = batch.chromePending {
                    UncertainCreateEvidence(path: batch.chromeEdits[batch.chromeIndex].path, command: command)
                    Text("Operation ID  \(command.operationID.uuidString)").font(.caption).textSelection(.enabled)
                    Text("Reviewed at \(review.recordedAt.formatted(date: .numeric, time: .standard))").font(.caption)
                    Text(review.finding).textSelection(.enabled)
                }
                let safariStatus = batch.safariEdits.isEmpty || batch.safariVerified ? String(localized: "Verified") : String(localized: "Awaiting verification")
                Text("Safari: \(batch.safariEdits.count) (\(safariStatus)) / Chrome: \(batch.chromeIndex)/\(batch.chromeEdits.count)")
                    .font(.caption)
            }
            if let backup = run.backupObservedAt {
                Text("Before apply  \(backup.formatted(date: .numeric, time: .standard))").font(.caption)
            }
            Text("Plan ID  \(run.id.uuidString)").font(.caption).textSelection(.enabled)
        }
    }
}

private struct ManualBackupButton: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        Button("Back Up Now") { Task { await model.saveCopy() } }
            .disabled(!model.canSaveBackup)
    }
}

private struct ManualBackupFeedback: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        if model.savingBackup {
            ProgressView("Backing up…").controlSize(.small)
        } else if let backup = model.lastManualBackup {
            let date = backup.createdAt
            let time = date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .standard)
            StatusBadge(String(localized: "Backup saved at \(time)"), icon: "checkmark.circle.fill", color: .green)
        }
    }
}

private struct BackupsPage: View {
    @ObservedObject var model: PreviewModel
    @State private var shownBackup: BackupRecord?
    /// The sync whose record is open, chosen from the backup made before it.
    @State private var shownSync: UUID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                latestBookmarks
                backupList
            }
            .padding(24)
        }
        .sheet(item: $shownBackup) { backup in
            BackupDetailSheet(model: model, record: backup, onOpenSyncRecord: { planID in
                shownBackup = nil
                shownSync = planID
            }, onDismiss: {
                shownBackup = nil
            })
        }
        .sheet(isPresented: Binding(get: { shownSync != nil }, set: { if !$0 { shownSync = nil } })) {
            if let shownSync {
                SyncHistorySheet(model: model, planID: shownSync) { self.shownSync = nil }
            }
        }
    }

    private var latestBookmarks: some View {
        TitledSection(title: Text("Latest Bookmarks")) {
            SurfaceCard {
                InteractiveRow(verticalPadding: 12, horizontalPadding: 14) {
                    HStack(spacing: 14) {
                        Image(systemName: "square.and.arrow.down").font(.title3).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 4) {
                            if !model.hasFreshReads {
                                if model.pausedContentsWaitForChrome {
                                    Text("Waiting for Chrome’s next read, within about 2 minutes.")
                                } else {
                                    Text("Read both browsers to save a copy.")
                                }
                            }
                            HStack(spacing: 16) {
                                Text(verbatim: "Safari  \(model.safari.summary)")
                                Text(verbatim: "Chrome  \(model.chrome.summary)")
                            }.font(model.hasFreshReads ? .body : .callout).foregroundStyle(model.hasFreshReads ? .primary : .secondary)
                            ManualBackupFeedback(model: model)
                        }
                        Spacer()
                        if model.hasFreshReads {
                            ManualBackupButton(model: model)
                                .buttonStyle(.linearPrimary)
                        } else if model.paused {
                            Button("Check Current Contents") { Task { await model.checkContentsWhilePaused() } }
                                .buttonStyle(.linearSecondary)
                                .disabled(model.busyApplying || model.safari.phase == .loading)
                        } else {
                            Button("Go to Sync") { model.pageRequests.send(.sync) }
                                .buttonStyle(.linearSecondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var backupList: some View {
        if model.backups.isEmpty {
            Text("No backups yet.").foregroundStyle(.secondary)
        } else {
            SurfaceCard {
                VStack(spacing: 0) {
                    ForEach(model.backups) { backup in
                        if backup.id != model.backups.first?.id { HairlineDivider() }
                        Button { shownBackup = backup } label: {
                            InteractiveRow(verticalPadding: 10, horizontalPadding: 14) {
                                HStack(spacing: 12) {
                                    Image(systemName: backup.origin == .manual ? "bookmark.square" : "clock.arrow.circlepath")
                                        .foregroundStyle(backup.origin == .manual ? Color.accentColor : Color.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 8) {
                                            Text(backup.createdAt, format: .dateTime.year().month().day().hour().minute().second())
                                                .monospacedDigit()
                                                .foregroundStyle(.primary)
                                            BackupOriginBadge(origin: backup.origin)
                                        }
                                        HStack(spacing: 10) {
                                            Text("Safari \(backup.safariCount) · Chrome \(backup.chromeCount)")
                                            if let scope = backup.scope, model.chromeConnection?.owns(scope) != true {
                                                Text("Different Chrome connection")
                                            }
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct BackupOriginBadge: View {
    let origin: BackupOrigin

    var body: some View {
        let color: Color = origin == .manual ? .accentColor : .secondary
        Text(origin == .manual ? LocalizedStringKey("Manual") : LocalizedStringKey("Before Sync"))
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.12), in: Capsule())
    }
}

private struct BackupDetailSheet: View {
    @ObservedObject var model: PreviewModel
    let record: BackupRecord
    let onOpenSyncRecord: (UUID) -> Void
    let onDismiss: () -> Void

    @State private var loaded: BackupSnapshotPair?
    @State private var loadFailed = false
    @State private var selectedBrowser: BrowserSource = .safari
    @State private var expandedSafari: Set<UUID>?
    @State private var expandedChrome: Set<UUID>?
    @State private var restorePlan: ApplyPlan?
    @State private var restoreError: String?
    @State private var preparingRestore = false
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HairlineDivider()
            if let plan = restorePlan {
                restoreConfirmation(plan)
            } else {
                contentsPreview
            }
        }
        .frame(minWidth: 660, idealWidth: 740, minHeight: 520, idealHeight: 600)
        .task(id: record.id) {
            loaded = await model.loadBackup(record)
            loadFailed = loaded == nil
        }
        .confirmationDialog("Delete this backup?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    await model.deleteBackup(record)
                    onDismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(record.createdAt, format: .dateTime.year().month().day().hour().minute().second())
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                    BackupOriginBadge(origin: record.origin)
                }
                if restorePlan != nil {
                    Text("Apply \(selectedBrowser.label) backup to both browsers")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if restorePlan == nil {
                Picker("Browser", selection: $selectedBrowser) {
                    Text("Safari (\(record.safariCount))").tag(BrowserSource.safari)
                    Text("Chrome (\(record.chromeCount))").tag(BrowserSource.chrome)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Button("Close") { onDismiss() }
                .buttonStyle(.linearGhost)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var contentsPreview: some View {
        if let loaded {
            let snapshot = selectedBrowser == .safari ? loaded.safari : loaded.chrome
            let open = (selectedBrowser == .safari ? expandedSafari : expandedChrome) ?? BookmarkTreeRow.initiallyExpanded(snapshot)
            let rows = BookmarkTreeRow.rows(snapshot, expanded: open)
            List {
                ForEach(rows) { row in
                    HStack(spacing: 4) {
                        if row.node.url == nil {
                            Button {
                                let next = row.expanded ? open.subtracting([row.node.id]) : open.union([row.node.id])
                                if selectedBrowser == .safari { expandedSafari = next } else { expandedChrome = next }
                            } label: {
                                Image(systemName: row.expanded ? "chevron.down" : "chevron.right").frame(width: 12)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(row.expanded ? String(localized: "Collapse") : String(localized: "Expand"))
                        } else {
                            Color.clear.frame(width: 12, height: 1)
                        }
                        TreeRow(node: row.node, source: selectedBrowser, counts: nil, excluded: false, base: selectedBrowser)
                    }
                    .padding(.leading, CGFloat(row.depth) * 16)
                }
            }
            HairlineDivider()
            previewFooter
        } else if loadFailed {
            ContentUnavailableView("The backup could not be loaded.", systemImage: "exclamationmark.triangle")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var previewFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = restoreError ?? model.restoreBlocker {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(restoreError != nil ? .red : .secondary)
            }
            HStack(spacing: 8) {
                Button("Export") {
                    let target: BookmarkBackup = record.origin == .manual ? .manual(record.id) : .beforeSync(record.id)
                    Task { await model.exportBackup(target) }
                }
                .buttonStyle(.linearGhost)
                if record.origin == .beforeSync {
                    Button("Sync Record") { onOpenSyncRecord(record.id) }
                        .buttonStyle(.linearGhost)
                }
                if record.origin == .manual {
                    Button("Delete") { confirmDelete = true }
                        .buttonStyle(.linearGhost)
                }
                Spacer()
                Button("Apply This Backup") {
                    Task {
                        preparingRestore = true
                        restoreError = nil
                        defer { preparingRestore = false }
                        do {
                            restorePlan = try await model.previewRestore(from: record, source: selectedBrowser)
                        } catch {
                            restoreError = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.linearPrimary)
                .disabled(preparingRestore || model.restoreBlocker != nil)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func restoreConfirmation(_ plan: ApplyPlan) -> some View {
        let batch = plan.sync
        let safariEdits = batch?.safariEdits ?? []
        let chromeEdits = batch?.chromeEdits ?? []
        let hasChanges = !safariEdits.isEmpty || !chromeEdits.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !plan.held.isEmpty {
                        ForEach(Array(plan.held.enumerated()), id: \.offset) { _, reason in
                            Label(reason.label, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    } else if !hasChanges {
                        ContentUnavailableView("No differences from current bookmarks.", systemImage: "checkmark.circle")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    } else {
                        ForEach(BrowserSource.allCases, id: \.self) { destination in
                            let edits = destination == .safari ? safariEdits : chromeEdits
                            if !edits.isEmpty {
                                TitledSection(title: Text("To \(destination.label) (\(edits.count))")) {
                                    SurfaceCard {
                                        VStack(alignment: .leading, spacing: 8) {
                                            EditList(changes: edits, destination: destination)
                                        }
                                        .padding(14)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            HairlineDivider()
            HStack(spacing: 10) {
                Button("Back") {
                    restorePlan = nil
                    restoreError = nil
                }
                .buttonStyle(.linearSecondary)
                Spacer()
                if plan.held.isEmpty && hasChanges {
                    Button("Apply Now") {
                        Task {
                            do {
                                try await model.approveRestore(plan)
                                onDismiss()
                            } catch {
                                restorePlan = nil
                                restoreError = error.localizedDescription
                            }
                        }
                    }
                    .buttonStyle(.linearPrimary)
                    .disabled(model.busyApplying || model.restoreBlocker != nil)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }
}

private struct HistoryEventRow: View {
    let entry: SyncLogEntry
    let count: Int
    let firstAt: Date

    var body: some View {
        let text = entry.event.text
        InteractiveRow {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(entry.date.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.secondary)
                if let mark { Image(systemName: mark.icon).foregroundStyle(mark.color) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(text.title)
                        if count > 1 {
                            Text("\(count) times · first at \(firstAt.formatted(date: .omitted, time: .shortened))").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if let detail = text.detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private var mark: (icon: String, color: Color)? {
        switch entry.event {
        case .error, .applyFailed: ("exclamationmark.circle", .red)
        case .held, .acquisitionReview, .conflict: ("exclamationmark.triangle", .orange)
        default: nil
        }
    }
}

private struct ChangesPane: View {
    let source: BrowserSource
    let state: SourceViewState
    var body: some View {
        VStack(alignment: .leading) {
            SourceHeader(source: source, state: state)
            if state.canPreview, let observation = state.observation {
                let changes = observation.changes
                if changes.isEmpty {
                    ContentUnavailableView("No changes since last read", systemImage: "checkmark.circle")
                } else {
                    ChangeSummary(kinds: changes.map(\.kind))
                    ForEach(changes) { change in
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                ChangeBadge(change.kind)
                                let node = (change.after ?? change.before)!
                                Text(node.title.isEmpty ? source.label : node.title).font(.headline)
                            }
                            if let before = change.before {
                                observedValue(String(localized: "Before"), node: before, snapshot: observation.previous)
                            }
                            if let after = change.after {
                                observedValue(String(localized: "After"), node: after, snapshot: observation.current)
                            }
                        }.padding(.vertical, 6).textSelection(.enabled)
                    }
                }
            } else {
                Text("Waiting for a successful read.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func observedValue(_ label: String, node: BookmarkNode, snapshot: BrowserSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(label)  \(snapshot.path(for: node).displayPath(for: source)) • Position \(node.position + 1)")
            if let url = node.url { Text(url) }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

private struct SyncPage: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        let counts = model.syncScopeCounts
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                header(counts)
                AttentionList(model: model)
                if let summary = model.syncReviewSummary {
                    SyncReview(model: model, summary: summary, counts: counts)
                }
                ScopeSummary(model: model, counts: counts)
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    SyncedFoldersSection(counts: counts)
                    if let deviceOnly = model.chromeDeviceOnlyItems {
                        Text("Syncing the Chrome bookmarks saved to your Google Account. \(deviceOnly) items saved only on this device are not synced.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                TitledSection(title: Text("Exclusions")) {
                    SurfaceCard {
                        if let scope = model.scope {
                            IgnoreRulesView(model: model, rules: scope.ignore?.rules ?? [], counts: counts?.byRule).id(scope.id)
                        } else {
                            InteractiveRow {
                                Text("Connect Chrome to add exclusions.").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 840)
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            if model.paused {
                ToolbarItem {
                    Button("Check Current Contents") { Task { await model.checkContentsWhilePaused() } }
                        .disabled(model.buildingSyncContents || model.busyApplying)
                }
            }
            if model.showsSyncSwitch {
                ToolbarItem(placement: .primaryAction) {
                    ToolbarControl(title: "Automatic Sync") { title in
                        Toggle(title, isOn: Binding(get: { model.syncIsOn }, set: { on in Task { await model.setSyncOn(on) } }))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(!model.canToggleSync)
                    }
                }
            }
        }
    }

    private func header(_ counts: SyncScopeCounts?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            statusIcon.font(.largeTitle).imageScale(.large).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                if case .synced(let lastSync) = model.syncState, let counts {
                    Text("Synced: \(counts.syncedTotal)").font(.title.weight(.semibold))
                    HStack {
                        if let lastSync { Text("Last sync \(lastSync.shortDisplay)") }
                        if counts.unmatched > 0 { Text("Unmatched: \(counts.unmatched)").foregroundStyle(.orange) }
                    }
                } else {
                    HStack {
                        Text(model.statusLine).font(.title.weight(.semibold))
                        if model.paused && model.buildingSyncContents { ProgressView().controlSize(.small) }
                    }
                    if let guidance { Text(guidance) }
                }
                readStatus
                if model.canRequestSafariQuit {
                    Button("Quit Safari…") { model.confirmSafariQuit() }
                }
                if model.approvedRun != nil, !model.approvedSyncAwaitsCreateReview {
                    Button("Cancel Approved Sync", role: .destructive) { Task { await model.cancelSync() } }
                        .disabled(model.busyApplying)
                }
                if model.chromeDeviceOnlyItems != nil, !model.syncStarted {
                    Text("To sync bookmarks saved only on this device, save them to your Google Account in Chrome before starting sync. Otherwise, Chrome may show the same bookmarks twice.")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var statusIcon: some View {
        if model.needsAttention {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        } else {
            switch model.syncState {
            case .synced: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .paused: Image(systemName: "pause.circle.fill").foregroundStyle(.secondary)
            case .syncing, .connecting: Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Color.accentColor)
            case .waitingForSafari, .waitingForChrome: Image(systemName: "clock").foregroundStyle(.secondary)
            case .off, .stopped, .needsAttention: Image(systemName: "stop.circle").foregroundStyle(.secondary)
            }
        }
    }

    private var readStatus: some View {
        HStack(spacing: 20) {
            ForEach(BrowserSource.allCases, id: \.self) { source in
                let state = source == .safari ? model.safari : model.chrome
                HStack(spacing: 5) {
                    Image(systemName: state.summaryIcon).foregroundStyle(state.summaryColor)
                    Text(source.label).fontWeight(.medium)
                    Text(state.summary)
                }
            }
        }
    }

    /// What to do now, or what the app does next. The status line above it already says how sync stands.
    private var guidance: String? {
        if model.pausedContentsWaitForChrome { return String(localized: "Waiting for Chrome’s next read, within about 2 minutes.") }
        if model.paused { return nil }
        switch model.syncSetupState {
        case .connecting(let profile):
            return String(localized: "Chrome opens a tab in the “\(profile)” profile, and the tab closes automatically when the extension connects.")
        case .waitingForChrome(let profile):
            return String(localized: "Waiting for word from the Chrome extension in “\(profile)”. Open this profile in Chrome.")
        default: break
        }
        if model.needsSyncReview {
            if let approvalBlocker { return approvalBlocker }
            if model.applyPlan?.sync?.safariEdits.isEmpty == false { return String(localized: "Changes to Safari are written while Safari is closed.") }
            return nil
        }
        if model.needsAttention { return nil }
        return switch model.syncState {
        case .syncing: String(localized: "Changes are synced at Chrome’s next check, within about 2 minutes.")
        case .waitingForChrome: String(localized: "Sync with Chrome runs at the extension’s next check, within about 2 minutes.")
        case .waitingForSafari: model.waitingSafariEdit == nil
            ? String(localized: "Keep Chrome open. After Safari quits, BookmarkBridge checks Chrome again before writing to Safari.")
            : String(localized: "When you quit Safari, the change you made on the Bookmarks page is written to it. Sync waits until then.")
        default: nil
        }
    }

    /// Why the approval button cannot be chosen yet.
    private var approvalBlocker: String? {
        guard model.applyPlan?.sync?.preview != nil else { return nil }
        if model.buildingSyncContents { return String(localized: "Updating the contents…") }
        if model.busyApplying || model.safari.phase == .loading || model.chrome.phase == .loading {
            return String(localized: "Reading the browsers…")
        }
        return nil
    }
}

/// Show each destination once, even when a deletion and other changes both need approval.
private struct SyncReview: View {
    @ObservedObject var model: PreviewModel
    let summary: SyncSummary
    let counts: SyncScopeCounts?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(Text(model.paused ? LocalizedStringKey("Contents to Sync When Resumed") : "Changes to Review")) {
                if model.canOpenSheet(.choices) {
                    Button("Review Choices (\(summary.conflicts))…") { model.openSheet(.choices) }
                        .buttonStyle(.linearGhost)
                }
            }
            if summary.hasChangeCounts {
                DestinationCounts(summary: summary, alreadyInBoth: model.applyPlan?.sync?.initial == true ? summary.alreadyInBoth : nil)
                if let counts, counts.unmatched > 0 {
                    unmatchedWarning(counts.unmatched)
                }
            }
            if model.paused {
                HStack(spacing: 16) {
                    if summary.conflicts > 0 { Label("Conflicts: \(summary.conflicts)", systemImage: "exclamationmark.triangle") }
                    if summary.held > 0 { Label("Changes to fix: \(summary.held)", systemImage: "exclamationmark.triangle") }
                }.foregroundStyle(.orange)
            } else if summary.deletions > 0 {
                if model.deletesApproved {
                    Label("Deletions approved", systemImage: "checkmark.circle").foregroundStyle(.green)
                } else if model.contentsChangedSinceReview {
                    Label("The contents changed. Review them again.", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
            }
            actions
                .padding(.top, 2)
        }
    }

    private func unmatchedWarning(_ count: Int) -> some View {
        HStack(spacing: DS.Space.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                Text("\(count) items won’t sync").fontWeight(.semibold)
                Text("These items can’t be paired one-to-one. They’ll stay where they are in each browser.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button("Review \(count) Items") { model.openSheet(.unmatched) }
                .buttonStyle(.linearSecondary)
                .fixedSize()
        }
        .padding(DS.Space.md)
        .background(.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: DS.Radius.card))
        .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(.orange.opacity(0.35)))
    }

    private var actions: some View {
        HStack(spacing: DS.Space.sm) {
            Button("Details…") { model.openSheet(.contents) }
                .buttonStyle(.linearSecondary)
            if model.applyPlan?.sync?.initial == true, model.hasFreshReads {
                ManualBackupButton(model: model)
                    .buttonStyle(.linearSecondary)
                ManualBackupFeedback(model: model)
            }
            if !model.paused && summary.hasChangeCounts {
                Spacer()
                reviewActions
            }
        }
    }

    @ViewBuilder private var reviewActions: some View {
        if summary.deletions > 0 && !model.deletesApproved {
            Button("Review Deletions (\(summary.deletions))…") { model.openSheet(.deletions) }
                .buttonStyle(.linearPrimary)
        } else {
            if summary.deletions > 0 {
                Button("Show Deletions…") { model.openSheet(.deletions) }
                    .buttonStyle(.linearSecondary)
            }
            Button(approvalTitle) {
                Task { await model.approveSync() }
            }
            .buttonStyle(.linearPrimary)
            .disabled(!model.canApproveSync)
        }
    }

    private var approvalTitle: LocalizedStringKey {
        guard model.applyPlan?.sync?.initial == true else { return "Approve and Sync" }
        guard let counts, counts.unmatched > 0 else { return "Start Sync" }
        return counts.syncedTotal == 1 ? "Sync 1 Item" : "Sync \(counts.syncedTotal) Items"
    }
}

private struct DestinationCounts: View {
    let summary: SyncSummary
    var alreadyInBoth: Int?

    private static let icons = Dictionary(uniqueKeysWithValues: BrowserSource.allCases.compactMap { browser -> (BrowserSource, NSImage)? in
        let bundleID = browser == .safari ? "com.apple.Safari" : "com.google.Chrome"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return (browser, NSWorkspace.shared.icon(forFile: url.path))
    })

    var body: some View {
        let kinds = summary.changeKinds
        SurfaceCard {
            VStack(alignment: .leading, spacing: 0) {
                if kinds.isEmpty {
                    Text("No changes").foregroundStyle(.secondary).padding(DS.Space.md)
                } else {
                    Grid(horizontalSpacing: DS.Space.sm, verticalSpacing: 0) {
                        GridRow {
                            Text("Apply to").font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(kinds, id: \.self) { kind in
                                ChangeBadge(kind).frame(maxWidth: .infinity)
                            }
                        }
                        .padding(.vertical, DS.Space.sm)
                        ForEach(BrowserSource.allCases, id: \.self) { browser in
                            HairlineDivider().gridCellUnsizedAxes(.horizontal)
                            row(browser, kinds: kinds)
                        }
                    }
                    .padding(.horizontal, DS.Space.md)
                }
                if let alreadyInBoth {
                    HairlineDivider()
                    HStack(spacing: DS.Space.sm) {
                        Image(systemName: "checkmark.circle").foregroundStyle(.green)
                        Text("Already in both browsers: \(alreadyInBoth)")
                    }
                    .font(.callout)
                    .padding(.horizontal, DS.Space.md)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func row(_ browser: BrowserSource, kinds: [ChangeKind]) -> some View {
        let counts = browser == .safari ? summary.safari : summary.chrome
        return GridRow {
            HStack(spacing: DS.Space.sm) {
                if let icon = Self.icons[browser] {
                    Image(nsImage: icon).resizable().frame(width: 22, height: 22)
                        .accessibilityHidden(true)
                }
                Text(browser.label).fontWeight(.semibold)
            }
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(kinds, id: \.self) { kind in
                let count = counts[kind] ?? 0
                let tint: Color = kind == .deleted ? .red : .primary
                Text("\(count) changes")
                    .font(.headline).monospacedDigit()
                    .foregroundStyle(count == 0 ? .secondary : tint)
                    .accessibilityLabel(Text(verbatim: "\(browser.label) · \(kind.label) · \(count)"))
            }
        }
        .padding(.vertical, DS.Space.sm)
    }
}

/// One line per item. What an item is about in detail opens in a sheet, so the list stays short however much there is.
private struct AttentionList: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        let items = model.attention.filter { $0.sheet != .contents && $0.sheet != .deletions }
        if items.count == 1, case .conflicts = items[0], items[0].title == model.statusLine,
           let preview = model.applyPlan?.sync?.preview {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                SectionHeader(Text("Needs Your Attention")) {
                    action(items[0]).fixedSize()
                }
                SurfaceCard {
                    conflictList(preview)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if !items.isEmpty {
            TitledSection(title: Text("Needs Your Attention")) {
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                            if index > 0 { HairlineDivider() }
                            InteractiveRow { row(item) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func row(_ item: SyncAttention) -> some View {
        let showTitle = item.title != model.statusLine
        return HStack(alignment: .top, spacing: 12) {
            if showTitle {
                Image(systemName: item.needsAction ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(item.needsAction ? Color.orange : .secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                if showTitle { Text(item.title).fontWeight(.semibold) }
                summary(item)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                // Choosing a profile is the item's action itself, so the profiles stay in the row.
                switch item {
                case .chooseChromeProfile, .chromeSilent: ChromeProfileList(model: model).padding(.top, 4)
                default: EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action(item).fixedSize()
        }
    }

    private func conflictList(_ preview: SyncPreview) -> some View {
        let counts = preview.pendingConflictCounts
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(counts.enumerated()), id: \.element.kind) { index, entry in
                if index > 0 { HairlineDivider() }
                InteractiveRow {
                    HStack(spacing: 10) {
                        StatusDot(color: entry.kind.dotColor)
                        Text(entry.kind.shortLabel)
                        Spacer(minLength: 0)
                        CountPill(entry.count)
                        Button("Resolve") { model.openConflicts(kind: entry.kind) }
                            .buttonStyle(.linearSmallSecondary)
                            .disabled(!model.canOpenSheet(.conflicts))
                    }
                }
                .accessibilityElement(children: .contain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func summary(_ item: SyncAttention) -> some View {
        switch item {
        case .uncertainCreate:
            if let batch = model.approvedRun?.sync, let command = batch.chromePending {
                Text("Affected item  \(batch.chromeEdits[batch.chromeIndex].path)")
                Text("Temporary title  \(command.title)")
            }
        case .installExtension:
            ChromeExtensionSetup(onOpenFloatingGuide: { model.requestChromeExtensionGuide() })
        case .conflicts:
            if let preview = model.applyPlan?.sync?.preview {
                conflictList(preview)
            }
        case .heldChanges:
            if let plan = model.applyPlan {
                ForEach(Array(plan.held.enumerated()), id: \.offset) { _, reason in Text(reason.label) }
            }
        default:
            if let detail = item.detail { Text(detail) }
        }
    }

    @ViewBuilder private func action(_ item: SyncAttention) -> some View {
        switch item {
        case .safariAccess:
            Button("Allow Access to Safari Bookmarks") { model.requestAccessGuide() }
        case .connectionChanged:
            Button("Cancel Approved Sync", role: .destructive) { Task { await model.cancelSync() } }
                .disabled(model.busyApplying)
        case .chromePairingFailed:
            if let pairing = model.chromePairing {
                HStack {
                    Button("Connect Again") { Task { await model.connectChrome(to: pairing.profileDirectory) } }
                        .disabled(!model.canChangeChromeConnection)
                    if model.chromeConnection != nil {
                        Button("Keep the Current Connection") { model.keepCurrentChromeConnection() }
                    }
                }
            }
        case .chromeRootsChanged:
            Button("Start a New First Sync") { Task { await model.startNewFirstSync() } }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canStartNewFirstSync)
        case .acquisitionReview(let browser, _, _, _):
            if let pending = model.pendingDrop(for: browser) {
                Button("Confirm Deletion and Save Backup Before Read") {
                    Task { await model.confirmDrop(for: browser, id: pending.drop.id) }
                }.disabled(model.busyApplying)
            }
        default:
            if let sheet = item.sheet {
                if sheet == .conflicts {
                    Button("Resolve All") { model.openConflicts() }
                        .buttonStyle(.linearPrimary)
                        .disabled(!model.canOpenSheet(.conflicts))
                } else {
                    Button("Check…") { model.openSheet(sheet) }
                        .buttonStyle(.linearPrimary)
                        .disabled(!model.canOpenSheet(sheet))
                }
            }
        }
    }
}

private extension SyncConflict.Kind {
    var shortLabel: LocalizedStringKey {
        switch self {
        case .title: "Title"
        case .url: "URL"
        case .parent: "Destination"
        case .order: "Order"
        case .deletion: "Deletion vs. edit"
        case .subtree: "Folder deletion vs. edit inside"
        }
    }

    var dotColor: Color {
        switch self {
        case .deletion, .subtree: .red
        case .parent: .purple
        case .order: .teal
        case .title: .orange
        case .url: .blue
        }
    }
}

struct ChromeExtensionSetup: View {
    var onOpenFloatingGuide: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let onOpenFloatingGuide {
                Button("Open Chrome and Guide", action: onOpenFloatingGuide)
                    .buttonStyle(.borderedProminent)
            }
            Text("1. Open chrome://extensions in the Chrome profile you want to sync and turn on Developer mode.")
            CopyButton(label: "Copy chrome://extensions", value: "chrome://extensions")
            if let folder = BridgePaths.chromeExtensionFolder() {
                Text("2. Drag this folder onto the Extensions page.")
                HStack(spacing: 10) {
                    Image(systemName: "folder.fill").font(.title).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: folder.lastPathComponent).fontWeight(.medium)
                        Text(verbatim: folder.path).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .textSelection(.disabled)
                .onDrag { NSItemProvider(object: folder as NSURL) }
                Text("Or choose Load unpacked, press ⇧⌘G and paste the folder path.")
                    .font(.callout)
                HStack {
                    CopyButton(label: "Copy Path", value: folder.path)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                }
            } else {
                Text("2. Click Load unpacked and choose the extension folder.")
                Text("The extension folder was not found. For Homebrew, look for share/bookmarkbridge/ChromeExtension under your Homebrew prefix. For install.sh, look for ChromeExtension beside the app. For a source build, choose chrome/extension in the repository.")
            }
        }
        .textSelection(.enabled)
    }
}

struct CopyButton: View {
    let label: LocalizedStringKey
    let value: String
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : label) {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            copied = pasteboard.setString(value, forType: .string)
        }
        .task(id: copied) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = false
        }
    }
}

private extension SyncSheet {
    var title: LocalizedStringKey {
        switch self {
        case .conflicts, .choices: "Conflicts"
        case .contents: "Sync Contents"
        case .deletions: "Deletions"
        case .unmatched: "Items That Can’t Be Matched"
        case .uncertainCreate: "Unverified Item Creation in Chrome"
        }
    }
}

private struct ScopeSummary: View {
    @ObservedObject var model: PreviewModel
    let counts: SyncScopeCounts?
    @State private var unmatchedHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(Text("Sync Scope"))
            if let counts {
                SurfaceCard {
                    HStack(spacing: 0) {
                        metric(counts.syncedTotal, Text("In scope"), tint: .primary)
                        Rectangle().fill(DS.Palette.divider).frame(width: 1)
                        metric(counts.excluded, Text("Excluded by rules"), tint: .secondary)
                        Rectangle().fill(DS.Palette.divider).frame(width: 1)
                        if counts.unmatched > 0 {
                            Button { model.openSheet(.unmatched) } label: {
                                metric(counts.unmatched, Text("Unmatched"), tint: .orange, showChevron: true)
                                    .background(unmatchedHovered ? DS.Palette.rowHover : .clear)
                            }
                            .buttonStyle(.plain)
                            .onHover { unmatchedHovered = $0 }
                        } else {
                            metric(counts.unmatched, Text("Unmatched"), tint: .secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                }
            } else {
                Text("Counts appear once the sync contents are ready.").foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ value: Int, _ label: Text, tint: Color, showChevron: Bool = false) -> some View {
        VStack(alignment: .center, spacing: 4) {
            Text(value, format: .number).font(.title.weight(.semibold)).monospacedDigit().foregroundStyle(tint)
            HStack(spacing: 3) {
                label.font(.callout).foregroundStyle(.secondary)
                if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .center)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A sheet of the Sync page. While new contents are being made after its subject went away, it says so rather than show
/// what is gone, so nothing can be chosen or approved on outdated contents. The model closes it when no contents will come.
private struct SyncSheetView: View {
    @ObservedObject var model: PreviewModel
    let sheet: SyncSheet

    var body: some View {
        let available = model.canOpenSheet(sheet)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(sheet.title).font(.title3.weight(.semibold))
                Spacer()
                if available, sheet == .conflicts, let position = conflictPosition {
                    Text(verbatim: position).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Divider()
            ScrollView {
                Group {
                    if available { content } else {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Updating the contents…").foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button(sheet == .conflicts ? LocalizedStringKey("Later") : "Done") { model.sheet = nil }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(minWidth: 620, idealWidth: 760, minHeight: 360, idealHeight: 560)
    }

    /// Where the conflict on show stands among the conflicts being resolved, such as "1 / 3".
    private var conflictPosition: String? {
        guard let conflict = model.conflictToChoose, let conflicts = model.applyPlan?.sync?.preview?.conflicts else { return nil }
        let scope = model.conflictKindFilter.map { kind in conflicts.filter { $0.id.kind == kind } } ?? conflicts
        guard let index = scope.firstIndex(where: { $0.id == conflict.id }) else { return nil }
        return "\(index + 1) / \(scope.count)"
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .conflicts:
            if let conflict = model.conflictToChoose { ConflictView(model: model, conflict: conflict).id(conflict.id) }
        case .choices:
            if let preview = model.applyPlan?.sync?.preview { choices(preview) }
        case .contents: contents
        case .deletions: deletions
        case .unmatched: unmatched
        case .uncertainCreate:
            if let run = model.approvedRun, let batch = run.sync, let command = batch.chromePending {
                UncertainCreateReview(model: model, run: run, edit: batch.chromeEdits[batch.chromeIndex], command: command)
                    .id(command.operationID)
            }
        }
    }

    @ViewBuilder private var contents: some View {
        if let plan = model.applyPlan, let batch = plan.sync, let preview = batch.preview, let summary = model.syncSummary {
            VStack(alignment: .leading, spacing: 20) {
                if summary.hasChangeCounts {
                    VStack(alignment: .leading, spacing: 6) {
                        DestinationCounts(summary: summary, alreadyInBoth: batch.initial ? summary.alreadyInBoth : nil)
                        if plan.requiresLargeApproval, !model.paused {
                            Label("Many items will change. Approving the sync on the Sync page also approves these changes.", systemImage: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(BrowserSource.allCases, id: \.self) { destination in
                        let edits = destination == .safari ? batch.safariEdits : batch.chromeEdits
                        if !edits.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("To \(destination.label)").font(.headline)
                                EditList(changes: edits, destination: destination)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Scale of Changes").font(.headline)
                        impact(preview.safariImpact, destination: .safari)
                        impact(preview.chromeImpact, destination: .chrome)
                    }
                } else {
                    Text("Change counts appear once all conflicts and issues are resolved.")
                        .foregroundStyle(.secondary)
                }
                if model.paused {
                    recoveryIDs
                } else if !preview.conflicts.isEmpty, !preview.hasUnresolvedConflicts {
                    // Once every conflict is chosen, the conflicts item leaves the list, so the choices stay here where they can still change.
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Conflicts").font(.headline)
                        choices(preview)
                    }
                }
            }
        }
    }

    private func choices(_ preview: SyncPreview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(preview.conflicts) { conflict in GroupBox { ConflictView(model: model, conflict: conflict) } }
        }
    }

    private func impact(_ impact: SyncImpact, destination: BrowserSource) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("To \(destination.label)").fontWeight(.semibold)
            if impact.reachesCountLimit { Text("Review required for changes affecting 25 or more items.") }
            if impact.reachesPercentageLimit { Text("Review required for changes affecting at least 2 items and 10% of the original scope.") }
            if impact.addsMultipleToEmptyFolder { Text("Review required when adding several items to a browser with no items in scope.") }
            let percentage = impact.percentage?.formatted(.percent.precision(.fractionLength(0...2))) ?? String(localized: "No percentage")
            Text("Affected items: \(impact.affected) / Items in scope before apply: \(impact.existing) (\(percentage))")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var recoveryIDs: some View {
        if let changes = model.recoveryIDChanges {
            if changes.isEmpty {
                Text("Item IDs in scope match the sync baseline.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ID Differences from the Baseline (\(changes.count))").font(.headline)
                    ForEach(changes) { change in
                        let status = change.observed ? String(localized: "ID absent from baseline") : String(localized: "Baseline ID missing from latest read")
                        VStack(alignment: .leading) {
                            Text("\(change.browser.label) • \(status) • \(change.title) • \(change.externalID)")
                            if let url = change.url { Text(url) }
                        }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        } else {
            Text("Complete the first sync to compare item IDs with the sync baseline.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var deletions: some View {
        if let batch = model.applyPlan?.sync {
            let count = (batch.safariEdits + batch.chromeEdits).count { $0.kind == .deleted }
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(BrowserSource.allCases, id: \.self) { destination in
                        ForEach((destination == .safari ? batch.safariEdits : batch.chromeEdits).filter { $0.kind == .deleted }) { edit in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Delete from \(destination.label): \(edit.path.displayPath(for: destination))")
                                if let url = edit.before?.url { Text(verbatim: url).foregroundStyle(.secondary) }
                            }.padding(.vertical, 4)
                        }
                    }
                }
                .font(.callout).textSelection(.enabled)
                Toggle("Approve \(count) deletions", isOn: $model.deletesApproved).toggleStyle(.checkbox)
                if model.contentsChangedSinceReview {
                    Label("The contents changed. Review them again.", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder private var unmatched: some View {
        if let items = model.applyPlan?.sync?.preview?.unmatched {
            VStack(alignment: .leading, spacing: 0) {
                Text("These items are not synced because they can’t be paired one-to-one in the same folder. The app first pairs identical items, which are the same type and have the same title and URL, when each is the only one on its side. It then pairs the remaining items with similar items, which are the same type and have the same title or the same URL, when each is the only one on its side. If a browser has more than one identical item, delete the duplicates. Otherwise, change items so that each one has only one similar item in each browser. Then refresh bookmarks to pair them on the next sync.")
                    .foregroundStyle(.secondary).padding(.bottom, 8)
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Label("\(item.browser.label)  \(item.path.displayPath(for: item.browser))",
                              systemImage: item.node.url == nil ? "folder" : "bookmark")
                        if let url = item.node.url {
                            Text(url).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("Items inside: \(item.descendants)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .textSelection(.enabled)
                }
            }
        }
    }
}

private struct SettingsPage: View {
    @ObservedObject var model: PreviewModel
    @Binding var appearance: AppAppearance

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                TitledSection(title: Text("Appearance")) {
                    SurfaceCard {
                        InteractiveRow {
                            HStack {
                                Text("Appearance")
                                Spacer()
                                Picker("Appearance", selection: $appearance) {
                                    Text("System").tag(AppAppearance.system)
                                    Text("Light").tag(AppAppearance.light)
                                    Text("Dark").tag(AppAppearance.dark)
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .fixedSize()
                            }
                        }
                    }
                }
                TitledSection(title: Text("Chrome Connection")) {
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: 0) {
                            Group {
                                switch model.chromeProfiles {
                                case .unread:
                                    InteractiveRow {
                                        Text("Reading Chrome profiles…").foregroundStyle(.secondary)
                                    }
                                case .unreadable(let reason):
                                    InteractiveRow {
                                        Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                                    }
                                case .listed(let profiles) where profiles.isEmpty:
                                    ChromeExtensionSetup(onOpenFloatingGuide: { model.requestChromeExtensionGuide() })
                                        .padding(14)
                                case .listed:
                                    ChromeProfileList(model: model)
                                }
                            }
                            if let outcome = model.chromePairingOutcome {
                                HairlineDivider()
                                InteractiveRow {
                                    Text(outcome.message).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            if let error = model.chrome.error {
                                HairlineDivider()
                                InteractiveRow {
                                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                                }
                            }
                            if let connection = model.chromeConnection {
                                HairlineDivider()
                                InteractiveRow {
                                    Text("Installation ID  \(connection.installationID.uuidString)")
                                        .font(.caption).monospaced().foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                }
                TitledSection(title: Text("Open at Login")) {
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: 0) {
                            InteractiveRow {
                                HStack {
                                    Text("Open at Login")
                                    Spacer()
                                    Toggle("Open at Login", isOn: Binding(get: { model.loginEnabled }, set: { value in Task { await model.setLoginEnabled(value) } }))
                                        .labelsHidden()
                                        .toggleStyle(.switch)
                                        .controlSize(.small)
                                }
                            }
                            let needsSystemSettings = model.loginStatus == .requiresApproval
                            if needsSystemSettings || model.loginError != nil {
                                HairlineDivider()
                                InteractiveRow {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            if needsSystemSettings { Text(model.loginDescription).font(.callout).foregroundStyle(.secondary) }
                                            if let error = model.loginError { Text(error).font(.callout).foregroundStyle(.red) }
                                        }
                                        Spacer()
                                        Button("Login Items…") { model.openLoginSettings() }
                                            .buttonStyle(.linearSmallSecondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 840)
            .padding(DS.Space.xl)
            .frame(maxWidth: .infinity)
        }
        .onAppear { model.refreshLoginStatus() }
        .task { await model.refreshChromeProfiles() }
    }
}

/// Fixed folder pairs synced between Safari and Chrome.
private struct SyncedFoldersSection: View {
    let counts: SyncScopeCounts?

    var body: some View {
        TitledSection(title: Text("Synced Folders")) {
            SurfaceCard {
                Grid(horizontalSpacing: DS.Space.md, verticalSpacing: 0) {
                    pair(.bar, safari: "Favorites", chrome: "Bookmarks Bar")
                    HairlineDivider().gridCellUnsizedAxes(.horizontal)
                    pair(.menu, safari: "Bookmarks Menu", chrome: "Other Bookmarks")
                }
                .padding(.horizontal, DS.Space.md)
            }
        }
    }

    private func pair(_ root: SyncRoot, safari: LocalizedStringKey, chrome: LocalizedStringKey) -> some View {
        GridRow {
            Label(safari, systemImage: "folder")
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.left.arrow.right")
                .font(.caption)
                .foregroundStyle(.secondary)
            Label(chrome, systemImage: "folder")
                .frame(maxWidth: .infinity, alignment: .leading)
            if let count = counts?.synced[root] {
                CountPill(text: String(localized: "\(count) items"))
                    .gridColumnAlignment(.trailing)
            }
        }
        .padding(.vertical, 9)
    }
}

private struct IgnoreRulesView: View {
    @ObservedObject var model: PreviewModel
    let rules: [SyncIgnoreRule]
    /// Items each rule leaves out, nil while there are no current contents to count them in.
    let counts: [SyncIgnoreRule: Int]?
    @State private var pattern = ""
    @FocusState private var patternFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rules, id: \.self) { rule in
                InteractiveRow {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: rule.symbol).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.label).textSelection(.enabled)
                            Text(rule.explanation).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let count = counts?[rule] {
                            CountPill(text: String(localized: "\(count) items"), tint: .orange)
                        }
                        Button("Sync Again") { Task { await model.editIgnoreRule(rule, adding: false) } }
                            .buttonStyle(.linearGhost)
                            .accessibilityLabel(String(localized: "Sync “\(rule.label)” Again"))
                    }
                }
                HairlineDivider()
            }
            if model.approvedRun != nil {
                InteractiveRow {
                    Text("Finish or cancel the approved sync to edit rules.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HairlineDivider()
            }
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                Text("Right-click an item in Bookmarks to exclude it.").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: DS.Space.sm) {
                    Text("URL or Domain").foregroundStyle(.secondary)
                    TextField("URL or Domain", text: $pattern, prompt: Text(verbatim: "*.example.com"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .focused($patternFocused)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background {
                            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                                .fill(DS.Palette.controlFill)
                                .strokeBorder(patternFocused ? Color.accentColor : DS.Palette.border,
                                              lineWidth: patternFocused ? 1.5 : 1)
                        }
                    Button("Add") {
                        Task { if await model.addIgnorePattern(pattern) { pattern = "" } }
                    }
                    .buttonStyle(.linearPrimary)
                    .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(String(localized: "Add URL or Domain Exclusion"))
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(!model.canEditIgnoreRules)
    }
}

private extension SyncIgnoreRule {
    var symbol: String {
        switch self {
        case .folder: "folder"
        case .url, .literalURL: "link"
        case .domain: "globe"
        }
    }

    var explanation: String {
        switch self {
        case .folder: String(localized: "The folder and everything in it")
        case .url: String(localized: "Bookmarks with a matching URL")
        case .literalURL: String(localized: "Bookmarks with this exact URL, including asterisks")
        case .domain(let domain) where domain.hasPrefix("*."): String(localized: "Bookmarks on subdomains of this domain")
        case .domain: String(localized: "Bookmarks on this domain")
        }
    }
}

/// A heading above the cards it covers, using the quiet Linear-style section header hierarchy.
private struct TitledSection<Content: View>: View {
    let title: Text
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(title)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChangeSummary: View {
    let counts: [ChangeKind: Int]

    init(kinds: [ChangeKind]) { counts = Dictionary(grouping: kinds, by: { $0 }).mapValues(\.count) }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(ChangeKind.allCases, id: \.self) { kind in
                if let count = counts[kind] { ChangeBadge(kind, count: count) }
            }
        }
    }
}

private struct ChangeBadge: View {
    let kind: ChangeKind
    let count: Int?

    init(_ kind: ChangeKind, count: Int? = nil) {
        self.kind = kind
        self.count = count
    }

    var body: some View {
        let label = count.map { "\(kind.label) \($0)" } ?? kind.label
        switch kind {
        case .added: StatusBadge(label, icon: "plus.circle", color: .green)
        case .updated: StatusBadge(label, icon: "pencil.circle", color: .blue)
        case .moved: StatusBadge(label, icon: "arrow.right.circle", color: .purple)
        case .reordered: StatusBadge(label, icon: "arrow.up.arrow.down", color: .teal)
        case .deleted: StatusBadge(label, icon: "minus.circle", color: .red)
        }
    }
}

private struct StatusBadge: View {
    let title: String
    let icon: String
    let color: Color

    init(_ title: String, icon: String, color: Color) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        Label {
            Text(title).foregroundStyle(.primary)
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(color.opacity(0.13), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 1))
        .fixedSize()
    }
}

private struct EditList: View {
    let changes: [SyncEdit]
    let destination: BrowserSource

    var body: some View {
        ForEach(changes) { change in
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ChangeBadge(change.kind)
                    Text(change.path.displayPath(for: destination)).font(.headline).foregroundStyle(.primary)
                }
                if let move = change.movePaths {
                    Text("Previous parent folder  \(move.before.displayPath(for: destination))")
                    Text("New parent folder  \(move.after.displayPath(for: destination))")
                }
                if let before = change.before {
                    Text("Before  \(before.title) • \(before.url ?? String(localized: "Folder")) • Position \(before.position + 1)")
                }
                if let after = change.after {
                    Text("After  \(after.title) • \(after.url ?? String(localized: "Folder")) • Position \(after.position + 1)")
                }
            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

/// One conflict: its kind and location, then what each browser has, in a column under the button that keeps that version.
private struct ConflictView: View {
    @ObservedObject var model: PreviewModel
    let conflict: SyncConflict
    @State private var showsFullOrder = false

    private static let movedSymbol = "arrow.up.arrow.down"
    private static let onlySymbol = "plus.circle"

    var body: some View {
        let collapsed = orderDiff(collapsing: true)
        let diff = showsFullOrder ? orderDiff(collapsing: false) : collapsed
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(conflict.id.kind.label).fontWeight(.semibold)
                Spacer()
                if let diff { Text("Differences: \(diff.differences)").foregroundStyle(.secondary) }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                GridRow {
                    ForEach(BrowserSource.allCases, id: \.self) { source in
                        cell(source) {
                            VStack(alignment: .leading, spacing: 6) {
                                Button { model.chooseConflict(conflict.id, browser: source) } label: {
                                    Label("Use \(source.label)", systemImage: conflict.choice == source ? "checkmark.circle.fill" : "circle")
                                }
                                .disabled(conflict.choice == source)
                                Text(source.label).font(.headline)
                                // The two paths differ at least in the root name, and can differ further when only one browser moved or renamed a folder.
                                let path = (source == .safari ? conflict.safariPath : conflict.chromePath).displayPath(for: source)
                                Text(path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
                            }.padding(.vertical, 4)
                        }
                    }
                }
                if let diff { orderRows(diff) } else { contentRows }
            }
            .font(.callout)
            .textSelection(.enabled)
            if let collapsed {
                HStack(spacing: 16) {
                    Label("Different position", systemImage: Self.movedSymbol).foregroundStyle(.orange)
                    Label("Only in this browser", systemImage: Self.onlySymbol).foregroundStyle(.teal)
                    Spacer()
                    if collapsed.rows.contains(where: { if case .sameRun = $0 { true } else { false } }) {
                        Toggle("Show Full Order", isOn: $showsFullOrder).toggleStyle(.checkbox)
                    }
                }
                .font(.caption)
            }
        }
    }

    private func orderDiff(collapsing: Bool) -> OrderDiff? {
        guard case let .order(safari, chrome) = conflict.contents else { return nil }
        return OrderDiff(safari: safari, chrome: chrome, collapsing: collapsing)
    }

    private func orderRows(_ diff: OrderDiff) -> some View {
        ForEach(Array(diff.rows.enumerated()), id: \.offset) { _, row in
            GridRow {
                ForEach(BrowserSource.allCases, id: \.self) { source in
                    switch row {
                    case let .same(safariPosition, safariItem, chromePosition, chromeItem):
                        cell(source) {
                            source == .safari ? orderItem(safariItem, position: safariPosition) : orderItem(chromeItem, position: chromePosition)
                        }
                    case let .moved(side, position, item) where side == source:
                        cell(source, tint: .orange) { orderItem(item, position: position, mark: Self.movedSymbol, tint: .orange) }
                    case let .only(side, position, item) where side == source:
                        cell(source, tint: .teal) { orderItem(item, position: position, mark: Self.onlySymbol, tint: .teal) }
                    case .moved, .only:
                        cell(source) { Text(verbatim: "—").foregroundStyle(.tertiary) }
                    case .sameRun(let count):
                        cell(source) { Label("Same order: \(count) items", systemImage: "ellipsis").foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    /// URLs are left to the tooltip so that a long URL does not widen the row.
    private func orderItem(_ item: SyncConflict.Item, position: Int, mark: String? = nil, tint: Color = .primary) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: "\(position + 1)").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 22, alignment: .trailing)
            Label(item.title, systemImage: item.url == nil ? "folder" : "bookmark").lineLimit(1)
            Spacer(minLength: 0)
            if let mark { Image(systemName: mark).foregroundStyle(tint) }
        }
        .help(item.url ?? "")
    }

    @ViewBuilder private var contentRows: some View {
        GridRow {
            ForEach(BrowserSource.allCases, id: \.self) { source in
                cell(source) { content(in: source).padding(.vertical, 4) }
            }
        }
    }

    @ViewBuilder private func content(in source: BrowserSource) -> some View {
        switch conflict.contents {
        case let .title(safari, chrome):
            value("Title", source == .safari ? safari : chrome)
        case let .url(safari, chrome):
            value("URL", source == .safari ? safari : chrome)
        case let .parent(safari, chrome):
            value("Destination", source == .safari ? safari.safariDisplayPath() : chrome)
        case let .deletion(deletedIn, _) where deletedIn == source:
            Label("Delete the item", systemImage: "trash")
        case let .deletion(_, kept):
            VStack(alignment: .leading, spacing: 2) {
                Label(kept.title, systemImage: kept.url == nil ? "folder" : "bookmark")
                if let url = kept.url { Text(url).font(.caption).foregroundStyle(.secondary) }
            }
        case let .subtree(deletedIn) where deletedIn == source:
            Label("Delete the folder and its contents", systemImage: "trash")
        case .subtree:
            Label("Keep the folder and its contents", systemImage: "folder")
        case .order:
            EmptyView()
        }
    }

    private func value(_ heading: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(heading).font(.caption).foregroundStyle(.secondary)
            Text(value)
        }
    }

    /// Each cell carries its column's background, so the chosen version reads as one column. `tint` marks a differing row.
    private func cell(_ source: BrowserSource, tint: Color? = nil, @ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 8).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint?.opacity(0.12) ?? .clear)
            .background(conflict.choice == source ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
    }
}

private extension String {
    func displayPath(for source: BrowserSource) -> String {
        source == .safari ? safariDisplayPath() : self
    }

    func safariDisplayPath() -> String {
        for (root, title) in [("BookmarksBar", String(localized: "Favorites")), ("BookmarksMenu", String(localized: "Bookmarks Menu"))] {
            if self == root || hasPrefix(root + " / ") {
                return title + dropFirst(root.count)
            }
        }
        return self
    }
}

private struct UncertainCreateReview: View {
    @ObservedObject var model: PreviewModel
    let run: ApplyPlan
    let edit: SyncEdit
    let command: ChromeCommand
    @State private var finding = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                UncertainCreateEvidence(path: edit.path, command: command)
                Text("Operation ID  \(command.operationID.uuidString)").font(.caption).textSelection(.enabled)
            }
            Text("Find the temporary title and affected item in Chrome. Record whether you found the item and how you handled it. Closing this plan stops changes until new contents are approved.")
            TextField("Findings from Chrome", text: $finding, axis: .vertical)
            Button("Record Findings and Close Plan for Review") {
                Task { await model.closeUncertainCreate(runID: run.id, operationID: command.operationID, finding: finding) }
            }.disabled(model.busyApplying || finding.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

private struct UncertainCreateEvidence: View {
    let path: String
    let command: ChromeCommand

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Affected item  \(path)")
            if let url = command.url { Text(url) }
            Text("Last confirmed step • The Chrome extension recorded the creation attempt")
            Text("Temporary title  \(command.title)")
        }.font(.caption).textSelection(.enabled)
    }
}

/// The Chrome profiles with the extension, each with what can be done with it. Changing a connection that exists asks first,
/// in words that match what happens. Reconnect is offered only while the connection has a problem.
private struct ChromeProfileList: View {
    @ObservedObject var model: PreviewModel
    @State private var change: Change?

    private struct Change: Identifiable {
        let profile: ChromeProfile
        let reconnecting: Bool
        var id: String { profile.directory }
    }

    var body: some View {
        if case .listed(let profiles) = model.chromeProfiles {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(profiles.enumerated()), id: \.element.id) { index, profile in
                    if index > 0 { HairlineDivider() }
                    InteractiveRow {
                        HStack(spacing: 10) {
                            if profiles.count == 1 { Text("Profile").foregroundStyle(.secondary) }
                            row(profile)
                        }
                    }
                }
                if !model.canChangeChromeConnection {
                    HairlineDivider()
                    InteractiveRow {
                        Text("Finish or cancel the approved sync to change the profile.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .confirmationDialog(change.map { confirmation($0) } ?? "", isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }),
                                titleVisibility: .visible, presenting: change) { change in
                Button(change.reconnecting ? "Reconnect" : "Sync with This Profile") {
                    Task { await model.connectChrome(to: change.profile.directory) }
                }
            }
        }
    }

    @ViewBuilder private func row(_ profile: ChromeProfile) -> some View {
        let connected = model.chromeConnection?.profileDirectory == profile.directory
        let connecting = model.chromePairing.map { $0.isWaiting && $0.profileDirectory == profile.directory } ?? false
        StatusDot(color: connected ? (model.chromeConnectionNeedsRepair ? .orange : .green) : .secondary.opacity(0.35))
        Text(profile.name).fontWeight(connected ? .medium : .regular)
        if connected, let contact = model.chromeLastContact {
            Text("Last contact  \(contact.shortDisplay)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
        Spacer()
        if connecting {
            ProgressView().controlSize(.small)
            Text("Connecting…").font(.callout).foregroundStyle(.secondary)
        } else if connected {
            if model.chromeConnectionNeedsRepair {
                Button("Reconnect") { choose(profile, reconnecting: true) }
                    .buttonStyle(.linearSmallSecondary)
                    .disabled(!model.canChangeChromeConnection)
            }
        } else {
            Button("Sync with This Profile") { choose(profile, reconnecting: false) }
                .buttonStyle(.linearSmallSecondary)
                .disabled(!model.canChangeChromeConnection)
        }
    }

    private func choose(_ profile: ChromeProfile, reconnecting: Bool) {
        if model.chromeConnection == nil { Task { await model.connectChrome(to: profile.directory) } }
        else { change = Change(profile: profile, reconnecting: reconnecting) }
    }

    private func confirmation(_ change: Change) -> String {
        change.reconnecting
            ? String(localized: "Reconnect to “\(change.profile.name)”? If the same extension replies, sync continues as it is. If you reinstalled the extension and a new one replies, sync starts again from a first sync, and exclusion rules are not carried over.")
            : String(localized: "Sync with “\(change.profile.name)”? Sync starts again from a first sync, and exclusion rules are not carried over.")
    }
}
