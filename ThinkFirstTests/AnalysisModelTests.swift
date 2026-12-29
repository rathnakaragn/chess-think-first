import GRDB
import XCTest

@testable import ThinkFirst

@MainActor
final class AnalysisModelTests: XCTestCase {
    private func makeStore() -> GameStore { GameStore(inMemory: true) }

    private let pgn = """
        [White "me"]
        [Black "them"]
        [Result "*"]

        1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 *
        """

    private func makeModel() -> (AnalysisModel, GameStore) {
        let store = makeStore()
        let r = GameImporter.parse(pgn, source: "pgn", myNames: ["me"])
        store.addNow(r.games)
        let model = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        return (model, store)
    }

    func testNavigationAndVariation() {
        let (m, store) = makeModel()
        XCTAssertTrue(m.atRoot)
        m.forward()
        m.forward()
        XCTAssertEqual(m.node.san, "e5")
        // Play a new move as White → variation off the main line.
        m.play(UCIMove(uci: "d2d4")!)
        XCTAssertEqual(m.node.san, "d4")
        XCTAssertTrue(m.inVariation)
        m.exitVariation()
        XCTAssertEqual(m.node.san, "e5")
        XCTAssertFalse(m.inVariation)
        XCTAssertEqual(store.load(m.game.id)?.tree.count, 10, "persisted into the store")
        XCTAssertEqual(store.summaries[0].status, .inProgress)
        store.flush()
        XCTAssertEqual(store.load(m.game.id)?.tree.count, 10, "written to SQLite")
    }

    func testAnnotationsAndRows() {
        let (m, _) = makeModel()
        m.toEnd()
        XCTAssertEqual(m.node.san, "Nf6")
        m.back()
        m.back()  // a6
        XCTAssertEqual(m.node.san, "a6")
        m.verdict = .mistake
        m.toggleTag(.wrongPlan)
        m.toggleCritical()
        m.think = ThinkNote(candidates: "Nf6", threats: "Bxc6", plan: "", assessment: .equal)
        XCTAssertEqual(m.criticalIDs.count, 1)
        XCTAssertTrue(m.exportPGN().contains("a6?"))
        XCTAssertTrue(m.exportPGN().contains("Wrong plan"))
        // Clearing the verdict clears the tags.
        m.verdict = nil
        XCTAssertTrue(m.tags.isEmpty)
        // Rows: one main-line row with 8 move tokens when there are no variations or comments.
        let rows = m.rows
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].tokens.count, 8)
        m.hideFuture = true
        XCTAssertEqual(m.rows[0].tokens.count, 6, "only the path to the current move")
    }

    func testChecklistThenMarkAnalyzed() {
        let (m, store) = makeModel()
        for step in ChecklistStep.allCases { m.toggle(step) }
        XCTAssertEqual(ChecklistStep.allCases.count, 3)
        XCTAssertEqual(m.status, .inProgress, "ticking steps no longer finishes the game by itself")
        XCTAssertTrue(m.allStepsDone)
        m.markAnalyzed()
        XCTAssertEqual(m.status, .done)
        store.flush()
        XCTAssertNotNil(store.load(m.game.id)?.analyzedAt)
        XCTAssertEqual(store.stats().done, 1)
    }

    func testQuestionsAndTimer() {
        let (m, store) = makeModel()
        m.addQuestion("Was 3. Bb5 the right idea?")
        m.addQuestion("   ")
        XCTAssertEqual(m.questions.count, 1)
        XCTAssertEqual(m.game.openQuestions, 1)
        m.setQuestion(m.questions[0].id, answer: "Probably; it pressures e5 and keeps options.")
        XCTAssertEqual(m.game.openQuestions, 0)
        XCTAssertTrue(m.timerRunning, "adding a question is an edit: the timer started itself")
        m.toggleTimer()
        XCTAssertFalse(m.timerRunning)
        m.toggleTimer()
        XCTAssertTrue(m.timerRunning)
        m.stopTimer()
        XCTAssertGreaterThanOrEqual(m.analysisSeconds, 0)
        store.flush()
        let back = store.load(m.game.id)!
        XCTAssertEqual(back.questions.first?.answer, "Probably; it pressures e5 and keeps options.")
        XCTAssertEqual(store.summaries[0].openQuestions, 0)
        XCTAssertEqual(store.searchNotes("pressures"), [m.game.id], "questions are searchable")
        m.addQuestion("Open one")
        store.flush()
        XCTAssertEqual(store.withOpenQuestions().count, 1)
        XCTAssertEqual(store.stats().openQuestions, 1)
    }

    func testImprovementBeforeVerdict() {
        let (m, store) = makeModel()
        m.forward()
        m.forward()
        m.forward()
        m.forward()
        m.forward()  // 3. Bb5 (mine)
        XCTAssertEqual(m.node.san, "Bb5")
        m.verdict = .mistake
        XCTAssertTrue(m.alternativeLines.isEmpty)
        XCTAssertNil(m.improvement)
        store.flush()
        XCTAssertEqual(store.stats().mistakes, 1)
        XCTAssertEqual(store.stats().improved, 0)
        // Enter the better move from the board.
        let mistake = m.current
        m.beginImprovementFromBoard()
        XCTAssertEqual(m.node.san, "Nc6", "board sits on the position before the mistake")
        m.play(UCIMove(uci: "f1b5")!)  // the same move: refused
        XCTAssertNil(m.improvement)
        m.play(UCIMove(uci: "f1c4")!)  // Bc4 becomes a sibling line and the improvement
        XCTAssertEqual(m.current, mistake, "back on the mistake")
        XCTAssertEqual(m.improvement?.san, "Bc4")
        XCTAssertEqual(m.alternativeLines.map(\.san), ["Bc4"])
        m.improvementWhy = "develops with a view on f7"
        XCTAssertTrue(m.exportPGN().contains("Better was Bc4: develops with a view on f7"))
        store.flush()
        XCTAssertEqual(store.stats().improved, 1)
        // Choosing an existing alternative line works too, and clearing.
        m.chooseImprovement(nil)
        XCTAssertNil(m.improvement)
        m.chooseImprovement("f1c4")
        XCTAssertEqual(m.improvement?.san, "Bc4")
        m.exploreImprovement()
        XCTAssertEqual(m.node.san, "Bc4")
        XCTAssertTrue(m.inVariation)
    }

    func testReviewAsksForTheImprovement() {
        let (m, _) = makeModel()
        m.forward()
        m.forward()
        m.forward()
        m.forward()
        m.forward()  // 3. Bb5 (mine)
        m.verdict = .blunder
        m.beginImprovementFromBoard()
        m.play(UCIMove(uci: "f1c4")!)
        m.toggleCritical()
        m.status = .done
        m.startReview()
        XCTAssertEqual(m.node.san, "Nc6")
        m.play(UCIMove(uci: "f1b5")!)  // the old mistake again
        XCTAssertEqual(m.review?.repeated, 1)
        XCTAssertEqual(m.review?.matched, 0)
        XCTAssertTrue(m.feedback?.contains("Bc4 was better") ?? false)
        let (m2, _) = makeModel()
        m2.forward()
        m2.forward()
        m2.forward()
        m2.forward()
        m2.forward()
        m2.verdict = .blunder
        m2.beginImprovementFromBoard()
        m2.play(UCIMove(uci: "f1c4")!)
        m2.status = .done
        m2.startReview()
        m2.play(UCIMove(uci: "f1c4")!)  // the improvement
        XCTAssertEqual(m2.review?.matched, 1)
        XCTAssertTrue(m2.feedback?.hasPrefix("Yes: Bc4") ?? false)
    }

    func testStoreQueriesAndSearch() {
        let (m, store) = makeModel()
        m.toEnd()
        m.verdict = .blunder
        m.toggleTag(.missedThreat)
        m.toggleTag(.timePressure)
        m.toggleCritical()
        m.comment = "the knight was hanging on the rim"
        m.lesson = "Check every capture before castling"
        store.flush()
        XCTAssertEqual(store.stats().critical, 1)
        XCTAssertEqual(store.tagCounts().map(\.0).sorted { $0.rawValue < $1.rawValue }, [.missedThreat, .timePressure])
        XCTAssertEqual(store.verdictCounts()[.blunder], nil, "Nf6 is the opponent's move")
        XCTAssertEqual(store.searchNotes("hanging"), [m.game.id])
        XCTAssertEqual(store.searchNotes("castl"), [m.game.id], "prefix match")
        XCTAssertTrue(store.searchNotes("rook").isEmpty)
        XCTAssertEqual(store.lessons().first?.lesson, "Check every capture before castling")
        // Sidebar context-menu edits reach the open model.
        store.setMyColor(m.game.id, .black)
        XCTAssertEqual(store.lastChanged, m.game.id)
        XCTAssertEqual(store.load(m.game.id)?.myColor, .black)
        store.flush()
        XCTAssertEqual(store.verdictCounts()[.blunder], 1, "now Nf6 is mine")
        store.delete(m.game.id)
        XCTAssertNil(store.load(m.game.id))
        XCTAssertEqual(store.stats().games, 0)
        XCTAssertEqual(store.stats().critical, 0, "cascade")
    }

    func testBulkImportDedup() async {
        let store = makeStore()
        let r = GameImporter.parse(pgn, source: "pgn", myNames: ["me"])
        let added = await store.add(r.games + r.games)
        XCTAssertEqual(added, 1)
        let again = await store.add(r.games)
        XCTAssertEqual(again, 0)
        XCTAssertEqual(store.count, 1)
    }

    func testCandidatesAndScoring() {
        let (m, store) = makeModel()
        m.forward()
        m.forward()  // after 1... e5, me (White) to move; game: 2. Nf3
        m.enteringCandidates = true
        m.play(UCIMove(uci: "g1f3")!)  // listed, not played
        m.play(UCIMove(uci: "f1c4")!)
        m.play(UCIMove(uci: "g1f3")!)  // duplicate ignored
        XCTAssertEqual(m.node.san, "e5", "candidate mode does not move")
        XCTAssertEqual(m.candidates.map(\.san), ["Nf3", "Bc4"])
        XCTAssertEqual(m.candidateHitHere, true, "2. Nf3 is among them")
        m.removeCandidate("g1f3")
        XCTAssertEqual(m.candidateHitHere, false)
        m.addCandidate(UCIMove(uci: "g1f3")!)
        XCTAssertTrue(m.exportPGN().contains("Candidates: Bc4, Nf3."))
        // Exploring a candidate makes a variation and leaves candidate mode.
        m.exploreCandidate("f1c4")
        XCTAssertEqual(m.node.san, "Bc4")
        XCTAssertTrue(m.inVariation)
        XCTAssertFalse(m.enteringCandidates)
        XCTAssertEqual(m.currentMoveWasCandidate, true)
        m.exitVariation()
        m.forward()  // 2. Nf3
        XCTAssertEqual(m.currentMoveWasCandidate, true)
        XCTAssertEqual(m.candidatesBeforeCurrent, ["Bc4", "Nf3"])
        store.flush()
        XCTAssertEqual(store.candidateStats(), GameStore.CandidateStats(scored: 1, hits: 1))
        // Saved trees from before candidates existed still decode.
        let old = Data("{\"id\":\"\(UUID().uuidString)\",\"fen\":\"\(Position.startFEN)\",\"ply\":0}".utf8)
        XCTAssertNoThrow(try JSONDecoder.store.decode(GameNode.self, from: old))
    }

    func testQueueAndOpenings() {
        let store = makeStore()
        let lost = pgn.replacingOccurrences(
            of: "[Result \"*\"]",
            with:
                "[Result \"0-1\"]\n[Opening \"Ruy Lopez: Morphy Defense\"]\n[TimeControl \"900+10\"]\n[WhiteElo \"1400\"]\n[BlackElo \"1600\"]"
        )
        let won = pgn.replacingOccurrences(
            of: "[Result \"*\"]", with: "[Result \"1-0\"]\n[Opening \"Ruy Lopez: Berlin\"]\n[TimeControl \"600\"]"
        )
        .replacingOccurrences(of: "4. Ba4 Nf6", with: "4. Bxc6 dxc6")
        store.addNow(GameImporter.parse(lost + "\n\n" + won, source: "pgn", myNames: ["me"]).games)
        XCTAssertEqual(store.count, 2)
        let q = store.queue()
        XCTAssertEqual(q.count, 2)
        XCTAssertEqual(q[0].game.outcome, .loss, "the loss ranks first")
        XCTAssertTrue(q[0].reasons.contains("loss"))
        XCTAssertTrue(q[0].reasons.contains("much stronger opponent"))
        XCTAssertTrue(q[0].reasons.contains("over in 4 moves"))
        XCTAssertGreaterThan(q[0].score, q[1].score, "the ranking is by score, the reasons explain it")
        let o = store.byOpening()
        XCTAssertEqual(o.count, 1)
        XCTAssertEqual(o[0].family, "Ruy Lopez")
        XCTAssertEqual(o[0].games, 2)
        XCTAssertEqual(o[0].scorePct, 50)
        XCTAssertEqual(openingFamily("Sicilian Defense Open 2 Nf3 d6"), "Sicilian")
        XCTAssertEqual(openingFamily("Sicilian Defense: Najdorf Variation"), "Sicilian")
        XCTAssertEqual(openingFamily("Kings Pawn Game Leonardis Variation"), "King's Pawn")
        XCTAssertEqual(openingFamily("King's Pawn Game: Wayward Queen Attack"), "King's Pawn")
        XCTAssertEqual(openingFamily("Kings Pawn"), "King's Pawn")
        XCTAssertEqual(openingFamily("Caro Kann Defense Exchange Variation"), "Caro-Kann")
        XCTAssertEqual(openingFamily("Caro-Kann Defense: Advance"), "Caro-Kann")
        XCTAssertEqual(openingFamily("Van 't Kruijs Opening"), "Van 't Kruijs")
        XCTAssertEqual(openingFamily("Alekhines Defense Scandinavian Variation"), "Alekhine's")
        XCTAssertEqual(openingFamily("Englund Gambit Declined"), "Englund")
        XCTAssertEqual(openingFamily(nil), "Unknown opening")
        store.setStatus(q[0].game.id, .done)
        XCTAssertEqual(store.queue().count, 1)
    }

    func testUndoRedo() {
        let (m, store) = makeModel()
        let um = UndoManager()
        um.groupsByEvent = false
        m.undoManager = um
        m.forward()
        m.forward()
        m.play(UCIMove(uci: "d2d4")!)  // variation
        XCTAssertEqual(m.node.san, "d4")
        XCTAssertTrue(um.canUndo)
        XCTAssertEqual(um.undoActionName, "Play d4")
        um.undo()
        XCTAssertEqual(m.node.san, "e5", "board goes back to where you were")
        XCTAssertEqual(m.tree.count, 9, "the variation is gone")
        XCTAssertTrue(um.canRedo)
        um.redo()
        XCTAssertEqual(m.node.san, "d4")
        XCTAssertEqual(m.tree.count, 10)
        m.verdict = .mistake
        m.toggleTag(.calculation)
        um.undo()
        XCTAssertEqual(m.verdict, .mistake)
        XCTAssertTrue(m.tags.isEmpty)
        um.undo()
        XCTAssertNil(m.verdict)
        m.deleteCurrentLine()
        XCTAssertEqual(m.node.san, "e5")
        um.undo()
        XCTAssertEqual(m.node.san, "d4", "deleted line restored, position too")
        store.flush()
        XCTAssertEqual(store.load(m.game.id)?.tree.count, 10, "undo state is what gets saved")
        // Typing is not an undo step of the model (the text field owns that).
        let steps = um.canUndo
        m.comment = "typed"
        XCTAssertEqual(um.canUndo, steps)
    }

    func testSpacedReview() {
        let (m, store) = makeModel()
        XCTAssertFalse(m.canReview, "nothing flagged, not analyzed")
        m.forward()
        m.forward()
        m.forward()  // 2. Nf3 (mine)
        m.toggleCritical()
        m.forward()
        m.forward()  // 3. Bb5 (mine)
        m.verdict = .mistake
        m.status = .done
        XCTAssertEqual(m.reviewTargets.count, 1, "critical moments win over verdicts")
        XCTAssertTrue(m.canReview)
        XCTAssertFalse(m.reviewDue, "first review is three days out")
        XCTAssertEqual(
            reviewDueDate(analyzedAt: Date(timeIntervalSince1970: 0), lastReviewedAt: nil, reviewCount: 0),
            Calendar.current.date(byAdding: .day, value: 3, to: Date(timeIntervalSince1970: 0)))
        XCTAssertNil(reviewDueDate(analyzedAt: Date(), lastReviewedAt: nil, reviewCount: 3), "three reviews and done")
        m.startReview()
        XCTAssertTrue(m.reviewRunning)
        XCTAssertTrue(m.hideFuture)
        XCTAssertEqual(m.node.san, "e5", "sits on the position before the critical move")
        m.play(UCIMove(uci: "b1c3")!)  // wrong: game had Nf3, no improvement recorded
        XCTAssertEqual(m.node.san, "Nf3", "revealed")
        XCTAssertEqual(m.review?.finished, true, "that was the only target")
        XCTAssertEqual(m.review?.matched, 0)
        XCTAssertEqual(m.review?.repeated, 0)
        XCTAssertEqual(m.game.reviews.count, 1)
        XCTAssertEqual(m.game.reviewCount, 1)
        store.flush()
        XCTAssertEqual(store.load(m.game.id)?.reviews.count, 1)
        XCTAssertEqual(store.summaries[0].reviewCount, 1)
        // A due review goes to the top of the queue.
        store.modify(m.game.id) { g in
            g.analyzedAt = Calendar.current.date(byAdding: .day, value: -40, to: Date())
            g.reviews = []
        }
        XCTAssertTrue(store.summaries[0].isReviewDue)
        XCTAssertEqual(store.queue().first?.reasons.first, "review due")
        XCTAssertEqual(store.dueReviews().count, 1)
    }

    func testReviewFallsBackToMistakesAndAdvances() {
        let (m, _) = makeModel()
        m.forward()
        m.forward()
        m.forward()  // 2. Nf3 mine
        m.verdict = .blunder
        m.forward()
        m.forward()  // 3. Bb5 mine
        m.verdict = .mistake
        m.status = .done
        XCTAssertEqual(m.reviewTargets.count, 2)
        m.startReview()
        m.play(UCIMove(uci: "g1f3")!)  // right
        XCTAssertEqual(m.review?.matched, 1)
        XCTAssertEqual(m.review?.revealed, true)
        m.forward()  // → next target
        XCTAssertEqual(m.node.san, "Nc6", "before 3. Bb5")
        m.play(UCIMove(uci: "f1b5")!)
        XCTAssertEqual(m.review?.finished, true)
        XCTAssertEqual(m.review?.matched, 2)
        XCTAssertEqual(m.game.reviews.last?.asked, 2)
    }

    func testRapidOnlyAtImportAndOnLoad() {
        let store = makeStore()
        // Distinct links, otherwise the untagged copy of the same moves is a duplicate by fingerprint.
        let rapid = pgn.replacingOccurrences(
            of: "[Result \"*\"]", with: "[Result \"0-1\"]\n[TimeControl \"600\"]\n[Link \"https://example.org/rapid\"]")
        let blitz = pgn.replacingOccurrences(
            of: "[Result \"*\"]",
            with: "[Result \"0-1\"]\n[TimeControl \"180+2\"]\n[Link \"https://example.org/blitz\"]")
        let r = GameImporter.parse(rapid + "\n\n" + blitz + "\n\n" + pgn, source: "pgn", myNames: ["me"])
        XCTAssertEqual(r.games.count, 2, "rapid and untagged stay")
        XCTAssertEqual(r.notRapid, 1)
        store.addNow(r.games)
        XCTAssertEqual(store.count, 2)
        // A game that slipped in earlier with another class is purged on load.
        var g = r.games[0]
        g.headers.fields["TimeControl"] = "60"
        g.headers.fields["Link"] = "https://example.org/bullet"
        g.fingerprint = "bullet"
        g.id = UUID()
        try? store.dbQueue.write { db in try Database.save(g, in: db) }
        store.reloadSummaries()
        XCTAssertEqual(store.count, 3)
        XCTAssertEqual(store.purgeNonRapid(), 1)
        XCTAssertEqual(store.count, 2)
        XCTAssertTrue(store.summaries.allSatisfy { $0.timeClass == nil || $0.timeClass == "rapid" })
    }

    func testClockStory() {
        let store = makeStore()
        let timed = """
            [White "me"]
            [Black "them"]
            [Result "*"]
            [TimeControl "600"]

            1. e4 {[%clk 0:09:58]} e5 {[%clk 0:09:57]} 2. Nf3 {[%clk 0:09:40]} Nc6 {[%clk 0:09:55]} 3. Bb5 {[%clk 0:00:50]} a6 {[%clk 0:09:50]} *
            """
        store.addNow(GameImporter.parse(timed, source: "pgn", myNames: ["me"]).games)
        let m = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        m.forward()
        XCTAssertEqual(m.currentSpent, 2)
        m.forward()
        m.forward()  // 2. Nf3: 9:58 → 9:40
        XCTAssertEqual(m.currentSpent, 18)
        XCTAssertEqual(m.clockStory, "took 18 s · 9:40 left")
        m.forward()
        m.forward()  // 3. Bb5 with 50 s left
        XCTAssertTrue(m.isUnderPressure(m.current))
        XCTAssertTrue(m.clockStory?.hasSuffix("time pressure") ?? false)
    }

    func testScoresAreColouredOnlyFromFiveGames() {
        XCTAssertEqual(Theme.scoreColor(pct: 0, games: 1), .secondary, "one lost game is not a red opening")
        XCTAssertEqual(Theme.scoreColor(pct: 100, games: 4), .secondary)
        XCTAssertEqual(Theme.scoreColor(pct: 0, games: 5), Theme.error)
        XCTAssertEqual(Theme.scoreColor(pct: 44, games: 20), Theme.error)
        XCTAssertEqual(Theme.scoreColor(pct: 50, games: 20), .primary)
        XCTAssertEqual(Theme.scoreColor(pct: 55, games: 20), Theme.praise)
    }

    func testMistakeTagsRoundTripAndGroups() {
        XCTAssertEqual(MistakeTag.tags(in: .thinking).count, 6)
        XCTAssertEqual(MistakeTag(rawValue: "impatience")?.label, "Impulsive / rushed")
        XCTAssertEqual(Set(MistakeTag.allCases.map(\.group)).count, 5)
        XCTAssertEqual(MistakeTag.tags(in: .time), [.tempo], "time is tempo; time pressure is thought process")
        XCTAssertEqual(MistakeTag.timePressure.group, .thinking)
        XCTAssertEqual(MistakeTag.Group.allCases.map(\.rawValue),
                       ["Material", "Time", "Quality of position", "Thought process", "Knowledge"])
    }

    func testRedLightsAndAfterCheck() {
        let (m, store) = makeModel()
        XCTAssertTrue(store.redLights.isEmpty)
        m.lesson = "Count the defenders before taking on f7"
        m.makeRedLight(forOpening: false)
        store.addRedLight("  ")
        XCTAssertEqual(store.redLights.count, 1)
        XCTAssertNil(store.redLights[0].opening)
        XCTAssertEqual(store.redLights[0].gameId, m.game.id)
        store.addRedLight("Do not grab the b2 pawn", opening: "Sicilian")
        XCTAssertEqual(store.redLights(for: "Sicilian Defense: Najdorf").count, 2)
        XCTAssertEqual(store.redLights(for: "Ruy Lopez").count, 1, "opening-specific ones stay with their family")
        XCTAssertEqual(m.redLights.count, 1, "this game has no opening tag")
        store.updateRedLight(store.redLights[0].id, text: "Never grab b2")
        XCTAssertTrue(store.redLights.contains { $0.text == "Never grab b2" })
        store.deleteRedLight(store.redLights[0].id)
        XCTAssertEqual(store.redLights.count, 1)
        // After-check note and improvement check.
        m.afterCheck = "Bc4 was fine but Qf3 was even stronger"
        m.forward()
        m.forward()
        m.forward()
        m.forward()
        m.forward()
        m.verdict = .mistake
        m.beginImprovementFromBoard()
        m.play(UCIMove(uci: "f1c4")!)
        m.improvementCheck = .refuted
        store.flush()
        XCTAssertEqual(store.load(m.game.id)?.afterCheck, "Bc4 was fine but Qf3 was even stronger")
        XCTAssertEqual(store.searchNotes("stronger"), [m.game.id])
        XCTAssertEqual(store.stats().refuted, 1)
        XCTAssertEqual(store.stats().confirmed, 0)
        m.improvementCheck = .confirmed
        store.flush()
        XCTAssertEqual(store.stats().confirmed, 1)
        XCTAssertGreaterThan(m.treeIdealHeight, 100)
    }

    func testLegacyThinkTextMergesIntoTheNote() {
        let store = makeStore()
        let r = GameImporter.parse(pgn, source: "pgn", myNames: ["me"])
        var g = r.games[0]
        let e4 = g.tree.mainLine[0]
        g.tree.update(e4) {
            $0.comment = "old note"
            $0.think = ThinkNote(candidates: "e4, d4", threats: "", plan: "grab space", assessment: .equal)
        }
        g.afterCheck = "Engine agreed."
        store.addNow([g])
        let m = AnalysisModel(game: store.load(g.id)!, store: store, hideFuture: false)
        m.forward()
        XCTAssertEqual(m.comment, "old note\n\n## Candidates\ne4, d4\n\n## Plan\ngrab space")
        XCTAssertEqual(m.think.assessment, .equal, "the structured assessment stays")
        XCTAssertTrue(m.think.candidates.isEmpty)
        XCTAssertTrue(m.impressions.hasSuffix("## After the check\nEngine agreed."))
        XCTAssertTrue(m.afterCheck.isEmpty)
        store.flush()
        XCTAssertEqual(store.load(g.id)?.tree[e4]?.comment, m.comment, "merged once and saved")
    }

    func testNotesOverviewAndMarkdownExport() {
        let (m, _) = makeModel()
        XCTAssertTrue(m.notesOverview.isEmpty)
        m.comment = "Opening thoughts"
        m.forward()
        m.forward()
        m.forward()  // 2. Nf3
        m.comment = "## Candidates\n- Nf3 **develops**\n\n## Plan\nCastle fast"
        m.verdict = .good
        m.toggleCritical()
        m.play(UCIMove(uci: "b8c6")!)
        m.play(UCIMove(uci: "d2d4")!)  // variation 3. d4
        m.comment = "the gambit line"
        m.lesson = "Develop before adventures"
        m.addQuestion("Was 2. Nf3 best?")
        let overview = m.notesOverview
        XCTAssertEqual(overview.map(\.label), ["Game", "2. Nf3!", "3. d4"])
        XCTAssertEqual(overview[1].firstLine, "Candidates")
        XCTAssertFalse(overview[2].mainLine)
        XCTAssertEqual(m.noteTitle, "Note on 3. d4")
        let md = m.exportMarkdown()
        XCTAssertTrue(md.hasPrefix("# me – them\n"))
        XCTAssertTrue(md.contains("## Lesson\nDevelop before adventures"))
        XCTAssertTrue(md.contains("- **Was 2. Nf3 best?** — open"))
        XCTAssertTrue(md.contains("### 2. Nf3!\n_Good move · critical_\n\n## Candidates\n- Nf3 **develops**"))
        XCTAssertTrue(md.contains("### 3. d4 (variation)"))
        XCTAssertTrue(md.contains("## Before the game\nOpening thoughts"))
        m.focusNote()
        XCTAssertEqual(m.noteFocusToken, 1)
        XCTAssertEqual(AnalysisModel.positionTemplate, AppConfig.defaultPositionTemplate)
    }

    func testDecisionsStepsAndAutoTimer() async {
        let (m, _) = makeModel()  // me = White
        XCTAssertFalse(m.timerRunning)
        m.nextDecision()  // root → 1. e4? no: root is my turn already; from root, nextDecision moves to after 1... e5
        XCTAssertEqual(m.node.san, "e5", "lands where it is my move again")
        XCTAssertTrue(m.isMyTurn)
        m.nextDecision()
        XCTAssertEqual(m.node.san, "Nc6")
        m.previousDecision()
        XCTAssertEqual(m.node.san, "e5")
        XCTAssertEqual(m.currentMoveNumber, 1)
        XCTAssertEqual(m.mainLineMoveCount, 4)
        XCTAssertEqual(m.progress, 0.25, accuracy: 0.001)
        XCTAssertEqual(m.currentStep, .play)
        m.toggle(.play)
        XCTAssertEqual(m.currentStep, .think)
        XCTAssertTrue(m.timerRunning, "the first edit starts the timer")
        m.startStep(.play)
        XCTAssertTrue(m.atRoot)
        XCTAssertTrue(m.autoplay)
        XCTAssertEqual(m.panel, .think)
        AnalysisModel.autoplayInterval = .milliseconds(20)
        defer { AnalysisModel.autoplayInterval = .seconds(1) }
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(m.atRoot, "autoplay advanced")
        m.stopAutoplay()
        XCTAssertEqual(m.decisionCount, 4)
        m.toStart()
        m.toggle(.play)  // untick so currentStep is .play again for the next assertion
        m.toggle(.play)
        m.startStep(.lesson)
        XCTAssertEqual(m.panel, .game)
        XCTAssertFalse(m.autoplay)
        m.completeCurrentStep()  // ticks Think, moves on to Lesson
        XCTAssertEqual(m.currentStep, .lesson)
        XCTAssertTrue(m.isDone(.think))
        XCTAssertNil(m.boardModeColor)
        m.enteringCandidates = true
        XCTAssertNotNil(m.boardModeColor)
    }

    func testRevisitUnevaluatedAndTransitions() {
        let store = makeStore()
        // A longer game with a sacrifice (Bxf7+ losing a bishop for a pawn), queens off → endgame.
        let longPGN = """
            [White "me"]
            [Black "them"]
            [Result "*"]
            [TimeControl "600"]

            1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. d3 Bc5 5. O-O d6 6. c3 O-O 7. Bg5 h6 8. Bh4 g5 9. Bg3 Bg4 10. Nbd2 Nh5 11. Bxf7+ Rxf7 12. Nxe5 Nxg3 13. Nxg4 Nxf1 14. Qxf1 Bxf2+ 15. Qxf2 Rxf2 16. Kxf2 Qf6+ 17. Nxf6+ Kf7 18. Nd5 Rf8 *
            """
        store.addNow(GameImporter.parse(longPGN, source: "pgn", myNames: ["me"]).games)
        let m = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        // Revisit marks.
        m.forward()
        m.forward()
        m.forward()
        XCTAssertFalse(m.revisit)
        m.toggleRevisit()
        XCTAssertTrue(m.revisit)
        XCTAssertNotNil(m.node.revisitAt)
        XCTAssertEqual(m.revisitIDs.count, 1)
        XCTAssertTrue(m.exportPGN().contains("Revisit."))
        m.toStart()
        m.nextRevisit()
        XCTAssertEqual(m.node.san, "Nf3")
        store.flush()
        XCTAssertEqual(store.queue().first?.reasons.contains("second pass: marked today"), true)
        XCTAssertEqual(store.gamesWithRevisits().count, 1)
        // An unevaluated line: a variation that just stops.
        m.toStart()
        m.forward()
        m.forward()
        m.play(UCIMove(uci: "d2d4")!)  // 2. d4 variation, no words, no symbol
        XCTAssertEqual(m.unevaluatedIDs.count, 1)
        XCTAssertTrue(m.isUnevaluatedLeaf(m.current))
        m.think = ThinkNote(assessment: .equal)
        XCTAssertTrue(m.unevaluatedIDs.isEmpty, "a symbol is an evaluation")
        m.think = ThinkNote()
        m.comment = "the gambit is fine for Black"
        XCTAssertTrue(m.unevaluatedIDs.isEmpty, "words are too")
        // Transitions: opening at my first decision from move 10, the Bxf7+ sacrifice, queens off.
        XCTAssertEqual(m.tree.mainLineSAN.count, 36, "the whole game parsed")
        let kinds = m.transitions.map(\.kind)
        XCTAssertTrue(kinds.contains(.opening))
        XCTAssertTrue(kinds.contains(.commitment), "11. Bxf7+ gives a bishop for a pawn")
        XCTAssertTrue(kinds.contains(.endgame), "both queens gone after 17. Nxf6+")
        XCTAssertEqual(m.transitionsAssessed, 0)
        if let t = m.transitions.first(where: { $0.kind == .commitment }) {
            m.go(to: t.id)
            XCTAssertEqual(m.node.san, "Nh5", "the position before my sacrifice")
            XCTAssertEqual(m.transitionHere, .commitment)
            XCTAssertEqual(m.materialLine(from: t.id), "even → Bxf7+ +1 → Rxf7 −2 → Nxe5 −1 → Nxg3 −4")
            m.think = ThinkNote(assessment: .whiteSlightly)
            XCTAssertEqual(m.transitionsAssessed, 1)
        }
        // The next revisit mark from anywhere.
        m.toEnd()
        m.nextRevisit()
        XCTAssertEqual(m.node.san, "Nf3")
    }

    func testReplayEndTicksTheStepAndReviewFallsBackToTransitions() async {
        let (m, _) = makeModel()
        AnalysisModel.autoplayInterval = .milliseconds(20)
        defer { AnalysisModel.autoplayInterval = .seconds(1) }
        m.startStep(.play)
        try? await Task.sleep(for: .milliseconds(400))  // 8 plies at 20 ms, then the end
        XCTAssertTrue(m.isDone(.play), "reaching the end ticks Play through")
        XCTAssertTrue(m.atRoot, "and goes back to the start for the game notes")
        XCTAssertEqual(m.currentStep, .think)
        XCTAssertEqual(m.decisionIndex, 1)
        // No flags, no verdicts: a review still has something to ask when transitions exist.
        XCTAssertTrue(m.reviewTargets.isEmpty, "this short game has no transitions either")
    }

    func testQualitySignalsAndRanking() {
        // A fight with long thinks (10|0): a minute on 3. Bb5 and 4. Ba4; material swings via captures.
        let fight = """
            [White "me"]
            [Black "them"]
            [Result "0-1"]
            [TimeControl "600"]
            [Termination "them won by resignation"]
            [Opening "Ruy Lopez: Morphy Defense"]

            1. e4 {[%clk 0:09:58]} e5 {[%clk 0:09:57]} 2. Nf3 {[%clk 0:09:50]} Nc6 {[%clk 0:09:54]} 3. Bb5 {[%clk 0:08:40]} a6 {[%clk 0:09:50]} 4. Ba4 {[%clk 0:07:30]} Nf6 {[%clk 0:09:45]} 5. Bxc6 {[%clk 0:07:20]} dxc6 {[%clk 0:09:40]} 6. Nxe5 {[%clk 0:06:00]} Qd4 {[%clk 0:09:30]} 7. Nf3 {[%clk 0:05:50]} Qxe4+ {[%clk 0:09:20]} 8. Kf1 {[%clk 0:05:40]} Qxc2 {[%clk 0:09:10]} 0-1
            """
        let g = GameImporter.parse(fight, source: "pgn", myNames: ["me"]).games[0]
        let sig = GameQuality.signals(tree: g.tree, timeControl: "600", myColor: .white)
        XCTAssertEqual(sig.longThinks, 3, "3. Bb5 (70 s), 4. Ba4 (70 s), 6. Nxe5 (90 s)")
        XCTAssertEqual(sig.materialSwings, 1, "up a pawn after Nxe5, level after Qxe4, down after Qxc2")
        XCTAssertEqual(GameQuality.ending(termination: "them won by resignation", result: "0-1"), .decisive)
        XCTAssertEqual(GameQuality.ending(termination: "me won on time", result: "1-0"), .clock)
        XCTAssertEqual(GameQuality.ending(termination: "Time forfeit", result: "0-1"), .clock)
        XCTAssertEqual(GameQuality.ending(termination: "Normal", result: "1-0"), .decisive)
        XCTAssertEqual(GameQuality.ending(termination: nil, result: "1/2-1/2"), .draw)
        // Stored and ranked.
        let store = makeStore()
        let timeout = fight.replacingOccurrences(of: "them won by resignation", with: "them won on time")
            .replacingOccurrences(
                of: "8. Kf1 {[%clk 0:05:40]} Qxc2 {[%clk 0:09:10]}",
                with: "8. Kf1 {[%clk 0:00:05]} Qxc2 {[%clk 0:09:10]}"
            )
            .replacingOccurrences(
                of: "[Opening \"Ruy Lopez: Morphy Defense\"]",
                with: "[Opening \"Ruy Lopez: Berlin\"]\n[Link \"https://example.org/t\"]")
        store.addNow(GameImporter.parse(fight + "\n\n" + timeout, source: "pgn", myNames: ["me"]).games)
        XCTAssertEqual(store.summaries.first { $0.termination?.contains("resignation") == true }?.longThinks, 3)
        let q = store.queue()
        XCTAssertEqual(q.count, 2)
        XCTAssertTrue(q[0].reasons.contains("decided on the board"))
        XCTAssertTrue(q[0].reasons.contains("3 long thinks"))
        XCTAssertTrue(q[0].reasons.contains("material swung 1×"))
        XCTAssertTrue(q[0].reasons.contains("your opening"))
        XCTAssertTrue(q[1].reasons.contains("ended on the clock"))
        XCTAssertGreaterThan(q[0].score, q[1].score)
    }

    func testLinesTree() {
        let store = makeStore()
        let base = "[White \"me\"]\n[Black \"them\"]\n[TimeControl \"600\"]\n"
        let g1 = base + "[Result \"1-0\"]\n[Link \"https://x/1\"]\n\n1. e4 e5 2. Qh5 Nc6 3. Bc4 Nf6 4. Qxf7# 1-0"
        let g2 = base + "[Result \"0-1\"]\n[Link \"https://x/2\"]\n\n1. e4 e5 2. Qh5 Nf6 3. Qxe5+ Be7 0-1"
        let g3 = base + "[Result \"1/2-1/2\"]\n[Link \"https://x/3\"]\n\n1. e4 e5 2. Qh5 Nc6 3. Bc4 g6 1/2-1/2"
        let g4 =
            base.replacingOccurrences(of: "[White \"me\"]\n[Black \"them\"]", with: "[White \"them\"]\n[Black \"me\"]")
            + "[Result \"0-1\"]\n[Link \"https://x/4\"]\n\n1. e4 d5 2. exd5 Nf6 0-1"
        store.addNow(
            GameImporter.parse([g1, g2, g3, g4].joined(separator: "\n\n"), source: "pgn", myNames: ["me"]).games)
        XCTAssertEqual(store.count, 4)
        let white = store.lines(as: .white)
        XCTAssertEqual(white.games, 3)
        XCTAssertEqual(white.scorePct, 50, "1 win, 1 draw, 1 loss")
        let e4 = white.shown(minGames: 1)!.first!
        XCTAssertEqual(e4.label, "1. e4")
        let qh5 = e4.children[0].children[0]
        XCTAssertEqual(qh5.label, "2. Qh5")
        XCTAssertEqual(qh5.games, 3)
        let replies = qh5.shown(minGames: 1)!
        XCTAssertEqual(replies.map(\.san), ["Nc6", "Nf6"], "biggest branch first")
        XCTAssertEqual(replies[0].label, "2. … Nc6")
        XCTAssertEqual(replies[0].games, 2)
        XCTAssertEqual(replies[0].scorePct, 75)
        XCTAssertEqual(replies[1].scorePct, 0)
        XCTAssertNil(qh5.shown(minGames: 3), "nothing below the threshold")
        white.prune(minGames: 2)
        XCTAssertEqual(
            white.visibleChildren?.first?.children.first?.visibleChildren?.first?.visibleChildren?.map(\.san), ["Nc6"],
            "pruned tree keeps only branches with 2+ games")
        let black = store.lines(as: .black)
        XCTAssertEqual(black.games, 1)
        XCTAssertEqual(black.scorePct, 100)
        XCTAssertEqual(black.shown(minGames: 1)!.first!.children.first!.label, "1. … d5")
    }

    func testIdlePauseAutoRefreshDueAndPerColorOpenings() async {
        let (m, _) = makeModel()
        m.comment = "x"  // starts the timer
        XCTAssertTrue(m.timerRunning)
        XCTAssertFalse(m.pauseIfIdle(now: Date().addingTimeInterval(5 * 60)), "five minutes is not idle")
        XCTAssertTrue(m.pauseIfIdle(now: Date().addingTimeInterval(11 * 60)))
        XCTAssertFalse(m.timerRunning)
        XCTAssertLessThan(m.analysisSeconds, 5, "only the active stretch counted, not the idle ten minutes")
        m.comment = "xy"
        XCTAssertTrue(m.timerRunning, "the next edit restarts it")
        // Launch refresh: due when never done or last done on another day.
        XCTAssertTrue(AppConfig.autoRefreshDue(last: nil))
        XCTAssertFalse(AppConfig.autoRefreshDue(last: Date()))
        XCTAssertTrue(AppConfig.autoRefreshDue(last: Date().addingTimeInterval(-36 * 3600)))
        // Main openings are per color.
        let store = makeStore()
        var pgns: [String] = []
        for i in 0..<4 {
            pgns.append(
                "[White \"me\"]\n[Black \"them\"]\n[Result \"1-0\"]\n[TimeControl \"600\"]\n[Opening \"King's Pawn Game\"]\n[Link \"https://x/w\(i)\"]\n\n1. e4 e5 2. Nf3 Nc6 1-0"
            )
        }
        pgns.append(
            "[White \"them\"]\n[Black \"me\"]\n[Result \"0-1\"]\n[TimeControl \"600\"]\n[Opening \"Scandinavian Defense\"]\n[Link \"https://x/b\"]\n\n1. e4 d5 2. exd5 Nf6 0-1"
        )
        store.addNow(GameImporter.parse(pgns.joined(separator: "\n\n"), source: "pgn", myNames: ["me"]).games)
        XCTAssertEqual(store.mainOpenings(as: .white), ["King's Pawn"])
        XCTAssertEqual(store.mainOpenings(as: .black), ["Scandinavian"])
        let black = store.queue().first { $0.game.myColor == .black }
        XCTAssertTrue(
            black?.reasons.contains("your opening") ?? false, "the Black bonus comes from the Black repertoire")
    }

    func testBackupWritesOneCopyADayAndPrunes() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ma-backup-\(UUID().uuidString)", isDirectory: true)
        let store = GameStore(databaseURL: dir.appendingPathComponent("library.sqlite"))
        store.addNow(GameImporter.parse(pgn, source: "pgn", myNames: ["me"]).games)
        let first = await store.backupIfNeeded()
        XCTAssertNotNil(first)
        let second = await store.backupIfNeeded()
        XCTAssertNil(second, "one copy a day")
        // A copy is a readable library with the same games.
        let copy = GameStore(databaseURL: first!)
        XCTAssertEqual(copy.count, 1)
        // Older copies beyond the newest seven are pruned.
        for d in 1...9 { _ = await store.backupIfNeeded(now: Date().addingTimeInterval(-Double(d) * 86400), keep: 7) }
        XCTAssertEqual(store.backups().count, 7)
        XCTAssertTrue(store.backups().first!.lastPathComponent.hasSuffix(".sqlite"))
        try? FileManager.default.removeItem(at: dir)
    }

    func testWatchDataWorstLinesAndBoundedCounts() {
        let store = makeStore()
        var pgns: [String] = []
        // 12 Scandinavian games as Black: 10 lost after 3. d4, 2 won after 3. Nc3.
        for i in 0..<10 {
            pgns.append(
                "[White \"them\"]\n[Black \"me\"]\n[Result \"1-0\"]\n[TimeControl \"600\"]\n[Date \"2026.11.1\(i)\"]\n[Termination \"them won on time\"]\n[Link \"https://x/d4-\(i)\"]\n\n1. e4 d5 2. exd5 Nf6 3. d4 Nxd5 1-0"
            )
        }
        for i in 0..<2 {
            pgns.append(
                "[White \"them\"]\n[Black \"me\"]\n[Result \"0-1\"]\n[TimeControl \"600\"]\n[Date \"2026.11.1\(i)\"]\n[Link \"https://x/nc3-\(i)\"]\n\n1. e4 d5 2. exd5 Nf6 3. Nc3 Nxd5 0-1"
            )
        }
        store.addNow(GameImporter.parse(pgns.joined(separator: "\n\n"), source: "pgn", myNames: ["me"]).games)
        XCTAssertEqual(store.count, 12)
        let worst = store.worstLines(minGames: 10, limit: 1)
        XCTAssertEqual(worst.count, 1)
        XCTAssertEqual(
            worst[0].moves, "1.e4 d5 2.exd5 Nf6 3.d4", "the branch, not its prefixes, and not the 2-game sibling")
        XCTAssertEqual(worst[0].games, 10)
        XCTAssertEqual(worst[0].scorePct, 0)
        XCTAssertEqual(store.clockLosses(from: Date(timeIntervalSince1970: 0)), 10)
        // Date-bounded reasons and candidate stats.
        let m = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        m.toEnd()
        m.verdict = .mistake
        m.toggleTag(.timePressure)
        store.flush()
        XCTAssertEqual(store.tagCounts(from: Date(timeIntervalSince1970: 0)).first?.1, 1)
        XCTAssertTrue(store.tagCounts(from: Date().addingTimeInterval(86400)).isEmpty, "nothing in the future")
        XCTAssertEqual(store.candidateStats(from: Date(timeIntervalSince1970: 0)).scored, 0)
    }

    func testGoalProgressFromWorldchessRatings() {
        let store = makeStore()
        XCTAssertNil(store.goalProgress().current, "no worldchess games: nothing to show")
        func g(_ i: Int, elo: Int, daysAgo: Int) -> String {
            let d = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!
            let f = DateFormatter()
            f.dateFormat = "yyyy.MM.dd"
            return
                "[White \"me\"]\n[Black \"them\"]\n[WhiteElo \"\(elo)\"]\n[BlackElo \"1500\"]\n[Result \"1-0\"]\n[TimeControl \"600\"]\n[Date \"\(f.string(from: d))\"]\n[Link \"https://worldchess.com/g/\(i)\"]\n\n1. e4 e5 1-0"
        }
        let pgns = [
            g(1, elo: 1900, daysAgo: 40), g(2, elo: 2010, daysAgo: 20), g(3, elo: 2030, daysAgo: 1),
            g(4, elo: 2040, daysAgo: 0),
        ]
        store.addNow(
            GameImporter.parse(pgns.joined(separator: "\n\n"), source: "worldchess.com", myNames: ["me"]).games)
        let p = store.goalProgress()
        XCTAssertEqual(p.games, 4)
        XCTAssertEqual(p.current, 2040)
        XCTAssertEqual(p.peak, 2040)
        XCTAssertEqual(p.monthAgo, 1900, "the newest game at least 30 days old")
        XCTAssertEqual(p.streak, 3, "consecutive newest games at or above 2000")
    }

    func testHelpDocCoversEveryTopic() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/METHOD.md")
        let doc = HelpDoc(markdown: try String(contentsOf: url, encoding: .utf8))
        XCTAssertFalse(doc.intro.isEmpty)
        for topic in HelpTopic.allCases {
            XCTAssertNotNil(doc.section(for: topic), "docs/METHOD.md has no “## \(topic.rawValue)” section")
            XCTAssertFalse(doc.section(for: topic)?.blocks.isEmpty ?? true, "\(topic.rawValue) is empty")
        }
        XCTAssertNotNil(HelpDoc.shared.section(for: .steps), "METHOD.md is bundled with the app")
    }

    func testHelpLeavesWorldchessOutWhenTheBuildDoes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/METHOD.md")
        let markdown = try String(contentsOf: url, encoding: .utf8)
        func mentions(_ doc: HelpDoc) -> Int {
            (doc.intro + doc.sections.flatMap(\.blocks)).filter { $0.localizedCaseInsensitiveContains("worldchess") }.count
        }
        let with = HelpDoc(markdown: markdown, worldchess: true)
        let without = HelpDoc(markdown: markdown, worldchess: false)
        XCTAssertGreaterThan(mentions(with), 0, "the goal line is described where the build has it")
        XCTAssertEqual(mentions(without), 0, "and nowhere in the build that leaves worldchess.com out")
        for topic in HelpTopic.allCases {
            XCTAssertFalse(without.section(for: topic)?.blocks.isEmpty ?? true, "\(topic.rawValue) is empty without worldchess")
        }
        XCTAssertEqual(mentions(HelpDoc.shared), AppConfig.worldchessEnabled ? mentions(with) : 0)
    }

    func testPositionSearchFindsTranspositionsAndNextMoves() {
        let store = makeStore()
        let base = "[White \"me\"]\n[Black \"them\"]\n[TimeControl \"600\"]\n"
        let g1 = base + "[Result \"1-0\"]\n[Link \"https://x/1\"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 1-0"
        let g2 = base + "[Result \"0-1\"]\n[Link \"https://x/2\"]\n\n1. Nf3 Nc6 2. e4 e5 3. Bb5 a6 0-1"  // same position after move 2, other order
        let g3 = base + "[Result \"1-0\"]\n[Link \"https://x/3\"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 1-0"
        let g4 =
            base.replacingOccurrences(of: "[White \"me\"]\n[Black \"them\"]", with: "[White \"them\"]\n[Black \"me\"]")
            + "[Result \"1-0\"]\n[Link \"https://x/4\"]\n\n1. e4 e5 2. Nf3 Nc6 3. Bc4 d6 1-0"  // me as Black: not counted for White
        store.addNow(
            GameImporter.parse([g1, g2, g3, g4].joined(separator: "\n\n"), source: "pgn", myNames: ["me"]).games)
        let first = store.summaries.first { $0.result == "1-0" && $0.myColor == .white }!
        let m = AnalysisModel(game: store.load(first.id)!, store: store, hideFuture: false)
        m.forward()
        m.forward()
        m.forward()
        m.forward()  // after 2... Nc6
        let s = m.sighting
        XCTAssertEqual(s.games, 2, "the transposed game and the other 1.e4 game, not this one, not the Black game")
        XCTAssertEqual(s.continuations.map(\.san), ["Bb5", "Bc4"], "most played first, ties by name")
        XCTAssertEqual(s.continuations[0].games, 1)
        XCTAssertEqual(s.continuations[0].scorePct, 0, "the Bb5 game was lost")
        XCTAssertEqual(s.continuations[1].scorePct, 100)
        m.toEnd()
        XCTAssertEqual(m.sighting.games, 0, "nobody else reached the final position")
        store.delete(first.id)
        let n = try? store.dbQueue.read { db in
            try Int.fetchOne(
                db, sql: "SELECT count(*) FROM position WHERE gameId = ?", arguments: [first.id.uuidString])
        }
        XCTAssertEqual(n, 0, "position rows go with the game")
    }

    func testTradeInProgressIsNotACommitment() {
        let store = makeStore()
        // 11. Nxe5 dxe5 12. Qxg4: two plies after Nxe5 White is a knight for a pawn down, then takes the bishop back.
        let pgn = """
            [White "me"]
            [Black "them"]
            [Result "*"]
            [TimeControl "600"]

            1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 4. d3 Bc5 5. O-O d6 6. c3 O-O 7. Bg5 h6 8. Bh4 g5 9. Bg3 Bg4 10. Nbd2 Nh5 11. Nxe5 dxe5 12. Qxg4 Qf6 13. Qxh5 Rfe8 14. Nf3 *
            """
        store.addNow(GameImporter.parse(pgn, source: "pgn", myNames: ["me"]).games)
        let m = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        XCTAssertEqual(m.tree.mainLineSAN.count, 27, "the whole game parsed")
        XCTAssertFalse(
            m.transitions.map(\.kind).contains(.commitment), "a recapture on the third ply is a trade, not a commitment"
        )
        let before = m.tree.mainLine[19]  // after 10... Nh5
        XCTAssertEqual(m.materialBalances(from: before, plies: 4), [0, 1, -2, 1, 1])
    }

    /// A library written by the first build (schema v1) opens in this one: every later
    /// migration runs over its rows and the derived columns and tables are filled.
    func testLibraryFromSchemaV1MigratesToLatest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ma-v1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("library.sqlite")
        let old = try DatabaseQueue(path: url.path)
        try Database.migrator.migrate(old, upTo: "v1")
        let game = GameImporter.parse(pgn, source: "pgn", myNames: ["me"]).games[0]
        try old.write { db in
            try db.execute(
                sql: """
                    INSERT INTO game (id, white, black, myColor, result, date, importedAt, site, link, opening, timeControl,
                        whiteElo, blackElo, source, fingerprint, status, lesson, impressions, analyzedAt, checklist,
                        plyCount, criticalCount, headers, tree, solitaire, notes)
                    VALUES (?, 'me', 'them', 'white', ?, NULL, ?, NULL, NULL, 'Ruy Lopez', '600', NULL, NULL, 'pgn', 'fp-v1', 'new', '', '', NULL, '',
                        ?, 0, ?, ?, ?, '')
                    """,
                arguments: [
                    game.id.uuidString, game.result, Date(), game.plyCount,
                    try JSONEncoder.store.encode(game.headers.fields), try JSONEncoder.store.encode(game.tree),
                    try JSONEncoder.store.encode([SolitaireAttempt]()),
                ])
        }
        try old.close()
        let store = GameStore(databaseURL: url)
        XCTAssertNil(store.loadError)
        XCTAssertEqual(store.count, 1, "the v1 row survived eleven migrations")
        let s = store.summaries[0]
        XCTAssertEqual(s.result, game.result)
        XCTAssertEqual(openingFamily(s.opening), "Ruy Lopez")
        let line: String? = try store.dbQueue.read { db in try String.fetchOne(db, sql: "SELECT openingLine FROM game")
        }
        XCTAssertEqual(line?.hasPrefix("e4 e5"), true, "v10 filled the line")
        let positions: Int = try store.dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM position") ?? 0
        }
        XCTAssertGreaterThan(positions, 4, "v11 filled the positions")
        XCTAssertNotNil(store.load(s.id), "the tree decodes")
        try? FileManager.default.removeItem(at: dir)
    }

    func testImportControllerReadsFilesAndReportsDuplicates() async throws {
        let store = makeStore()
        let importer = ImportController(store: store)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ma-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.pgn")
        let b = dir.appendingPathComponent("b.pgn")
        try pgn.write(to: a, atomically: true, encoding: .utf8)
        try pgn.replacingOccurrences(of: "4. Ba4 Nf6", with: "4. Bxc6 dxc6").write(
            to: b, atomically: true, encoding: .utf8)  // a different game
        importer.importFiles([a, b, a])
        var waited = 0
        while importer.busy, waited < 200 {
            try await Task.sleep(for: .milliseconds(25))
            waited += 1
        }
        XCTAssertFalse(importer.busy)
        XCTAssertEqual(store.count, 2, "two distinct games from three files")
        XCTAssertEqual(importer.message?.contains("2 games added"), true, importer.message ?? "")
        XCTAssertEqual(importer.message?.contains("1 already in the library"), true, importer.message ?? "")
        try? FileManager.default.removeItem(at: dir)
    }

    func testSampleGameImportsOnceAsWhite() async throws {
        let store = makeStore()
        let importer = ImportController(store: store)
        for _ in 0..<2 {
            importer.importSample()
            var waited = 0
            while importer.busy, waited < 200 {
                try await Task.sleep(for: .milliseconds(25))
                waited += 1
            }
        }
        XCTAssertEqual(store.count, 1, "the sample is one game and a second import is a duplicate")
        XCTAssertTrue(importer.pendingSideChoice.isEmpty, "the sample's side is known")
        let parsed = GameImporter.parse(SampleGame.pgn, source: "sample", myNames: [SampleGame.player])
        XCTAssertEqual(parsed.games.count, 1)
        XCTAssertEqual(parsed.unknownSide, 0)
        XCTAssertEqual(parsed.games.first?.myColor, .white)
        XCTAssertEqual(parsed.games.first?.tree.mainLineSAN.count, 33, "17 moves by White, 16 by Black")
        XCTAssertEqual(parsed.games.first?.tree.mainLineSAN.last, "Rd8#")
    }

    /// The App Store build (`APPSTORE`) leaves worldchess.com out; every other build has it.
    func testSitesFollowTheBuildFlag() {
        XCTAssertEqual(AppConfig.sites.contains(.worldchess), AppConfig.worldchessEnabled)
        XCTAssertEqual(AppConfig.sites.prefix(2), [.chesscom, .lichess])
        XCTAssertEqual(LibraryModel.sites.contains("worldchess.com"), AppConfig.worldchessEnabled)
        XCTAssertEqual(
            AppConfig.siteList("and"),
            AppConfig.worldchessEnabled ? "chess.com, lichess and worldchess.com" : "chess.com and lichess")
        let me = AppConfig.Identity(chesscom: "", lichess: "", worldchess: "7", displayNameSetting: "")
        XCTAssertEqual(me.hasAnySite, AppConfig.worldchessEnabled)
    }

    func testAcknowledgementsAreBundled() {
        let url = Bundle.main.url(forResource: "ACKNOWLEDGEMENTS", withExtension: "md")
        let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(
            text.contains("Colin M.L. Burnett") && text.contains("GRDB"), "the licence notices ship with the app")
        XCTAssertNotNil(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "the privacy manifest ships with the app")
    }
}
