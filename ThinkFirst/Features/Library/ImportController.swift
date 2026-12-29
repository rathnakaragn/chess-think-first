import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Getting games in: PGN files, the clipboard, or your public game history on
/// chess.com / lichess. Parsing runs on all cores with progress; the result is
/// one line of what happened.
@MainActor @Observable
final class ImportController {
    private let store: GameStore
    private(set) var busy = false
    private(set) var progress: String?
    private var task: Task<Void, Never>?
    /// Stays until dismissed or the next import.
    var message: String?
    var errorMessage: String?
    /// Games that arrived with neither player matching your names.
    var pendingSideChoice: [UUID] = []

    init(store: GameStore) { self.store = store }

    // MARK: Entry points

    func openFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText, .plainText]
        panel.message = "Choose PGN files with your games"
        panel.begin { [weak self] response in
            guard response == .OK, let self else { return }
            Task { @MainActor in self.importFiles(panel.urls) }
        }
    }

    func importFiles(_ urls: [URL]) {
        var text = ""
        var unreadable = 0
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) {
                text += String(decoding: data, as: UTF8.self) + "\n\n"
            } else {
                unreadable += 1
            }
        }
        if unreadable > 0 { errorMessage = "\(unreadable) file\(unreadable == 1 ? "" : "s") could not be read." }
        run { await self.importText(text, source: "pgn") }
    }

    /// Stops the running download / import; what was already saved stays.
    func cancel() {
        task?.cancel()
    }

    private func run(_ body: @escaping () async -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        task = Task {
            await body()
            busy = false
            progress = nil
            task = nil
        }
    }

    func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            errorMessage = "The clipboard has no text."
            return
        }
        run { await self.importText(text, source: "paste") }
    }

    /// The bundled sample game, for a first look before your own games are in.
    func importSample() {
        run { await self.importText(SampleGame.pgn, source: "sample", extraNames: [SampleGame.player]) }
    }

    /// `all` pulls the whole history; otherwise the most recent 50.
    func download(site: OnlineGames.Site, identifier: String, all: Bool) {
        guard AppConfig.sites.contains(site) else { return }
        run {
            self.progress = "Contacting \(site.rawValue)…"
            do {
                let known = site == .worldchess ? self.store.existingFingerprints() : []
                let pgn = try await OnlineGames.fetchPGN(
                    site: site, identifier: identifier, max: all ? nil : 50,
                    knownLinks: known
                ) { [weak self] line in
                    self?.progress = line
                }
                // Everything from the site is yours by definition: your identifier is one of the players.
                let extra = site == .worldchess ? [] : [identifier.lowercased()]
                await self.importText(pgn, source: site.rawValue, extraNames: extra)
            } catch is CancellationError {
                self.message = "Download cancelled."
            } catch {
                Log.importer.error(
                    "download from \(site.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
                )
                self.message = nil
                self.errorMessage = error.localizedDescription
            }
        }
    }

    /// Refresh: every site with an identifier set is asked for games newer than the
    /// library holds. One line reports the result per site.
    func refresh(identity me: AppConfig.Identity) {
        refresh(chesscom: me.chesscom, lichess: me.lichess, worldchess: me.worldchess)
    }

    func refresh(chesscom: String, lichess: String, worldchess: String) {
        fetchEach(chesscom: chesscom, lichess: lichess, worldchess: worldchess, recentOnly: false)
    }

    /// The first download from the welcome page: the latest 50 rapid games from every site
    /// with an identifier set, in one go. A refresh would pull the whole history into an
    /// empty library, which is a long first wait.
    func downloadRecent(chesscom: String, lichess: String, worldchess: String) {
        fetchEach(chesscom: chesscom, lichess: lichess, worldchess: worldchess, recentOnly: true)
    }

    private func fetchEach(chesscom: String, lichess: String, worldchess: String, recentOnly: Bool) {
        let sites: [(OnlineGames.Site, String)] = [
            (.chesscom, chesscom), (.lichess, lichess), (.worldchess, worldchess),
        ]
        .filter { AppConfig.sites.contains($0.0) && !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !sites.isEmpty else {
            errorMessage =
                AppConfig.worldchessEnabled
                ? "Set a chess.com or lichess username, or a worldchess player id, on the welcome page first."
                : "Set a chess.com or lichess username on the welcome page first."
            return
        }
        run {
            var report: [String] = []
            for (site, identifier) in sites {
                self.progress = recentOnly ? "Contacting \(site.rawValue)…" : "Checking \(site.rawValue) for new games…"
                do {
                    let known = self.store.existingFingerprints()
                    // No cap on a refresh: the stop rules (known game, month unchanged, older
                    // than the newest stored) end it. A cap would drop games for good.
                    // The recent download is the opposite: a cap of 50 and no stop rules.
                    let pgn = try await OnlineGames.fetchPGN(
                        site: site, identifier: identifier, max: recentOnly ? 50 : nil,
                        knownLinks: recentOnly && site != .worldchess ? [] : known,
                        stopAtKnown: !recentOnly, since: recentOnly ? nil : self.store.newestDate(source: site.rawValue)
                    ) { [weak self] line in
                        self?.progress = line
                    }
                    let before = self.store.count
                    if !pgn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let extra = site == .worldchess ? [] : [identifier.lowercased()]
                        await self.importText(pgn, source: site.rawValue, extraNames: extra)
                    }
                    let added = self.store.count - before
                    report.append("\(site.rawValue): \(added == 0 ? "nothing new" : "\(added) new")")
                } catch is CancellationError {
                    report.append("\(site.rawValue): cancelled")
                    break
                } catch {
                    report.append("\(site.rawValue): \(error.localizedDescription)")
                }
            }
            self.errorMessage = nil
            self.message = report.joined(separator: " · ")
        }
    }

    // MARK: Shared

    func importText(_ text: String, source: String, extraNames: [String] = []) async {
        let names = AppConfig.allMyNames + extraNames
        progress = "Reading games…"
        let parsed = await GameImporter.parseAll(text, source: source, myNames: names) { [weak self] done, total in
            self?.progress = "Parsing game \(done.formatted()) of \(total.formatted())…"
        }
        if Task.isCancelled {
            message = "Import cancelled."
            return
        }
        if parsed.games.isEmpty, parsed.notRapid > 0 {
            message = "No rapid games among the \(parsed.notRapid.formatted()) found — this app keeps rapid games only."
            return
        }
        guard !parsed.games.isEmpty else {
            message = nil
            errorMessage =
                parsed.skipped > 0 ? "No playable games found in that PGN." : "Nothing that looks like a PGN game."
            return
        }
        progress = "Saving \(parsed.games.count.formatted()) games…"
        let known = store.existingFingerprints()
        let fresh = parsed.games.filter { !known.contains($0.fingerprint) }
        let added = await store.add(fresh)
        let dup = parsed.games.count - added - store.lastAddFailed
        var parts = [
            "\(added.formatted()) game\(added == 1 ? "" : "s") added"
                + (Task.isCancelled ? " before you cancelled" : "")
        ]
        if store.lastAddFailed > 0 {
            parts.append("\(store.lastAddFailed.formatted()) could not be saved (see the log)")
        }
        if dup > 0 { parts.append("\(dup.formatted()) already in the library") }
        if parsed.skipped > 0 { parts.append("\(parsed.skipped) skipped") }
        if parsed.notRapid > 0 { parts.append("\(parsed.notRapid.formatted()) not rapid, left out") }
        message = parts.joined(separator: ", ") + "."
        Log.importer.info("import from \(source, privacy: .public): \(self.message ?? "", privacy: .public)")
        errorMessage = nil
        if parsed.unknownSide > 0, added > 0 {
            let unknown: [UUID] = fresh.filter { StoredGame.myColor(in: $0.headers, myNames: names) == nil }.map {
                $0.id
            }
            if !unknown.isEmpty { pendingSideChoice = unknown }
        }
    }

    /// For games where your name was not recognized: set the side for all of them.
    func resolveSide(_ color: PieceColor?) {
        if let color { store.setMyColor(pendingSideChoice, color) }
        pendingSideChoice = []
    }
}
