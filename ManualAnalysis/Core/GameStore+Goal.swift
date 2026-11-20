import Foundation
import GRDB

/// Progress toward the goal line, from the ratings on your own games.
extension GameStore {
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
}
