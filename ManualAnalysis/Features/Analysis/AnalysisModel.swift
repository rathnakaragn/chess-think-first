import AppKit
import Foundation
import Observation
import SwiftUI

/// Everything the analysis screen does to one game: walking the tree, playing
/// moves into variations, writing your thinking down, and the guess-the-move
/// review. Every change goes straight back to the store (which debounces disk writes).
@MainActor @Observable
final class AnalysisModel {
    let store: GameStore
    var game: StoredGame
    var current: UUID
    var flipped = false
    var hideFuture: Bool
    /// Transient message under the board (review feedback, mode hints).
    var feedback: String?
    /// While on, moves played on the board are listed as candidates for the
    /// current position instead of being played.
    var enteringCandidates = false
    /// The window's undo manager (set by the view). Every discrete edit registers
    /// an undo; text typing is left to the text fields' own undo.
    @ObservationIgnored weak var undoManager: UndoManager?
    var review: ReviewSession?
    /// While set, a move played on the board becomes the improvement for that mistake.
    var enteringImprovementFor: UUID?
    /// The analysis timer: when it started, if running.
    var timerStartedAt: Date?
    /// Bumped to put the cursor in the lesson field.
    var lessonFocusToken = 0
    /// Counts every change to the game, so derived views of the tree can be cached.
    var treeVersion = 0
    @ObservationIgnored var insightCache = InsightCache()

    init(game: StoredGame, store: GameStore, hideFuture: Bool) {
        self.store = store
        self.game = game
        self.current = game.tree.root.id
        self.hideFuture = hideFuture
        mergeLegacyThinkText()
        ready = true
    }

    /// Earlier builds kept candidates / threats / plan as three fields. They now live
    /// in the position note, under headings. One-way, once per game.
    func mergeLegacyThinkText() {
        var changed = false
        for n in game.tree.nodes.values {
            guard let t = n.think, !(t.candidates.isEmpty && t.threats.isEmpty && t.plan.isEmpty) else { continue }
            var parts: [String] = []
            if !t.candidates.isEmpty { parts.append("## Candidates\n\(t.candidates)") }
            if !t.threats.isEmpty { parts.append("## Threats\n\(t.threats)") }
            if !t.plan.isEmpty { parts.append("## Plan\n\(t.plan)") }
            game.tree.update(n.id) { node in
                node.comment = ([node.comment] + parts).filter { !$0.isEmpty }.joined(separator: "\n\n")
                node.think = ThinkNote(assessment: t.assessment)
                if node.think?.isEmpty == true { node.think = nil }
            }
            changed = true
        }
        if !game.afterCheck.isEmpty, !game.impressions.contains(game.afterCheck) {
            game.impressions = ([game.impressions, "## After the check\n\(game.afterCheck)"]).filter { !$0.isEmpty }.joined(separator: "\n\n")
            game.afterCheck = ""
            changed = true
        }
        if changed { save() }
    }

    /// The large editor beside the board, instead of the move list and notes (⌘⇧N).
    var largeNote = false
    /// Which panel the right column shows.
    enum Panel: String, CaseIterable, Identifiable {
        case think = "Think", notes = "Notes", game = "Game"
        var id: String { rawValue }
    }
    var panel: Panel = .think
    /// Replay at one move a second (space).
    var autoplay = false
    @ObservationIgnored var autoplayTask: Task<Void, Never>?
    /// Set once init is over, so the first real edit (not the migration) starts the timer.
    @ObservationIgnored var ready = false
    /// You paused the timer: edits do not restart it until you press play again.
    @ObservationIgnored var timerPausedByUser = false
    /// The last edit or board move, for the idle pause.
    @ObservationIgnored var lastActivity = Date()
    @ObservationIgnored var sightingCache: [String: GameStore.Sighting] = [:]
    @ObservationIgnored var transitionsCache: (key: Int, value: [(id: UUID, kind: Transition)]?) = (0, nil)
    /// Bumped to move keyboard focus into the current note (Return on the board).
    var noteFocusToken = 0
    func focusNote() { noteFocusToken += 1 }

    /// "Note on 6. Nxf7?" / "Note on the game".
    var noteTitle: String { atRoot ? "Note on the game" : "Note on \(node.label(withNumber: true))" }

    /// The game's notes as one Markdown document, readable anywhere.
    func exportMarkdown() -> String {
        var md = "# \(game.white) – \(game.black)\n\n"
        var facts = ["\(game.outcome.label) (\(game.result))", game.siteLabel]
        if let o = game.opening { facts.append(o) }
        if let tc = formatTimeControl(game.headers.timeControl) { facts.append(tc) }
        if let d = game.date { facts.append(d.formatted(date: .long, time: .omitted)) }
        if let link = game.link { facts.append(link) }
        md += facts.joined(separator: " · ") + "\n\n"
        if !game.lesson.isEmpty { md += "## Lesson\n\(game.lesson)\n\n" }
        if !game.questions.isEmpty {
            md += "## Questions\n"
            for q in game.questions { md += "- **\(q.text)**" + (q.answer.isEmpty ? " — open\n" : "\n  \(q.answer.replacingOccurrences(of: "\n", with: "\n  "))\n") }
            md += "\n"
        }
        if !game.impressions.isEmpty { md += "## Game notes\n\(game.impressions)\n\n" }
        if !tree.root.comment.isEmpty { md += "## Before the game\n\(tree.root.comment)\n\n" }
        let main = Set(tree.mainLine)
        let noted = tree.nodes.values.filter { !$0.isRoot && ($0.hasAnnotation || $0.verdict != nil) }
        let ordered = noted.filter { main.contains($0.id) }.sorted { $0.ply < $1.ply }
            + noted.filter { !main.contains($0.id) }.sorted { $0.ply < $1.ply }
        if !ordered.isEmpty { md += "## Positions\n\n" }
        for n in ordered {
            md += "### \(n.label(withNumber: true))" + (main.contains(n.id) ? "" : " (variation)") + "\n"
            var line: [String] = []
            if let v = n.verdict { line.append(v.label) }
            if n.critical { line.append("critical") }
            if let t = n.think, t.assessment != .unsure { line.append("assessment \(t.assessment.symbol)") }
            if !n.candidates.isEmpty { line.append("candidates: " + n.candidateSANs.joined(separator: ", ")) }
            if let imp = tree.improvementSAN(n.id) { line.append("better was \(imp)" + (n.improvementWhy.isEmpty ? "" : " — \(n.improvementWhy)") + (n.improvementCheck.map { " (\($0.label.lowercased()) later)" } ?? "")) }
            if !n.tags.isEmpty { line.append("why: " + n.tags.map(\.label).joined(separator: ", ")) }
            if !line.isEmpty { md += "_" + line.joined(separator: " · ") + "_\n\n" }
            if !n.comment.isEmpty { md += n.comment + "\n\n" }
        }
        return md
    }


    func save() {
        // Any real edit means analysis is happening: the timer runs without being asked.
        lastActivity = Date()
        if ready, !timerRunning, !timerPausedByUser, game.status != .done { timerStartedAt = Date() }
        treeVersion += 1
        store.update(game)
    }

    /// Runs `change` as one undoable step named `name`: the whole game record and
    /// the board position are snapshotted, so undo restores exactly what you saw.
    func mutate(_ name: String, _ change: () -> Void) {
        let before = (game, current)
        change()
        guard before.0 != game else { return }
        registerUndo(name, restoring: before)
    }

    func registerUndo(_ name: String, restoring snapshot: (StoredGame, UUID)) {
        guard let um = undoManager else { return }
        // One group per action, whether or not a run loop is closing groups for us.
        let openGroup = um.groupingLevel == 0
        if openGroup { um.beginUndoGrouping() }
        defer { if openGroup { um.endUndoGrouping() } }
        um.registerUndo(withTarget: self) { target in
            let now = (target.game, target.current)
            target.game = snapshot.0
            target.current = target.tree[snapshot.1] == nil ? target.tree.root.id : snapshot.1
            target.feedback = nil
            target.save()
            target.registerUndo(name, restoring: now)
        }
        um.setActionName(name)
    }

    /// The store changed this game elsewhere (sidebar status / side menu): take it.
    func refresh(from updated: StoredGame) {
        game = updated
        sightingCache = [:]
        treeVersion += 1
        if tree[current] == nil { current = tree.root.id }
    }

    // MARK: - Position

    var tree: GameTree { game.tree }
    var node: GameNode { tree[current] ?? tree.root }
    var position: Position { node.position }
    var myColor: PieceColor { game.myColor }
    var orientation: PieceColor { flipped ? myColor.other : myColor }
    var inVariation: Bool { !tree.isMainLine(current) }
    var atRoot: Bool { node.isRoot }
    var isMyTurn: Bool { position.sideToMove == myColor }
    var currentIsMyMove: Bool { !atRoot && (node.isWhiteMove == (myColor == .white)) }
    var canForward: Bool { !node.children.isEmpty }
    var canBack: Bool { !atRoot }

    var lastMove: UCIMove? { atRoot ? nil : UCIMove(uci: node.uci) }

    var tints: [Square: SquareTint] {
        var t: [Square: SquareTint] = [:]
        if let m = lastMove { t[m.from] = .lastMove; t[m.to] = .lastMove }
        return t
    }

    /// Root → current, as a set, for the move list highlight.
    var pathIDs: [UUID] { tree.path(to: current) }

    var gameOver: String? {
        let p = position
        if p.isCheckmate { return "Checkmate" }
        if p.isStalemate { return "Stalemate" }
        return nil
    }

    /// "+2" style material difference from your side.
    var materialLine: String {
        let p = position
        let mine = p.material(for: myColor), theirs = p.material(for: myColor.other)
        let diff = mine - theirs
        let sign = diff > 0 ? "+" : ""
        return "Material \(sign)\(diff)  ·  You \(p.pieceLetters(for: myColor))  ·  Opp \(p.pieceLetters(for: myColor.other))"
    }

    // MARK: - Clock story

    /// Base seconds and increment from the TimeControl tag ("600", "900+10").
    var timeControlParts: (base: Double, inc: Double)? {
        guard let tc = game.headers.timeControl, !tc.contains("/") else { return nil }
        let parts = tc.split(separator: "+")
        guard let base = Double(parts.first ?? "") else { return nil }
        return (base, parts.count > 1 ? Double(parts[1]) ?? 0 : 0)
    }

    /// Seconds the mover spent on this move, from the `[%clk]` tags; nil without clocks.
    func spent(on id: UUID) -> Double? {
        guard let n = tree[id], !n.isRoot, let clock = n.clock, let tc = timeControlParts else { return nil }
        var prev: Double?
        var cur = n.parent
        while let c = cur, let m = tree[c], !m.isRoot {
            if m.isWhiteMove == n.isWhiteMove { prev = m.clock; break }
            cur = m.parent
        }
        return max(0, (prev ?? tc.base) + tc.inc - clock)
    }

    var currentSpent: Double? { spent(on: current) }

    /// Played in under three seconds past the opening: no thinking happened.
    func isFast(_ id: UUID) -> Bool {
        guard let n = tree[id], n.ply > 16, let t = spent(on: id) else { return false }
        return t < 3
    }

    /// Played with under a minute on the clock.
    func isUnderPressure(_ id: UUID) -> Bool {
        guard let c = tree[id]?.clock else { return false }
        return c < 60
    }

    /// "took 12 s · 4:10 left", for the caption.
    var clockStory: String? {
        guard !atRoot, let clock = node.clock else { return nil }
        var parts: [String] = []
        if let t = spent(on: current) { parts.append(t < 1 ? "took under a second" : "took \(formatSeconds(t))") }
        parts.append("\(formatClock(clock)) left")
        if isUnderPressure(current) { parts.append("time pressure") }
        else if isFast(current) { parts.append("fast") }
        return parts.joined(separator: " · ")
    }

    func clock(for side: PieceColor) -> Double? {
        // Walk back to the last move by `side` on the current path.
        var cur: UUID? = current
        while let c = cur, let n = tree[c], !n.isRoot {
            if (n.isWhiteMove ? PieceColor.white : .black) == side { return n.clock }
            cur = n.parent
        }
        return nil
    }

    // MARK: - Navigation

    func go(to id: UUID) {
        guard tree[id] != nil else { return }
        stopAutoplay()
        lastActivity = Date()
        current = id
        feedback = nil
        enteringCandidates = false
        if enteringImprovementFor != nil, tree[id]?.parent != tree[enteringImprovementFor!]?.parent, id != enteringImprovementFor {
            enteringImprovementFor = nil
        }
    }

    func forward() {
        if reviewRunning, review?.revealed == true { reviewNext(); return }
        if let next = node.children.first { current = next; if !autoplay { lastActivity = Date() } }
    }

    func back() {
        if let p = node.parent { current = p; lastActivity = Date() }
    }

    func toStart() { current = tree.root.id }

    func toEnd() { current = tree.end(of: current) }

    /// Back to the main line at the point you left it.
    func exitVariation() { current = tree.mainLineNode(nearest: current) }

    /// Cycles through the alternatives at this branch point.
    func nextVariation() {
        guard let p = node.parent, let kids = tree[p]?.children, kids.count > 1,
              let i = kids.firstIndex(of: current) else { return }
        current = kids[(i + 1) % kids.count]
    }

    var criticalIDs: [UUID] {
        // Main-line order first, then variations by ply.
        let main = tree.mainLine.filter { tree[$0]?.critical == true }
        let rest = tree.criticalNodes.map(\.id).filter { !main.contains($0) }
        return main + rest
    }

    var hasNextCritical: Bool { nextCriticalID != nil }
    var hasPreviousCritical: Bool { previousCriticalID != nil }

    var nextCriticalID: UUID? {
        let ply = node.ply
        return criticalIDs.first { (tree[$0]?.ply ?? 0) > ply }
    }

    var previousCriticalID: UUID? {
        let ply = node.ply
        return criticalIDs.last { (tree[$0]?.ply ?? 0) < ply }
    }

    func nextCritical() { if let id = nextCriticalID { go(to: id) } }
    func previousCritical() { if let id = previousCriticalID { go(to: id) } }

    // MARK: - Playing moves

    /// A move made on the board: into the drill when one is running, otherwise
    /// into the tree (reusing an existing continuation, else a new variation).
    func play(_ move: UCIMove) {
        if let mistake = enteringImprovementFor {
            setImprovement(move, for: mistake)
            return
        }
        if enteringCandidates {
            addCandidate(move)
            return
        }
        if review != nil, !(review?.finished ?? true) {
            reviewPlay(move)
            return
        }
        mutate("Play \(position.san(for: move))") {
            guard let id = game.tree.addMove(move, after: current) else { return }
            current = id
            if game.status == .new { game.status = .inProgress }
        }
        save()
    }

    // MARK: - Annotating the current node

    var comment: String {
        get { node.comment }
        set { edit { $0.comment = newValue } }
    }

    var verdict: MoveVerdict? {
        get { node.verdict }
        set {
            guard !atRoot else { return }
            mutate("Verdict") { edit { $0.verdict = newValue; if !($0.verdict?.isError ?? false) { $0.tags = [] } } }
        }
    }

    var think: ThinkNote {
        get { node.think ?? ThinkNote() }
        set { edit { $0.think = newValue.isEmpty ? nil : newValue } }
    }

    var tags: [MistakeTag] { node.tags }

    func toggleTag(_ tag: MistakeTag) {
        mutate("Tag") {
            edit { n in
                if let i = n.tags.firstIndex(of: tag) { n.tags.remove(at: i) } else { n.tags.append(tag) }
            }
        }
    }

    var critical: Bool { node.critical }

    func toggleCritical() {
        guard !atRoot else { return }
        mutate(critical ? "Unmark Critical" : "Mark Critical") { edit { $0.critical.toggle() } }
    }

    func edit(_ change: (inout GameNode) -> Void) {
        game.tree.update(current, change)
        if game.status == .new { game.status = .inProgress }
        save()
    }

    // MARK: - Editing the tree

    var canDeleteLine: Bool { !atRoot }
    var canPromote: Bool {
        guard let p = node.parent, let kids = tree[p]?.children else { return false }
        return kids.first != current
    }

    /// Removes this move and everything after it.
    func deleteCurrentLine() {
        guard let p = node.parent else { return }
        mutate("Delete Line") {
            game.tree.delete(current)
            current = p
        }
        save()
    }

    func promoteCurrentLine() {
        mutate("Promote Line") { game.tree.promote(current) }
        save()
    }

    func makeCurrentMainLine() {
        mutate("Make Main Line") { game.tree.makeMainLine(current) }
        save()
    }

    // MARK: - Game-level notes

    var lesson: String {
        get { game.lesson }
        set { game.lesson = newValue; save() }
    }

    var impressions: String {
        get { game.impressions }
        set { game.impressions = newValue; save() }
    }

    var status: AnalysisStatus {
        get { game.status }
        set {
            mutate("Status") {
                game.status = newValue
                game.analyzedAt = newValue == .done ? (game.analyzedAt ?? Date()) : nil
            }
            save()
        }
    }

    func isDone(_ step: ChecklistStep) -> Bool { game.checklist.contains(step) }

    func toggle(_ step: ChecklistStep) {
        mutate("Protocol Step") {
            if game.checklist.contains(step) { game.checklist.remove(step) } else { game.checklist.insert(step) }
            if game.status == .new { game.status = .inProgress }
        }
        save()
    }

    var checklistProgress: Double { Double(game.checklist.count) / Double(ChecklistStep.allCases.count) }

    func setMyColor(_ color: PieceColor) {
        guard game.myColor != color else { return }
        mutate("Side") { game.myColor = color }
        save()
    }

    // MARK: - Titles

    var title: String {
        var s = "vs \(game.opponent)"
        if let elo = game.opponentElo { s += " (\(elo))" }
        return s
    }

    var subtitle: String {
        var parts = ["\(game.white) – \(game.black)", game.outcome.label, game.siteLabel]
        if let o = game.opening { parts.append(o) }
        if let tc = formatTimeControl(game.headers.timeControl) { parts.append(tc) }
        if let d = game.date { parts.append(d.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    func name(for side: PieceColor) -> String { side == .white ? game.white : game.black }
    func elo(for side: PieceColor) -> Int? { side == .white ? game.headers.whiteElo : game.headers.blackElo }

    // MARK: - Export

    func exportPGN(includeThinking: Bool = true) -> String {
        PGN.write(headers: game.headers, tree: game.tree, includeThinking: includeThinking)
    }

    func copyPGN() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportPGN(), forType: .string)
    }

    func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(exportMarkdown(), forType: .string)
    }

    func copyFEN() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.fen, forType: .string)
    }

}

/// 12.4 → "12 s", 95 → "1:35".
func formatSeconds(_ t: Double) -> String {
    if t < 60 { return "\(Int(t.rounded())) s" }
    return formatClock(t)
}

extension AnalysisModel {
    /// The Markdown skeletons the Template button inserts (yours from Settings, else the built-ins).
    static var positionTemplate: String { AppConfig.positionTemplate }
    static var gameTemplate: String { AppConfig.gameTemplate }
}
