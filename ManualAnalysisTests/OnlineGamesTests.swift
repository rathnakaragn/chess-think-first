import XCTest
@testable import ManualAnalysis

/// The pure parts of the site downloaders (no network): the same rules as the backend.
final class OnlineGamesTests: XCTestCase {
    func testChesscomVariantsAreSkippedNewestFirst() throws {
        let json = """
        {"games":[{"url":"u1","pgn":"[Event \\"old\\"]\\n\\n1. e4 *","rules":"chess","time_class":"rapid"},
                  {"url":"u2","pgn":"[Event \\"960\\"]\\n\\n1. e4 *","rules":"chess960","time_class":"rapid"},
                  {"url":"u4","pgn":"[Event \\"blitz\\"]\\n\\n1. e4 *","rules":"chess","time_class":"blitz"},
                  {"url":"u3","pgn":"[Event \\"new\\"]\\n\\n1. d4 *"}]}
        """
        let month = try JSONDecoder().decode(OnlineGames.ChesscomMonth.self, from: Data(json.utf8))
        let pgns = OnlineGames.chesscomPGNs(month)
        XCTAssertEqual(pgns.count, 2)
        XCTAssertTrue(pgns[0].contains("new"), "newest first")
        XCTAssertFalse(pgns.contains { $0.contains("960") })
        XCTAssertFalse(pgns.contains { $0.contains("blitz") }, "blitz is left out at the source")
        let refreshed = OnlineGames.chesscomPGNs(month, knownLinks: ["u1"])
        XCTAssertEqual(refreshed.count, 1, "a game already in the library is not fetched again")
        XCTAssertEqual(OnlineGames.normalizedLink("https://www.Chess.com/game/live/1/"), "https://www.chess.com/game/live/1")
    }

    func testRetryAfter() {
        XCTAssertEqual(OnlineGames.retryAfter("7"), 7)
        XCTAssertNil(OnlineGames.retryAfter(nil))
        XCTAssertNil(OnlineGames.retryAfter("soon"))
        let future = OnlineGames.retryAfter("Wed, 21 Oct 2099 07:28:00 GMT") ?? 0
        XCTAssertGreaterThan(future, 1_000_000)
    }

    func testWorldchessPGNGetsNamesRatingsLinkAndDate() throws {
        let json = """
        {"count":1,"next":null,"results":[{"board_uid":"abc-123","finished_at":"2025-10-03T14:05:09Z","result":3,
          "white_elo":1500,"black_elo":1450,"opening_name":"Sicilian Defense","time_control_name":"Rapid 10+10","rating_type":"rated",
          "white_player_profile":{"player_id":42,"first_name":"Ann","last_name":"Smith"},
          "black_player_profile":{"player_id":7,"first_name":"Rathnakara","last_name":""}}]}
        """
        let page = try JSONDecoder().decode(OnlineGames.WorldchessPage.self, from: Data(json.utf8))
        let entry = try XCTUnwrap(page.results?.first)
        let raw = "[Event \"Live\"]\n[White \"?\"]\n[Black \"?\"]\n[TimeControl \"600+10\"]\n\n1. e4 c5 2. Nf3 {[%clk 0:09:50]} 0-1\n"
        let pgn = OnlineGames.worldchessPGN(entry: entry, pgn: raw, me: 7)
        let h = PGN.headers(pgn)
        XCTAssertEqual(h.white, "Ann Smith")
        XCTAssertEqual(h.black, AppConfig.displayName)
        XCTAssertEqual(h.whiteElo, 1500)
        XCTAssertEqual(h.blackElo, 1450)
        XCTAssertEqual(h.result, "0-1")
        XCTAssertEqual(h.link, "https://worldchess.com/game/abc-123")
        XCTAssertEqual(h.date, "2025.10.03")
        XCTAssertEqual(h.openingName, "Sicilian Defense")
        XCTAssertEqual(h.timeControl, "600+10")
        let imported = GameImporter.parse(pgn, source: "worldchess.com")
        XCTAssertEqual(imported.games.first?.myColor, .black, "the worldchess 'me' name is always one of yours")
        XCTAssertEqual(imported.games.first?.tree.mainLineSAN, ["e4", "c5", "Nf3"])
        XCTAssertEqual(imported.games.first?.outcome, .win)
        XCTAssertEqual(imported.games.first?.siteLabel, "worldchess.com", "not mistaken for chess.com")
        // A player without a two-word name gets name + id, like the backend.
        XCTAssertEqual(OnlineGames.worldchessName(.init(playerId: 9, firstName: "Bob", lastName: nil), me: 7), "Bob #9")
    }

    func testWorldchessStopRuleAndProfile() throws {
        let json = """
        {"results":[{"board_uid":"a","finished_at":"2026-11-18T17:50:08Z"},{"board_uid":"b","finished_at":"2026-11-18T10:00:00Z"}]}
        """
        let page = try JSONDecoder().decode(OnlineGames.WorldchessPage.self, from: Data(json.utf8))
        let entries = page.results ?? []
        XCTAssertFalse(OnlineGames.worldchessReachedKnown(entries, since: nil), "a full run never stops early")
        let newest = OnlineGames.worldchessDate("2026-11-18T12:00:00Z")!
        XCTAssertTrue(OnlineGames.worldchessReachedKnown(entries, since: newest), "page reaches 10:00, older than 12:00 minus an hour")
        XCTAssertFalse(OnlineGames.worldchessReachedKnown(entries, since: OnlineGames.worldchessDate("2026-11-18T10:30:00Z")!),
                       "within the hour's margin: keep paging")
        let profile = try JSONDecoder().decode(OnlineGames.WorldchessProfile.self,
                                               from: Data(#"{"id":1166133,"username":"rathnakaragn","first_name":"Rathnakara G","last_name":"N","games_hidden":false}"#.utf8))
        XCTAssertEqual(profile.id, 1166133)
        XCTAssertEqual(profile.gamesHidden, false)
    }
}
