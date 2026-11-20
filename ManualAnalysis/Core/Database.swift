import Foundation
import GRDB

// SQLite schema (via GRDB). One row per game with the move tree as a JSON blob —
// the tree always loads and saves as a whole — plus flat tables the Journal and
// search can query without touching any tree: annotations, guesses, and an FTS5
// index over everything you have written.

/// What a summary and a full game answer the same way (outcome, site), so the code lives once.
protocol GameFacts {
    var result: String { get }
    var myColor: PieceColor { get }
    var source: String { get }
    var siteTag: String? { get }
}

extension GameFacts {
    var outcome: ResultStyle {
        switch (result, myColor) {
        case ("1-0", .white), ("0-1", .black): return .win
        case ("1-0", .black), ("0-1", .white): return .loss
        case ("1/2-1/2", _): return .draw
        default: return .unknown
        }
    }

    var siteLabel: String {
        let s = (siteTag ?? source).lowercased()
        // "worldchess.com" contains "chess.com": test the specific names first.
        if s.contains("worldchess") { return "worldchess.com" }
        if s.contains("lichess") { return "lichess" }
        if s.contains("chess.com") { return "chess.com" }
        return source
    }
}

/// What the sidebar and Journal need about a game — no tree.
struct GameSummary: Identifiable, Equatable, Hashable, Sendable, GameFacts {
    let id: UUID
    var white: String
    var black: String
    var myColor: PieceColor
    var result: String
    var date: Date?
    var importedAt: Date
    var site: String?
    var link: String?
    var opening: String?
    var timeControl: String?
    var whiteElo: Int?
    var blackElo: Int?
    var source: String
    var status: AnalysisStatus
    var lesson: String
    var plyCount: Int
    var criticalCount: Int
    var analyzedAt: Date?
    var reviewCount: Int
    var lastReviewedAt: Date?
    var openQuestions: Int
    var analysisSeconds: Int
    var termination: String?
    var longThinks: Int
    var materialSwings: Int

    var reviewDue: Date? { status == .done ? reviewDueDate(analyzedAt: analyzedAt, lastReviewedAt: lastReviewedAt, reviewCount: reviewCount) : nil }
    var isReviewDue: Bool { reviewDue.map { $0 <= Date() } ?? false }

    var opponent: String { myColor == .white ? black : white }
    var opponentElo: Int? { myColor == .white ? blackElo : whiteElo }
    var myElo: Int? { myColor == .white ? whiteElo : blackElo }
    var timeClass: String? { ManualAnalysis.timeClass(fromControl: timeControl) }

    var siteTag: String? { site }

    /// Text the sidebar search matches directly (notes go through FTS). Computed once
    /// when the summary is built, not per keystroke per game.
    var searchText: String = ""

    private static let searchDate: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .none; return f }()
    mutating func rebuildSearchText() {
        searchText = [white, black, result, opening ?? "", lesson, siteLabel, date.map { Self.searchDate.string(from: $0) } ?? ""]
            .joined(separator: " ").lowercased()
    }

    var sortDate: Date { date ?? importedAt }
}

/// The `game` table.
struct GameRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "game"

    var id: String
    var white: String
    var black: String
    var myColor: String
    var result: String
    var date: Date?
    var importedAt: Date
    var site: String?
    var link: String?
    var opening: String?
    var timeControl: String?
    var whiteElo: Int?
    var blackElo: Int?
    var source: String
    var fingerprint: String
    var status: String
    var lesson: String
    var impressions: String
    var analyzedAt: Date?
    var checklist: String          // comma-separated ChecklistStep raw values
    var plyCount: Int
    var criticalCount: Int
    var headers: Data              // JSON [String: String]
    var tree: Data                 // JSON GameTree
    var solitaire: Data            // JSON [SolitaireAttempt]
    var notes: String              // everything written, for FTS
    var reviewCount: Int
    var lastReviewedAt: Date?
    var reviews: Data              // JSON [ReviewRecord]
    var timeClass: String?         // bullet / blitz / rapid / classical / daily, from TimeControl
    var questions: Data            // JSON [AnalysisQuestion]
    var openQuestions: Int
    var analysisSeconds: Int
    var afterCheck: String
    var termination: String?
    var longThinks: Int
    var materialSwings: Int
    var openingLine: String        // the first 12 plies as SAN, space-separated (the Lines card)

    init(_ g: StoredGame) throws {
        id = g.id.uuidString
        white = g.white
        black = g.black
        myColor = g.myColor.rawValue
        result = g.result
        date = g.date
        importedAt = g.importedAt
        site = g.headers.site
        link = g.headers.link
        opening = g.opening
        timeControl = g.headers.timeControl
        whiteElo = g.headers.whiteElo
        blackElo = g.headers.blackElo
        source = g.source
        fingerprint = g.fingerprint
        status = g.status.rawValue
        lesson = g.lesson
        impressions = g.impressions
        analyzedAt = g.analyzedAt
        checklist = g.checklist.map(\.rawValue).sorted().joined(separator: ",")
        plyCount = g.plyCount
        criticalCount = g.criticalCount
        headers = try JSONEncoder.store.encode(g.headers.fields)
        tree = try JSONEncoder.store.encode(g.tree)
        solitaire = try JSONEncoder.store.encode(g.solitaire)
        notes = g.notesText
        reviewCount = g.reviewCount
        lastReviewedAt = g.lastReviewedAt
        reviews = try JSONEncoder.store.encode(g.reviews)
        timeClass = ManualAnalysis.timeClass(fromControl: g.headers.timeControl)
        questions = try JSONEncoder.store.encode(g.questions)
        openQuestions = g.openQuestions
        analysisSeconds = g.analysisSeconds
        afterCheck = g.afterCheck
        termination = g.headers.termination
        let q = GameQuality.signals(tree: g.tree, timeControl: g.headers.timeControl, myColor: g.myColor)
        longThinks = q.longThinks
        materialSwings = q.materialSwings
        openingLine = g.tree.mainLineSAN.prefix(GameRecord.lineDepth).joined(separator: " ")
    }

    static let lineDepth = 12

    func game() throws -> StoredGame {
        var g = StoredGame(
            id: UUID(uuidString: id) ?? UUID(),
            headers: PGNHeaders(fields: try JSONDecoder.store.decode([String: String].self, from: headers)),
            tree: try JSONDecoder.store.decode(GameTree.self, from: tree),
            myColor: PieceColor(rawValue: myColor) ?? .white,
            source: source,
            fingerprint: fingerprint,
            importedAt: importedAt)
        g.status = AnalysisStatus(rawValue: status) ?? .new
        g.lesson = lesson
        g.impressions = impressions
        g.analyzedAt = analyzedAt
        g.checklist = Set(checklist.split(separator: ",").compactMap { ChecklistStep(rawValue: String($0)) })
        g.solitaire = (try? JSONDecoder.store.decode([SolitaireAttempt].self, from: solitaire)) ?? []
        g.reviews = (try? JSONDecoder.store.decode([ReviewRecord].self, from: reviews)) ?? []
        g.questions = (try? JSONDecoder.store.decode([AnalysisQuestion].self, from: questions)) ?? []
        g.analysisSeconds = analysisSeconds
        g.afterCheck = afterCheck
        return g
    }

    /// Only the summary columns, for the sidebar — skips the blobs.
    static let summaryColumns: [String] = [
        "id", "white", "black", "myColor", "result", "date", "importedAt", "site", "link", "opening",
        "timeControl", "whiteElo", "blackElo", "source", "status", "lesson", "plyCount", "criticalCount",
        "analyzedAt", "reviewCount", "lastReviewedAt", "openQuestions", "analysisSeconds",
        "termination", "longThinks", "materialSwings",
    ]

    static func summary(from row: Row) -> GameSummary {
        GameSummary(
            id: UUID(uuidString: row["id"]) ?? UUID(),
            white: row["white"], black: row["black"],
            myColor: PieceColor(rawValue: row["myColor"]) ?? .white,
            result: row["result"], date: row["date"], importedAt: row["importedAt"],
            site: row["site"], link: row["link"], opening: row["opening"], timeControl: row["timeControl"],
            whiteElo: row["whiteElo"], blackElo: row["blackElo"], source: row["source"],
            status: AnalysisStatus(rawValue: row["status"]) ?? .new,
            lesson: row["lesson"], plyCount: row["plyCount"], criticalCount: row["criticalCount"],
            analyzedAt: row["analyzedAt"], reviewCount: row["reviewCount"], lastReviewedAt: row["lastReviewedAt"],
            openQuestions: row["openQuestions"], analysisSeconds: row["analysisSeconds"],
            termination: row["termination"], longThinks: row["longThinks"], materialSwings: row["materialSwings"])
    }
}

extension GameSummary {
    static func built(from row: Row) -> GameSummary {
        var s = GameRecord.summary(from: row)
        s.rebuildSearchText()
        return s
    }
}

/// The `position` table: the positions of each game's main line for the first
/// `PositionRow.depth` plies, keyed so the same position reached by another move
/// order matches. `next` is the move played from it in that game ("" at the end).
struct PositionRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "position"
    static let depth = 24

    var gameId: String
    var ply: Int
    var key: String
    var next: String

    /// Placement, side to move and castling rights. The en passant square is left out:
    /// it differs by move order (1. e4 e5 2. Nf3 Nc6 vs 1. Nf3 Nc6 2. e4 e5) in positions
    /// that are the same for every practical purpose; a real en passant chance is rare
    /// in the first 12 moves and is not worth losing transpositions over.
    static func key(fen: String) -> String {
        fen.split(separator: " ").prefix(3).joined(separator: " ")
    }

    static func rows(gameId: String, tree: GameTree) -> [PositionRow] {
        var out: [PositionRow] = []
        var cur = tree.rootID
        var ply = 0
        while ply < depth, let node = tree.nodes[cur] {
            let next = node.children.first.flatMap { tree.nodes[$0]?.san } ?? ""
            out.append(PositionRow(gameId: gameId, ply: ply, key: key(fen: node.fen), next: next))
            guard let n = node.children.first else { break }
            cur = n; ply += 1
        }
        return out
    }
}

/// The `annotation` table: one row per annotated node, rebuilt from the tree on save.
struct AnnotationRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "annotation"

    var gameId: String
    var ply: Int
    var san: String
    var mainLine: Bool
    var myMove: Bool
    var verdict: Int?
    var tags: String          // comma-separated MistakeTag raw values
    var critical: Bool
    var hasThink: Bool
    var candidates: Int        // candidate moves listed in the position after this move
    var candidateHit: Bool?    // the move played next was among them (nil: not scorable)
    var improved: Bool         // a judged mistake whose better move was found
    var checked: String?       // "confirmed" / "refuted" by a later check elsewhere
    var revisit: Bool
    var revisitAt: Date?

    static func rows(for g: StoredGame) -> [AnnotationRow] {
        let main = Set(g.tree.mainLine)
        return g.tree.nodes.values.compactMap { n in
            guard !n.isRoot, n.hasAnnotation || n.verdict != nil else { return nil }
            return AnnotationRow(gameId: g.id.uuidString, ply: n.ply, san: n.san, mainLine: main.contains(n.id),
                                 myMove: n.isWhiteMove == (g.myColor == .white),
                                 verdict: n.verdict?.rawValue, tags: n.tags.map(\.rawValue).joined(separator: ","),
                                 critical: n.critical, hasThink: !(n.think?.isEmpty ?? true),
                                 candidates: n.candidates.count, candidateHit: g.tree.candidateHit(n.id),
                                 improved: n.isImproved, checked: n.improvementCheck?.rawValue, revisit: n.revisit, revisitAt: n.revisitAt)
        }
    }
}

/// The `redlight` table.
struct RedLightRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "redlight"
    var id: String
    var text: String
    var opening: String?
    var gameId: String?
    var createdAt: Date

    init(_ r: RedLight) {
        id = r.id.uuidString; text = r.text; opening = r.opening; gameId = r.gameId?.uuidString; createdAt = r.createdAt
    }

    var redLight: RedLight {
        RedLight(id: UUID(uuidString: id) ?? UUID(), text: text, opening: opening, gameId: gameId.flatMap(UUID.init(uuidString:)), createdAt: createdAt)
    }
}

/// The `guess` table: guess-the-move attempts.
struct GuessRow: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "guess"

    var gameId: String
    var ply: Int
    var guessed: String
    var actual: String
    var matched: Bool
    var at: Date
    var inCandidates: Bool?
}

enum Database {
    static func open(at url: URL) throws -> DatabaseQueue {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(path: url.path, configuration: config)
        try migrator.migrate(queue)
        return queue
    }

    static func inMemory() throws -> DatabaseQueue {
        let queue = try DatabaseQueue()
        try migrator.migrate(queue)
        return queue
    }

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.create(table: "game") { t in
                t.primaryKey("id", .text)
                t.column("white", .text).notNull()
                t.column("black", .text).notNull()
                t.column("myColor", .text).notNull()
                t.column("result", .text).notNull()
                t.column("date", .datetime)
                t.column("importedAt", .datetime).notNull()
                t.column("site", .text)
                t.column("link", .text)
                t.column("opening", .text)
                t.column("timeControl", .text)
                t.column("whiteElo", .integer)
                t.column("blackElo", .integer)
                t.column("source", .text).notNull()
                t.column("fingerprint", .text).notNull().unique()
                t.column("status", .text).notNull()
                t.column("lesson", .text).notNull()
                t.column("impressions", .text).notNull()
                t.column("analyzedAt", .datetime)
                t.column("checklist", .text).notNull()
                t.column("plyCount", .integer).notNull()
                t.column("criticalCount", .integer).notNull()
                t.column("headers", .blob).notNull()
                t.column("tree", .blob).notNull()
                t.column("solitaire", .blob).notNull()
                t.column("notes", .text).notNull()
            }
            try db.create(indexOn: "game", columns: ["date"])
            try db.create(indexOn: "game", columns: ["status"])
            try db.create(table: "annotation") { t in
                t.belongsTo("game", onDelete: .cascade).notNull()
                t.column("ply", .integer).notNull()
                t.column("san", .text).notNull()
                t.column("mainLine", .boolean).notNull()
                t.column("myMove", .boolean).notNull()
                t.column("verdict", .integer)
                t.column("tags", .text).notNull()
                t.column("critical", .boolean).notNull()
                t.column("hasThink", .boolean).notNull()
            }
            try db.create(table: "guess") { t in
                t.belongsTo("game", onDelete: .cascade).notNull()
                t.column("ply", .integer).notNull()
                t.column("guessed", .text).notNull()
                t.column("actual", .text).notNull()
                t.column("matched", .boolean).notNull()
                t.column("at", .datetime).notNull()
            }
            try db.create(virtualTable: "note", using: FTS5()) { t in
                t.tokenizer = .porter(wrapping: .unicode61())
                t.column("gameId").notIndexed()
                t.column("text")
            }
        }
        m.registerMigration("v2-candidates") { db in
            try db.alter(table: "annotation") { t in
                t.add(column: "candidates", .integer).notNull().defaults(to: 0)
                t.add(column: "candidateHit", .boolean)
            }
            try db.alter(table: "guess") { t in
                t.add(column: "inCandidates", .boolean)
            }
        }
        m.registerMigration("v3-reviews") { db in
            try db.alter(table: "game") { t in
                t.add(column: "reviewCount", .integer).notNull().defaults(to: 0)
                t.add(column: "lastReviewedAt", .datetime)
                t.add(column: "reviews", .blob).notNull().defaults(to: Data("[]".utf8))
            }
        }
        m.registerMigration("v4-timeclass") { db in
            try db.alter(table: "game") { t in t.add(column: "timeClass", .text) }
            for row in try Row.fetchAll(db, sql: "SELECT id, timeControl FROM game") {
                let tc: String? = row["timeControl"]
                try db.execute(sql: "UPDATE game SET timeClass = ? WHERE id = ?",
                               arguments: [ManualAnalysis.timeClass(fromControl: tc), row["id"] as String])
            }
            try db.create(indexOn: "game", columns: ["timeClass"])
        }
        m.registerMigration("v5-questions-improvements") { db in
            try db.alter(table: "game") { t in
                t.add(column: "questions", .blob).notNull().defaults(to: Data("[]".utf8))
                t.add(column: "openQuestions", .integer).notNull().defaults(to: 0)
                t.add(column: "analysisSeconds", .integer).notNull().defaults(to: 0)
            }
            try db.alter(table: "annotation") { t in
                t.add(column: "improved", .boolean).notNull().defaults(to: false)
            }
        }
        m.registerMigration("v6-redlights-aftercheck") { db in
            try db.alter(table: "game") { t in t.add(column: "afterCheck", .text).notNull().defaults(to: "") }
            try db.alter(table: "annotation") { t in t.add(column: "checked", .text) }
            try db.create(table: "redlight") { t in
                t.primaryKey("id", .text)
                t.column("text", .text).notNull()
                t.column("opening", .text)
                t.column("gameId", .text)
                t.column("createdAt", .datetime).notNull()
            }
        }
        m.registerMigration("v7-revisit") { db in
            try db.alter(table: "annotation") { t in t.add(column: "revisit", .boolean).notNull().defaults(to: false) }
        }
        m.registerMigration("v8-revisit-date") { db in
            try db.alter(table: "annotation") { t in t.add(column: "revisitAt", .datetime) }
        }
        m.registerMigration("v9-quality") { db in
            try db.alter(table: "game") { t in
                t.add(column: "termination", .text)
                t.add(column: "longThinks", .integer).notNull().defaults(to: 0)
                t.add(column: "materialSwings", .integer).notNull().defaults(to: 0)
            }
            // Backfill from the stored trees, once.
            var skipped = 0
            defer { if skipped > 0 { Log.store.error("v9-quality: \(skipped) game(s) could not be decoded and were left unscored") } }
            for row in try Row.fetchAll(db, sql: "SELECT id, tree, headers, timeControl, myColor FROM game") {
                guard let tree = try? JSONDecoder.store.decode(GameTree.self, from: row["tree"] as Data),
                      let fields = try? JSONDecoder.store.decode([String: String].self, from: row["headers"] as Data) else { skipped += 1; continue }
                let color = PieceColor(rawValue: row["myColor"]) ?? .white
                let q = GameQuality.signals(tree: tree, timeControl: row["timeControl"], myColor: color)
                try db.execute(sql: "UPDATE game SET termination = ?, longThinks = ?, materialSwings = ? WHERE id = ?",
                               arguments: [fields["Termination"], q.longThinks, q.materialSwings, row["id"] as String])
            }
        }
        m.registerMigration("v10-lines") { db in
            try db.alter(table: "game") { t in t.add(column: "openingLine", .text).notNull().defaults(to: "") }
            var skipped = 0
            defer { if skipped > 0 { Log.store.error("v10-lines: \(skipped) game(s) could not be decoded and have no line") } }
            for row in try Row.fetchAll(db, sql: "SELECT id, tree FROM game") {
                guard let tree = try? JSONDecoder.store.decode(GameTree.self, from: row["tree"] as Data) else { skipped += 1; continue }
                try db.execute(sql: "UPDATE game SET openingLine = ? WHERE id = ?",
                               arguments: [tree.mainLineSAN.prefix(GameRecord.lineDepth).joined(separator: " "), row["id"] as String])
            }
        }
        m.registerMigration("v11-positions") { db in
            try db.create(table: "position") { t in
                t.belongsTo("game", onDelete: .cascade).notNull()
                t.column("ply", .integer).notNull()
                t.column("key", .text).notNull()
                t.column("next", .text).notNull()
            }
            try db.create(index: "position_key", on: "position", columns: ["key"])
            var skipped = 0
            defer { if skipped > 0 { Log.store.error("v11-positions: \(skipped) game(s) could not be decoded and have no positions") } }
            for row in try Row.fetchAll(db, sql: "SELECT id, tree FROM game") {
                guard let tree = try? JSONDecoder.store.decode(GameTree.self, from: row["tree"] as Data) else { skipped += 1; continue }
                for p in PositionRow.rows(gameId: row["id"], tree: tree) { try p.insert(db) }
            }
        }
        m.registerMigration("v12-note-orphans") { db in
            // Notes of games deleted before `delete` cleaned the FTS table.
            try db.execute(sql: "DELETE FROM note WHERE gameId NOT IN (SELECT id FROM game)")
        }
        return m
    }

    // MARK: Writes

    /// Inserts or replaces a game and its derived rows. Call inside a write transaction.
    static func save(_ g: StoredGame, in db: GRDB.Database) throws {
        try GameRecord(g).save(db)
        let id = g.id.uuidString
        try db.execute(sql: "DELETE FROM annotation WHERE gameId = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM guess WHERE gameId = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM note WHERE gameId = ?", arguments: [id])
        try db.execute(sql: "DELETE FROM position WHERE gameId = ?", arguments: [id])
        for a in AnnotationRow.rows(for: g) { try a.insert(db) }
        for p in PositionRow.rows(gameId: id, tree: g.tree) { try p.insert(db) }
        for s in g.solitaire {
            try GuessRow(gameId: id, ply: s.ply, guessed: s.guessed, actual: s.actual, matched: s.matched, at: s.at,
                         inCandidates: s.inCandidates).insert(db)
        }
        let notes = g.notesText
        if !notes.isEmpty {
            try db.execute(sql: "INSERT INTO note (gameId, text) VALUES (?, ?)", arguments: [id, notes])
        }
    }
}

extension StoredGame {
    /// Every word you wrote about this game, for full-text search.
    var notesText: String {
        var parts = [lesson, impressions, afterCheck] + questions.flatMap { [$0.text, $0.answer] }
        for n in tree.nodes.values {
            if !n.comment.isEmpty { parts.append(n.comment) }
            if let t = n.think { parts.append(contentsOf: [t.candidates, t.threats, t.plan]) }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
