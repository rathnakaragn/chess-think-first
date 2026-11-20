import Foundation
import GRDB

/// Journal numbers: SQL over `annotation` / `guess` / `game`, never over trees.
extension GameStore {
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
}
