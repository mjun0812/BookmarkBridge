import SwiftUI

struct PreviewView: View {
    @ObservedObject var model: PreviewModel
    @State private var differencesOnly = false
    var body: some View {
        VStack(spacing: 0) {
            if model.sample || model.paused || model.startupError != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if model.sample {
                        Label("Sample Mode • Showing bundled bookmarks", systemImage: "doc.on.doc")
                            .foregroundStyle(.secondary)
                    }
                    if model.paused {
                        Label("Sync paused", systemImage: "pause.circle")
                            .foregroundStyle(.orange)
                    }
                    if let error = model.startupError {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
            TabView {
                bookmarkTrees.tabItem { Label("Bookmark Trees", systemImage: "folder") }
                HSplitView {
                    ChangesPane(source: .safari, state: model.safari)
                    ChangesPane(source: .chrome, state: model.chrome)
                }.tabItem { Label("Changes Since Last Read", systemImage: "clock.arrow.circlepath") }
                SyncPane(model: model).tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }
            }
        }
        .toolbar {
            Button { Task { await model.refreshSafari() } } label: {
                Label("Refresh Safari", systemImage: "arrow.clockwise")
            }
        }
    }

    @ViewBuilder private var bookmarkTrees: some View {
        let canCompare = model.safari.canPreview && model.chrome.canPreview
        VStack(alignment: .leading, spacing: 0) {
            Toggle("Show Differences Only", isOn: Binding(get: { canCompare && differencesOnly }, set: { differencesOnly = $0 }))
                .toggleStyle(.switch).disabled(!canCompare)
                .padding(.horizontal, 20).padding(.vertical, 10)
            if canCompare, differencesOnly,
               let safari = model.safari.observation?.current, let chrome = model.chrome.observation?.current {
                let diff = CrossBrowserComparison.diff(safari: safari, chrome: chrome)
                if diff.safari.isEmpty && diff.chrome.isEmpty {
                    ContentUnavailableView("No differences", systemImage: "checkmark.circle")
                } else {
                    HSplitView {
                        BrowserPane(source: .safari, state: model.safari, diff: diff, editor: model)
                        BrowserPane(source: .chrome, state: model.chrome, diff: diff)
                    }
                }
            } else {
                HSplitView {
                    BrowserPane(source: .safari, state: model.safari, diff: nil, editor: model)
                    BrowserPane(source: .chrome, state: model.chrome, diff: nil)
                }
            }
        }
        .alert("Could Not Edit Safari Bookmarks", isPresented: Binding(get: { model.editError != nil }, set: { if !$0 { model.editError = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.editError ?? "")
        }
    }
}

private struct SourceHeader: View {
    let source: BrowserSource
    let state: SourceViewState
    @Environment(\.openURL) private var openURL
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(source.label).font(.title2.weight(.semibold))
            HStack(spacing: 10) {
                Label(state.status, systemImage: statusIcon)
                    .foregroundStyle(state.phase == .failed ? (state.pendingDrop == nil ? Color.red : .orange) : .secondary)
                if let observation = state.observation {
                    Text("Items: \(observation.current.nodes.count) • \(observation.current.observedAt.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
            }.font(.callout)
            if let error = state.error { Text(error).foregroundStyle(.red).font(.callout).textSelection(.enabled) }
            if state.phase == .failed && state.needsFullDiskAccess {
                Button("Open Full Disk Access Settings") {
                    openURL(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                }
            }
        }
    }

    private var statusIcon: String {
        switch state.phase {
        case .fresh: return "checkmark.circle"
        case .waiting, .saved, .loading: return "clock"
        case .failed: return "exclamationmark.triangle"
        }
    }
}

private struct TreeItem: Identifiable {
    let node: BookmarkNode
    let children: [TreeItem]?
    var id: UUID { node.id }

    static func roots(_ snapshot: BrowserSnapshot, keeping visible: Set<UUID>? = nil) -> [TreeItem] {
        let grouped = Dictionary(grouping: snapshot.nodes.filter { visible?.contains($0.id) ?? true }, by: \.parentID)
        func items(_ parent: UUID?) -> [TreeItem] {
            (grouped[parent] ?? []).sorted { $0.position < $1.position }.map {
                TreeItem(node: $0, children: $0.url == nil ? items($0.id) : nil)
            }
        }
        return items(nil)
    }
}

private struct BrowserPane: View {
    let source: BrowserSource
    let state: SourceViewState
    /// When set, only the differing items of this browser and their ancestors are shown.
    let diff: CrossBrowserDiff?
    /// Set for Safari, whose rows can be edited by hand.
    var editor: PreviewModel? = nil
    @State private var deleting: BookmarkNode?
    @State private var folderParent: BookmarkNode?
    @State private var folderName = ""

    var body: some View {
        // Reordering needs every sibling in view, and the differences-only tree hides some of them.
        let menu = editor.map { model in
            SafariEditMenu(model: model, reorder: diff == nil, delete: { deleting = $0 },
                           createFolder: { folderName = ""; folderParent = $0 })
        }
        VStack(alignment: .leading) {
            SourceHeader(source: source, state: state)
            if let snapshot = state.observation?.current {
                if !state.canPreview { Text("Showing last saved data").foregroundStyle(.orange) }
                if let diff {
                    let differing = source == .safari ? diff.safari : diff.chrome
                    if differing.isEmpty {
                        ContentUnavailableView("No differing items in \(source.label)", systemImage: "checkmark.circle")
                    } else {
                        List(TreeItem.roots(snapshot, keeping: diff.visibleNodeIDs(in: snapshot))) { item in
                            DifferenceTreeRow(item: item, source: source, differing: differing, menu: menu)
                        }
                    }
                } else {
                    List {
                        OutlineGroup(TreeItem.roots(snapshot), children: \.children) { item in
                            TreeRow(node: item.node, source: source, counts: nil, menu: menu)
                        }
                    }
                }
            } else {
                Spacer()
                Text(source == .chrome ? String(localized: "Use the Chrome extension to read and send bookmarks to the app.") : String(localized: "Refresh Safari bookmarks."))
                Spacer()
            }
        }.padding().frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("Delete from Safari?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { node in
            Button("Delete", role: .destructive) { Task { await editor?.editSafari(.delete(id: node.externalID)) } }
            Button("Cancel", role: .cancel) {}
        } message: { node in
            Text(deletionMessage(node))
        }
        .alert("New Folder", isPresented: Binding(get: { folderParent != nil }, set: { if !$0 { folderParent = nil } }),
               presenting: folderParent) { parent in
            TextField("Name", text: $folderName)
            Button("Create") { Task { await editor?.editSafari(.createFolder(parentID: parent.externalID, title: folderName)) } }
                .disabled(folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: { parent in
            Text("The folder is added at the end of “\(displayTitle(parent))”.")
        }
    }

    private func deletionMessage(_ node: BookmarkNode) -> String {
        let title = displayTitle(node)
        guard node.url == nil, let snapshot = state.observation?.current else {
            return String(localized: "“\(title)” will be deleted from Safari. Chrome deletes it only after you approve the deletion in a sync preview.")
        }
        let count = ChromePlanner.descendants(node, in: snapshot).count
        return String(localized: "“\(title)” and the \(count) items in it will be deleted from Safari. Chrome deletes them only after you approve the deletion in a sync preview.")
    }

    private func displayTitle(_ node: BookmarkNode) -> String { node.title.isEmpty ? source.label : node.title }
}

/// The context menu of a Safari row. Deletion and new folders go through the pane's confirmation and name prompts.
private struct SafariEditMenu {
    let model: PreviewModel
    let reorder: Bool
    let delete: (BookmarkNode) -> Void
    let createFolder: (BookmarkNode) -> Void
}

// OutlineGroup cannot take expansion state from outside, so the filtered tree is drawn recursively to start fully expanded.
private struct DifferenceTreeRow: View {
    let item: TreeItem
    let source: BrowserSource
    let differing: [UUID: CrossBrowserDiff.Counts]
    let menu: SafariEditMenu?
    @State private var expanded = true
    var body: some View {
        if let children = item.children {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(children) { DifferenceTreeRow(item: $0, source: source, differing: differing, menu: menu) }
            } label: {
                TreeRow(node: item.node, source: source, counts: differing[item.id], menu: menu)
            }
        } else {
            TreeRow(node: item.node, source: source, counts: differing[item.id], menu: menu)
        }
    }
}

private struct TreeRow: View {
    let node: BookmarkNode
    let source: BrowserSource
    let counts: CrossBrowserDiff.Counts?
    let menu: SafariEditMenu?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Label(node.title.isEmpty ? source.label : title, systemImage: node.url == nil ? "folder" : "bookmark")
                if let counts {
                    Group {
                        switch (counts.safari, counts.chrome) {
                        case (_, 0): Text("Safari only")
                        case (0, _): Text("Chrome only")
                        default: Text("Safari \(counts.safari) / Chrome \(counts.chrome)")
                        }
                    }
                    .font(.caption.weight(.medium)).foregroundStyle(.orange)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(.orange.opacity(0.12), in: Capsule())
                }
            }
            if let url = node.url { Text(url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }.padding(.vertical, 3)
        .contextMenu {
            if let menu {
                let options = menu.model.safariEditOptions(for: node)
                Button("Delete…") { menu.delete(node) }.disabled(!options.delete)
                if menu.reorder {
                    Button("Move Up") { Task { await menu.model.editSafari(.moveUp(id: node.externalID)) } }.disabled(!options.moveUp)
                    Button("Move Down") { Task { await menu.model.editSafari(.moveDown(id: node.externalID)) } }.disabled(!options.moveDown)
                }
                if node.url == nil {
                    Button("New Folder…") { menu.createFolder(node) }.disabled(!options.createFolder)
                }
            }
        }
    }

    private var title: String {
        source == .safari && node.protectedRoot ? node.title.safariDisplayPath() : node.title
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
                    ContentUnavailableView("No changes since last read", systemImage: "checkmark.circle",
                                           description: Text("The first read sets the starting point. Each later read is compared with the one before it."))
                } else {
                    ChangeSummary(kinds: changes.map(\.kind))
                    List(changes) { change in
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
                Text("The change preview will resume after a successful read.")
                Spacer()
            }
        }.padding().frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func observedValue(_ label: String, node: BookmarkNode, snapshot: BrowserSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(label)  \(snapshot.path(for: node).displayPath(for: source)) • Position \(node.position + 1)")
            if let url = node.url { Text(url) }
        }.font(.caption).foregroundStyle(.secondary)
    }
}

private struct SyncLogPage: View {
    let log: SyncEventLog?
    @State private var entries: [SyncLogEntry]?
    @State private var loadFailed = false
    @State private var retry = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sync Log").font(.title2.weight(.semibold))
                Text("Reads, holds, and results are shown newest first. See Operation History for plan details and recovery backups.")
                    .foregroundStyle(.secondary)
            }.padding(20)
            if log == nil {
                ContentUnavailableView("Could not open the sync log", systemImage: "exclamationmark.circle",
                                       description: Text("Check the app storage location."))
            } else if loadFailed {
                ContentUnavailableView {
                    Label("Could not load the sync log", systemImage: "exclamationmark.circle")
                } actions: {
                    Button("Reload") { retry += 1 }
                }
            } else if let entries {
                if entries.isEmpty {
                    ContentUnavailableView("No sync events yet", systemImage: "clock",
                                           description: Text("Events will appear here after a browser is read."))
                } else {
                    List(entries) { entry in
                        let text = entry.event.text
                        HStack(alignment: .top, spacing: 16) {
                            Text(entry.date, format: .dateTime.year().month().day().hour().minute().second())
                                .monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 180, alignment: .leading)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(text.title).fontWeight(.medium)
                                if let detail = text.detail { Text(detail).foregroundStyle(.secondary) }
                                if let planID = entry.planID {
                                    Text("Plan ID  \(planID.uuidString)").font(.caption).foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }.padding(.vertical, 4)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.task(id: retry) {
            guard let log else { return }
            loadFailed = false
            do {
                for try await value in log.updates() { entries = value }
            } catch {
                if !Task.isCancelled { loadFailed = true }
            }
        }
    }
}

private struct SyncPane: View {
    private enum Section: CaseIterable {
        case preview, folders, history, log

        var title: LocalizedStringKey {
            switch self {
            case .preview: "Preview"
            case .folders: "Managed Folders"
            case .history: "Operation History"
            case .log: "Sync Log"
            }
        }
    }

    @ObservedObject var model: PreviewModel
    @State private var section = Section.preview
    @State private var showConnectionDetails = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Sync View", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if let date = model.lastSyncedAt {
                    Label("Last sync  \(date.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            if section == .log {
                SyncLogPage(log: model.syncEvents)
            } else if model.sample {
                ContentUnavailableView("Set up sync", systemImage: "doc.on.doc",
                                       description: Text("Connect both browsers in regular mode and select managed folders."))
            } else {
                if let message = model.applyMessage {
                    Label(message, systemImage: "info.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .font(.callout).textSelection(.enabled)
                    Divider()
                }
                switch section {
                case .preview: previewPage
                case .folders: folderPage
                case .history: historyPage
                case .log: EmptyView()
                }
            }
        }.task { await model.restoreApplyState() }
    }

    private var previewPage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Sync Preview").font(.title2.weight(.semibold))
                    Spacer()
                    let previewButton = Button {
                        Task { await model.previewSync() }
                    } label: {
                        Label("Create Sync Preview", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(!model.canPreviewSync)
                    if model.applyPlan == nil {
                        previewButton.buttonStyle(.borderedProminent)
                    } else {
                        previewButton.buttonStyle(.bordered)
                    }
                }
                ForEach(BrowserSource.allCases, id: \.self) { browser in
                    if let pending = model.pendingDrop(for: browser) {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Items missing from \(browser.label) since the last read: \(pending.drop.removedIDs.count).")
                                if let count = pending.drop.managedRemovalCount(scope: model.scope, installationID: pending.installationID) {
                                    Text("Missing items in the managed folder: \(count).").fontWeight(.semibold)
                                } else {
                                    Text("No managed folder has been approved for this acquisition.")
                                }
                                Button("Confirm Deletion and Save Backup Before Read") {
                                    Task { await model.confirmDrop(for: browser, id: pending.drop.id) }
                                }.disabled(model.busyApplying)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Label("Deletion confirmation required", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }

                if let active = model.applyHistory.first(where: { $0.status == "prepared" }) {
                    GroupBox {
                        if let batch = active.sync, batch.uncertainCreateAttempt != nil, let command = batch.chromePending {
                            UncertainCreateReview(model: model, run: active, edit: batch.chromeEdits[batch.chromeIndex], command: command)
                                .id(command.operationID)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(active.sync == nil
                                     ? String(localized: "To resume the approved plan, use the sync check button in the Chrome extension.")
                                     : String(localized: "Changes will be applied on the next Chrome read. To check now, use the sync check button in the extension."))
                                if model.safariWritebackEnabled {
                                    Text("Quit Safari if the plan includes changes to Safari.")
                                        .foregroundStyle(.secondary)
                                }
                                Button("Cancel Approved Plan", role: .destructive) { Task { await model.cancelSync() } }
                                    .disabled(model.busyApplying)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } label: {
                        Label("Approved Sync Plan", systemImage: "clock")
                    }
                }
                if let plan = model.applyPlan, let batch = plan.sync, let preview = batch.preview {
                    syncPreview(plan, batch: batch, preview: preview)
                } else if BrowserSource.allCases.allSatisfy({ model.pendingDrop(for: $0) == nil }),
                          !model.applyHistory.contains(where: { $0.status == "prepared" }) {
                    if model.canReviewSync && !model.selectionMatchesScope {
                        ContentUnavailableView {
                            Label("Set up managed folders", systemImage: "folder.badge.gearshape")
                        } description: {
                            Text("Choose a folder in each browser and approve the pairing.")
                        } actions: {
                            Button("Open Managed Folders") { section = .folders }
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        ContentUnavailableView("No preview yet", systemImage: "list.bullet.clipboard",
                                               description: Text(model.canReviewSync
                                                   ? String(localized: "Create a preview to review the changes and where they will be applied.")
                                                   : model.syncStatus))
                            .frame(maxWidth: .infinity, minHeight: 280)
                    }
                }
            }.padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.paused, let plan = model.applyPlan, let batch = plan.sync, let preview = batch.preview {
                approvalBar(plan, batch: batch, preview: preview)
            }
        }
    }

    private var folderPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Managed Folders").font(.title2.weight(.semibold))
                Text("Choose one folder to sync in each browser.")
                    .foregroundStyle(.secondary)
                if let safari = model.safari.observation?.current, let chrome = model.chrome.observation?.current {
                    GroupBox("Folders to Sync") {
                        VStack(alignment: .leading, spacing: 12) {
                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                                GridRow {
                                    Text("Safari").fontWeight(.medium)
                                    Picker("Safari Managed Folder", selection: $model.safariFolder) {
                                        Text("Select a Folder").tag("")
                                        ForEach(safari.nodes.filter { $0.url == nil && !$0.protectedRoot }) { node in
                                            Text(safari.path(for: node).safariDisplayPath()).tag(node.externalID)
                                        }
                                    }.labelsHidden().frame(width: 420, alignment: .leading)
                                }
                                GridRow {
                                    Text("Chrome").fontWeight(.medium)
                                    Picker("Chrome Managed Folder", selection: $model.chromeFolder) {
                                        Text("Select a Folder").tag("")
                                        ForEach(chrome.nodes.filter { $0.url == nil && !$0.protectedRoot && $0.unmodifiable != true }) { node in
                                            Text(chrome.path(for: node)).tag(node.externalID)
                                        }
                                    }.labelsHidden().frame(width: 420, alignment: .leading)
                                }
                            }
                            .disabled(model.busyApplying || model.previewingSync)
                            HStack {
                                Button("Approve Folder Pairing") { Task { await model.approveFolders() } }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!model.canReviewSync || model.previewingSync || model.safariFolder.isEmpty || model.chromeFolder.isEmpty)
                                if model.selectionMatchesScope {
                                    Button("Open Preview") { section = .preview }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Label("Refresh Safari and send bookmarks from the Chrome extension.",
                          systemImage: "info.circle").foregroundStyle(.secondary)
                }
                if let scope = model.scope {
                    scopeSummary(String(localized: "Approved Managed Folders"), scope: scope, safari: model.safari.observation?.current,
                                 chrome: model.installationID == scope.installationID ? model.chrome.observation?.current : nil)
                    IgnoreRulesView(model: model, rules: scope.ignore?.rules ?? []).id(scope.id)
                }
                DisclosureGroup("Chrome Connection Details", isExpanded: $showConnectionDetails) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            TextField("Chrome Profile Key", text: $model.profileInput)
                                .font(.system(.body, design: .monospaced))
                            Button("Select") { Task { await model.selectProfile() } }
                        }.frame(maxWidth: 460)
                        Text("Set the same key in the Chrome extension’s connection settings, then send bookmarks to the app.")
                            .foregroundStyle(.secondary)
                        Text("Selected key  \(model.profile)").textSelection(.enabled)
                        if let error = model.chrome.error {
                            Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                        }
                        if let identity = model.installationID {
                            Text("Connected extension ID  \(identity.uuidString)").textSelection(.enabled)
                        }
                        if let scope = model.scope {
                            Text("Approved extension ID  \(scope.installationID.uuidString)").textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.callout)
                    .padding(.top, 8)
                }.padding(.leading, 24)
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var historyPage: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Operation History").font(.title2.weight(.semibold))
                    Text("See the results and recovery backups for each plan. The Sync Log shows the events leading up to each result.")
                        .foregroundStyle(.secondary)
                    Text("Backups normally retain up to 30 versions and 100 MiB of snapshots. Evidence for unresolved operations is kept.")
                        .foregroundStyle(.secondary)
                }
                if model.applyHistory.isEmpty {
                    ContentUnavailableView("No operation history yet", systemImage: "clock",
                                           description: Text("Approved sync plans and their pre-apply backups will appear here."))
                        .frame(maxWidth: .infinity, minHeight: 280)
                }
                ForEach(model.applyHistory) { run in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            scopePaths(safari: run.scope.safariPath, chrome: run.scope.chromePath)
                            if let batch = run.sync {
                                changeCounts(batch.safariEdits.map(\.kind), destination: .safari)
                                changeCounts(batch.chromeEdits.map(\.kind), destination: .chrome)
                            } else {
                                changeCounts(run.operations.map { $0.before == nil ? .added : .updated }, destination: .chrome)
                            }
                            if let message = run.statusDetail { Text(message).foregroundStyle(.secondary) }
                            HStack {
                                Button("Export Managed Folders as HTML") { Task { await model.exportBackup(run.id, managedOnly: true) } }
                                Button("Export Full Trees and Operation History") { Task { await model.exportBackup(run.id) } }
                            }
                            DisclosureGroup("Operation Details") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(Array(run.held.enumerated()), id: \.offset) { _, reason in Text(reason.label).foregroundStyle(.orange) }
                                    if let batch = run.sync {
                                        if let review = run.createReview, let command = batch.chromePending {
                                            UncertainCreateEvidence(path: batch.chromeEdits[batch.chromeIndex].path, command: command)
                                            Text("Reviewed at \(review.recordedAt.formatted(date: .numeric, time: .standard))").font(.caption)
                                            Text(review.finding).textSelection(.enabled)
                                        }
                                        let safariStatus = batch.safariEdits.isEmpty || batch.safariVerified ? String(localized: "Verified") : String(localized: "Awaiting verification")
                                        Text("Safari: \(batch.safariEdits.count) (\(safariStatus)) / Chrome: \(batch.chromeIndex)/\(batch.chromeEdits.count)")
                                            .font(.caption)
                                        if !batch.safariEdits.isEmpty {
                                            Text("Changes to Safari").font(.headline)
                                            edits(batch.safariEdits, destination: .safari)
                                        }
                                        if !batch.chromeEdits.isEmpty {
                                            Text("Changes to Chrome").font(.headline)
                                            edits(batch.chromeEdits, destination: .chrome)
                                        }
                                    }
                                    ForEach(run.operations) { operation in
                                        HStack {
                                            ChangeBadge(operation.before == nil ? .added : .updated)
                                            Text("\(operation.path) • \(operation.statusLabel) • \(operation.id.uuidString)")
                                                .font(.caption).textSelection(.enabled)
                                        }
                                    }
                                    Text("Chrome profile key  \(run.scope.chromeKey.profile)").font(.caption).textSelection(.enabled)
                                    Text("Plan ID  \(run.id.uuidString)").font(.caption).textSelection(.enabled)
                                }.padding(.top, 8)
                            }.padding(.leading, 24)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        HStack {
                            historyStatus(run.status)
                            Text(run.backupObservedAt.map { String(localized: "Before apply  \($0.formatted(date: .numeric, time: .standard))") } ?? String(localized: "Pre-Apply Backup"))
                                .font(.headline)
                        }
                    }
                }
            }.padding(20)
        }
    }

    @ViewBuilder private func historyStatus(_ status: String) -> some View {
        switch status {
        case "complete": StatusBadge(String(localized: "Verified"), icon: "checkmark.circle", color: .green)
        case "prepared": StatusBadge(String(localized: "Awaiting apply"), icon: "clock", color: .blue)
        case "reviewed": StatusBadge(String(localized: "Closed for review"), icon: "checkmark.circle", color: .secondary)
        case "partial": StatusBadge(String(localized: "Partially applied"), icon: "exclamationmark.triangle", color: .orange)
        default: StatusBadge(String(localized: "On hold"), icon: "exclamationmark.triangle", color: .orange)
        }
    }

    private func changeCounts(_ kinds: [ChangeKind], destination: BrowserSource) -> some View {
        HStack {
            Text(destination.label).font(.callout.weight(.semibold)).frame(width: 58, alignment: .leading)
            if kinds.isEmpty { Text("No changes").font(.callout).foregroundStyle(.secondary) }
            else { ChangeSummary(kinds: kinds) }
        }
    }

    private func scopeSummary(_ title: String, scope: ManagedScope, safari: BrowserSnapshot?, chrome: BrowserSnapshot?) -> some View {
        GroupBox(title) {
            scopePaths(safari: scopePath(safari, key: scope.safariKey, root: scope.safariRoot, saved: scope.safariPath),
                       chrome: scopePath(chrome, key: scope.chromeKey, root: scope.chromeRoot, saved: scope.chromePath))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func scopePaths(safari: String, chrome: String) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
            GridRow {
                Text("Safari").fontWeight(.semibold)
                Text(safari.safariDisplayPath())
            }
            GridRow {
                Text("Chrome").fontWeight(.semibold)
                Text(chrome)
            }
        }.textSelection(.enabled)
    }

    private func scopePath(_ snapshot: BrowserSnapshot?, key: SourceKey, root: String, saved: String) -> String {
        guard let snapshot, snapshot.key == key, let folder = snapshot.nodes.first(where: { $0.externalID == root }) else { return saved }
        return snapshot.path(for: folder)
    }

    @ViewBuilder
    private func syncPreview(_ plan: ApplyPlan, batch: SyncBatch, preview: SyncPreview) -> some View {
        scopeSummary(String(localized: "Folders in This Plan"), scope: plan.scope, safari: plan.safari, chrome: plan.chrome)
        if model.paused {
            recoveryIDs
            Label("To approve a plan, choose “Resume and Refresh” from the menu and create a new preview.",
                  systemImage: "pause.circle").foregroundStyle(.orange)
        }
        if batch.initial {
            let paired = batch.items.filter { $0.excluded != true && $0.safariID != nil && $0.chromeID != nil }.count
            Text("First Sync • Paired items: \(paired)").font(.headline)
        }
        if plan.scope.ignore?.rules.isEmpty == false {
            if preview.excluded.isEmpty {
                Label("No items are excluded.", systemImage: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(.secondary)
            } else {
                DisclosureGroup("Excluded Items (\(preview.excluded.count))") {
                    ForEach(preview.excluded) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Label("\(item.browser.label)  \(item.path.displayPath(for: item.browser))",
                                  systemImage: item.node.url == nil ? "folder" : "bookmark")
                            if let url = item.node.url { Text(url).font(.caption).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                        .textSelection(.enabled)
                    }
                }
            }
        }
        ForEach(Array(plan.held.enumerated()), id: \.offset) { _, reason in
            Label(reason.label, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        }
        ForEach(preview.conflicts) { conflict in
            GroupBox {
                HStack(alignment: .top, spacing: 12) {
                    conflictOption(conflict, source: .safari)
                    conflictOption(conflict, source: .chrome)
                }
            } label: {
                HStack {
                    StatusBadge(String(localized: "Conflict"), icon: "exclamationmark.triangle", color: .orange)
                    Text(conflict.id.kind.label).font(.headline)
                    Spacer()
                    Text(conflict.choice.map { String(localized: "Using \($0.label)") } ?? String(localized: "Choose a version")).foregroundStyle(.secondary)
                }
            }
        }
        if plan.held.isEmpty && !preview.hasUnresolvedConflicts {
            impact(preview.safariImpact, changes: batch.safariEdits, destination: .safari)
            impact(preview.chromeImpact, changes: batch.chromeEdits, destination: .chrome)
        }
        if !model.paused {
            if batch.initial {
                Text("After the first sync, small changes without deletions or conflicts are applied automatically on scheduled reads.")
                    .foregroundStyle(.secondary)
            }
            if model.safariWritebackEnabled && (batch.initial || !batch.safariEdits.isEmpty) {
                Label("If the plan includes changes to Safari, quit Safari and keep Chrome open.",
                      systemImage: "info.circle").foregroundStyle(.secondary)
            }
        }
    }

    private func conflictOption(_ conflict: SyncConflict, source: BrowserSource) -> some View {
        let path = source == .safari ? conflict.safariPath.safariDisplayPath() : conflict.chromePath
        let value = source == .safari ? conflict.safariValue : conflict.chromeValue
        let selected = conflict.choice == source
        return VStack(alignment: .leading, spacing: 8) {
            Label(source.label, systemImage: selected ? "checkmark.circle.fill" : "circle")
                .font(.headline).foregroundStyle(selected ? Color.accentColor : .primary)
            VStack(alignment: .leading, spacing: 4) {
                Text(path).fontWeight(.medium)
                Text(value).foregroundStyle(.secondary)
            }.textSelection(.enabled)
            Button("Use \(source.label)") { Task { await model.chooseConflict(conflict.id, browser: source) } }
                .disabled(!model.canPreviewSync || selected)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8))
    }

    private func approvalBar(_ plan: ApplyPlan, batch: SyncBatch, preview: SyncPreview) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    if preview.hasUnresolvedConflicts {
                        Label("Choose which version to keep for each conflict.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else if !plan.held.isEmpty {
                        Label("Review the reasons shown in the preview.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else {
                        if batch.deletes {
                            Toggle("Approve the deletions in this plan", isOn: $model.deletesApproved)
                                .toggleStyle(.checkbox)
                        }
                        if plan.requiresLargeApproval {
                            Toggle("Review and approve the large changes for this plan", isOn: $model.largeApproved)
                                .toggleStyle(.checkbox)
                        }
                        if !batch.deletes && !plan.requiresLargeApproval {
                            Text("The plan will apply on the next Chrome read after approval.").foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                Button {
                    Task { await model.approveSync() }
                } label: {
                    Label("Approve Plan and Save Backup", systemImage: "checkmark.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!model.canApproveSync)
            }.padding(.horizontal, 20).padding(.vertical, 10)
        }.background(.bar)
    }

    private func impact(_ impact: SyncImpact, changes: [SyncEdit], destination: BrowserSource) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                let percentage = impact.percentage?.formatted(.percent.precision(.fractionLength(0...2))) ?? String(localized: "No percentage")
                Text("Affected items: \(impact.affected) / Items in scope before apply: \(impact.existing) (\(percentage))")
                    .foregroundStyle(.secondary)
                if impact.reachesCountLimit { Text("Review required for changes affecting 25 or more items.").foregroundStyle(.orange) }
                if impact.reachesPercentageLimit { Text("Review required for changes affecting at least 2 items and 10% of the original scope.").foregroundStyle(.orange) }
                if impact.addsMultipleToEmptyFolder { Text("Review required when adding several items to a managed folder with no items in scope.").foregroundStyle(.orange) }
                if !changes.isEmpty {
                    ChangeSummary(kinds: changes.map(\.kind))
                    edits(changes, destination: destination)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack {
                Text("Changes to \(destination.label)").font(.headline)
                Spacer()
                Text(changes.isEmpty ? String(localized: "No changes") : String(localized: "Operations: \(changes.count)")).foregroundStyle(.secondary)
            }
        }
    }

    private func edits(_ changes: [SyncEdit], destination: BrowserSource) -> some View {
        ForEach(changes) { change in
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    ChangeBadge(change.kind)
                    Text(change.path).font(.headline).foregroundStyle(.primary)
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

    @ViewBuilder private var recoveryIDs: some View {
        if let changes = model.recoveryIDChanges {
            if changes.isEmpty {
                Text("Item IDs in scope match the sync baseline.")
            } else {
                DisclosureGroup("ID Differences from the Baseline (\(changes.count))") {
                    ForEach(changes) { change in
                        let status = change.observed ? String(localized: "ID absent from baseline") : String(localized: "Baseline ID missing from latest read")
                        VStack(alignment: .leading) {
                            Text("\(change.browser.label) • \(status) • \(change.title) • \(change.externalID)")
                            if let url = change.url { Text(url) }
                        }.font(.caption).textSelection(.enabled)
                    }
                }
            }
        } else {
            Text("Complete the first sync to compare item IDs with the sync baseline.")
        }
    }
}

private struct IgnoreRulesView: View {
    @ObservedObject var model: PreviewModel
    let rules: [SyncIgnoreRule]
    @State private var folder: [String] = []
    @State private var pattern = ""

    var body: some View {
        let paths = model.ignoreFolderPaths
        GroupBox("Exclude from Sync") {
            VStack(alignment: .leading, spacing: 10) {
                if model.applyHistory.contains(where: { $0.status == "prepared" }) {
                    Text("Complete or cancel the approved plan to edit rules.")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Picker("Subfolder", selection: $folder) {
                        Text("Select a Folder").tag([String]())
                        ForEach(paths, id: \.self) { path in
                            Text(SyncIgnoreRule.folder(path).label).tag(path)
                        }
                    }
                    Button("Add") {
                        Task { if await model.editIgnoreRule(.folder(folder), adding: true) { folder = [] } }
                    }
                    .disabled(!paths.contains(folder))
                    .accessibilityLabel(String(localized: "Add Subfolder Exclusion"))
                }
                HStack {
                    TextField("URL or Domain", text: $pattern, prompt: Text("*.example.com"))
                    Button("Add") {
                        Task { if await model.addIgnorePattern(pattern) { pattern = "" } }
                    }
                    .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel(String(localized: "Add URL or Domain Exclusion"))
                }
                ForEach(rules, id: \.self) { rule in
                    Divider()
                    HStack {
                        if case .folder = rule {
                            Label(rule.label, systemImage: "folder").textSelection(.enabled)
                        } else {
                            Label(rule.label, systemImage: "link").textSelection(.enabled)
                        }
                        Spacer()
                        Button("Delete") { Task { await model.editIgnoreRule(rule, adding: false) } }
                            .accessibilityLabel(String(localized: "Delete exclusion rule \(rule.label)"))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(!model.canEditIgnoreRules)
        }
    }
}

private struct ChangeSummary: View {
    let kinds: [ChangeKind]

    var body: some View {
        let counts = Dictionary(grouping: kinds, by: { $0 })
        HStack(spacing: 5) {
            ForEach(ChangeKind.allCases, id: \.self) { kind in
                if let count = counts[kind]?.count { ChangeBadge(kind, count: count) }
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
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(color.opacity(0.15), in: Capsule())
        .fixedSize()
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
        VStack(alignment: .leading, spacing: 6) {
            Text("Unverified Item Creation in Chrome").font(.headline)
            Text("Chrome  \(run.scope.chromePath)")
            UncertainCreateEvidence(path: edit.path, command: command)
            Text("Find the temporary title and affected item in Chrome. Record whether you found the item and how you handled it. Closing this plan stops changes until a new preview is approved.")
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
            Text("Operation ID  \(command.operationID.uuidString)")
            Text("Temporary title  \(command.title)")
        }.font(.caption).textSelection(.enabled)
    }
}
