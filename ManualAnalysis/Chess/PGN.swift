import Foundation

/// The PGN tag pairs ("[White "foo"]" …) above the movetext.
struct PGNHeaders: Codable, Equatable {
    var fields: [String: String]

    subscript(_ key: String) -> String? { fields[key] }

    var white: String? { fields["White"] }
    var black: String? { fields["Black"] }
    var whiteElo: Int? { fields["WhiteElo"].flatMap(Int.init) }
    var blackElo: Int? { fields["BlackElo"].flatMap(Int.init) }
    var result: String? { fields["Result"] }
    var termination: String? { fields["Termination"] }
    var timeControl: String? { fields["TimeControl"] }
    var date: String? { fields["Date"] ?? fields["UTCDate"] }
    var eco: String? { fields["ECO"] }
    var site: String? { fields["Site"] }
    var link: String? { fields["Link"] ?? (fields["Site"]?.hasPrefix("http") == true ? fields["Site"] : nil) }
    var event: String? { fields["Event"] }

    /// "https://www.chess.com/openings/Sicilian-Defense-Open" → "Sicilian Defense Open".
    var openingName: String? {
        guard let raw = fields["ECOUrl"], let last = URL(string: raw)?.lastPathComponent, !last.isEmpty else {
            return fields["Opening"]
        }
        return last.replacingOccurrences(of: "-", with: " ")
    }

    /// "2024.03.09" → Date (local midnight); nil when unknown ("????.??.??").
    var parsedDate: Date? {
        guard let raw = date else { return nil }
        let parts = raw.split(separator: ".").map(String.init)
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var comps = DateComponents(year: y, month: m, day: d)
        var calendar = Calendar.current
        if let t = fields["UTCTime"] ?? fields["StartTime"] {
            let tp = t.split(separator: ":").compactMap { Int($0) }
            if tp.count >= 2 { comps.hour = tp[0]; comps.minute = tp[1]; comps.second = tp.count > 2 ? tp[2] : 0 }
            if fields["UTCTime"] != nil { calendar.timeZone = TimeZone(identifier: "UTC")! }   // the tag says so
        }
        return calendar.date(from: comps)
    }
}

enum PGN {
    // MARK: Headers

    static func headers(_ pgn: String) -> PGNHeaders {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"^\s*\[(\w+)\s+"((?:[^"\\]|\\.)*)"\]\s*$"#, options: .anchorsMatchLines) else {
            return PGNHeaders(fields: out)
        }
        let ns = pgn as NSString
        for m in re.matches(in: pgn, range: NSRange(location: 0, length: ns.length)) {
            out[ns.substring(with: m.range(at: 1))] = unescape(ns.substring(with: m.range(at: 2)))
        }
        return PGNHeaders(fields: out)
    }

    /// Splits a multi-game PGN file. A new game starts at a tag-pair line that
    /// follows movetext; games without headers are kept too.
    static func splitGames(_ text: String) -> [String] {
        var games: [String] = []
        var current: [String] = []
        var seenMoves = false
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let isTag = line.hasPrefix("[") && line.hasSuffix("]") && line.contains("\"")
            if isTag && seenMoves {
                games.append(current.joined(separator: "\n"))
                current = []
                seenMoves = false
            }
            if !isTag && !line.isEmpty { seenMoves = true }
            current.append(rawLine)
        }
        let last = current.joined(separator: "\n")
        if !last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { games.append(last) }
        return games.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // MARK: Tokenizer

    enum Token: Equatable {
        case move(String)
        case comment(String)
        case nag(Int)
        case open, close
        case result(String)
    }

    static let results: Set<String> = ["1-0", "0-1", "1/2-1/2", "*"]

    static func tokenize(movetext: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(movetext)
        var i = 0
        func isMoveChar(_ c: Character) -> Bool {
            c.isLetter || c.isNumber || "-=+#!?/".contains(c)
        }
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "{":
                var j = i + 1
                var text = ""
                while j < chars.count, chars[j] != "}" { text.append(chars[j]); j += 1 }
                tokens.append(.comment(text.trimmingCharacters(in: .whitespacesAndNewlines)))
                i = j + 1
            case ";":
                var j = i + 1
                var text = ""
                while j < chars.count, chars[j] != "\n" { text.append(chars[j]); j += 1 }
                tokens.append(.comment(text.trimmingCharacters(in: .whitespaces)))
                i = j
            case "(":
                tokens.append(.open); i += 1
            case ")":
                tokens.append(.close); i += 1
            case "$":
                var j = i + 1
                var digits = ""
                while j < chars.count, chars[j].isNumber { digits.append(chars[j]); j += 1 }
                if let n = Int(digits) { tokens.append(.nag(n)) }
                i = j
            case "!", "?":
                // Standalone annotation glyphs after a move, e.g. "Nf3 !?"
                var j = i
                var glyph = ""
                while j < chars.count, "!?".contains(chars[j]) { glyph.append(chars[j]); j += 1 }
                if let v = MoveVerdict(symbol: glyph) { tokens.append(.nag(v.rawValue)) }
                i = j
            default:
                if c.isWhitespace || c == "." {
                    i += 1
                } else if isMoveChar(c) {
                    var j = i
                    var word = ""
                    while j < chars.count, isMoveChar(chars[j]) || chars[j] == "." { word.append(chars[j]); j += 1 }
                    i = j
                    // "12.", "12...", "12.e4" → strip the number
                    if results.contains(word) { tokens.append(.result(word)); continue }
                    let stripped = word.replacingOccurrences(of: "^[0-9]+\\.*", with: "", options: .regularExpression)
                    if stripped.isEmpty { continue }
                    // split trailing !? glyphs off the move
                    let glyph = String(stripped.reversed().prefix { "!?".contains($0) }.reversed())
                    let move = String(stripped.dropLast(glyph.count))
                    if !move.isEmpty { tokens.append(.move(move)) }
                    if let v = MoveVerdict(symbol: glyph) { tokens.append(.nag(v.rawValue)) }
                } else {
                    i += 1
                }
            }
        }
        return tokens
    }

    // MARK: Parsing into a tree

    /// Whole PGN (headers + movetext) → tree with variations, comments and NAGs.
    /// `[%clk]` becomes the node's clock; `[%eval]`, `[%emt]` and other command
    /// tags are dropped on purpose — this app never shows engine numbers.
    /// Stops a line at the first illegal/unparseable move and keeps what it has.
    static func parseTree(_ pgn: String) -> GameTree {
        var tree = GameTree()
        let movetext = stripHeaders(pgn)
        let tokens = tokenize(movetext: movetext)
        var current = tree.root.id
        var stack: [UUID] = []           // node to return to when a variation closes
        var skipDepth = 0                // inside a variation we could not parse

        for token in tokens {
            if skipDepth > 0 {
                if token == .open { skipDepth += 1 } else if token == .close { skipDepth -= 1; if skipDepth == 0 { current = stack.popLast() ?? current } }
                continue
            }
            switch token {
            case .move(let san):
                if let id = tree.addSAN(san, after: current) {
                    current = id
                } else {
                    // Unparseable move: drop the rest of this line.
                    if stack.isEmpty { return tree }
                    skipDepth = 1
                }
            case .comment(let raw):
                let (text, clock) = extractClock(raw)
                tree.update(current) { n in
                    if !text.isEmpty { n.comment = n.comment.isEmpty ? text : n.comment + " " + text }
                    if let clock { n.clock = clock }
                }
            case .nag(let n):
                tree.update(current) { node in if !node.nags.contains(n) { node.nags.append(n) } }
            case .open:
                // A variation is an alternative to the move just played: continue from its parent.
                stack.append(current)
                if let parent = tree[current]?.parent { current = parent }
            case .close:
                current = stack.popLast() ?? current
            case .result:
                break
            }
        }
        return tree
    }

    static func stripHeaders(_ pgn: String) -> String {
        pgn.replacingOccurrences(of: "(?m)^\\s*\\[\\w+\\s+\"[^\"]*\"\\]\\s*$", with: "", options: .regularExpression)
    }

    /// Pulls `[%clk 0:09:58.1]` out of a comment and drops any other `[%…]` command.
    static func extractClock(_ comment: String) -> (text: String, clock: Double?) {
        var clock: Double?
        if let re = try? NSRegularExpression(pattern: #"\[%clk\s+([0-9:.]+)\]"#),
           let m = re.firstMatch(in: comment, range: NSRange(comment.startIndex..., in: comment)),
           let r = Range(m.range(at: 1), in: comment) {
            clock = parseClock(String(comment[r]))
        }
        let text = comment.replacingOccurrences(of: #"\[%[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, clock)
    }

    /// "0:09:58.1" → 598.1, "1:05:09" → 3909, "59.5" → 59.5.
    static func parseClock(_ raw: String) -> Double? {
        let parts = raw.split(separator: ":").map { Double($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    // MARK: Writing

    /// Standard PGN export: headers, then the tree with comments, NAGs and
    /// variations. Think notes and tags are written into the comment so the
    /// analysis survives in any other PGN reader. Lines wrap at ~80 columns.
    static func write(headers: PGNHeaders, tree: GameTree, includeThinking: Bool = true) -> String {
        var out = ""
        let order = ["Event", "Site", "Date", "Round", "White", "Black", "Result"]
        var fields = headers.fields
        for key in order {
            out += "[\(key) \"\(escape(fields[key] ?? (key == "Result" ? "*" : (key == "Round" ? "-" : "?"))))\"]\n"
            fields.removeValue(forKey: key)
        }
        for key in fields.keys.sorted() {
            out += "[\(key) \"\(escape(fields[key]!))\"]\n"
        }
        out += "\n"

        var words: [String] = []
        let root = tree.root
        if let c = commentText(root, tree: tree, includeThinking: includeThinking) { words.append("{\(c)}") }
        writeLine(from: root.id, tree: tree, into: &words, includeThinking: includeThinking)
        words.append(headers.result ?? "*")

        // "(" sticks to the word after it, ")" to the word before: "(2. f4 exf4)".
        var pieces: [String] = []
        var pendingOpen = 0
        for w in words {
            if w == "(" { pendingOpen += 1; continue }
            if w == ")", !pieces.isEmpty { pieces[pieces.count - 1] += ")"; continue }
            pieces.append(String(repeating: "(", count: pendingOpen) + w)
            pendingOpen = 0
        }
        var line = ""
        for w in pieces {
            if line.isEmpty { line = w }
            else if line.count + 1 + w.count > 80 { out += line + "\n"; line = w }
            else { line += " " + w }
        }
        out += line + "\n"
        return out
    }

    /// The inverse of `escape`: `\"` → `"`, `\\` → `\`.
    static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""; var it = s.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() { out.append(n) } else { out.append(c) }
        }
        return out
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func commentText(_ n: GameNode, tree: GameTree, includeThinking: Bool) -> String? {
        var parts: [String] = []
        if let clock = n.clock { parts.append("[%clk \(formatClock(clock, precise: true))]") }
        if !n.comment.isEmpty { parts.append(n.comment) }
        if includeThinking {
            if n.critical { parts.append("Critical moment.") }
            if n.revisit { parts.append("Revisit.") }
            if !n.candidates.isEmpty { parts.append("Candidates: " + n.candidateSANs.joined(separator: ", ") + ".") }
            if let t = n.think, t.assessment != .unsure { parts.append("Assessment: \(t.assessment.symbol)") }
            if let imp = n.improvement, let p = n.parent, let parent = tree[p], let mv = UCIMove(uci: imp) {
                parts.append("Better was \(parent.position.san(for: mv))" + (n.improvementWhy.isEmpty ? "." : ": \(n.improvementWhy)"))
            }
            if !n.tags.isEmpty { parts.append("Why: " + n.tags.map(\.label).joined(separator: ", ")) }
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " ").replacingOccurrences(of: "}", with: ")")
    }

    private static func writeLine(from start: UUID, tree: GameTree, into words: inout [String], includeThinking: Bool,
                                  needNumber initialNumber: Bool = true) {
        var cur = start
        var needNumber = initialNumber
        while let node = tree[cur], let firstID = node.children.first, let first = tree[firstID] {
            appendMove(first, needNumber: &needNumber, tree: tree, into: &words, includeThinking: includeThinking)
            for altID in node.children.dropFirst() {
                guard let alt = tree[altID] else { continue }
                words.append("(")
                var n = true
                appendMove(alt, needNumber: &n, tree: tree, into: &words, includeThinking: includeThinking)
                writeLine(from: altID, tree: tree, into: &words, includeThinking: includeThinking, needNumber: n)
                words.append(")")
                needNumber = true
            }
            cur = firstID
        }
    }

    private static func appendMove(_ n: GameNode, needNumber: inout Bool, tree: GameTree, into words: inout [String], includeThinking: Bool) {
        if n.isWhiteMove { words.append("\(n.moveNumber).") }
        else if needNumber { words.append("\(n.moveNumber)...") }
        words.append(n.san)
        for nag in n.nags {
            if let v = MoveVerdict(rawValue: nag) { words[words.count - 1] += v.symbol } else { words.append("$\(nag)") }
        }
        if includeThinking, let a = n.think?.assessment.nag, !n.nags.contains(a) { words.append("$\(a)") }
        needNumber = false
        if let c = commentText(n, tree: tree, includeThinking: includeThinking) {
            words.append("{\(c)}")
            needNumber = true
        }
    }
}

/// Seconds → "14:39", "1:05:09", "0:09"; `precise` keeps PGN's "0:09:58.1" form.
func formatClock(_ seconds: Double?, precise: Bool = false) -> String {
    guard let seconds, seconds >= 0 else { return "--:--" }
    let total = Int(seconds)
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    if precise {
        let frac = seconds - Double(total)
        let tenth = Int((frac * 10).rounded())
        return tenth > 0 ? String(format: "%d:%02d:%02d.%d", h, m, s, tenth) : String(format: "%d:%02d:%02d", h, m, s)
    }
    if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
    return String(format: "%d:%02d", m, s)
}

/// "900+10" → "15|10", chess.com style; "600" → "10|0"; "-" / "?" pass through.
func formatTimeControl(_ tc: String?) -> String? {
    guard let tc, !tc.isEmpty, tc != "-", tc != "?" else { return nil }
    let parts = tc.split(separator: "+")
    guard let base = Int(parts[0]) else { return tc }
    let increment = parts.count > 1 ? String(parts[1]) : "0"
    if base % 60 == 0 { return "\(base / 60)|\(increment)" }
    return "\(Int((Double(base) / 60).rounded()))|\(increment)"
}

/// Time class from a PGN TimeControl, the backend's rule (chess.com's estimate
/// base + 40 × increment: under 3 min bullet, under 10 min blitz, else rapid;
/// "1/86400" is daily) plus lichess's classical from 25 min up. Nil when unknown.
func timeClass(fromControl tc: String?) -> String? {
    guard let tc = tc?.trimmingCharacters(in: .whitespaces), !tc.isEmpty, tc != "?" else { return nil }
    if tc.contains("/") { return "daily" }
    if tc == "-" { return nil }
    let parts = tc.split(separator: "+")
    guard let base = Int(parts[0]) else { return nil }
    let inc = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
    let estimate = base + 40 * inc
    if estimate < 180 { return "bullet" }
    if estimate < 600 { return "blitz" }
    if estimate < 1500 { return "rapid" }
    return "classical"
}
