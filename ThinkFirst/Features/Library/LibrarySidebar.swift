import SwiftUI
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case queue
    case journal
    case game(UUID)
}

struct LibrarySidebar: View {
    @Binding var selection: SidebarItem?
    let store: GameStore
    @Bindable var library: LibraryModel
    let importer: ImportController
    @State private var deleting: GameSummary?
    @State private var dropTargeted = false

    private var games: [GameSummary] { library.filtered(store) }

    var body: some View {
        List(selection: $selection) {
            Section {
                Label("Up next", systemImage: "tray.full").tag(SidebarItem.queue)
                Label("Journal", systemImage: "book.closed").tag(SidebarItem.journal)
            }
            Section {
                let hidden = store.count - games.count
                if hidden > 0, library.search.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(.secondary)
                        Text("\(hidden.formatted()) game\(hidden == 1 ? "" : "s") hidden by the filter")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Show all") {
                            library.color = "all"
                            library.result = "all"
                            library.site = "all"
                            library.status = .all
                        }
                        .buttonStyle(.link).font(.caption)
                    }
                }
                if store.summaries.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(
                            "No games yet. Pull your rapid games from \(AppConfig.siteList("or")) on the welcome page, or import a PGN."
                        )
                        .font(.footnote).foregroundStyle(.secondary)
                        Button("Import PGN…") { importer.openFiles() }.font(.footnote)
                    }
                } else if games.isEmpty {
                    Text(
                        library.search.isEmpty
                            ? "No games match the filter. Your \(store.count.formatted()) games are still here — choose Show all above."
                            : "No games match “\(library.search)”."
                    )
                    .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(games) { game in
                    GameRow(game: game)
                        .tag(SidebarItem.game(game.id))
                        .contextMenu {
                            Picker(
                                "Status",
                                selection: Binding(
                                    get: { game.status }, set: { store.setStatus(game.id, $0) })
                            ) {
                                ForEach(AnalysisStatus.allCases) { s in Text(s.label).tag(s) }
                            }
                            Picker(
                                "I played",
                                selection: Binding(
                                    get: { game.myColor }, set: { store.setMyColor(game.id, $0) })
                            ) {
                                Text("White").tag(PieceColor.white)
                                Text("Black").tag(PieceColor.black)
                            }
                            Divider()
                            Button("Delete game…", role: .destructive) { deleting = game }
                        }
                }
            } header: {
                HStack {
                    Text(
                        library.search.isEmpty && !library.hasActiveFilter
                            ? "\(store.count.formatted()) rapid games"
                            : "\(games.count.formatted()) of \(store.count.formatted()) games")
                    Spacer()
                    let todo = store.summaries.filter { $0.status != .done }.count
                    if todo > 0, library.search.isEmpty {
                        Text("\(todo.formatted()) to analyze").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $library.search, placement: .sidebar, prompt: "Opponent, opening, lesson, date")
        .navigationSplitViewColumnWidth(min: 250, ideal: 300, max: 420)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: 3).padding(4)
                    .background(Theme.accent.opacity(0.08))
                    .overlay { Label("Drop PGN files", systemImage: "square.and.arrow.down").font(.title3) }
            }
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .toolbar {
            ToolbarItem {
                Button {
                    importer.refresh(identity: AppConfig.identity)
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(importer.busy)
                .help("Download games newer than the library holds, from every site you set up (⌘R)")
            }
            ToolbarItem {
                Menu {
                    Button("Refresh — new games from every site") {
                        importer.refresh(identity: AppConfig.identity)
                    }
                    Divider()
                    Button("Import PGN files…") { importer.openFiles() }
                        .keyboardShortcut("o", modifiers: .command)
                    Button("Paste PGN from clipboard") { importer.pasteFromClipboard() }
                        .keyboardShortcut("v", modifiers: [.command, .shift])
                    Divider()
                    let me = AppConfig.identity
                    siteMenu(.chesscom, identifier: me.chesscom)
                    siteMenu(.lichess, identifier: me.lichess)
                    if AppConfig.worldchessEnabled { siteMenu(.worldchess, identifier: me.worldchess) }
                    Divider()
                    SettingsLink { Text("Settings…") }
                } label: {
                    Label("Import", systemImage: importer.busy ? "arrow.down.circle.dotted" : "plus")
                }
                .disabled(importer.busy)
                .help("Import games")
            }
            ToolbarItem {
                Menu {
                    Picker("Color", selection: $library.color) {
                        ForEach(LibraryModel.colors, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Result", selection: $library.result) {
                        ForEach(LibraryModel.results, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Site", selection: $library.site) {
                        ForEach(LibraryModel.sites, id: \.self) { Text($0 == "all" ? "All sites" : $0).tag($0) }
                    }
                    Picker("Status", selection: $library.status) {
                        ForEach(LibraryModel.StatusFilter.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Label(
                        "Filter",
                        systemImage: library.hasActiveFilter
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .help("Filter the games")
            }
        }
        .alert("Delete this game?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }))
        {
            Button("Delete", role: .destructive) {
                if let g = deleting {
                    if selection == .game(g.id) { selection = nil }
                    store.delete(g.id)
                }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            if let g = deleting {
                Text("\"\(g.white) – \(g.black)\" and all its notes will be removed. This cannot be undone.")
            }
        }
    }

    @ViewBuilder private func siteMenu(_ site: OnlineGames.Site, identifier: String) -> some View {
        if identifier.isEmpty {
            Text("\(site.rawValue): set your \(site.identifierLabel) in Settings")
        } else {
            Button("Download recent games from \(site.rawValue) (\(identifier))") {
                importer.download(site: site, identifier: identifier, all: false)
            }
            Button("Download all games from \(site.rawValue) (\(identifier))") {
                importer.download(site: site, identifier: identifier, all: true)
            }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        let files = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        if !files.isEmpty {
            handled = true
            // Several dropped files go in as one import; the importer runs one job at a time.
            Task { @MainActor in
                var urls: [URL] = []
                for p in files { if let u = await Self.fileURL(from: p) { urls.append(u) } }
                if !urls.isEmpty { importer.importFiles(urls) }
            }
        }
        for p in providers where !p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                p.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, _ in
                    let text = (item as? String) ?? (item as? Data).map { String(decoding: $0, as: UTF8.self) }
                    guard let text else { return }
                    Task { @MainActor in await importer.importText(text, source: "paste") }
                }
            }
        }
        return handled
    }

    private static func fileURL(from p: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                cont.resume(returning: (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
            }
        }
    }
}

/// One game: opponent, result, status, opening, date.
struct GameRow: View {
    let game: GameSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                ColorDot(color: game.myColor)
                Text("vs \(game.opponent)")
                    .font(.subheadline.weight(game.status == .done ? .regular : .semibold))
                    .lineLimit(1)
                if let elo = game.opponentElo {
                    Text(verbatim: "(\(elo))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if game.criticalCount > 0 {
                    Image(systemName: "flag.fill").font(.caption2).foregroundStyle(Theme.critical)
                        .help("\(game.criticalCount) critical moments flagged")
                }
                if game.isReviewDue {
                    Image(systemName: "clock.badge.exclamationmark").font(.caption2).foregroundStyle(Theme.critical)
                        .help("Spaced review due — re-guess the critical moments")
                } else if game.status == .inProgress {
                    Image(systemName: "circle.lefthalf.filled").font(.caption2).foregroundStyle(Theme.accent)
                        .help("Analysis in progress")
                } else if game.status == .new {
                    Circle().fill(Theme.accent).frame(width: 7, height: 7).help("Not analyzed yet")
                }
                Image(systemName: game.outcome.symbol)
                    .foregroundStyle(game.outcome.color)
                    .font(.caption)
                    .help(game.outcome.label)
            }
            HStack(spacing: 4) {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
            }
            if !game.lesson.isEmpty {
                Label(game.lesson, systemImage: "lightbulb")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 1)
    }

    private var subtitle: String {
        var parts: [String] = [game.siteLabel == "pgn" || game.siteLabel == "paste" ? "PGN" : game.siteLabel]
        if let d = game.date { parts.append(d.formatted(date: .abbreviated, time: .omitted)) }
        if let tc = formatTimeControl(game.timeControl) { parts.append(tc) }
        if game.opening != nil { parts.append(openingFamily(game.opening)) }
        return parts.isEmpty ? "\(game.plyCount / 2) moves" : parts.joined(separator: " · ")
    }
}
