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

    // MARK: Journal queries

    struct Stats: Equatable {
        var games = 0, done = 0, inProgress = 0, critical = 0, guesses = 0, matched = 0
        var mistakes = 0, improved = 0          // my ?! ? ?? moves, and those with a better move found
        var confirmed = 0, refuted = 0          // improvements checked elsewhere
        var openQuestions = 0, analysisMinutes = 0
    }

    func stats() -> Stats {
        flush()
        return (try? dbQueue.read { db -> Stats in
            var s = Stats()
            s.games = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM game g ") ?? 0
            s.done = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM game g WHERE status = 'done'") ?? 0
            s.inProgress = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM game g WHERE status = 'inProgress'") ?? 0
            s.critical = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.critical") ?? 0
            s.guesses = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM guess q JOIN game g ON g.id = q.gameId ") ?? 0
            s.matched = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM guess q JOIN game g ON g.id = q.gameId WHERE q.matched") ?? 0
            s.mistakes = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.myMove AND a.verdict IN \(MoveVerdict.mistakeSQL)") ?? 0
            s.improved = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.myMove AND a.improved") ?? 0
            s.confirmed = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.checked = 'confirmed'") ?? 0
            s.refuted = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.checked = 'refuted'") ?? 0
            s.openQuestions = try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(openQuestions), 0) FROM game g ") ?? 0
            s.analysisMinutes = (try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(analysisSeconds), 0) FROM game g ") ?? 0) / 60
            return s
        }) ?? Stats()
    }

    /// Reasons you gave on your moves; `from`/`to` bound the game date.
    func tagCounts(from: Date? = nil, to: Date? = nil) -> [(MistakeTag, Int)] {
        flush()
        var f = "1"
        var args: StatementArguments = []
        if let from { f += " AND COALESCE(g.date, g.importedAt) >= ?"; args += [from] }
        if let to { f += " AND COALESCE(g.date, g.importedAt) < ?"; args += [to] }
        let tagStrings = (try? dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT a.tags FROM annotation a JOIN game g ON g.id = a.gameId WHERE \(f) AND a.tags != ''", arguments: args)
        }) ?? []
        var counts: [MistakeTag: Int] = [:]
        for s in tagStrings {
            for raw in s.split(separator: ",") { if let t = MistakeTag(rawValue: String(raw)) { counts[t, default: 0] += 1 } }
        }
        return counts.map { ($0.key, $0.value) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.label < $1.0.label }
    }

    /// Verdicts on your own moves.
    func verdictCounts() -> [MoveVerdict: Int] {
        flush()
        let rows = (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT a.verdict, COUNT(*) AS n FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.myMove AND a.verdict IS NOT NULL GROUP BY a.verdict")
        }) ?? []
        var out: [MoveVerdict: Int] = [:]
        for r in rows { if let v = MoveVerdict(rawValue: r["verdict"]) { out[v] = r["n"] } }
        return out
    }

    func lessons() -> [GameSummary] {
        summaries.filter { !$0.lesson.isEmpty }
    }

    /// Positions where you listed candidates on the main line, and how often the
    /// move you actually played was among them.
    struct CandidateStats: Equatable { var scored = 0, hits = 0 }

    func candidateStats(from: Date? = nil, to: Date? = nil) -> CandidateStats {
        flush()
        var f = "1"
        var args: StatementArguments = []
        if let from { f += " AND COALESCE(g.date, g.importedAt) >= ?"; args += [from] }
        if let to { f += " AND COALESCE(g.date, g.importedAt) < ?"; args += [to] }
        return (try? dbQueue.read { db -> CandidateStats in
            var c = CandidateStats()
            c.scored = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE \(f) AND a.mainLine AND a.candidateHit IS NOT NULL", arguments: args) ?? 0
            c.hits = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM annotation a JOIN game g ON g.id = a.gameId WHERE \(f) AND a.mainLine AND a.candidateHit", arguments: args) ?? 0
            return c
        }) ?? CandidateStats()
    }

    /// One row per month a game was played, newest first (last 18 months).
    struct MonthStat: Identifiable, Equatable {
        var month: String            // "2025-10"
        var games = 0, analyzed = 0, critical = 0, mistakes = 0
        var guesses = 0, matched = 0, candScored = 0, candHits = 0
        var topTag: MistakeTag?
        var id: String { month }
        var guessPct: Double? { guesses > 0 ? Double(matched) / Double(guesses) * 100 : nil }
        var candPct: Double? { candScored > 0 ? Double(candHits) / Double(candScored) * 100 : nil }
        var label: String {
            let parts = month.split(separator: "-")
            guard parts.count == 2, let m = Int(parts[1]) else { return month }
            return "\(Calendar.current.shortMonthSymbols[m - 1]) \(parts[0])"
        }
    }

    func monthly(limit: Int = 18) -> [MonthStat] {
        flush()
        return (try? dbQueue.read { db -> [MonthStat] in
            var byMonth: [String: MonthStat] = [:]
            func stat(_ m: String) -> MonthStat { byMonth[m] ?? MonthStat(month: m) }
            let monthExpr = "strftime('%Y-%m', COALESCE(g.date, g.importedAt))"
            for r in try Row.fetchAll(db, sql: "SELECT \(monthExpr) AS m, COUNT(*) AS n, SUM(status = 'done') AS d FROM game g GROUP BY m") {
                var st = stat(r["m"]); st.games = r["n"]; st.analyzed = r["d"]; byMonth[st.month] = st
            }
            let aSQL = "SELECT \(monthExpr) AS m, a.verdict AS v, a.critical AS c, a.tags AS t, a.candidateHit AS h, a.myMove AS mine FROM annotation a JOIN game g ON g.id = a.gameId WHERE a.mainLine"
            var tagCounts: [String: [MistakeTag: Int]] = [:]
            for r in try Row.fetchAll(db, sql: aSQL) {
                var st = stat(r["m"])
                if (r["c"] as Bool) { st.critical += 1 }
                let mine: Bool = r["mine"]
                if mine, let v: Int = r["v"], MoveVerdict.mistakeRawValues.contains(v) { st.mistakes += 1 }
                if let h: Bool = r["h"] { st.candScored += 1; if h { st.candHits += 1 } }
                let tags: String = r["t"]
                for raw in tags.split(separator: ",") { if let t = MistakeTag(rawValue: String(raw)) { tagCounts[st.month, default: [:]][t, default: 0] += 1 } }
                byMonth[st.month] = st
            }
            for r in try Row.fetchAll(db, sql: "SELECT \(monthExpr) AS m, COUNT(*) AS n, SUM(matched) AS k FROM guess q JOIN game g ON g.id = q.gameId GROUP BY m") {
                var st = stat(r["m"]); st.guesses = r["n"]; st.matched = r["k"]; byMonth[st.month] = st
            }
            for (m, counts) in tagCounts { byMonth[m]?.topTag = counts.max { $0.value < $1.value }?.key }
            return byMonth.values.sorted { $0.month > $1.month }.prefix(limit).map { $0 }
        }) ?? []
    }

    /// Openings (family: the name before ":" or its first two words) with how you
    /// fare in them and where your own verdicts say you go wrong.
    struct OpeningStat: Identifiable, Equatable {
        var family: String
        var games = 0, wins = 0, losses = 0, analyzed = 0, mistakes = 0
        var topTag: MistakeTag?
        var id: String { family }
        var scorePct: Int { games > 0 ? Int((Double(wins) + 0.5 * Double(games - wins - losses)) / Double(games) * 100) : 0 }
    }

    func byOpening(limit: Int = 15) -> [OpeningStat] {
        flush()
        var byFamily: [String: OpeningStat] = [:]
        for g in summaries {
            let f = openingFamily(g.opening)
            var st = byFamily[f] ?? OpeningStat(family: f)
            st.games += 1
            if g.outcome == .win { st.wins += 1 } else if g.outcome == .loss { st.losses += 1 }
            if g.status == .done { st.analyzed += 1 }
            byFamily[f] = st
        }
        let fsql = "1", fargs: StatementArguments = []
        let rows = (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT g.opening AS o, a.verdict AS v, a.tags AS t FROM annotation a JOIN game g ON g.id = a.gameId WHERE \(fsql) AND a.mainLine AND a.myMove", arguments: fargs)
        }) ?? []
        var tagCounts: [String: [MistakeTag: Int]] = [:]
        for r in rows {
            let f = openingFamily(r["o"])
            if let v: Int = r["v"], MoveVerdict.mistakeRawValues.contains(v) { byFamily[f]?.mistakes += 1 }
            let tags: String = r["t"]
            for raw in tags.split(separator: ",") { if let t = MistakeTag(rawValue: String(raw)) { tagCounts[f, default: [:]][t, default: 0] += 1 } }
        }
        for (f, counts) in tagCounts { byFamily[f]?.topTag = counts.max { $0.value < $1.value }?.key }
        return byFamily.values.sorted { $0.games != $1.games ? $0.games > $1.games : $0.family < $1.family }.prefix(limit).map { $0 }
    }

    // MARK: Lines — your repertoire as a tree, with games and score per branch

    final class LineNode: Identifiable {
        let id = UUID()
        let san: String
        let ply: Int                 // 1-based
        var games = 0, wins = 0, draws = 0, losses = 0
        var children: [LineNode] = []
        /// Set by `prune`: the children above the threshold, biggest first; nil for a leaf.
        var visibleChildren: [LineNode]?
        init(san: String, ply: Int) { self.san = san; self.ply = ply }

        var label: String { ply % 2 == 1 ? "\(ply / 2 + 1). \(san)" : "\(ply / 2). … \(san)" }
        var scorePct: Int { games > 0 ? Int((Double(wins) + 0.5 * Double(draws)) / Double(games) * 100) : 0 }
        /// Children worth showing: at least `minGames`, biggest first; nil when none (a leaf for OutlineGroup).
        func shown(minGames: Int) -> [LineNode]? {
            let c = children.filter { $0.games >= minGames }.sorted { $0.games > $1.games }
            return c.isEmpty ? nil : c
        }

        /// Fills `visibleChildren` down the tree for OutlineGroup, which takes a key path.
        func prune(minGames: Int) {
            visibleChildren = shown(minGames: minGames)
            visibleChildren?.forEach { $0.prune(minGames: minGames) }
        }
    }

    /// The prefix tree of the main lines of your games as `color`, up to 12 plies.
    func lines(as color: PieceColor) -> LineNode {
        let root = LineNode(san: "", ply: 0)
        let rows = (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT openingLine, result FROM game WHERE myColor = ? AND openingLine != ''", arguments: [color.rawValue])
        }) ?? []
        for r in rows {
            let sans = (r["openingLine"] as String).split(separator: " ").map(String.init)
            let result: String = r["result"]
            let (w, d, l): (Int, Int, Int) = result == "1/2-1/2" ? (0, 1, 0)
                : ((result == "1-0") == (color == .white) && result != "*") ? (1, 0, 0)
                : (result == "*" ? (0, 0, 0) : (0, 0, 1))
            var node = root
            node.games += 1; node.wins += w; node.draws += d; node.losses += l
            for (i, san) in sans.enumerated() {
                let child: LineNode
                if let c = node.children.first(where: { $0.san == san }) { child = c }
                else { child = LineNode(san: san, ply: i + 1); node.children.append(child) }
                child.games += 1; child.wins += w; child.draws += d; child.losses += l
                node = child
            }
        }
        return root
    }

    /// Branches of your repertoire that score worst, among those with enough games.
    struct WeakLine: Identifiable, Equatable {
        var color: PieceColor
        var moves: String        // "1.e4 d5 2.exd5 Nf6 3.d4"
        var games: Int
        var scorePct: Int
        var id: String { "\(color.rawValue) \(moves)" }
    }

    func worstLines(minGames: Int = 10, maxPlies: Int = 6, limit: Int = 3) -> [WeakLine] {
        var out: [WeakLine] = []
        for color in [PieceColor.white, .black] {
            let root = lines(as: color)
            var stack: [(LineNode, [String])] = root.children.map { ($0, []) }
            while let (node, prefix) = stack.popLast() {
                guard node.games >= minGames else { continue }
                let path = prefix + [node.san]
                // Only report a branch that is worse than its parent line, so nested lines don't repeat.
                let moves = path.enumerated().map { i, san in (i % 2 == 0 ? "\(i / 2 + 1)." : "") + san }.joined(separator: " ")
                out.append(WeakLine(color: color, moves: moves, games: node.games, scorePct: node.scorePct))
                if path.count < maxPlies { stack.append(contentsOf: node.children.map { ($0, path) }) }
            }
        }
        // Worst first; drop lines that are prefixes of a reported worse line.
        let sorted = out.sorted { $0.scorePct != $1.scorePct ? $0.scorePct < $1.scorePct : $0.games > $1.games }
        var kept: [WeakLine] = []
        for l in sorted where !kept.contains(where: { $0.color == l.color && ($0.moves.hasPrefix(l.moves) || l.moves.hasPrefix($0.moves)) }) {
            kept.append(l)
            if kept.count == limit { break }
        }
        return kept
    }

    /// Games lost on the clock since `from`.
    func clockLosses(from: Date) -> Int {
        summaries.filter { $0.outcome == .loss && $0.sortDate >= from && GameQuality.ending(termination: $0.termination, result: $0.result) == .clock }.count
    }

    // MARK: Position search — "from here, in your other games"

    struct Continuation: Identifiable, Equatable {
        var san: String                // "" when the game ended here
        var games = 0, wins = 0, draws = 0, losses = 0
        var id: String { san }
        var scorePct: Int { games > 0 ? Int((Double(wins) + 0.5 * Double(draws)) / Double(games) * 100) : 0 }
    }

    struct Sighting: Equatable {
        var games = 0                  // other games of yours, same color, that reached the position
        var continuations: [Continuation] = []   // biggest first
        static let none = Sighting()
    }

    /// Your other games as `color` that reached the position `key` (a `PositionRow.key`)
    /// by any move order, within the first `PositionRow.depth` plies, and what you played next.
    func sighting(ofPositionKey key: String, as color: PieceColor, excluding gameId: UUID) -> Sighting {
        let rows = (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT p.next, g.result, g.id AS gid FROM position p JOIN game g ON g.id = p.gameId
                WHERE p.key = ? AND g.myColor = ? AND g.id != ?
                """, arguments: [key, color.rawValue, gameId.uuidString])
        }) ?? []
        var by: [String: Continuation] = [:]
        for r in rows {
            let san: String = r["next"], result: String = r["result"]
            var c = by[san] ?? Continuation(san: san)
            c.games += 1
            if result == "1/2-1/2" { c.draws += 1 }
            else if result == "*" { }
            else if (result == "1-0") == (color == .white) { c.wins += 1 } else { c.losses += 1 }
            by[san] = c
        }
        let list = by.values.sorted { $0.games != $1.games ? $0.games > $1.games : $0.san < $1.san }
        return Sighting(games: Set(rows.map { $0["gid"] as String }).count, continuations: list)
    }

    // MARK: The goal — Arena Grandmaster on worldchess.com

    struct GoalProgress: Equatable {
        var games: Int                 // rated games on the goal site
        var current: Int?              // rating in the newest game
        var peak: Int?
        var monthAgo: Int?             // rating in the newest game at least 30 days old
        var streak: Int                // consecutive newest games at or above the goal rating
        var lastDate: Date?
    }

    /// Your progress toward `AppConfig.goalRating` held for `AppConfig.goalGames` games,
    /// read from the ratings recorded on your own games on the goal site.
    func goalProgress(now: Date = Date()) -> GoalProgress {
        let games = summaries
            .filter { $0.source == AppConfig.goalSite && ($0.myElo ?? 0) > 0 }
            .sorted { $0.sortDate > $1.sortDate }
        guard let newest = games.first else { return GoalProgress(games: 0, current: nil, peak: nil, monthAgo: nil, streak: 0, lastDate: nil) }
        let monthAgo = games.first { $0.sortDate <= now.addingTimeInterval(-30 * 86400) }?.myElo
        var streak = 0
        for g in games { if (g.myElo ?? 0) >= AppConfig.goalRating { streak += 1 } else { break } }
        return GoalProgress(games: games.count, current: newest.myElo, peak: games.compactMap(\.myElo).max(),
                            monthAgo: monthAgo, streak: streak, lastDate: newest.sortDate)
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

    // MARK: The queue — which games deserve your attention next

    struct QueueEntry: Identifiable, Equatable {
        var game: GameSummary
        var score: Int
        var reasons: [String]
        var id: UUID { game.id }
    }

    /// Games with positions marked to revisit, with the oldest mark's date (second pass waiting).
    func gamesWithRevisits() -> [UUID: Date?] {
        let rows = (try? dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT gameId, MIN(revisitAt) AS oldest FROM annotation WHERE revisit GROUP BY gameId")
        }) ?? []
        var out: [UUID: Date?] = [:]
        for r in rows { if let id = UUID(uuidString: r["gameId"]) { out[id] = r["oldest"] as Date? } }
        return out
    }

    /// Games with questions still unanswered, newest first.
    func withOpenQuestions() -> [GameSummary] {
        summaries.filter { $0.openQuestions > 0 }
    }

    /// Analyzed games whose spaced review is due.
    func dueReviews() -> [GameSummary] {
        summaries.filter(\.isReviewDue).sorted { ($0.reviewDue ?? .distantPast) < ($1.reviewDue ?? .distantPast) }
    }

    /// The opening families you play most as `color` (top three), for the ranking.
    /// Per color, because as White one family (King's Pawn) holds most games.
    func mainOpenings(as color: PieceColor) -> Set<String> {
        var counts: [String: Int] = [:]
        for g in summaries where g.opening != nil && g.myColor == color { counts[openingFamily(g.opening), default: 0] += 1 }
        return Set(counts.sorted { $0.value > $1.value }.prefix(3).map(\.key))
    }

    /// Unanalyzed games ranked by what is likely to teach you something (see
    /// `GameQuality.score`), with reviews due and second passes on top.
    func queue(limit: Int = 25) -> [QueueEntry] {
        let revisits = gamesWithRevisits()
        let openings: [PieceColor: Set<String>] = [.white: mainOpenings(as: .white), .black: mainOpenings(as: .black)]
        return summaries.compactMap { g -> QueueEntry? in
            if g.isReviewDue {
                return QueueEntry(game: g, score: 100, reasons: ["review due", "review \(g.reviewCount + 1) of \(reviewIntervalsDays.count)"])
            }
            guard g.status != .done else { return nil }
            var scored = GameQuality.score(g, mainOpenings: openings[g.myColor] ?? [])
            if g.status == .inProgress { scored.score += 3; scored.reasons.insert("in progress", at: 0) }
            if let marked = revisits[g.id] {
                scored.score += 2
                if let at = marked {
                    let days = Calendar.current.dateComponents([.day], from: at, to: Date()).day ?? 0
                    scored.reasons.insert(days == 0 ? "second pass: marked today" : days == 1 ? "second pass: marked yesterday" : "second pass: marked \(days) days ago", at: 0)
                    if days >= 1 { scored.score += 1 }     // slept on it: the book's moment
                } else {
                    scored.reasons.insert("second pass waiting", at: 0)
                }
            }
            return QueueEntry(game: g, score: scored.score, reasons: scored.reasons)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.game.sortDate > $1.game.sortDate }
        .prefix(limit).map { $0 }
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

/// The opening family a game belongs to, the same whichever site named it:
/// "Sicilian Defense: Najdorf Variation" → "Sicilian Defense";
/// "Sicilian Defense Open 2 Nf3 d6" (chess.com) → "Sicilian Defense";
/// "Kings Pawn Game", "King's Pawn Game" and "Kings Pawn" → "King's Pawn";
/// "Caro Kann Defense" and "Caro-Kann Defense" → "Caro-Kann";
/// "Van 't Kruijs Opening" → "Van 't Kruijs".
func openingFamily(_ name: String?) -> String {
    guard var name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return "Unknown opening" }
    if let colon = name.firstIndex(of: ":") { name = String(name[..<colon]).trimmingCharacters(in: .whitespaces) }
    // Normalise site spellings before cutting.
    name = name.replacingOccurrences(of: "’", with: "'")
    let generic: Set<String> = ["defense", "defence", "opening", "game", "gambit", "attack", "system", "variation", "declined", "accepted"]
    var words = name.split(separator: " ").map(String.init)
    // Drop the generic noun that follows the name ("Sicilian Defense Open…" → keep up to it).
    if let i = words.firstIndex(where: { generic.contains($0.lowercased()) }), i > 0 {
        words = Array(words[..<i])
    } else {
        words = Array(words.prefix(2))
    }
    var family = words.joined(separator: " ")
    // Known spellings that differ between sites.
    let canon: [String: String] = [
        "kings pawn": "King's Pawn", "king's pawn": "King's Pawn",
        "queens pawn": "Queen's Pawn", "queen's pawn": "Queen's Pawn",
        "kings indian": "King's Indian", "king's indian": "King's Indian",
        "queens indian": "Queen's Indian", "queen's indian": "Queen's Indian",
        "kings gambit": "King's Gambit", "king's gambit": "King's Gambit",
        "queens gambit": "Queen's Gambit", "queen's gambit": "Queen's Gambit",
        "kings fianchetto": "King's Fianchetto", "king's fianchetto": "King's Fianchetto",
        "caro kann": "Caro-Kann", "caro-kann": "Caro-Kann",
        "alekhines": "Alekhine's", "alekhine's": "Alekhine's",
        "owens": "Owen's", "owen's": "Owen's",
        "bishops": "Bishop's", "bishop's": "Bishop's",
        "van 't": "Van 't Kruijs", "van t": "Van 't Kruijs",
        "petrovs": "Petrov's", "petrov's": "Petrov's", "petroffs": "Petrov's",
    ]
    if let c = canon[family.lowercased()] { family = c }
    return family
}
