import Foundation

/// What makes a game worth an hour of thought, without an engine: how it ended, how
/// long it was, who you played, where your clock went, whether material swung, and
/// whether it is an opening you keep playing. The per-game signals are computed once
/// at import and stored; the score is computed when the queue is built, because the
/// opening frequency and the time since the game depend on the whole library.
enum GameQuality {
    /// Signals that need the move tree, computed once and stored.
    struct Signals: Equatable {
        var longThinks = 0       // your main-line moves that took a minute or more
        var materialSwings = 0   // times the material balance changed sign
    }

    static func signals(tree: GameTree, timeControl: String?, myColor: PieceColor) -> Signals {
        var s = Signals()
        let main = tree.mainLine
        guard !main.isEmpty else { return s }
        // Clock: base and increment.
        var base: Double?, inc = 0.0
        if let tc = timeControl, !tc.contains("/") {
            let parts = tc.split(separator: "+")
            base = Double(parts.first ?? "")
            inc = parts.count > 1 ? Double(parts[1]) ?? 0 : 0
        }
        var lastClock: [PieceColor: Double] = [:]
        var lastSign = 0
        for id in main {
            guard let n = tree[id] else { continue }
            let mover: PieceColor = n.isWhiteMove ? .white : .black
            if let clock = n.clock, let base {
                let before = lastClock[mover] ?? base
                if mover == myColor, before + inc - clock >= 60 { s.longThinks += 1 }
                lastClock[mover] = clock
            }
            let diff = n.position.material(for: myColor) - n.position.material(for: myColor.other)
            let sign = diff > 0 ? 1 : (diff < 0 ? -1 : 0)
            if sign != 0, lastSign != 0, sign != lastSign { s.materialSwings += 1 }
            if sign != 0 { lastSign = sign }
        }
        return s
    }

    /// How the game ended, from the Termination tag (chess.com: "X won by …", lichess:
    /// "Normal" / "Time forfeit", or nothing).
    enum Ending { case decisive, clock, abandoned, draw, unknown }

    static func ending(termination: String?, result: String) -> Ending {
        let t = (termination ?? "").lowercased()
        if t.contains("abandon") { return .abandoned }
        if t.contains("time") || t.contains("timeout") || t.contains("forfeit") { return .clock }
        if result == "1/2-1/2" { return .draw }
        if t.contains("checkmate") || t.contains("resign") || t.contains("normal") || t.contains("mate") { return .decisive }
        if result == "1-0" || result == "0-1" { return .decisive }
        return .unknown
    }

    struct Scored {
        var score: Int
        var reasons: [String]
    }

    /// The ranking for Up next. `mainOpenings` are the families you play most.
    static func score(_ g: GameSummary, mainOpenings: Set<String>, now: Date = Date()) -> Scored {
        var score = 0
        var reasons: [String] = []
        // Result: losses teach most, draws next.
        switch g.outcome {
        case .loss: score += 2; reasons.append("loss")
        case .draw: score += 1; reasons.append("draw")
        default: break
        }
        // How it ended.
        switch ending(termination: g.termination, result: g.result) {
        case .decisive: score += 3; reasons.append("decided on the board")
        case .clock: score -= 3; reasons.append("ended on the clock")
        case .abandoned: score -= 4; reasons.append("abandoned")
        case .draw, .unknown: break
        }
        // Length: a middlegame with decisions.
        let moves = g.plyCount / 2
        if (25...60).contains(moves) { score += 2; reasons.append("\(moves) moves") }
        else if moves < 15 { score -= 2; reasons.append("over in \(moves) moves") }
        else if moves > 80 { score -= 1; reasons.append("\(moves) moves") }
        // Opponent within reach.
        if let o = g.opponentElo, let m = g.myColor == .white ? g.whiteElo : g.blackElo {
            let d = o - m
            if (-50...150).contains(d) { score += 2; reasons.append("opponent in range") }
            else if d > 150 { reasons.append("much stronger opponent") }
            else { score -= 2; reasons.append("weaker opponent") }
        }
        // Where the clock went.
        if g.longThinks >= 3 { score += 3; reasons.append("\(g.longThinks) long thinks") }
        else if g.longThinks > 0 { score += 1; reasons.append("\(g.longThinks) long think\(g.longThinks == 1 ? "" : "s")") }
        else if g.plyCount > 20 { score -= 1; reasons.append("no long thinks") }
        // A real fight: the material lead changed hands.
        if g.materialSwings >= 2 { score += 2; reasons.append("material swung \(g.materialSwings)×") }
        else if g.materialSwings == 1 { score += 1; reasons.append("material swung 1×") }
        // Your openings.
        if g.opening != nil, mainOpenings.contains(openingFamily(g.opening)) { score += 2; reasons.append("your opening") }
        // Recent play.
        if let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: now), g.sortDate >= cutoff { score += 1; reasons.append("recent") }
        return Scored(score: score, reasons: reasons)
    }
}
