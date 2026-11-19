import AppKit
import Foundation
import SwiftUI

/// Spaced re-analysis: re-guess the critical moments days later.
extension AnalysisModel {
    // MARK: - Spaced re-analysis

    /// Re-guess the game's critical moments blind, days after analyzing it.
    /// Re-guess the critical moments blind. The answer is the better move you found
    /// in your analysis when there is one; otherwise the move you played.
    struct ReviewSession: Equatable {
        var targets: [UUID]          // the moves to find, main-line order
        var index = 0
        var asked = 0
        var matched = 0              // chose the answer
        var repeated = 0             // chose the game move again where a better one was known
        var revealed = false         // the current target has been answered; → moves on
        var finished = false
    }

    /// The moves a review asks you to find: your critical moments on the main line,
    /// else the moves you marked ? / ?? on the main line.
    var reviewTargets: [UUID] {
        let main = tree.mainLine
        let mine = main.filter { id in tree[id].map { $0.isWhiteMove == (myColor == .white) } ?? false }
        let critical = mine.filter { tree[$0]?.critical == true }
        if !critical.isEmpty { return critical }
        let errors = mine.filter { tree[$0]?.verdict?.isError == true }
        if !errors.isEmpty { return errors }
        // Nothing flagged (a short win, say): your move after each transition.
        return transitions.compactMap { t in tree[t.id]?.children.first }.filter { mine.contains($0) }
    }

    var canReview: Bool { !reviewTargets.isEmpty && game.status == .done }
    var reviewRunning: Bool { review != nil && !(review?.finished ?? true) }
    var reviewDue: Bool { game.reviewDue.map { $0 <= Date() } ?? false }
    var reviewLabel: String { "Review \(min(game.reviewCount + 1, reviewIntervalsDays.count)) of \(reviewIntervalsDays.count)" }

    func startReview() {
        let targets = reviewTargets
        guard !targets.isEmpty else { return }
        enteringCandidates = false
        enteringImprovementFor = nil
        hideFuture = true
        review = ReviewSession(targets: targets)
        seekReviewTarget()
    }

    func seekReviewTarget() {
        guard let r = review, r.index < r.targets.count, let p = tree[r.targets[r.index]]?.parent else { return }
        current = p
        feedback = "Critical moment \(r.index + 1) of \(r.targets.count): what did you play here?"
    }

    func reviewPlay(_ move: UCIMove) {
        guard var r = review, !r.revealed, r.index < r.targets.count, let target = tree[r.targets[r.index]] else { return }
        let answerUCI = target.improvement ?? target.uci
        let matched = answerUCI == move.uci
        let repeatedMistake = target.improvement != nil && move.uci == target.uci
        r.asked += 1
        if matched { r.matched += 1 }
        if repeatedMistake { r.repeated += 1 }
        r.revealed = true
        review = r
        current = target.id
        let before = tree[target.parent!]!.position
        let guessed = before.san(for: move)
        let next = r.index + 1 < r.targets.count ? " Press → for the next one." : " That was the last one."
        if let imp = target.improvement, let impMove = UCIMove(uci: imp) {
            let better = before.san(for: impMove)
            if matched {
                feedback = "Yes: \(better), the improvement you found (you had played \(target.san))." + next
            } else if repeatedMistake {
                feedback = "You chose \(target.san) again; your analysis says \(better) was better." + next
            } else {
                feedback = "You chose \(guessed); you played \(target.san) and your analysis preferred \(better)." + next
            }
        } else {
            feedback = (matched ? "Found it: \(target.label(withNumber: true))." : "You chose \(guessed); you played \(target.label(withNumber: true)).") + next
        }
        if r.index + 1 >= r.targets.count { finishReview() }
    }

    /// → during a review: on to the next critical moment.
    func reviewNext() {
        guard var r = review, r.revealed, !r.finished else { return }
        r.index += 1
        r.revealed = false
        review = r
        seekReviewTarget()
    }

    func stopReview() {
        guard review != nil else { return }
        feedback = nil
        finishReview()
    }

    func finishReview() {
        guard var r = review, !r.finished else { return }
        r.finished = true
        review = r
        if r.asked > 0 {
            mutate("Review") { game.reviews.append(ReviewRecord(asked: r.asked, matched: r.matched)) }
            save()
        }
        let summary = r.asked == 0 ? nil : "Review done: \(r.matched) of \(r.asked) critical moments answered" + (r.repeated > 0 ? ", \(r.repeated) mistake\(r.repeated == 1 ? "" : "s") repeated." : ".")
        // Keep the last position's verdict in front of the summary.
        feedback = [feedback, summary].compactMap { $0 }.joined(separator: " ")
    }

    func dismissReview() { review = nil }

}
