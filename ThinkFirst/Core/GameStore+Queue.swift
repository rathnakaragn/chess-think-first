import Foundation
import GRDB

/// Up next: which games deserve attention, ranked without an engine.
extension GameStore {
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
}
