import Foundation
import GRDB
import Observation

/// The game library on SQLite: `summaries` (no trees) stay in memory for the
/// sidebar; a game's tree loads when you open it. Edits to an open game are
/// written ~0.4 s after the last change. Nothing leaves the Mac.
@MainActor @Observable
final class GameStore {
    private(set) var summaries: [GameSummary] = []    // newest first
    /// Set when the library could not be opened; the store then runs in memory and
    /// refuses writes so nothing is "saved" into a database that will vanish on quit.
    private(set) var loadError: String?
    var isReadOnly: Bool { loadError != nil }
    /// One-line notices for the status bar (games purged at launch, saves that failed).
    var notice: String?
    /// Bumps whenever a game changes through the store rather than the open model
    /// (sidebar menus, imports, deletions) so views re-query.
    private(set) var revision = 0
    private(set) var lastChanged: UUID?
    let dbQueue: DatabaseQueue
    /// Where the library lives (for Show in Finder).
    let dbURL: URL
    private var pending: [UUID: StoredGame] = [:]
    private var saveTasks: [UUID: Task<Void, Never>] = [:]

    init(databaseURL: URL? = nil) {
        let url = databaseURL ?? Self.defaultDatabaseURL()
        dbURL = url
        var opened: DatabaseQueue?
        do {
            opened = try Database.open(at: url)
        } catch {
            Log.store.error("could not open the library: \(error.localizedDescription, privacy: .public)")
            loadError = "Could not open the library database: \(error.localizedDescription)"
        }
        dbQueue = opened ?? ((try? Database.inMemory()) ?? (try! DatabaseQueue()))
        if databaseURL == nil { migrateLegacyJSON(next: url.deletingLastPathComponent()) }
        reloadSummaries()
        reloadRedLights()
        if databaseURL == nil {
            // The day's backup is written before anything is deleted, so a purge that
            // turns out to be wrong (a changed time-class rule) can be undone from it.
            Task {
                await self.backupIfNeeded()
                self.purgeNonRapid()
            }
        } else {
            purgeNonRapid()
        }
    }

    // MARK: Backups — one copy a day, the last seven kept

    var backupsDirectory: URL { dbURL.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true) }

    /// The backups on disk, newest first.
    func backups() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: backupsDirectory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "sqlite" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Copies the library with SQLite's backup API (consistent even mid-write) unless
    /// today's copy exists; prunes to the newest seven.
    @discardableResult
    func backupIfNeeded(now: Date = Date(), keep: Int = 7) async -> URL? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let name = "library-\(f.string(from: now)).sqlite"
        let dir = backupsDirectory
        let target = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) { return nil }
        guard !isReadOnly else { return nil }
        let source = dbQueue
        let part = dir.appendingPathComponent(name + ".part")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // Off the main thread, into a .part file, renamed only once the copy is complete:
            // a crash or a full disk cannot leave a half file that counts as today's backup.
            try await Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: part)
                let copy = try DatabaseQueue(path: part.path)
                try source.backup(to: copy)
                try copy.close()
                try FileManager.default.moveItem(at: part, to: target)
            }.value
            Log.store.info("backup written: \(name, privacy: .public)")
        } catch {
            try? FileManager.default.removeItem(at: part)
            Log.store.error("backup failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        for old in backups().dropFirst(keep) { try? FileManager.default.removeItem(at: old) }
        return target
    }

    /// The app is rapid-only: games whose TimeControl says otherwise are removed.
    /// (Games with no TimeControl tag stay.) Returns how many went.
    @discardableResult
    func purgeNonRapid() -> Int {
        let n = (try? dbQueue.write { db in
            try db.execute(sql: "DELETE FROM game WHERE timeClass IS NOT NULL AND timeClass != ?", arguments: [AppConfig.timeClass])
            return db.changesCount
        }) ?? 0
        if n > 0 {
            Log.store.notice("purged \(n) non-rapid game(s) at launch")
            notice = "\(n.formatted()) non-rapid game\(n == 1 ? "" : "s") removed from the library (rapid only). Today's backup still has \(n == 1 ? "it" : "them")."
            reloadSummaries(); revision += 1
        }
        return n
    }

    /// In-memory store for tests and previews.
    init(inMemory: Bool) {
        dbQueue = try! Database.inMemory()
        dbURL = URL(fileURLWithPath: "/dev/null")
    }

    private static func defaultDatabaseURL() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("ManualAnalysis/library.sqlite")
    }

    // MARK: Reading

    var count: Int { summaries.count }
    func summary(_ id: UUID) -> GameSummary? { summaries.first { $0.id == id } }

    /// The full game, with any edits not yet written.
    func load(_ id: UUID) -> StoredGame? {
        if let p = pending[id] { return p }
        return try? dbQueue.read { db in
            try GameRecord.fetchOne(db, key: id.uuidString)?.game()
        }
    }

    func existingFingerprints() -> Set<String> {
        (try? dbQueue.read { db in Set(try String.fetchAll(db, sql: "SELECT fingerprint FROM game")) }) ?? []
    }

    /// Date of the newest game from `source` ("lichess", …), for incremental fetches.
    func newestDate(source: String) -> Date? {
        summaries.filter { $0.source == source }.compactMap(\.date).max()
    }

    func contains(fingerprint: String) -> Bool {
        (try? dbQueue.read { db in try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM game WHERE fingerprint = ?)", arguments: [fingerprint]) }) ?? false
    }

    /// Ids of games whose notes match the query (FTS5, prefix match on every word).
    func searchNotes(_ query: String) -> Set<UUID> {
        guard let pattern = FTS5Pattern(matchingAllPrefixesIn: query) else { return [] }
        let ids = (try? dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT gameId FROM note WHERE note MATCH ?", arguments: [pattern])
        }) ?? []
        return Set(ids.compactMap(UUID.init(uuidString:)))
    }

    func reloadSummaries() {
        let rows = (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT \(GameRecord.summaryColumns.joined(separator: ", ")) FROM game")
        }) ?? []
        summaries = rows.map(GameSummary.built(from:)).sorted {
            $0.sortDate != $1.sortDate ? $0.sortDate > $1.sortDate : $0.importedAt > $1.importedAt
        }
    }

    // MARK: Writing

    /// Adds games not already in the library (by fingerprint), in chunks off the
    /// main thread. Returns how many were new.
    @discardableResult
    func add(_ newGames: [StoredGame]) async -> Int {
        guard !isReadOnly else { return 0 }
        var seen = existingFingerprints()
        var fresh: [StoredGame] = []
        for g in newGames where !seen.contains(g.fingerprint) {
            seen.insert(g.fingerprint)
            fresh.append(g)
        }
        guard !fresh.isEmpty else { return 0 }
        let queue = dbQueue
        var added = 0, failed = 0
        for chunk in stride(from: 0, to: fresh.count, by: 200).map({ Array(fresh[$0..<min($0 + 200, fresh.count)]) }) {
            if Task.isCancelled { break }
            // One transaction per chunk for speed, a savepoint per game so one bad
            // game fails alone instead of taking its 199 neighbours with it.
            let (n, f) = (try? await queue.write { db -> (Int, Int) in
                var n = 0, f = 0
                for g in chunk {
                    do {
                        try db.inSavepoint { try Database.save(g, in: db); return .commit }
                        n += 1
                    } catch {
                        f += 1
                        Log.store.error("could not save \(g.white, privacy: .public) vs \(g.black, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                }
                return (n, f)
            }) ?? (0, chunk.count)
            added += n; failed += f
        }
        lastAddFailed = failed
        reloadSummaries()
        revision += 1
        return added
    }

    /// Games the last `add` could not save, for the import report.
    private(set) var lastAddFailed = 0

    /// Synchronous add for small batches and tests.
    @discardableResult
    func addNow(_ newGames: [StoredGame]) -> Int {
        var seen = existingFingerprints()
        var added = 0
        try? dbQueue.write { db in
            for g in newGames where !seen.contains(g.fingerprint) {
                seen.insert(g.fingerprint)
                try Database.save(g, in: db)
                added += 1
            }
        }
        reloadSummaries()
        revision += 1
        return added
    }

    /// The open game changed: remember it, refresh its summary, write soon.
    func update(_ game: StoredGame) {
        guard !isReadOnly else { return }
        pending[game.id] = game
        if let i = summaries.firstIndex(where: { $0.id == game.id }) {
            var s = summaries[i]
            s.status = game.status
            s.lesson = game.lesson
            if s.lesson != summaries[i].lesson { s.rebuildSearchText() }
            s.myColor = game.myColor
            s.criticalCount = game.criticalCount
            s.plyCount = game.plyCount
            s.analyzedAt = game.analyzedAt
            s.reviewCount = game.reviewCount
            s.lastReviewedAt = game.lastReviewedAt
            s.openQuestions = game.openQuestions
            s.analysisSeconds = game.analysisSeconds
            if s != summaries[i] { summaries[i] = s }
        }
        scheduleSave(game.id)
    }

    /// A change made from outside the open model (sidebar menus).
    func modify(_ id: UUID, _ change: (inout StoredGame) -> Void) {
        guard var g = load(id) else { return }
        change(&g)
        update(g)
        lastChanged = id
        revision += 1
    }

    func setStatus(_ id: UUID, _ status: AnalysisStatus) {
        modify(id) { g in
            g.status = status
            g.analyzedAt = status == .done ? (g.analyzedAt ?? Date()) : nil
        }
    }

    func setMyColor(_ id: UUID, _ color: PieceColor) {
        modify(id) { $0.myColor = color }
    }

    /// Bulk side change (after an import that could not tell your side).
    func setMyColor(_ ids: [UUID], _ color: PieceColor) {
        flush()
        try? dbQueue.write { db in
            for id in ids {
                let key = id.uuidString
                let changed = try db.execute(sql: "UPDATE game SET myColor = ? WHERE id = ? AND myColor != ?",
                                             arguments: [color.rawValue, key, color.rawValue])
                _ = changed
                if db.changesCount > 0 {
                    try db.execute(sql: "UPDATE annotation SET myMove = NOT myMove WHERE gameId = ?", arguments: [key])
                }
            }
        }
        reloadSummaries()
        revision += 1
    }

    func delete(_ id: UUID) {
        saveTasks[id]?.cancel()
        saveTasks[id] = nil
        pending[id] = nil
        try? dbQueue.write { db in
            _ = try GameRecord.deleteOne(db, key: id.uuidString)
            // The FTS table has no foreign key: its rows go by hand.
            try db.execute(sql: "DELETE FROM note WHERE gameId = ?", arguments: [id.uuidString])
        }
        summaries.removeAll { $0.id == id }
        revision += 1
    }

    // MARK: Persistence

    private func scheduleSave(_ id: UUID) {
        saveTasks[id]?.cancel()
        saveTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.saveInBackground(id)
        }
    }

    /// The debounced path: encoding and the write happen off the main thread; the
    /// pending copy stays until the write lands, so reads in between see the edit.
    private func saveInBackground(_ id: UUID) async {
        guard let g = pending[id] else { return }
        let queue = dbQueue
        do {
            // Only an existing row is updated here: a game deleted while this save was
            // queued must not come back. New games are inserted through `add`.
            try await queue.write { db in
                guard try GameRecord.exists(db, key: id.uuidString) else { return }
                try Database.save(g, in: db)
            }
            if pending[id] == g { pending[id] = nil }
        } catch {
            Log.store.error("save failed for \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
            loadError = "Could not save a game: \(error.localizedDescription)"
        }
    }

    /// The synchronous path, for flush and tests.
    func saveNow(_ id: UUID) {
        guard let g = pending[id] else { return }
        do {
            try dbQueue.write { db in try Database.save(g, in: db) }
            pending[id] = nil
        } catch {
            Log.store.error("save failed for \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
            loadError = "Could not save a game: \(error.localizedDescription)"
        }
    }

    func flush() {
        for id in Array(pending.keys) { saveNow(id) }
    }

    // MARK: Red lights

    private(set) var redLights: [RedLight] = []

    func reloadRedLights() {
        redLights = ((try? dbQueue.read { db in try RedLightRow.order(Column("createdAt").desc).fetchAll(db) }) ?? []).map(\.redLight)
    }

    @discardableResult
    func addRedLight(_ text: String, opening: String? = nil, from gameId: UUID? = nil) -> RedLight? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let r = RedLight(text: t, opening: opening, gameId: gameId)
        try? dbQueue.write { db in try RedLightRow(r).insert(db) }
        reloadRedLights()
        revision += 1
        return r
    }

    func updateRedLight(_ id: UUID, text: String? = nil, opening: String?? = nil) {
        guard var r = redLights.first(where: { $0.id == id }) else { return }
        if let text { r.text = text }
        if let opening { r.opening = opening }
        try? dbQueue.write { db in try RedLightRow(r).update(db) }
        reloadRedLights()
        revision += 1
    }

    func deleteRedLight(_ id: UUID) {
        try? dbQueue.write { db in _ = try RedLightRow.deleteOne(db, key: id.uuidString) }
        reloadRedLights()
        revision += 1
    }

    /// General red lights plus those tied to `opening`'s family.
    func redLights(for opening: String?) -> [RedLight] {
        let family = openingFamily(opening)
        return redLights.filter { $0.opening == nil || $0.opening == family }
    }

    // MARK: Legacy JSON files (the first build stored one file per game)

    private func migrateLegacyJSON(next dir: URL) {
        let legacy = dir.appendingPathComponent("games", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil),
              !files.isEmpty else { return }
        var games: [StoredGame] = []
        for f in files where f.pathExtension == "json" {
            if let data = try? Data(contentsOf: f), let g = try? JSONDecoder.store.decode(StoredGame.self, from: data) {
                games.append(g)
            }
        }
        addNow(games)
        let stamp = ISO8601DateFormatter.plain.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        try? FileManager.default.moveItem(at: legacy, to: dir.appendingPathComponent("games-imported-\(stamp)"))
    }
}

extension JSONEncoder {
    static let store: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(ISO8601DateFormatter.fractional.string(from: date))
        }
        e.outputFormatting = [.sortedKeys]
        return e
    }()
}

extension JSONDecoder {
    static let store: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = ISO8601DateFormatter.fractional.date(from: s) ?? ISO8601DateFormatter.plain.date(from: s) { return date }
            throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "bad date \(s)")
        }
        return d
    }()
}

extension ISO8601DateFormatter {
    /// Keeps milliseconds so a saved game decodes equal to what was in memory.
    static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let plain = ISO8601DateFormatter()
}
