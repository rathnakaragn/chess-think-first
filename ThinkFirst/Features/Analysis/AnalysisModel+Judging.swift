import Foundation

/// Candidate moves and improvements: what you listed, the better move for a mistake.
extension AnalysisModel {
    // MARK: - Candidate moves

    struct Candidate: Identifiable, Equatable {
        let uci: String
        let san: String
        var id: String { uci }
    }

    /// Candidates listed for the current position, in the order you gave them.
    var candidates: [Candidate] {
        let pos = position
        return node.candidates.compactMap { uci in UCIMove(uci: uci).map { Candidate(uci: uci, san: pos.san(for: $0)) } }
    }

    func addCandidate(_ move: UCIMove) {
        guard position.legalMoves().contains(move), !node.candidates.contains(move.uci) else { return }
        mutate("Add Candidate") { edit { $0.candidates.append(move.uci) } }
        feedback = nil
    }

    func removeCandidate(_ uci: String) {
        mutate("Remove Candidate") { edit { $0.candidates.removeAll { $0 == uci } } }
    }

    /// Looks at a candidate: creates (or reuses) the variation and goes there.
    func exploreCandidate(_ uci: String) {
        guard let move = UCIMove(uci: uci) else { return }
        enteringCandidates = false
        mutate("Explore Candidate") {
            if let id = game.tree.addMove(move, after: current) { current = id }
        }
        save()
    }

    /// For the position you are looking at: was the move that followed in the game
    /// among the candidates you listed before it? Nil when nothing was listed.
    var candidateHitHere: Bool? { tree.candidateHit(current) }

    /// For the move just played: was it among the candidates listed in the
    /// position before it? (What the Think panel shows after you reveal a move.)
    var currentMoveWasCandidate: Bool? {
        guard let p = node.parent, let parent = tree[p], !parent.candidates.isEmpty else { return nil }
        return parent.candidates.contains(node.uci)
    }

    /// The candidates listed before the current move, as SAN.
    var candidatesBeforeCurrent: [String] {
        guard let p = node.parent, let parent = tree[p] else { return [] }
        return parent.candidateSANs
    }

    // MARK: - Improvements (a mistake needs a better move)

    struct Improvement: Identifiable, Equatable {
        let uci: String
        let san: String
        var id: String { uci }
    }

    /// Moves already looked at as alternatives to the current move (its sibling lines).
    var alternativeLines: [Improvement] {
        guard let p = node.parent, let parent = tree[p] else { return [] }
        let pos = parent.position
        return parent.children.filter { $0 != current }.compactMap { id in
            guard let n = tree[id], let m = UCIMove(uci: n.uci) else { return nil }
            return Improvement(uci: n.uci, san: pos.san(for: m))
        }
    }

    var improvement: Improvement? {
        guard let imp = node.improvement, let p = node.parent, let parent = tree[p], let m = UCIMove(uci: imp) else { return nil }
        return Improvement(uci: imp, san: parent.position.san(for: m))
    }

    var improvementWhy: String {
        get { node.improvementWhy }
        set { edit { $0.improvementWhy = newValue } }
    }

    var improvementCheck: ImprovementCheck? {
        get { node.improvementCheck }
        set { mutate("Improvement Check") { edit { $0.improvementCheck = newValue } } }
    }

    var afterCheck: String {
        get { game.afterCheck }
        set { game.afterCheck = newValue; save() }
    }

    /// Red lights that apply here: general ones and this opening's.
    var redLights: [RedLight] { store.redLights(for: game.opening) }

    /// Turn this game's lesson into a red light (general, or for this opening family).
    func makeRedLight(forOpening: Bool) {
        guard !game.lesson.isEmpty else { return }
        store.addRedLight(game.lesson, opening: forOpening ? openingFamily(game.opening) : nil, from: game.id)
    }

    var openingFamilyName: String { openingFamily(game.opening) }

    var enteringImprovement: Bool { enteringImprovementFor == current }

    /// Start taking the better move from the board: the board shows the position
    /// before the mistake; the move you play becomes a sibling line and the improvement.
    func beginImprovementFromBoard() {
        guard let p = node.parent else { return }
        enteringCandidates = false
        enteringImprovementFor = current
        current = p
        feedback = "Play the move that was better than \(tree[enteringImprovementFor!]?.san ?? "")."
    }

    func cancelImprovementEntry() {
        if let m = enteringImprovementFor { current = m }
        enteringImprovementFor = nil
        feedback = nil
    }

    func setImprovement(_ move: UCIMove, for mistake: UUID) {
        guard let m = tree[mistake], let p = m.parent, tree[p]?.position.legalMoves().contains(move) == true else { return }
        guard move.uci != m.uci else { feedback = "That is the move you played. Pick a different one."; return }
        mutate("Improvement") {
            game.tree.addMove(move, after: p)
            game.tree.update(mistake) { $0.improvement = move.uci }
        }
        enteringImprovementFor = nil
        current = mistake
        feedback = nil
        save()
    }

    /// Pick one of the sibling lines as the improvement.
    func chooseImprovement(_ uci: String?) {
        mutate("Improvement") { edit { $0.improvement = uci } }
    }

    func exploreImprovement() {
        guard let imp = node.improvement, let p = node.parent, let id = tree.child(of: p, uci: imp) else { return }
        go(to: id)
    }

}
