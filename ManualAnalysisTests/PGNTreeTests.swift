import XCTest
@testable import ManualAnalysis

final class PGNTreeTests: XCTestCase {
    let sample = """
    [Event "Live Chess"]
    [Site "Chess.com"]
    [Date "2024.03.09"]
    [White "me"]
    [Black "them"]
    [Result "1-0"]
    [TimeControl "600"]
    [Link "https://www.chess.com/game/live/1"]

    1. e4 {[%clk 0:09:58]} e5 {[%clk 0:09:55] [%eval 0.3]} 2. Nf3 (2. f4 $1 exf4 {the gambit}) 2... Nc6 3. Bb5 a6?! 1-0
    """

    func testParseTreeMainLineAndVariation() {
        let tree = PGN.parseTree(sample)
        XCTAssertEqual(tree.mainLineSAN, ["e4", "e5", "Nf3", "Nc6", "Bb5", "a6"])
        let e5 = tree.mainLine[1]
        XCTAssertEqual(tree[e5]?.clock, 595)
        XCTAssertEqual(tree[e5]?.comment, "", "eval tags are dropped")
        let afterE5 = tree[e5]!
        XCTAssertEqual(afterE5.children.count, 2)
        let f4 = tree[afterE5.children[1]]!
        XCTAssertEqual(f4.san, "f4")
        XCTAssertEqual(f4.verdict, .good)
        let exf4 = tree[f4.children[0]]!
        XCTAssertEqual(exf4.comment, "the gambit")
        XCTAssertEqual(tree[tree.mainLine.last!]?.verdict, .dubious)
        XCTAssertFalse(tree.isMainLine(f4.id))
        XCTAssertTrue(tree.isMainLine(exf4.parent!) == false)
    }

    func testWriteRoundTrip() {
        let headers = PGN.headers(sample)
        var tree = PGN.parseTree(sample)
        let last = tree.mainLine.last!
        tree.update(last) { $0.critical = true; $0.think = ThinkNote(candidates: "a6, Nf6", plan: "kick the bishop", assessment: .equal) }
        let out = PGN.write(headers: headers, tree: tree)
        XCTAssertTrue(out.contains("[White \"me\"]"))
        let flat = out.replacingOccurrences(of: "\n", with: " ")
        XCTAssertTrue(flat.contains("(2. f4! exf4 {the gambit})"), flat)
        XCTAssertTrue(out.contains("a6?!"))
        XCTAssertTrue(out.contains("Critical moment."))
        XCTAssertTrue(out.contains("Assessment: ="))
        XCTAssertTrue(out.hasSuffix("1-0\n"))
        let again = PGN.parseTree(out)
        XCTAssertEqual(again.mainLineSAN, tree.mainLineSAN)
        XCTAssertEqual(again[again.mainLine[1]]?.children.count, 2)
        XCTAssertEqual(again[again.mainLine[0]]?.clock, 598)
    }

    func testSplitGames() {
        let two = sample + "\n\n" + sample.replacingOccurrences(of: "live/1", with: "live/2")
        XCTAssertEqual(PGN.splitGames(two).count, 2)
    }

    func testFENRoundTrip() {
        var pos = Position.start
        for san in ["e4", "c5", "Nf3", "d6", "d4", "cxd4", "Nxd4", "Nf6", "Nc3", "a6"] {
            pos = pos.applying(pos.move(fromSAN: san)!)
        }
        let fen = pos.fen(fullmove: 6)
        XCTAssertEqual(fen, "rnbqkb1r/1p2pppp/p2p1n2/8/3NP3/2N5/PPP2PPP/R1BQKB1R w KQkq - 0 6")
        XCTAssertEqual(Position(fen: fen), pos)
        // En passant square survives.
        var ep = Position.start
        ep = ep.applying(ep.move(fromSAN: "e4")!)
        XCTAssertTrue(ep.fen().contains(" b KQkq e3 "))
    }

    func testTreeEditing() {
        var tree = GameTree()
        let e4 = tree.addSAN("e4", after: tree.root.id)!
        let e5 = tree.addSAN("e5", after: e4)!
        let c5 = tree.addSAN("c5", after: e4)!
        XCTAssertEqual(tree.root.children, [e4])
        XCTAssertEqual(tree[e4]?.children, [e5, c5])
        XCTAssertEqual(tree.addSAN("c5", after: e4), c5, "re-playing an existing move reuses the node")
        XCTAssertNil(tree.addSAN("Ke2", after: e4), "illegal moves are rejected")
        tree.makeMainLine(c5)
        XCTAssertEqual(tree.mainLineSAN, ["e4", "c5"])
        XCTAssertEqual(tree.mainLineNode(nearest: e5), e4)
        tree.delete(e5)
        XCTAssertNil(tree[e5])
        XCTAssertEqual(tree[e4]?.children, [c5])
        XCTAssertEqual(tree.count, 3)
    }

    func testStoredGameCodable() throws {
        let headers = PGN.headers(sample)
        let tree = PGN.parseTree(sample)
        var game = StoredGame(headers: headers, tree: tree, myColor: .white, source: "pgn",
                              fingerprint: StoredGame.fingerprint(headers: headers, tree: tree))
        game.solitaire.append(SolitaireAttempt(ply: 3, guessed: "Nc3", actual: "Nf3", matched: false))
        let data = try JSONEncoder.store.encode(game)
        let back = try JSONDecoder.store.decode(StoredGame.self, from: data)
        XCTAssertEqual(back.tree, game.tree)
        XCTAssertEqual(back.solitaire.map(\.guessed), game.solitaire.map(\.guessed))
        XCTAssertEqual(back.solitaire.first?.id, game.solitaire.first?.id)
        XCTAssertEqual(back.importedAt.timeIntervalSince1970, game.importedAt.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(back.outcome, .win)
        XCTAssertEqual(back.opponent, "them")
        XCTAssertEqual(game.fingerprint, "https://www.chess.com/game/live/1")
    }

    func testImporterPicksMySide() {
        let r = GameImporter.parse(sample, source: "pgn", myNames: ["them"])
        XCTAssertEqual(r.games.count, 1)
        XCTAssertEqual(r.games.first?.myColor, .black)
        XCTAssertEqual(r.unknownSide, 0)
        let unknown = GameImporter.parse(sample, source: "pgn", myNames: ["nobody"])
        XCTAssertEqual(unknown.unknownSide, 1)
    }

    func testFormatters() {
        XCTAssertEqual(formatTimeControl("600"), "10|0")
        XCTAssertEqual(formatTimeControl("900+10"), "15|10")
        XCTAssertNil(formatTimeControl("-"))
        XCTAssertEqual(formatClock(598.1, precise: true), "0:09:58.1")
        XCTAssertEqual(timeClass(fromControl: "60"), "bullet")
        XCTAssertEqual(timeClass(fromControl: "180+2"), "blitz")
        XCTAssertEqual(timeClass(fromControl: "600"), "rapid")
        XCTAssertEqual(timeClass(fromControl: "900+10"), "rapid")
        XCTAssertEqual(timeClass(fromControl: "1800"), "classical")
        XCTAssertEqual(timeClass(fromControl: "1/86400"), "daily")
        XCTAssertNil(timeClass(fromControl: "-"))
        XCTAssertNil(timeClass(fromControl: nil))
        XCTAssertEqual(formatClock(3909), "1:05:09")
    }

    /// Import speed matters at thousands of games: ~80-ply game through the parser.
    func testParseThroughput() {
        let moves = "1. e4 c5 2. Nf3 d6 3. d4 cxd4 4. Nxd4 Nf6 5. Nc3 a6 6. Be3 e5 7. Nb3 Be6 8. f3 Be7 9. Qd2 O-O 10. O-O-O Nbd7 11. g4 b5 12. g5 b4 13. Ne2 Ne8 14. f4 a5 15. f5 a4 16. Nbd4 exd4 17. Nxd4 b3 18. Kb1 bxc2+ 19. Nxc2 Bb3 20. axb3 axb3 21. Na1 Qa5 22. Qxb3 Qxa1+ 23. Kxa1 Ra8+ 24. Kb1 Nc5 25. Qc4 Ra1+ 26. Kxa1 Nd3+ 27. Kb1 Nxf4 28. Bxf4 Nf6 29. gxf6 Bxf6 30. Qd5 Rb8 31. Rg1 g6 32. fxg6 hxg6 33. Qxd6 Rb6 34. Qd5 Rb5 35. Qd3 Rb4 36. Rg3 Bg7 37. h4 Kh7 38. h5 Rb6 39. hxg6+ fxg6 40. Rh3+ 1-0"
        let pgn = "[White \"a\"]\n[Black \"b\"]\n\n" + moves
        let start = Date()
        let n = 20
        for _ in 0..<n { _ = PGN.parseTree(pgn) }
        let perGame = Date().timeIntervalSince(start) / Double(n)
        print("parse: \(Int(perGame * 1000)) ms per 80-ply game → ~\(Int(perGame * 5000)) s for 5,000 games on one core")
        XCTAssertLessThan(perGame, 0.5)
    }

    func testHeaderQuotesRoundTripAndUTCTimeIsUTC() {
        let h = PGN.headers("[Event \"The \\\"Big\\\" Open\"]\n[Site \"C:\\\\games\"]\n[Date \"2026.01.02\"]\n[UTCTime \"13:00:00\"]\n\n1. e4 *")
        XCTAssertEqual(h.fields["Event"], "The \"Big\" Open")
        XCTAssertEqual(h.fields["Site"], "C:\\games")
        let d = h.parsedDate!
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(utc.component(.hour, from: d), 13, "UTCTime is read as UTC, whatever the Mac's zone")
    }
}
