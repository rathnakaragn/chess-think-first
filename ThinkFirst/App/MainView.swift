import SwiftUI

struct MainView: View {
    let store: GameStore
    let importer: ImportController
    @State private var library = LibraryModel()
    @State private var selection: SidebarItem?
    @State private var model: AnalysisModel?
    @State private var showLoadError = false
    @AppStorage(AppConfig.hideFutureKey) private var hideFutureByDefault = true
    @AppStorage(AppConfig.chesscomUserKey) private var chesscomUser = ""
    @AppStorage(AppConfig.lichessUserKey) private var lichessUser = ""
    @AppStorage(AppConfig.worldchessIdKey) private var worldchessId = ""

    init(store: GameStore, importer: ImportController) {
        self.store = store
        self.importer = importer
        // With games in the library the question is "what next?", not "how do I import?".
        _selection = State(initialValue: store.count > 0 ? .queue : nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            split
            if importer.busy || importer.message != nil {
                ImportStatusBar(importer: importer)
            }
        }
        .animation(.default, value: importer.message)
        .animation(.default, value: importer.busy)
    }

    private var split: some View {
        NavigationSplitView {
            LibrarySidebar(selection: $selection, store: store, library: library, importer: importer)
        } detail: {
            switch selection {
            case .queue:
                QueueView(store: store) { selection = .game($0) }
            case .journal:
                JournalView(store: store) { selection = .game($0) }
            case .game(let id):
                if let model, model.game.id == id {
                    AnalysisView(model: model)
                } else {
                    Color.clear
                }
            case nil:
                WelcomeView(store: store, importer: importer) { selection = .game($0) }
            }
        }
        .onChange(of: selection, initial: true) { _, new in
            if case .game(let id) = new {
                if model?.game.id != id {
                    model = store.load(id).map {
                        AnalysisModel(game: $0, store: store, hideFuture: hideFutureByDefault)
                    }
                }
            } else {
                model = nil
            }
        }
        .onChange(of: store.revision) { _, _ in
            // Keep the open model in step with store-side edits (sidebar menus) and deletions.
            guard let model else { return }
            if store.summary(model.game.id) == nil {
                selection = nil
            } else if store.lastChanged == model.game.id, let g = store.load(model.game.id), g != model.game {
                model.refresh(from: g)
            }
        }
        .onChange(of: store.notice, initial: true) { _, n in
            if let n {
                importer.message = n
                store.notice = nil
            }
        }
        .alert("The library could not be opened", isPresented: $showLoadError) {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.dbURL]) }
            Button("Quit", role: .cancel) { NSApplication.shared.terminate(nil) }
        } message: {
            Text(
                (store.loadError ?? "")
                    + "\n\nNothing can be saved until this is fixed. Today's backup, if any, is in the backups folder next to the library."
            )
        }
        .onAppear { showLoadError = store.loadError != nil }
        .onReceive(NotificationCenter.default.publisher(for: .openPGNFiles)) { note in
            if let urls = note.object as? [URL] { importer.importFiles(urls) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .refreshRequested)) { _ in
            importer.refresh(identity: AppConfig.identity)
        }
        .task {
            // Once a day, on launch: ask every site for new games. Nothing else happens by itself.
            let last = UserDefaults.standard.object(forKey: AppConfig.lastAutoRefreshKey) as? Date
            guard AppConfig.autoRefresh, AppConfig.identity.hasAnySite, AppConfig.autoRefreshDue(last: last),
                !importer.busy
            else { return }
            UserDefaults.standard.set(Date(), forKey: AppConfig.lastAutoRefreshKey)
            importer.refresh(identity: AppConfig.identity)
        }
        .alert(
            "Import",
            isPresented: Binding(get: { importer.errorMessage != nil }, set: { if !$0 { importer.errorMessage = nil } })
        ) {
            Button("OK") { importer.errorMessage = nil }
        } message: {
            Text(importer.errorMessage ?? "")
        }
        .alert(
            "Which side did you play?",
            isPresented: Binding(get: { !importer.pendingSideChoice.isEmpty }, set: { _ in })
        ) {
            Button("White") { importer.resolveSide(.white) }
            Button("Black") { importer.resolveSide(.black) }
            Button("Leave as is") { importer.resolveSide(nil) }
        } message: {
            Text(
                "\(importer.pendingSideChoice.count) imported game\(importer.pendingSideChoice.count == 1 ? "" : "s") had neither player matching your names. Add your names in Settings to skip this next time."
            )
        }
    }
}

/// The import status: progress with Cancel while running, the outcome until dismissed.
struct ImportStatusBar: View {
    let importer: ImportController

    var body: some View {
        HStack(spacing: 10) {
            if importer.busy {
                ProgressView().controlSize(.small)
                Text(importer.progress ?? "Working…").font(.callout).lineLimit(1)
                Spacer()
                Button("Cancel") { importer.cancel() }.controlSize(.small)
            } else if let msg = importer.message {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.praise)
                Text(msg).font(.callout).lineLimit(1)
                Spacer()
                Button {
                    importer.message = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).help("Dismiss")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// First screen: what the app is for, and getting your games in without leaving it.
struct WelcomeView: View {
    let store: GameStore
    let importer: ImportController
    var open: (UUID) -> Void
    @AppStorage(AppConfig.chesscomUserKey) private var chesscomUser = ""
    @AppStorage(AppConfig.lichessUserKey) private var lichessUser = ""
    @AppStorage(AppConfig.worldchessIdKey) private var worldchessId = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Think first. Then look.")
                .font(.largeTitle.weight(.semibold))
            Text(
                "This app has one objective: to improve your critical thinking in chess. Rapid games only, no engine, no coach. Hide what comes next, decide what you would play and why, then compare with what you did. The verdicts are yours; the Journal shows where your thinking fails."
            )
            .font(.title3).foregroundStyle(.secondary)

            // With games in the library the question is what to do next: that button comes first.
            if !store.dueReviews().isEmpty {
                let due = store.dueReviews()
                Button {
                    open(due[0].id)
                } label: {
                    Label(
                        "Review due: vs \(due[0].opponent)\(due.count > 1 ? " and \(due.count - 1) more" : "") — re-guess the critical moments",
                        systemImage: "clock.badge.exclamationmark")
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(Theme.critical)
            }

            if let next = store.queue(limit: 1).first, !next.game.isReviewDue {
                Button {
                    open(next.id)
                } label: {
                    // The first three reasons fit the button; the rest are in the tooltip and in Up next.
                    Label(
                        "Up next: vs \(next.game.opponent) — \(next.reasons.prefix(3).joined(separator: ", "))"
                            + (next.reasons.count > 3 ? " +\(next.reasons.count - 3)" : ""),
                        systemImage: "arrow.right.circle")
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .help(next.reasons.joined(separator: " · "))
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Your rapid games").font(.headline)
                    Text("other time controls are left out").font(.caption).foregroundStyle(.secondary)
                }
                siteRow(.chesscom, $chesscomUser, prompt: "chess.com username")
                siteRow(.lichess, $lichessUser, prompt: "lichess username")
                if AppConfig.worldchessEnabled {
                    siteRow(.worldchess, $worldchessId, prompt: "worldchess.com username (the @name) or player id")
                }
                if store.count == 0 {
                    // Nothing in the library yet: one obvious first step, the rest beside it.
                    HStack(spacing: 10) {
                        Button {
                            importer.downloadRecent(chesscom: chesscomUser, lichess: lichessUser, worldchess: worldchessId)
                        } label: {
                            Label("Get my recent games", systemImage: "arrow.down.circle")
                        }
                        .controlSize(.large)
                        .buttonStyle(.borderedProminent)
                        .disabled(noAccount)
                        .help("The latest 50 rapid games from each account above")
                        Text(noAccount ? "type a username above first" : "the latest 50 rapid games from each account above")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .disabled(importer.busy)
                    .padding(.top, 4)
                    HStack(spacing: 12) {
                        Text("or").font(.caption).foregroundStyle(.secondary)
                        Button { importer.openFiles() } label: { Label("Import PGN files…", systemImage: "doc.badge.plus") }
                        Button { importer.pasteFromClipboard() } label: { Label("Paste PGN", systemImage: "doc.on.clipboard") }
                        Button { importer.importSample() } label: { Label("Try a sample game", systemImage: "play.circle") }
                            .help("Morphy's Opera Game, 1858. Delete it once your own games are in.")
                    }
                    .disabled(importer.busy)
                } else {
                    HStack(spacing: 12) {
                        Button {
                            importer.refresh(chesscom: chesscomUser, lichess: lichessUser, worldchess: worldchessId)
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .help("Fetch games newer than the library holds, from every site set above (⌘R)")
                        .disabled(noAccount)
                        Button { importer.openFiles() } label: { Label("Import PGN files…", systemImage: "doc.badge.plus") }
                        Button { importer.pasteFromClipboard() } label: { Label("Paste PGN", systemImage: "doc.on.clipboard") }
                        Text("or drop PGN files on the sidebar").font(.caption).foregroundStyle(.secondary)
                    }
                    .disabled(importer.busy)
                    .padding(.top, 4)
                }
            }
            .card()

            if !store.redLights.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Before you play", systemImage: "octagon.fill").font(.headline).foregroundStyle(Theme.error)
                    ForEach(store.redLights.prefix(6)) { r in
                        HStack(alignment: .top, spacing: 6) {
                            Text("•").foregroundStyle(.secondary)
                            Text(r.text).font(.callout)
                            if let o = r.opening { Text("(\(o))").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("The loop").font(.headline)
                ForEach(Array(ChecklistStep.allCases.enumerated()), id: \.element) { i, step in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary).frame(
                            width: 20, alignment: .trailing)
                        Text(step.title)
                    }
                    .font(.callout)
                }
            }
            .card()

            Text(
                "On the board: → reveals the next move · ⌥→ jumps to your next move · space plays through · Return writes a note"
            )
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: 720, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }

    /// No account name typed yet, so there is nothing to download from.
    private var noAccount: Bool {
        [chesscomUser, lichessUser, AppConfig.worldchessEnabled ? worldchessId : ""].allSatisfy {
            $0.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func siteRow(_ site: OnlineGames.Site, _ text: Binding<String>, prompt: String) -> some View {
        HStack(spacing: 8) {
            Text(site.rawValue).frame(width: 110, alignment: .trailing).foregroundStyle(.secondary)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                .accessibilityLabel("\(site.rawValue) username")
            // One menu per account, as in Settings, so the row does not compete with the main button.
            Menu {
                Button("Recent 50 rapid games") { importer.download(site: site, identifier: text.wrappedValue, all: false) }
                Button("Everything (all rapid games)") { importer.download(site: site, identifier: text.wrappedValue, all: true) }
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            .disabled(importer.busy || text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            .help("Download this account's rapid games into the library")
        }
    }
}
