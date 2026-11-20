import AppKit
import Foundation
import SwiftUI

/// The loop: steps, decisions, autoplay, questions and the timer.
extension AnalysisModel {
    // MARK: - The loop: decisions, autoplay, steps

    /// Forward to the next position where it is your move (reveals in passing).
    func nextDecision() {
        var steps = 0
        repeat { guard canForward else { break }; forward(); steps += 1 } while !isMyTurn && steps < 2
    }

    func previousDecision() {
        var steps = 0
        repeat { guard canBack else { break }; back(); steps += 1 } while !isMyTurn && steps < 2
    }

    func toggleAutoplay() {
        if autoplay { stopAutoplay() } else { startAutoplay() }
    }

    /// One move a second; tests shorten it.
    nonisolated(unsafe) static var autoplayInterval: Duration = .seconds(1)

    func startAutoplay() {
        guard canForward else { return }
        autoplay = true
        autoplayTask?.cancel()
        autoplayTask = Task { [weak self] in
            while let self, self.autoplay, !Task.isCancelled {
                try? await Task.sleep(for: Self.autoplayInterval)
                guard self.autoplay, !Task.isCancelled else { return }
                if self.canForward { self.forward() } else { self.replayFinished() }
            }
        }
    }

    /// The replay reached the end: tick the step, go back to the start, open the game notes.
    private func replayFinished() {
        stopAutoplay()
        if currentStep == .play { toggle(.play) }
        toStart()
        panel = .think
        focusNote()
        feedback = "Replay done. Write a line in the game notes, then “Think and judge”."
    }

    func stopAutoplay() {
        autoplay = false
        autoplayTask?.cancel()
        autoplayTask = nil
    }

    /// How far through the game the current main-line position is, 0…1 (nothing revealed).
    var progress: Double {
        let main = tree.mainLine
        guard !main.isEmpty else { return 0 }
        let anchor = tree.mainLineNode(nearest: current)
        guard let i = main.firstIndex(of: anchor) else { return 0 }
        return Double(i + 1) / Double(main.count)
    }

    var mainLineMoveCount: Int { (tree.mainLine.count + 1) / 2 }

    /// Your decisions on the main line, and which one the current position is at.
    var decisionCount: Int {
        tree.mainLine.filter { tree[$0].map { $0.isWhiteMove == (myColor == .white) } ?? false }.count
    }

    var decisionIndex: Int {
        let anchor = tree.mainLineNode(nearest: current)
        let ply = tree[anchor]?.ply ?? 0
        // Decisions whose move was made at or before this ply, plus the one pending if it is my turn.
        let made = tree.mainLine.filter { id in
            guard let n = tree[id] else { return false }
            return n.ply <= ply && n.isWhiteMove == (myColor == .white)
        }.count
        return min(decisionCount, made + (isMyTurn && canForward ? 1 : 0))
    }
    var currentMoveNumber: Int { (tree[tree.mainLineNode(nearest: current)]?.ply ?? 0 + 1) / 2 }

    /// The first unticked step — where you are in the protocol.
    var currentStep: ChecklistStep? { ChecklistStep.allCases.first { !isDone($0) } }

    /// Sets the board and panel up for a step.
    func startStep(_ step: ChecklistStep) {
        stopAutoplay()
        switch step {
        case .play:
            panel = .think
            hideFuture = true
            toStart()
            startAutoplay()
        case .think:
            panel = .think
            hideFuture = true
            if atRoot { nextDecision() }
        case .lesson:
            panel = .game
            lessonFocusToken += 1
        }
    }

    /// Tick the current step and move on to the next.
    func completeCurrentStep() {
        guard let step = currentStep else { return }
        toggle(step)
        if let next = currentStep { startStep(next) }
    }

    /// Tint for the board frame while a click means something other than a move.
    var boardModeColor: Color? {
        if enteringImprovementFor != nil { return Theme.critical }
        if enteringCandidates { return Theme.accent }
        if reviewRunning { return Theme.praise }
        return nil
    }

    // MARK: - Questions and the timer

    var questions: [AnalysisQuestion] { game.questions }

    func addQuestion(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutate("Add Question") {
            game.questions.append(AnalysisQuestion(text: t))
            if game.status == .new { game.status = .inProgress }
        }
        save()
    }

    func setQuestion(_ id: UUID, text: String? = nil, answer: String? = nil) {
        guard let i = game.questions.firstIndex(where: { $0.id == id }) else { return }
        if let text { game.questions[i].text = text }
        if let answer { game.questions[i].answer = answer }
        save()
    }

    func removeQuestion(_ id: UUID) {
        mutate("Remove Question") { game.questions.removeAll { $0.id == id } }
        save()
    }

    var timerRunning: Bool { timerStartedAt != nil }

    /// Seconds spent so far, including the running stretch.
    var analysisSeconds: Int {
        game.analysisSeconds + Int(timerStartedAt.map { Date().timeIntervalSince($0) } ?? 0)
    }

    /// The book's budget for a rapid game at this level (changeable in Settings → Analysis).
    static var budgetMinutes: Int { AppConfig.budgetMinutes }

    func toggleTimer() {
        if let start = timerStartedAt {
            game.analysisSeconds += Int(Date().timeIntervalSince(start))
            timerStartedAt = nil
            timerPausedByUser = true
            if game.status == .new { game.status = .inProgress }
            save()
        } else {
            timerPausedByUser = false
            timerStartedAt = Date()
        }
    }

    /// Call when the game closes so a running stretch is not lost.
    func stopTimer() { if timerRunning { toggleTimer() } }

    /// Minutes without an edit or a board move after which the timer pauses itself.
    static let idleMinutes = 10

    /// Pauses the timer after `idleMinutes` without activity, counting only up to the
    /// last activity; the next edit restarts it. Returns true when it paused.
    @discardableResult
    func pauseIfIdle(now: Date = Date()) -> Bool {
        guard let start = timerStartedAt, now.timeIntervalSince(lastActivity) >= Double(Self.idleMinutes * 60) else { return false }
        game.analysisSeconds += max(0, Int(lastActivity.timeIntervalSince(start)))
        timerStartedAt = nil
        timerPausedByUser = false
        feedback = "Timer paused after \(Self.idleMinutes) minutes without an edit; it resumes with your next one."
        store.update(game)
        return true
    }

    /// Every step ticked, or the status set by hand.
    var allStepsDone: Bool { game.checklist.count == ChecklistStep.allCases.count }

    func markAnalyzed() {
        stopTimer()
        status = .done
    }

}
