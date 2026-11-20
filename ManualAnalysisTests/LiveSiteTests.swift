import XCTest
@testable import ManualAnalysis

/// Tests that talk to the real sites. Each is skipped unless its environment variable
/// is set, so the fast suite never touches the network:
/// `TEST_RUNNER_MA_LIVE_WORLDCHESS=<player id or username> just test`.
final class LiveSiteTests: XCTestCase {
    /// Live check against worldchess.com, run only with TEST_RUNNER_MA_LIVE_WORLDCHESS=<player id>.
    func testLiveWorldchessDownload() async throws {
        guard let id = ProcessInfo.processInfo.environment["MA_LIVE_WORLDCHESS"], !id.isEmpty else {
            throw XCTSkip("set TEST_RUNNER_MA_LIVE_WORLDCHESS=<player id> to run against the site")
        }
        let pgn = try await OnlineGames.fetchPGN(site: .worldchess, identifier: id, max: 3)
        if let user = ProcessInfo.processInfo.environment["MA_LIVE_WORLDCHESS_USER"], !user.isEmpty {
            let profile = try await OnlineGames.worldchessResolve(user, progress: { _ in })
            XCTAssertEqual(String(profile.id), id, "the username resolves to the player id")
        }
        let games = GameImporter.parse(pgn, source: "worldchess.com", myNames: [AppConfig.displayName.lowercased()])
        XCTAssertEqual(games.games.count, 3, pgn.prefix(400).description)
        for g in games.games {
            XCTAssertEqual(g.me, AppConfig.displayName)
            XCTAssertEqual(g.siteLabel, "worldchess.com")
            XCTAssertTrue(g.link?.hasPrefix("https://worldchess.com/game/") ?? false)
            XCTAssertGreaterThan(g.plyCount, 10)
            XCTAssertEqual(timeClass(fromControl: g.headers.timeControl), "rapid")
            XCTAssertNotNil(g.tree[g.tree.mainLine[0]]?.clock, "clocks come through")
        }
        print("LIVE worldchess: \(games.games.map { "\($0.white) – \($0.black) \($0.result) \($0.plyCount) plies" })")
    }
}
