import Foundation
import Observation

/// Sidebar filtering over the store.
@MainActor @Observable
final class LibraryModel {
    var search = ""
    var color = "all"              // all / white / black
    var result = "all"             // all / win / loss / draw
    var site = "all"               // all / chess.com / lichess / worldchess.com / PGN
    var status: StatusFilter = .all

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all, new, inProgress, done
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return "All games"
            case .new: return "Not analyzed"
            case .inProgress: return "In progress"
            case .done: return "Analyzed"
            }
        }
    }

    static let colors = ["all", "white", "black"]
    static let results = ["all", "win", "loss", "draw"]
    static let sites = ["all", "chess.com", "lichess", "worldchess.com", "PGN"]

    var hasActiveFilter: Bool { color != "all" || result != "all" || site != "all" || status != .all }

    private var noteHitsKey: (String, Int)?
    private var noteHits: Set<UUID> = []
    private var cache: (key: String, revision: Int, games: [GameSummary])?

    func filtered(_ store: GameStore) -> [GameSummary] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let key = [q, color, result, site, status.rawValue].joined(separator: "|")
        if let c = cache, c.key == key, c.revision == store.revision { return c.games }
        let games = compute(store, q: q)
        cache = (key, store.revision, games)
        return games
    }

    private func compute(_ store: GameStore, q: String) -> [GameSummary] {
        if !q.isEmpty {
            if noteHitsKey?.0 != q || noteHitsKey?.1 != store.revision {
                noteHits = store.searchNotes(q)
                noteHitsKey = (q, store.revision)
            }
        }
        return store.summaries.filter { g in
            if color != "all", (g.myColor == .white ? "white" : "black") != color { return false }
            if result != "all" {
                switch (result, g.outcome) {
                case ("win", .win), ("loss", .loss), ("draw", .draw): break
                default: return false
                }
            }
            if site != "all" {
                let label = g.siteLabel == "pgn" || g.siteLabel == "paste" ? "PGN" : g.siteLabel
                if label != site { return false }
            }
            switch status {
            case .all: break
            case .new: if g.status != .new { return false }
            case .inProgress: if g.status != .inProgress { return false }
            case .done: if g.status != .done { return false }
            }
            if !q.isEmpty, !g.searchText.contains(q), !noteHits.contains(g.id) { return false }
            return true
        }
    }
}
