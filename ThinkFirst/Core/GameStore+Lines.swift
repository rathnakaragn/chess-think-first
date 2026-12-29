import Foundation
import GRDB

/// The repertoire tree (first 12 plies, per color) and the position search.
extension GameStore {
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
}
