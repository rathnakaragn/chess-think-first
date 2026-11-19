import Foundation

// Pure-Swift chess rules: FEN, legal move generation, SAN in/out, check/mate.
// Mirrors what the web frontend gets from chess.js — enough for client-side
// drill grading; the backend stays authoritative for scoring.

enum PieceColor: String, Codable {
    case white, black
    var other: PieceColor { self == .white ? .black : .white }
}

enum PieceKind: Character, CaseIterable {
    case king = "k", queen = "q", rook = "r", bishop = "b", knight = "n", pawn = "p"

    var sanLetter: String {
        switch self {
        case .king: return "K"
        case .queen: return "Q"
        case .rook: return "R"
        case .bishop: return "B"
        case .knight: return "N"
        case .pawn: return ""
        }
    }
}

struct Piece: Equatable {
    let kind: PieceKind
    let color: PieceColor

    init(kind: PieceKind, color: PieceColor) {
        self.kind = kind
        self.color = color
    }

    init?(fenChar: Character) {
        guard let kind = PieceKind(rawValue: Character(fenChar.lowercased())) else { return nil }
        self.kind = kind
        self.color = fenChar.isUppercase ? .white : .black
    }

    /// Asset-catalog image name, e.g. "wK", "bN" (Cburnett set, same as the web board).
    var assetName: String {
        (color == .white ? "w" : "b") + kind.rawValue.uppercased()
    }

    var symbol: String {
        switch (kind, color) {
        case (.king, .white): return "♔"
        case (.queen, .white): return "♕"
        case (.rook, .white): return "♖"
        case (.bishop, .white): return "♗"
        case (.knight, .white): return "♘"
        case (.pawn, .white): return "♙"
        case (.king, .black): return "♚"
        case (.queen, .black): return "♛"
        case (.rook, .black): return "♜"
        case (.bishop, .black): return "♝"
        case (.knight, .black): return "♞"
        case (.pawn, .black): return "♟"
        }
    }
}

/// 0...63, a1 = 0, h1 = 7, a8 = 56.
struct Square: Hashable, Comparable, CustomStringConvertible {
    let index: Int

    init?(index: Int) {
        guard (0..<64).contains(index) else { return nil }
        self.index = index
    }

    init?(file: Int, rank: Int) {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        self.index = rank * 8 + file
    }

    init?(algebraic: String) {
        guard algebraic.count == 2,
              let fileChar = algebraic.first, let rankChar = algebraic.last,
              let file = "abcdefgh".firstIndex(of: fileChar)?.utf16Offset(in: "abcdefgh"),
              let rank = rankChar.wholeNumberValue.map({ $0 - 1 }),
              (0..<8).contains(rank)
        else { return nil }
        self.init(file: file, rank: rank)
    }

    var file: Int { index % 8 }
    var rank: Int { index / 8 }
    var algebraic: String {
        let files = "abcdefgh"
        let f = files[files.index(files.startIndex, offsetBy: file)]
        return "\(f)\(rank + 1)"
    }
    var isLight: Bool { (file + rank) % 2 == 1 }
    var description: String { algebraic }

    /// Offset by (df, dr); nil when off the board.
    func offset(_ df: Int, _ dr: Int) -> Square? {
        Square(file: file + df, rank: rank + dr)
    }

    static func < (lhs: Square, rhs: Square) -> Bool { lhs.index < rhs.index }
}

/// A move in from/to form ("e2e4", promotion "e7e8q").
struct UCIMove: Equatable, Hashable, CustomStringConvertible {
    let from: Square
    let to: Square
    let promotion: PieceKind?

    init?(uci: String) {
        guard uci.count == 4 || uci.count == 5 else { return nil }
        let s = Array(uci)
        guard let from = Square(algebraic: String(s[0...1])),
              let to = Square(algebraic: String(s[2...3])) else { return nil }
        self.from = from
        self.to = to
        if uci.count == 5 {
            guard let promo = PieceKind(rawValue: s[4]) else { return nil }
            self.promotion = promo
        } else {
            self.promotion = nil
        }
    }

    init(from: Square, to: Square, promotion: PieceKind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    var uci: String {
        from.algebraic + to.algebraic + (promotion.map { String($0.rawValue) } ?? "")
    }
    var description: String { uci }
}

// MARK: - Position

struct Position: Equatable {
    private(set) var pieces: [Piece?]  // 64 slots, a1 = 0
    var sideToMove: PieceColor
    private(set) var castling: Set<Character>  // "K" "Q" "k" "q"
    private(set) var enPassant: Square?

    static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    static let start = Position(fen: startFEN)!

    init?(fen: String) {
        let fields = fen.split(separator: " ")
        guard let placement = fields.first else { return nil }
        var board = [Piece?](repeating: nil, count: 64)
        let ranks = placement.split(separator: "/")
        guard ranks.count == 8 else { return nil }
        for (i, rankStr) in ranks.enumerated() {
            let rank = 7 - i
            var file = 0
            for ch in rankStr {
                if let skip = ch.wholeNumberValue, (1...8).contains(skip) {
                    file += skip
                } else if let piece = Piece(fenChar: ch), file < 8 {
                    board[rank * 8 + file] = piece
                    file += 1
                } else {
                    return nil
                }
            }
            guard file == 8 else { return nil }
        }
        pieces = board
        sideToMove = (fields.count > 1 && fields[1] == "b") ? .black : .white
        if fields.count > 2, fields[2] != "-" {
            castling = Set(fields[2])
        } else {
            castling = []
        }
        if fields.count > 3, fields[3] != "-" {
            enPassant = Square(algebraic: String(fields[3]))
        } else {
            enPassant = nil
        }
    }

    subscript(square: Square) -> Piece? {
        pieces[square.index]
    }

    func kingSquare(of color: PieceColor) -> Square? {
        for i in 0..<64 where pieces[i] == Piece(kind: .king, color: color) {
            return Square(index: i)
        }
        return nil
    }

    // MARK: Attack detection

    /// Is `square` attacked by any piece of `attacker`?
    func isAttacked(_ square: Square, by attacker: PieceColor) -> Bool {
        // Pawns
        let pawnDir = attacker == .white ? 1 : -1
        for df in [-1, 1] {
            if let s = square.offset(df, -pawnDir), pieces[s.index] == Piece(kind: .pawn, color: attacker) {
                return true
            }
        }
        // Knights
        for (df, dr) in [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)] {
            if let s = square.offset(df, dr), pieces[s.index] == Piece(kind: .knight, color: attacker) {
                return true
            }
        }
        // King
        for df in -1...1 {
            for dr in -1...1 where df != 0 || dr != 0 {
                if let s = square.offset(df, dr), pieces[s.index] == Piece(kind: .king, color: attacker) {
                    return true
                }
            }
        }
        // Sliders
        let rookDirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        let bishopDirs = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
        for (dirs, kinds) in [(rookDirs, [PieceKind.rook, .queen]), (bishopDirs, [PieceKind.bishop, .queen])] {
            for (df, dr) in dirs {
                var s = square.offset(df, dr)
                while let cur = s {
                    if let piece = pieces[cur.index] {
                        if piece.color == attacker && kinds.contains(piece.kind) { return true }
                        break
                    }
                    s = cur.offset(df, dr)
                }
            }
        }
        return false
    }

    var isInCheck: Bool {
        guard let king = kingSquare(of: sideToMove) else { return false }
        return isAttacked(king, by: sideToMove.other)
    }

    // MARK: Move generation

    /// All legal moves for the side to move. Promotions expand to all four pieces.
    func legalMoves() -> [UCIMove] {
        pseudoLegalMoves().filter { move in
            let next = applying(move)
            guard let king = next.kingSquare(of: sideToMove) else { return false }
            return !next.isAttacked(king, by: sideToMove.other)
        }
    }

    func legalMoves(from square: Square) -> [UCIMove] {
        legalMoves().filter { $0.from == square }
    }

    /// Resolves a from/to pair against the legal move list (fills promotion if needed).
    func legalMove(from: Square, to: Square, promotion: PieceKind? = .queen) -> UCIMove? {
        let candidates = legalMoves().filter { $0.from == from && $0.to == to }
        if candidates.count > 1 {
            return candidates.first { $0.promotion == promotion } ?? candidates.first
        }
        return candidates.first
    }

    private func pseudoLegalMoves() -> [UCIMove] {
        var moves: [UCIMove] = []
        let us = sideToMove
        for i in 0..<64 {
            guard let piece = pieces[i], piece.color == us, let from = Square(index: i) else { continue }
            switch piece.kind {
            case .pawn:
                pawnMoves(from: from, into: &moves)
            case .knight:
                for (df, dr) in [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)] {
                    if let to = from.offset(df, dr), pieces[to.index]?.color != us {
                        moves.append(UCIMove(from: from, to: to))
                    }
                }
            case .king:
                for df in -1...1 {
                    for dr in -1...1 where df != 0 || dr != 0 {
                        if let to = from.offset(df, dr), pieces[to.index]?.color != us {
                            moves.append(UCIMove(from: from, to: to))
                        }
                    }
                }
                castlingMoves(from: from, into: &moves)
            case .rook, .bishop, .queen:
                let dirs: [(Int, Int)]
                switch piece.kind {
                case .rook: dirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]
                case .bishop: dirs = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
                default: dirs = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
                }
                for (df, dr) in dirs {
                    var to = from.offset(df, dr)
                    while let cur = to {
                        if let blocker = pieces[cur.index] {
                            if blocker.color != us { moves.append(UCIMove(from: from, to: cur)) }
                            break
                        }
                        moves.append(UCIMove(from: from, to: cur))
                        to = cur.offset(df, dr)
                    }
                }
            }
        }
        return moves
    }

    private func pawnMoves(from: Square, into moves: inout [UCIMove]) {
        let us = sideToMove
        let dir = us == .white ? 1 : -1
        let startRank = us == .white ? 1 : 6
        let promoRank = us == .white ? 7 : 0

        func add(_ to: Square) {
            if to.rank == promoRank {
                for promo in [PieceKind.queen, .rook, .bishop, .knight] {
                    moves.append(UCIMove(from: from, to: to, promotion: promo))
                }
            } else {
                moves.append(UCIMove(from: from, to: to))
            }
        }

        if let one = from.offset(0, dir), pieces[one.index] == nil {
            add(one)
            if from.rank == startRank, let two = from.offset(0, 2 * dir), pieces[two.index] == nil {
                moves.append(UCIMove(from: from, to: two))
            }
        }
        for df in [-1, 1] {
            guard let to = from.offset(df, dir) else { continue }
            if let target = pieces[to.index], target.color != us {
                add(to)
            } else if to == enPassant {
                moves.append(UCIMove(from: from, to: to))
            }
        }
    }

    private func castlingMoves(from: Square, into moves: inout [UCIMove]) {
        let us = sideToMove
        let homeRank = us == .white ? 0 : 7
        guard from.file == 4, from.rank == homeRank, !isInCheck else { return }
        let kingSide: Character = us == .white ? "K" : "k"
        let queenSide: Character = us == .white ? "Q" : "q"

        if castling.contains(kingSide),
           pieces[homeRank * 8 + 7] == Piece(kind: .rook, color: us),
           pieces[homeRank * 8 + 5] == nil, pieces[homeRank * 8 + 6] == nil,
           !isAttacked(Square(file: 5, rank: homeRank)!, by: us.other),
           !isAttacked(Square(file: 6, rank: homeRank)!, by: us.other) {
            moves.append(UCIMove(from: from, to: Square(file: 6, rank: homeRank)!))
        }
        if castling.contains(queenSide),
           pieces[homeRank * 8 + 0] == Piece(kind: .rook, color: us),
           pieces[homeRank * 8 + 1] == nil, pieces[homeRank * 8 + 2] == nil, pieces[homeRank * 8 + 3] == nil,
           !isAttacked(Square(file: 3, rank: homeRank)!, by: us.other),
           !isAttacked(Square(file: 2, rank: homeRank)!, by: us.other) {
            moves.append(UCIMove(from: from, to: Square(file: 2, rank: homeRank)!))
        }
    }

    // MARK: Applying moves

    /// Whether `move` captures something (incl. en passant) — computed BEFORE applying.
    func isCapture(_ move: UCIMove) -> Bool {
        if pieces[move.to.index] != nil { return true }
        return pieces[move.from.index]?.kind == .pawn && move.to == enPassant
    }

    func applying(_ move: UCIMove) -> Position {
        var next = self
        guard let moving = next.pieces[move.from.index] else { return next }
        next.pieces[move.from.index] = nil

        // En passant capture
        if moving.kind == .pawn, move.to == enPassant, move.from.file != move.to.file {
            let capturedRank = moving.color == .white ? move.to.rank - 1 : move.to.rank + 1
            if let captured = Square(file: move.to.file, rank: capturedRank) {
                next.pieces[captured.index] = nil
            }
        }

        if let promo = move.promotion {
            next.pieces[move.to.index] = Piece(kind: promo, color: moving.color)
        } else {
            next.pieces[move.to.index] = moving
        }

        // Castling rook hop
        if moving.kind == .king, abs(move.from.file - move.to.file) == 2 {
            let rank = move.from.rank
            if move.to.file == 6 {
                next.pieces[rank * 8 + 5] = next.pieces[rank * 8 + 7]
                next.pieces[rank * 8 + 7] = nil
            } else if move.to.file == 2 {
                next.pieces[rank * 8 + 3] = next.pieces[rank * 8 + 0]
                next.pieces[rank * 8 + 0] = nil
            }
        }

        // Castling rights
        if moving.kind == .king {
            next.castling.subtract(moving.color == .white ? ["K", "Q"] : ["k", "q"])
        }
        for (square, right) in [(0, Character("Q")), (7, Character("K")), (56, Character("q")), (63, Character("k"))] {
            if move.from.index == square || move.to.index == square {
                next.castling.remove(right)
            }
        }

        // En passant target
        if moving.kind == .pawn, abs(move.to.rank - move.from.rank) == 2 {
            next.enPassant = Square(file: move.from.file, rank: (move.from.rank + move.to.rank) / 2)
        } else {
            next.enPassant = nil
        }

        next.sideToMove = sideToMove.other
        return next
    }

    // MARK: Game state

    var isCheckmate: Bool { isInCheck && legalMoves().isEmpty }
    var isStalemate: Bool { !isInCheck && legalMoves().isEmpty }

    // MARK: SAN

    /// SAN for a legal move in this position, with +/# suffix.
    func san(for move: UCIMove) -> String {
        guard let moving = pieces[move.from.index] else { return move.uci }
        var text: String

        if moving.kind == .king, abs(move.from.file - move.to.file) == 2 {
            text = move.to.file == 6 ? "O-O" : "O-O-O"
        } else {
            let capture = isCapture(move)
            if moving.kind == .pawn {
                text = capture ? String(move.from.algebraic.prefix(1)) + "x" + move.to.algebraic : move.to.algebraic
                if let promo = move.promotion {
                    text += "=" + promo.sanLetter
                }
            } else {
                // Disambiguate among same-kind pieces that can legally reach the target
                let rivals = legalMoves().filter {
                    $0.to == move.to && $0.from != move.from && pieces[$0.from.index]?.kind == moving.kind
                }
                var disambig = ""
                if !rivals.isEmpty {
                    if !rivals.contains(where: { $0.from.file == move.from.file }) {
                        disambig = String(move.from.algebraic.prefix(1))
                    } else if !rivals.contains(where: { $0.from.rank == move.from.rank }) {
                        disambig = String(move.from.rank + 1)
                    } else {
                        disambig = move.from.algebraic
                    }
                }
                text = moving.kind.sanLetter + disambig + (capture ? "x" : "") + move.to.algebraic
            }
        }

        let next = applying(move)
        if next.isCheckmate {
            text += "#"
        } else if next.isInCheck {
            text += "+"
        }
        return text
    }

    /// Parses SAN (or long-algebraic like "e2e4") against this position's legal moves.
    func move(fromSAN san: String) -> UCIMove? {
        let cleaned = san.replacingOccurrences(of: "0", with: "O")
            .trimmingCharacters(in: .whitespaces)
        let stripped = cleaned.replacingOccurrences(
            of: "[+#!?]+$", with: "", options: .regularExpression
        )
        let legal = legalMoves()

        if stripped == "O-O" || stripped == "O-O-O" {
            let targetFile = stripped == "O-O" ? 6 : 2
            return legal.first {
                pieces[$0.from.index]?.kind == .king &&
                abs($0.from.file - $0.to.file) == 2 && $0.to.file == targetFile
            }
        }

        // Long algebraic / UCI ("e2e4", "e7e8q", "e7e8=Q")
        if let uci = UCIMove(uci: stripped.lowercased().replacingOccurrences(of: "=", with: "")),
           legal.contains(where: { $0.from == uci.from && $0.to == uci.to }) {
            return legal.first { $0.from == uci.from && $0.to == uci.to && $0.promotion == uci.promotion }
                ?? legal.first { $0.from == uci.from && $0.to == uci.to && $0.promotion == .queen }
                ?? legal.first { $0.from == uci.from && $0.to == uci.to }
        }

        // Standard SAN: [KQRBN]? [a-h]? [1-8]? x? [a-h][1-8] (=[QRBN])?
        let pattern = "^([KQRBN])?([a-h])?([1-8])?(x)?([a-h][1-8])(=?([QRBNqrbn]))?$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: stripped, range: NSRange(stripped.startIndex..., in: stripped))
        else { return nil }

        func group(_ i: Int) -> String? {
            guard let range = Range(match.range(at: i), in: stripped) else { return nil }
            return String(stripped[range])
        }

        let kind = group(1).flatMap { PieceKind(rawValue: Character($0.lowercased())) } ?? .pawn
        let fromFile = group(2).flatMap { "abcdefgh".firstIndex(of: Character($0))?.utf16Offset(in: "abcdefgh") }
        let fromRank = group(3).flatMap { Int($0).map { $0 - 1 } }
        guard let target = group(5).flatMap({ Square(algebraic: $0) }) else { return nil }
        let promo = group(7).flatMap { PieceKind(rawValue: Character($0.lowercased())) }

        let candidates = legal.filter { move in
            guard pieces[move.from.index]?.kind == kind, move.to == target else { return false }
            if let fromFile, move.from.file != fromFile { return false }
            if let fromRank, move.from.rank != fromRank { return false }
            if kind == .pawn {
                if let promo { return move.promotion == promo }
                return move.promotion == nil || move.promotion == .queen
            }
            return true
        }
        if kind == .pawn, promo == nil, candidates.count > 1 {
            return candidates.first { $0.promotion == nil } ?? candidates.first
        }
        return candidates.count == 1 ? candidates.first : candidates.first
    }
}

/// SAN comparison ignoring check/mate/annotation suffixes ("Re1+" == "Re1").
/// Mirrors the web frontend's sanEq.
func sanEq(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return false }
    func norm(_ s: String) -> String {
        s.replacingOccurrences(of: "[+#!?]+$", with: "", options: .regularExpression)
    }
    return norm(a) == norm(b)
}
