import Foundation

// MARK: - Your own judgments (no engine anywhere in here)

/// Your assessment of a position, in Informator symbols.
enum Assessment: String, Codable, CaseIterable, Identifiable {
    case unsure, whiteWinning, whiteBetter, whiteSlightly, equal, unclear, blackSlightly, blackBetter, blackWinning

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .unsure: return "?"
        case .whiteWinning: return "+−"
        case .whiteBetter: return "±"
        case .whiteSlightly: return "⩲"
        case .equal: return "="
        case .unclear: return "∞"
        case .blackSlightly: return "⩱"
        case .blackBetter: return "∓"
        case .blackWinning: return "−+"
        }
    }

    var label: String {
        switch self {
        case .unsure: return "Not assessed"
        case .whiteWinning: return "White is winning"
        case .whiteBetter: return "White is better"
        case .whiteSlightly: return "White is slightly better"
        case .equal: return "Equal"
        case .unclear: return "Unclear"
        case .blackSlightly: return "Black is slightly better"
        case .blackBetter: return "Black is better"
        case .blackWinning: return "Black is winning"
        }
    }

    /// PGN NAG for the position assessment ($10 =, $13 ∞, $14 ⩲, $15 ⩱, $16 ±, $17 ∓, $18 +−, $19 −+).
    var nag: Int? {
        switch self {
        case .unsure: return nil
        case .equal: return 10
        case .unclear: return 13
        case .whiteSlightly: return 14
        case .blackSlightly: return 15
        case .whiteBetter: return 16
        case .blackBetter: return 17
        case .whiteWinning: return 18
        case .blackWinning: return 19
        }
    }
}

/// Your verdict on a move — the six classic move NAGs.
enum MoveVerdict: Int, Codable, CaseIterable, Identifiable {
    case good = 1, mistake = 2, brilliant = 3, blunder = 4, interesting = 5, dubious = 6

    var id: Int { rawValue }

    var symbol: String {
        switch self {
        case .good: return "!"
        case .mistake: return "?"
        case .brilliant: return "!!"
        case .blunder: return "??"
        case .interesting: return "!?"
        case .dubious: return "?!"
        }
    }

    var label: String {
        switch self {
        case .good: return "Good move"
        case .mistake: return "Mistake"
        case .brilliant: return "Brilliant"
        case .blunder: return "Blunder"
        case .interesting: return "Interesting"
        case .dubious: return "Dubious"
        }
    }

    /// Display order: praise first, then doubt, then errors.
    static let ordered: [MoveVerdict] = [.brilliant, .good, .interesting, .dubious, .mistake, .blunder]

    /// Needs a reason and, to count, a better move: ?!, ? and ??.
    var isError: Bool { self == .mistake || self == .blunder || self == .dubious }
    /// What the Journal counts as a mistake: ? and ??. Dubious moves get a reason but are not counted.
    var isMistake: Bool { self == .mistake || self == .blunder }
    static let mistakeRawValues: [Int] = [MoveVerdict.mistake.rawValue, MoveVerdict.blunder.rawValue]
    static var mistakeSQL: String { "(" + mistakeRawValues.map(String.init).joined(separator: ", ") + ")" }

    init?(symbol: String) {
        guard let v = MoveVerdict.allCases.first(where: { $0.symbol == symbol }) else { return nil }
        self = v
    }
}

/// Why a move went wrong — your own diagnosis, in the book's three dimensions
/// (material, time as tempo, quality of position), the thought process behind the move,
/// and what you did not know. The groups are the ones docs/METHOD.md names under
/// "Improvement and reasons"; keep the two in step. Counted across games in the Journal.
enum MistakeTag: String, Codable, CaseIterable, Identifiable {
    // Material
    case missedThreat, missedTactic, calculation
    // Time (tempo), then quality of position
    case wrongPlan, tempo, pieceActivity, pawnStructure, kingSafety
    // Thought process
    case impatience, overthoughtIntuitive, stoppedCalculating, autopilotOpening, timePressure, overconfidence
    // Knowledge
    case openingKnowledge, endgameTechnique

    var id: String { rawValue }

    enum Group: String, CaseIterable {
        case material = "Material", time = "Time", position = "Quality of position"
        case thinking = "Thought process", knowledge = "Knowledge"
    }

    var group: Group {
        switch self {
        case .missedThreat, .missedTactic, .calculation: return .material
        case .tempo: return .time
        case .wrongPlan, .pieceActivity, .pawnStructure, .kingSafety: return .position
        case .impatience, .overthoughtIntuitive, .stoppedCalculating, .autopilotOpening, .timePressure, .overconfidence: return .thinking
        case .openingKnowledge, .endgameTechnique: return .knowledge
        }
    }

    var label: String {
        switch self {
        case .missedThreat: return "Missed opponent's threat"
        case .missedTactic: return "Missed a tactic"
        case .calculation: return "Calculation error"
        case .wrongPlan: return "Wrong plan"
        case .tempo: return "Wasted tempo"
        case .pieceActivity: return "Piece activity"
        case .pawnStructure: return "Pawn structure"
        case .kingSafety: return "King safety"
        case .impatience: return "Impulsive / rushed"
        case .overthoughtIntuitive: return "Overthought an intuitive decision"
        case .stoppedCalculating: return "Stopped calculating too early"
        case .autopilotOpening: return "Autopilot in the opening"
        case .timePressure: return "Time pressure"
        case .overconfidence: return "Overconfidence"
        case .openingKnowledge: return "Opening knowledge"
        case .endgameTechnique: return "Endgame technique"
        }
    }

    static func tags(in group: Group) -> [MistakeTag] { allCases.filter { $0.group == group } }
}

/// What a later check elsewhere (an engine, a stronger player) said about an
/// improvement you found. The app never evaluates; this records your finding.
enum ImprovementCheck: String, Codable, CaseIterable, Identifiable {
    case confirmed, refuted
    var id: String { rawValue }
    var label: String { self == .confirmed ? "Confirmed" : "Refuted" }
}

/// Structured thinking about one position — the questions a coach would make
/// you answer yourself before touching a piece.
struct ThinkNote: Codable, Equatable {
    var candidates: String = ""     // which moves deserve a look, and why
    var threats: String = ""        // what the opponent wants to do next
    var plan: String = ""           // what I want to achieve here
    var assessment: Assessment = .unsure

    var isEmpty: Bool {
        candidates.isEmpty && threats.isEmpty && plan.isEmpty && assessment == .unsure
    }
}

// MARK: - Tree

/// One node of the game tree: the move that led here and the position after it.
/// The root node has no move and holds the starting position.
struct GameNode: Codable, Identifiable, Equatable {
    var id: UUID
    var parent: UUID?
    var children: [UUID] = []       // children[0] is the main continuation
    var san: String = ""
    var uci: String = ""
    var fen: String
    var ply: Int                    // 0 = root; 1 = after White's first move
    var comment: String = ""
    var nags: [Int] = []
    var clock: Double?              // seconds left for the mover after this move
    var think: ThinkNote?           // my thinking in the position after this move
    var tags: [MistakeTag] = []     // why this move went wrong (my judgment)
    var critical = false            // flagged as a critical moment
    /// Candidate moves (UCI) I listed in the position after this move, before looking on.
    var candidates: [String] = []
    /// For a move I judged a mistake: the better move (UCI, a sibling line) and why.
    var improvement: String?
    var improvementWhy: String = ""
    var improvementCheck: ImprovementCheck?
    /// "Come back to this" — the first pass moves on, the second pass starts here.
    var revisit = false
    var revisitAt: Date?

    init(id: UUID, parent: UUID?, children: [UUID] = [], san: String = "", uci: String = "", fen: String, ply: Int,
         comment: String = "", nags: [Int] = [], clock: Double? = nil, think: ThinkNote? = nil,
         tags: [MistakeTag] = [], critical: Bool = false, candidates: [String] = [],
         improvement: String? = nil, improvementWhy: String = "", improvementCheck: ImprovementCheck? = nil, revisit: Bool = false, revisitAt: Date? = nil) {
        self.id = id; self.parent = parent; self.children = children; self.san = san; self.uci = uci
        self.fen = fen; self.ply = ply; self.comment = comment; self.nags = nags; self.clock = clock
        self.think = think; self.tags = tags; self.critical = critical; self.candidates = candidates
        self.improvement = improvement; self.improvementWhy = improvementWhy; self.improvementCheck = improvementCheck
        self.revisit = revisit; self.revisitAt = revisitAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, parent, children, san, uci, fen, ply, comment, nags, clock, think, tags, critical, candidates, improvement, improvementWhy, improvementCheck, revisit, revisitAt
    }

    /// Missing keys take their defaults, so trees saved by older builds still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        parent = try c.decodeIfPresent(UUID.self, forKey: .parent)
        children = try c.decodeIfPresent([UUID].self, forKey: .children) ?? []
        san = try c.decodeIfPresent(String.self, forKey: .san) ?? ""
        uci = try c.decodeIfPresent(String.self, forKey: .uci) ?? ""
        fen = try c.decode(String.self, forKey: .fen)
        ply = try c.decode(Int.self, forKey: .ply)
        comment = try c.decodeIfPresent(String.self, forKey: .comment) ?? ""
        nags = try c.decodeIfPresent([Int].self, forKey: .nags) ?? []
        clock = try c.decodeIfPresent(Double.self, forKey: .clock)
        think = try c.decodeIfPresent(ThinkNote.self, forKey: .think)
        tags = try c.decodeIfPresent([MistakeTag].self, forKey: .tags) ?? []
        critical = try c.decodeIfPresent(Bool.self, forKey: .critical) ?? false
        candidates = try c.decodeIfPresent([String].self, forKey: .candidates) ?? []
        improvement = try c.decodeIfPresent(String.self, forKey: .improvement)
        improvementWhy = try c.decodeIfPresent(String.self, forKey: .improvementWhy) ?? ""
        improvementCheck = try c.decodeIfPresent(ImprovementCheck.self, forKey: .improvementCheck)
        revisit = try c.decodeIfPresent(Bool.self, forKey: .revisit) ?? false
        revisitAt = try c.decodeIfPresent(Date.self, forKey: .revisitAt)
    }

    var isRoot: Bool { parent == nil }
    var isWhiteMove: Bool { ply % 2 == 1 }
    var moveNumber: Int { (ply + 1) / 2 }

    var verdict: MoveVerdict? {
        get { nags.compactMap { MoveVerdict(rawValue: $0) }.first }
        set {
            nags.removeAll { MoveVerdict(rawValue: $0) != nil }
            if let v = newValue { nags.insert(v.rawValue, at: 0) }
        }
    }

    var position: Position { Position(fen: fen) ?? .start }

    var hasAnnotation: Bool {
        !comment.isEmpty || !(think?.isEmpty ?? true) || critical || !tags.isEmpty || !candidates.isEmpty || improvement != nil || revisit
    }

    /// Has an evaluation in the book's sense: an assessment symbol or words.
    var isEvaluated: Bool { (think?.assessment ?? .unsure) != .unsure || !comment.isEmpty }

    /// A judged mistake with its better move found.
    var isImproved: Bool { (verdict?.isError ?? false) && improvement != nil }

    /// Candidate moves as SAN, in the order listed.
    var candidateSANs: [String] {
        let pos = position
        return candidates.compactMap { UCIMove(uci: $0).map { pos.san(for: $0) } }
    }

    /// "12. Nf3" / "12… Nc6" / "Nf3" (when the number is not needed).
    func label(withNumber: Bool) -> String {
        guard !isRoot else { return "" }
        let suffix = verdict?.symbol ?? ""
        if withNumber {
            return isWhiteMove ? "\(moveNumber). \(san)\(suffix)" : "\(moveNumber)… \(san)\(suffix)"
        }
        return san + suffix
    }
}

/// A chess game as a tree of moves with variations, stored flat (id → node) so
/// edits are plain dictionary writes and it encodes as a simple array.
struct GameTree: Equatable {
    private(set) var rootID: UUID
    private(set) var nodes: [UUID: GameNode]

    init(start: Position = .start) {
        let root = GameNode(id: UUID(), parent: nil, fen: start.fen(fullmove: 1), ply: 0)
        rootID = root.id
        nodes = [root.id: root]
    }

    subscript(id: UUID) -> GameNode? { nodes[id] }

    var root: GameNode { nodes[rootID]! }
    var count: Int { nodes.count }

    // MARK: Walking

    /// Root → leaf along children[0].
    var mainLine: [UUID] {
        var out: [UUID] = []
        var cur = rootID
        while let next = nodes[cur]?.children.first {
            out.append(next)
            cur = next
        }
        return out
    }

    /// Root (excluded) → `id`, in play order.
    func path(to id: UUID) -> [UUID] {
        var out: [UUID] = []
        var cur: UUID? = id
        while let c = cur, let n = nodes[c], !n.isRoot {
            out.append(c)
            cur = n.parent
        }
        return out.reversed()
    }

    func isMainLine(_ id: UUID) -> Bool {
        var cur = id
        while let n = nodes[cur], let p = n.parent {
            guard nodes[p]?.children.first == cur else { return false }
            cur = p
        }
        return true
    }

    /// Deepest node reachable from `id` along children[0].
    func end(of id: UUID) -> UUID {
        var cur = id
        while let next = nodes[cur]?.children.first { cur = next }
        return cur
    }

    /// The main-line node with the same ply as `id` (where you were before you wandered off).
    func mainLineNode(nearest id: UUID) -> UUID {
        var cur = id
        while let n = nodes[cur], !isMainLine(cur), let p = n.parent { cur = p }
        return cur
    }

    /// Was the continuation actually played from `id` among the candidates listed
    /// there? Nil when nothing was listed or nothing follows.
    func candidateHit(_ id: UUID) -> Bool? {
        guard let n = nodes[id], !n.candidates.isEmpty, let next = n.children.first, let m = nodes[next] else { return nil }
        return n.candidates.contains(m.uci)
    }

    /// SAN of the improvement recorded on `id`, played from the position before it.
    func improvementSAN(_ id: UUID) -> String? {
        guard let n = nodes[id], let imp = n.improvement, let p = n.parent, let parent = nodes[p],
              let move = UCIMove(uci: imp) else { return nil }
        return parent.position.san(for: move)
    }

    func child(of id: UUID, uci: String) -> UUID? {
        nodes[id]?.children.first { nodes[$0]?.uci == uci }
    }

    /// Every node that is flagged critical or carries a verdict / think note, in play order of the main line first.
    var annotatedNodes: [GameNode] {
        nodes.values.filter { !$0.isRoot && ($0.hasAnnotation || $0.verdict != nil) }
            .sorted { ($0.ply, $0.san) < ($1.ply, $1.san) }
    }

    var revisitNodes: [GameNode] {
        nodes.values.filter { $0.revisit }.sorted { $0.ply < $1.ply }
    }

    /// Ends of variations that stop without an evaluation or a word — "chicken scratch".
    var unevaluatedLeaves: [GameNode] {
        let main = Set(mainLine)
        return nodes.values.filter { !$0.isRoot && $0.children.isEmpty && !main.contains($0.id) && !$0.isEvaluated }
            .sorted { $0.ply < $1.ply }
    }

    var criticalNodes: [GameNode] {
        nodes.values.filter { $0.critical }.sorted { $0.ply < $1.ply }
    }

    // MARK: Editing

    /// Adds `move` as a child of `parent` (or returns the existing child that plays it).
    @discardableResult
    mutating func addMove(_ move: UCIMove, after parent: UUID, clock: Double? = nil, mainLine: Bool = false) -> UUID? {
        guard let p = nodes[parent] else { return nil }
        if let existing = child(of: parent, uci: move.uci) {
            if mainLine { promoteToFirst(existing) }
            return existing
        }
        let before = p.position
        guard before.legalMoves().contains(move) else { return nil }
        return insert(move, after: parent, before: before, clock: clock, mainLine: mainLine)
    }

    /// Like `addMove` but from SAN text; nil when it is not a legal move here.
    /// (SAN parsing already proves legality, so no second check — this is the
    /// hot path when importing thousands of games.)
    @discardableResult
    mutating func addSAN(_ san: String, after parent: UUID, clock: Double? = nil, mainLine: Bool = false) -> UUID? {
        guard let p = nodes[parent] else { return nil }
        let before = p.position
        guard let move = before.move(fromSAN: san) else { return nil }
        if let existing = child(of: parent, uci: move.uci) {
            if mainLine { promoteToFirst(existing) }
            return existing
        }
        return insert(move, after: parent, before: before, clock: clock, mainLine: mainLine)
    }

    private mutating func insert(_ move: UCIMove, after parent: UUID, before: Position, clock: Double?, mainLine: Bool) -> UUID {
        let after = before.applying(move)
        let ply = (nodes[parent]?.ply ?? 0) + 1
        let node = GameNode(id: UUID(), parent: parent, san: before.san(for: move), uci: move.uci,
                            fen: after.fen(fullmove: ply / 2 + 1), ply: ply, clock: clock)
        nodes[node.id] = node
        if mainLine { nodes[parent]!.children.insert(node.id, at: 0) } else { nodes[parent]!.children.append(node.id) }
        return node.id
    }

    mutating func update(_ id: UUID, _ change: (inout GameNode) -> Void) {
        guard var n = nodes[id] else { return }
        change(&n)
        nodes[id] = n
    }

    /// Removes `id` and everything after it. The root cannot be deleted.
    mutating func delete(_ id: UUID) {
        guard let n = nodes[id], let p = n.parent else { return }
        nodes[p]?.children.removeAll { $0 == id }
        var stack = [id]
        while let cur = stack.popLast() {
            if let kids = nodes[cur]?.children { stack.append(contentsOf: kids) }
            nodes.removeValue(forKey: cur)
        }
    }

    /// Moves `id` one place up among its siblings.
    mutating func promote(_ id: UUID) {
        guard let n = nodes[id], let p = n.parent, var kids = nodes[p]?.children,
              let i = kids.firstIndex(of: id), i > 0 else { return }
        kids.swapAt(i, i - 1)
        nodes[p]?.children = kids
    }

    /// Makes `id` the first choice at its branch point.
    mutating func promoteToFirst(_ id: UUID) {
        guard let n = nodes[id], let p = n.parent, var kids = nodes[p]?.children,
              let i = kids.firstIndex(of: id), i > 0 else { return }
        kids.remove(at: i)
        kids.insert(id, at: 0)
        nodes[p]?.children = kids
    }

    /// Makes the whole line through `id` the main line.
    mutating func makeMainLine(_ id: UUID) {
        var cur = id
        while let n = nodes[cur], let p = n.parent {
            promoteToFirst(cur)
            cur = p
        }
    }

    /// SAN moves of the main line — the game as played.
    var mainLineSAN: [String] { mainLine.compactMap { nodes[$0]?.san } }
}

extension GameTree: Codable {
    private enum Keys: String, CodingKey { case root, nodes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        rootID = try c.decode(UUID.self, forKey: .root)
        let list = try c.decode([GameNode].self, forKey: .nodes)
        nodes = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        guard nodes[rootID] != nil else {
            throw DecodingError.dataCorruptedError(forKey: .root, in: c, debugDescription: "root node missing")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(rootID, forKey: .root)
        // Deterministic order: by ply, then by id, so saved files diff cleanly.
        try c.encode(nodes.values.sorted { ($0.ply, $0.id.uuidString) < ($1.ply, $1.id.uuidString) }, forKey: .nodes)
    }
}
