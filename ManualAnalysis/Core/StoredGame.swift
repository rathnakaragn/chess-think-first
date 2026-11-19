import Foundation

enum AnalysisStatus: String, Codable, CaseIterable, Identifiable {
    case new, inProgress, done

    var id: String { rawValue }

    var label: String {
        switch self {
        case .new: return "Not analyzed"
        case .inProgress: return "In progress"
        case .done: return "Analyzed"
        }
    }

    var symbol: String {
        switch self {
        case .new: return "circle"
        case .inProgress: return "circle.lefthalf.filled"
        case .done: return "checkmark.circle.fill"
        }
    }
}

/// The loop, three steps. Everything else in the app is optional detail.
enum ChecklistStep: String, Codable, CaseIterable, Identifiable {
    case play, think, lesson

    var id: String { rawValue }

    var title: String {
        switch self {
        case .play: return "Play through"
        case .think: return "Think and judge"
        case .lesson: return "Lesson"
        }
    }

    var detail: String {
        switch self {
        case .play: return "Watch the game once, next moves hidden, one move a second. Where did it turn? Write a line in the game notes."
        case .think: return "At each of your moves: list candidates on the board, then → to see what you played, then judge it. A mistake needs a better move and a reason. M flags a critical moment, R marks “come back to this”."
        case .lesson: return "One sentence you can use next game. Then Mark analyzed; the game comes back for a review in three days."
        }
    }
}

/// A question you asked about the game, and your tentative answer.
struct AnalysisQuestion: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var answer = ""
    var createdAt = Date()

    var isAnswered: Bool { !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// One guess from a guess-the-move session.
struct SolitaireAttempt: Codable, Identifiable, Equatable {
    var id = UUID()
    var ply: Int                // the ply you were asked to find
    var guessed: String         // SAN you played
    var actual: String          // SAN the game had
    var matched: Bool
    var at: Date = Date()
    /// The game move was among the candidates listed before guessing (nil: none listed).
    var inCandidates: Bool? = nil
}

/// One spaced re-analysis session: you re-guessed the game's critical moments blind.
struct ReviewRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var at = Date()
    var asked: Int
    var matched: Int
}

/// Days after the analysis (then after each review) at which a game comes back.
let reviewIntervalsDays = [3, 10, 30]

/// When a game analyzed at `analyzedAt` and reviewed `reviewCount` times is due again.
func reviewDueDate(analyzedAt: Date?, lastReviewedAt: Date?, reviewCount: Int) -> Date? {
    guard let analyzedAt, reviewCount < reviewIntervalsDays.count else { return nil }
    let base = lastReviewedAt ?? analyzedAt
    return Calendar.current.date(byAdding: .day, value: reviewIntervalsDays[reviewCount], to: base)
}

/// A rule distilled from your lessons — the book's "red light": the voice that says
/// stop before you repeat a studied mistake. Shown before you play and, when tied to
/// an opening family, when you open a game in it.
struct RedLight: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var opening: String?          // opening family, nil = general
    var gameId: UUID?             // the game it came from
    var createdAt = Date()
}

/// A game in the library: its tree, where it came from, and everything you have
/// written about it.
struct StoredGame: Codable, Identifiable, Equatable {
    var id = UUID()
    var headers: PGNHeaders
    var tree: GameTree
    var myColor: PieceColor
    var source: String                  // "pgn", "paste", "chess.com", "lichess"
    var fingerprint: String             // dedup key
    var importedAt = Date()

    var status: AnalysisStatus = .new
    var lesson = ""
    var impressions = ""
    var checklist: Set<ChecklistStep> = []
    var solitaire: [SolitaireAttempt] = []
    var analyzedAt: Date?
    var reviews: [ReviewRecord] = []
    var questions: [AnalysisQuestion] = []
    var analysisSeconds: Int = 0        // time the analysis timer has run
    /// Written after checking the analysis elsewhere, once the lesson exists: what changed.
    var afterCheck = ""

    var openQuestions: Int { questions.filter { !$0.isAnswered }.count }

    var reviewCount: Int { reviews.count }
    var lastReviewedAt: Date? { reviews.last?.at }
    var reviewDue: Date? { status == .done ? reviewDueDate(analyzedAt: analyzedAt, lastReviewedAt: lastReviewedAt, reviewCount: reviewCount) : nil }

    // MARK: Derived

    var white: String { headers.white ?? "White" }
    var black: String { headers.black ?? "Black" }
    var me: String { myColor == .white ? white : black }
    var opponent: String { myColor == .white ? black : white }
    var opponentElo: Int? { myColor == .white ? headers.blackElo : headers.whiteElo }
    var myElo: Int? { myColor == .white ? headers.whiteElo : headers.blackElo }
    var result: String { headers.result ?? "*" }
    var date: Date? { headers.parsedDate }
    var link: String? { headers.link }
    var opening: String? { headers.openingName }
    var plyCount: Int { tree.mainLine.count }

    var outcome: ResultStyle {
        switch (result, myColor) {
        case ("1-0", .white), ("0-1", .black): return .win
        case ("1-0", .black), ("0-1", .white): return .loss
        case ("1/2-1/2", _): return .draw
        default: return .unknown
        }
    }

    var siteLabel: String {
        let s = (headers.site ?? source).lowercased()
        // "worldchess.com" contains "chess.com": test the specific names first.
        if s.contains("worldchess") { return "worldchess.com" }
        if s.contains("lichess") { return "lichess" }
        if s.contains("chess.com") { return "chess.com" }
        return source
    }

    var criticalCount: Int { tree.criticalNodes.count }
    var hasNotes: Bool { !lesson.isEmpty || !impressions.isEmpty || tree.annotatedNodes.contains { $0.hasAnnotation } }

    var solitaireMatched: Int { solitaire.filter(\.matched).count }

    /// Text a sidebar search should hit.
    var searchText: String {
        [white, black, result, opening ?? "", headers.date ?? "", headers.event ?? "", lesson, siteLabel]
            .joined(separator: " ").lowercased()
    }

    /// Tells your side from the PGN tags. Nil when neither name is yours.
    static func myColor(in headers: PGNHeaders, myNames: [String]) -> PieceColor? {
        let w = headers.white?.lowercased() ?? "", b = headers.black?.lowercased() ?? ""
        if myNames.contains(w) { return .white }
        if myNames.contains(b) { return .black }
        return nil
    }

    /// Stable identity for a game: its link when it has one, else players + date + moves.
    static func fingerprint(headers: PGNHeaders, tree: GameTree) -> String {
        if let link = headers.link, !link.isEmpty {
            return link.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let moves = tree.mainLineSAN.prefix(40).joined(separator: " ")
        return [headers.white ?? "", headers.black ?? "", headers.date ?? "", moves].joined(separator: "|").lowercased()
    }
}
