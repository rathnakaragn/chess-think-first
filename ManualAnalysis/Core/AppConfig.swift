import Foundation

/// UserDefaults keys for the few things the app remembers about you.
enum AppConfig {
    static let chesscomUserKey = "chesscomUser"
    static let lichessUserKey = "lichessUser"
    /// worldchess.com's numeric player id (from the profile URL).
    static let worldchessIdKey = "worldchessId"
    /// How you appear in worldchess.com games (they carry real names, not usernames).
    static let displayNameKey = "displayName"

    /// Who you are, in one place: the site identities and the names that mark your side.
    struct Identity: Equatable {
        var chesscom: String
        var lichess: String
        var worldchess: String
        var displayNameSetting: String

        var displayName: String { displayNameSetting.isEmpty ? OnlineGames.worldchessMe : displayNameSetting }

        /// Lowercased names that identify you in PGN White / Black tags.
        var names: [String] {
            [chesscom, lichess, OnlineGames.worldchessMe, displayName].map { $0.lowercased() }.filter { !$0.isEmpty }
        }

        var hasAnySite: Bool { !chesscom.isEmpty || !lichess.isEmpty || !worldchess.isEmpty }
    }

    static var identity: Identity {
        let d = UserDefaults.standard
        func s(_ k: String) -> String { d.string(forKey: k)?.trimmingCharacters(in: .whitespaces) ?? "" }
        return Identity(chesscom: s(chesscomUserKey), lichess: s(lichessUserKey), worldchess: s(worldchessIdKey), displayNameSetting: s(displayNameKey))
    }

    static var displayName: String { identity.displayName }
    /// Minutes the analysis timer budgets for one rapid game.
    static let budgetMinutesKey = "budgetMinutes"
    static var budgetMinutes: Int {
        let v = UserDefaults.standard.integer(forKey: budgetMinutesKey)
        return v > 0 ? v : 45
    }

    /// Your own note templates (Markdown); empty = the built-in ones.
    static let positionTemplateKey = "positionTemplate"
    static let gameTemplateKey = "gameTemplate"

    static let defaultPositionTemplate = "## Candidates\n- \n\n## Threats\n\n\n## Plan\n\n"
    static let defaultGameTemplate = "## First impressions\n\n\n## Where it turned\n\n\n## After the check\n\n"

    static var positionTemplate: String {
        let t = UserDefaults.standard.string(forKey: positionTemplateKey) ?? ""
        return t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultPositionTemplate : t
    }
    static var gameTemplate: String {
        let t = UserDefaults.standard.string(forKey: gameTemplateKey) ?? ""
        return t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultGameTemplate : t
    }
    /// The goal line in the Journal. Defaults to FIDE Online Arena's Arena Grandmaster:
    /// a rapid rating of 2000 held for 50 consecutive games on worldchess.com. Both numbers
    /// are settings (Settings → Analysis) so another title, or none, is a two-field change.
    static let goalRatingKey = "goalRating"
    static let goalGamesKey = "goalGames"
    static let goalSite = "worldchess.com"
    static var goalRating: Int { let v = UserDefaults.standard.integer(forKey: goalRatingKey); return v > 0 ? v : 2000 }
    static var goalGames: Int { let v = UserDefaults.standard.integer(forKey: goalGamesKey); return v > 0 ? v : 50 }
    /// The Arena title the goal matches, if any (FIDE's thresholds).
    static var goalTitle: String? {
        guard goalGames == 50 else { return nil }
        switch goalRating {
        case 2000: return "Arena Grandmaster"
        case 1700: return "Arena International Master"
        case 1400: return "Arena FIDE Master"
        case 1100: return "Arena Candidate Master"
        default: return nil
        }
    }

    /// Check every site for new games when the app opens, at most once a day.
    static let autoRefreshKey = "autoRefreshDaily"
    static let lastAutoRefreshKey = "lastAutoRefresh"
    static var autoRefresh: Bool {
        UserDefaults.standard.object(forKey: autoRefreshKey) == nil ? true : UserDefaults.standard.bool(forKey: autoRefreshKey)
    }

    /// True when a launch refresh is due: never done, or last done before today.
    static func autoRefreshDue(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return !Calendar.current.isDate(last, inSameDayAs: now)
    }

    /// Hide the moves that come next whenever a game opens (honest analysis by default).
    static let hideFutureKey = "hideFutureByDefault"
    /// Show the material readout under the board (off by default: below the level this app is for).
    static let showMaterialKey = "showMaterial"
    /// The one time class this app is about. Games whose TimeControl says otherwise are
    /// never imported; a PGN with no TimeControl tag is let in.
    static let timeClass = "rapid"

    /// The names that identify you in PGN tags.
    static var allMyNames: [String] { identity.names }
}