import Foundation

/// PGN text → library games. Decides which side is yours from the names in
/// Settings; when neither matches, `fallbackColor` is used (the caller may ask).
enum GameImporter {
    struct Result: Sendable {
        var games: [StoredGame] = []
        var unknownSide = 0     // games where your name was not found
        var skipped = 0         // no legal moves at all
        var notRapid = 0        // left out: the TimeControl says bullet / blitz / classical / daily

        mutating func take(_ p: Parsed) {
            switch p {
            case .game(let g, let unknown): games.append(g); if unknown { unknownSide += 1 }
            case .notRapid: notRapid += 1
            case .unparseable: skipped += 1
            }
        }
    }

    /// Rapid, or unknown (no TimeControl tag) — everything else is left out.
    static func isAllowed(_ headers: PGNHeaders) -> Bool {
        guard let tc = timeClass(fromControl: headers.timeControl) else { return true }
        return tc == AppConfig.timeClass
    }

    /// Synchronous, for small batches and tests.
    static func parse(_ text: String, source: String, myNames: [String] = AppConfig.allMyNames,
                      fallbackColor: PieceColor = .white) -> Result {
        var result = Result()
        for chunk in PGN.splitGames(text) {
            result.take(parseOne(chunk, source: source, myNames: myNames, fallbackColor: fallbackColor))
        }
        return result
    }

    /// Parses every game on all cores. `progress` is called on the main actor with
    /// (done, total) as games finish; order of the result matches the file.
    static func parseAll(_ text: String, source: String, myNames: [String], fallbackColor: PieceColor = .white,
                         progress: @escaping @MainActor (Int, Int) -> Void) async -> Result {
        let chunks = PGN.splitGames(text)
        let total = chunks.count
        guard total > 0 else { return Result() }
        var slots: [Parsed?] = Array(repeating: nil, count: total)
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount)
        var done = 0
        await withTaskGroup(of: (Int, Parsed).self) { group in
            var next = 0
            func enqueue() {
                guard next < total else { return }
                let i = next
                let chunk = chunks[i]
                next += 1
                group.addTask { (i, parseOne(chunk, source: source, myNames: myNames, fallbackColor: fallbackColor)) }
            }
            for _ in 0..<min(width, total) { enqueue() }
            for await (i, parsed) in group {
                if Task.isCancelled { group.cancelAll(); break }
                slots[i] = parsed
                done += 1
                if done % 25 == 0 || done == total {
                    let d = done
                    await progress(d, total)
                }
                enqueue()
            }
        }
        var result = Result()
        for slot in slots { result.take(slot ?? .unparseable) }
        return result
    }

    /// What one PGN chunk turned into.
    enum Parsed: Sendable {
        case game(StoredGame, unknownSide: Bool)
        case notRapid
        case unparseable
    }

    private static func parseOne(_ chunk: String, source: String, myNames: [String], fallbackColor: PieceColor) -> Parsed {
        let headers = PGN.headers(chunk)
        guard isAllowed(headers) else { return .notRapid }        // not rapid: don't even replay the moves
        let tree = PGN.parseTree(chunk)
        guard !tree.mainLine.isEmpty else { return .unparseable }
        let color = StoredGame.myColor(in: headers, myNames: myNames)
        let game = StoredGame(headers: headers, tree: tree, myColor: color ?? fallbackColor, source: source,
                              fingerprint: StoredGame.fingerprint(headers: headers, tree: tree))
        return .game(game, unknownSide: color == nil)
    }
}
