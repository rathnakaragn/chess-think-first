import AppKit
import Foundation
import SwiftUI

/// Derived views of the tree: revisit marks, unevaluated lines, transitions, the move list rows, the notes overview.
extension AnalysisModel {
    /// Your other games, same color, that reached the current position, and what you played.
    /// Cached per position key; the library does not change while a game is open.
    var sighting: GameStore.Sighting {
        let key = PositionRow.key(fen: node.fen)
        if let s = sightingCache[key] { return s }
        let s = node.ply < PositionRow.depth ? store.sighting(ofPositionKey: key, as: myColor, excluding: game.id) : .none
        sightingCache[key] = s
        return s
    }

    struct NoteEntry: Identifiable {
        let id: UUID
        let label: String        // "6. Nxf7?" or "Game"
        let firstLine: String
        let mainLine: Bool
    }

    /// Every note in this game: the game note, then positions in main-line order, then variations.
    var notesOverview: [NoteEntry] { cached(\.overview) { computeNotesOverview() } }

    private func computeNotesOverview() -> [NoteEntry] {
        func first(_ text: String) -> String {
            text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }?
                .replacingOccurrences(of: #"^(#{1,3}\s+|[-*]\s+|\d+\.\s+)"#, with: "", options: .regularExpression) ?? ""
        }
        var out: [NoteEntry] = []
        let main = Set(tree.mainLine)
        if !tree.root.comment.isEmpty { out.append(NoteEntry(id: tree.root.id, label: "Game", firstLine: first(tree.root.comment), mainLine: true)) }
        let noted = tree.nodes.values.filter { !$0.isRoot && !$0.comment.isEmpty }
        let ordered = noted.filter { main.contains($0.id) }.sorted { $0.ply < $1.ply }
            + noted.filter { !main.contains($0.id) }.sorted { $0.ply < $1.ply }
        for n in ordered { out.append(NoteEntry(id: n.id, label: n.label(withNumber: true), firstLine: first(n.comment), mainLine: main.contains(n.id))) }
        return out
    }


    // MARK: - Revisit marks (first pass moves on, second pass comes back)

    var revisit: Bool { node.revisit }

    func toggleRevisit() {
        guard !atRoot else { return }
        mutate(revisit ? "Clear Revisit" : "Mark to Revisit") {
            edit { $0.revisit.toggle(); $0.revisitAt = $0.revisit ? Date() : nil }
        }
    }

    var revisitIDs: [UUID] { cached(\.revisit) { tree.revisitNodes.map(\.id) } }

    func nextRevisit() {
        let ply = node.ply
        if let id = revisitIDs.first(where: { (tree[$0]?.ply ?? 0) > ply }) ?? revisitIDs.first { go(to: id) }
    }

    // MARK: - Lines that end without an evaluation

    var unevaluatedIDs: [UUID] { cached(\.unevaluated) { tree.unevaluatedLeaves.map(\.id) } }
    func isUnevaluatedLeaf(_ id: UUID) -> Bool { unevaluatedIDs.contains(id) }

    func nextUnevaluated() {
        let ply = node.ply
        if let id = unevaluatedIDs.first(where: { (tree[$0]?.ply ?? 0) > ply }) ?? unevaluatedIDs.first { go(to: id) }
    }

    // MARK: - Transitions (evaluate here: out of the opening, a commitment, into the endgame)

    enum Transition: String, CaseIterable {
        case opening, commitment, endgame
        var label: String {
            switch self {
            case .opening: return "Out of the opening"
            case .commitment: return "A commitment you cannot take back"
            case .endgame: return "Into the endgame"
            }
        }
        var question: String {
            switch self {
            case .opening: return "Did the opening work out? What is your evaluation coming out of it?"
            case .commitment: return "A sacrifice or an irreversible pawn move: what was the evaluation before it, and after?"
            case .endgame: return "Last middlegame evaluation and first endgame one — was trading into it right?"
            }
        }
    }

    /// Main-line positions the book asks you to evaluate, found from the game itself:
    /// the first of your decisions at move 10 or later (opening over), your captures
    /// that gave material away or a pawn move that cannot be undone past move 10
    /// (commitments, at most three), and the first position with both queens gone.
    var transitions: [(id: UUID, kind: Transition)] {
        // Keyed by the main line's node ids: typing a note bumps `treeVersion` but does not
        // move a piece, and this is the one insight that parses a FEN per main-line node.
        var h = Hasher(); h.combine(tree.mainLine); h.combine(myColor)
        let key = h.finalize()
        if transitionsCache.key == key, let t = transitionsCache.value { return t }
        let t = computeTransitions().map { (id: $0.0, kind: $0.1) }
        transitionsCache = (key, t)
        return t
    }

    private func computeTransitions() -> [(UUID, Transition)] {
        var out: [(UUID, Transition)] = []
        let main = tree.mainLine
        guard main.count > 4 else { return [] }
        let mine = main.filter { tree[$0].map { $0.isWhiteMove == (myColor == .white) } ?? false }
        // Opening: my first decision from move 10 — the node is the opponent's move before mine.
        if let myMove = mine.first(where: { (tree[$0]?.ply ?? 0) >= 19 }), let before = tree[myMove]?.parent {
            out.append((before, .opening))
        }
        // Commitments: a move of mine after which I am two points down, and still down
        // four plies on. Two plies alone catch every ordinary exchange (take, retake,
        // retake); the deficit has to persist past the recapture to count.
        var commitments = 0
        for id in mine {
            guard let n = tree[id], n.ply >= 10, let p = n.parent else { continue }
            let line = materialBalances(from: p, plies: 4)
            guard line.count >= 3 else { continue }           // my move and the reply, at least
            let before = line[0], after2 = line[2], after4 = line[min(4, line.count - 1)]
            if after2 - before <= -2, after4 - before <= -2, commitments < 3 { out.append((p, .commitment)); commitments += 1 }
        }
        // Endgame: both queens gone.
        if let id = main.first(where: { tree[$0].map { $0.position.pieceLetters(for: .white).contains("Q") == false && $0.position.pieceLetters(for: .black).contains("Q") == false } ?? false }),
           (tree[id]?.ply ?? 0) >= 10 {
            out.append((id, .endgame))
        }
        return out
    }

    /// Material from my side (mine minus theirs, pawn units) at `id` and after each of the
    /// next `plies` main-line moves; shorter when the game ends first.
    func materialBalances(from id: UUID, plies: Int) -> [Int] {
        guard let start = tree[id] else { return [] }
        func balance(_ n: GameNode) -> Int { n.position.material(for: myColor) - n.position.material(for: myColor.other) }
        var out = [balance(start)]
        var cur = id
        for _ in 0..<plies {
            guard let c = tree[cur]?.children.first, let n = tree[c] else { break }
            out.append(balance(n)); cur = c
        }
        return out
    }

    /// The material line shown with a commitment prompt: "even → Bxf7+ +1 → Rxf7 −2 → …",
    /// so a real sacrifice and a trade in progress can be told apart at a glance.
    func materialLine(from id: UUID, plies: Int = 4) -> String {
        let balances = materialBalances(from: id, plies: plies)
        guard !balances.isEmpty else { return "" }
        func fmt(_ b: Int) -> String { b == 0 ? "even" : b > 0 ? "+\(b)" : "−\(-b)" }
        var parts = [fmt(balances[0])]
        var cur = id
        for b in balances.dropFirst() {
            guard let c = tree[cur]?.children.first, let n = tree[c] else { break }
            parts.append("\(n.san) \(fmt(b))"); cur = c
        }
        return parts.joined(separator: " → ")
    }

    var transitionHere: Transition? { transitions.first { $0.id == current }?.kind }

    var transitionsAssessed: Int {
        transitions.filter { (tree[$0.id]?.think?.assessment ?? .unsure) != .unsure }.count
    }

    // MARK: - Move list rows

    struct Token: Identifiable {
        enum Kind {
            case move(GameNode, label: String)
            case comment(String)
        }
        let id: String
        let kind: Kind
    }

    struct Row: Identifiable {
        let id: String
        let depth: Int
        var tokens: [Token]
    }

    /// How tall the move list wants to be (rows × line), for the split's ideal height.
    var treeIdealHeight: CGFloat { min(360, max(110, CGFloat(rows.count) * 24 + 70)) }

    /// The tree as indented rows: a row breaks wherever a variation starts.
    /// With `hideFuture` only the path to the current position is shown.
    var rows: [Row] {
        let key = "\(hideFuture)|\(current.uuidString)"
        if insightCache.version == treeVersion, insightCache.rowsKey == key, let r = insightCache.rows { return r }
        let r = computeRows()
        if insightCache.version != treeVersion { insightCache = InsightCache(version: treeVersion) }
        insightCache.rows = r
        insightCache.rowsKey = key
        return r
    }

    private func computeRows() -> [Row] {
        var rows: [Row] = []
        if hideFuture {
            var tokens: [Token] = []
            var needNumber = true
            for id in pathIDs {
                guard let n = tree[id] else { continue }
                appendMove(n, needNumber: &needNumber, into: &tokens)
            }
            if !tokens.isEmpty { rows.append(Row(id: "path", depth: 0, tokens: tokens)) }
            return rows
        }
        if !tree.root.comment.isEmpty {
            rows.append(Row(id: "root-comment", depth: 0, tokens: [Token(id: "rc", kind: .comment(tree.root.comment))]))
        }
        walk(from: tree.root.id, depth: 0, tokens: [], needNumber: true, into: &rows)
        return rows
    }

    func appendMove(_ n: GameNode, needNumber: inout Bool, into tokens: inout [Token]) {
        tokens.append(Token(id: n.id.uuidString, kind: .move(n, label: n.label(withNumber: n.isWhiteMove || needNumber))))
        needNumber = false
        if !n.comment.isEmpty {
            tokens.append(Token(id: n.id.uuidString + "-c", kind: .comment(n.comment)))
            needNumber = true
        }
    }

    func walk(from start: UUID, depth: Int, tokens initial: [Token], needNumber initialNumber: Bool, into rows: inout [Row]) {
        var tokens = initial
        var needNumber = initialNumber
        var cur = start
        var rowIndex = 0
        func flush() {
            if !tokens.isEmpty {
                rows.append(Row(id: "\(start.uuidString)-\(rowIndex)", depth: depth, tokens: tokens))
                rowIndex += 1
                tokens = []
            }
        }
        while let node = tree[cur], let firstID = node.children.first, let first = tree[firstID] {
            appendMove(first, needNumber: &needNumber, into: &tokens)
            let alts = node.children.dropFirst()
            if !alts.isEmpty {
                flush()
                for altID in alts {
                    guard let alt = tree[altID] else { continue }
                    var t: [Token] = []
                    var n = true
                    appendMove(alt, needNumber: &n, into: &t)
                    walk(from: altID, depth: depth + 1, tokens: t, needNumber: n, into: &rows)
                }
                needNumber = true
            }
            cur = firstID
        }
        flush()
    }

    // MARK: - Cache (tree walks are reused until the game changes)

    struct InsightCache {
        var version = -1
        var revisit: [UUID]?
        var unevaluated: [UUID]?
        var overview: [NoteEntry]?
        var rows: [Row]?
        var rowsKey = ""
        init(version: Int = -1) { self.version = version }
    }

    private func cached<T>(_ key: WritableKeyPath<InsightCache, T?>, compute: () -> T) -> T {
        if insightCache.version == treeVersion, let v = insightCache[keyPath: key] { return v }
        if insightCache.version != treeVersion { insightCache = InsightCache(version: treeVersion) }
        let v = compute()
        insightCache[keyPath: key] = v
        return v
    }

}
