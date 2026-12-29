import Foundation

// ChessKit.swift is kept byte-identical to the ChessAnalysis / ChessCoach copy,
// so everything this app needs on top of it lives here.

extension Position {
    /// Full FEN. ChessKit does not track the clocks, so the caller supplies them
    /// (the game tree knows the ply; the half-move clock is always 0).
    func fen(halfmove: Int = 0, fullmove: Int = 1) -> String {
        var placement = ""
        for rank in stride(from: 7, through: 0, by: -1) {
            var empty = 0
            for file in 0..<8 {
                if let piece = self[Square(file: file, rank: rank)!] {
                    if empty > 0 { placement += String(empty); empty = 0 }
                    let letter = String(piece.kind.rawValue)
                    placement += piece.color == .white ? letter.uppercased() : letter
                } else {
                    empty += 1
                }
            }
            if empty > 0 { placement += String(empty) }
            if rank > 0 { placement += "/" }
        }
        let rights = "KQkq".filter { castling.contains($0) }
        return [
            placement,
            sideToMove == .white ? "w" : "b",
            rights.isEmpty ? "-" : String(rights),
            enPassant?.algebraic ?? "-",
            String(halfmove),
            String(fullmove),
        ].joined(separator: " ")
    }

    /// Material count per side in pawn units (Q9 R5 B3 N3 P1), for a rough,
    /// engine-free "what is on the board" line under the board.
    func material(for color: PieceColor) -> Int {
        var total = 0
        for i in 0..<64 {
            guard let p = self[Square(index: i)!], p.color == color else { continue }
            switch p.kind {
            case .queen: total += 9
            case .rook: total += 5
            case .bishop, .knight: total += 3
            case .pawn: total += 1
            case .king: break
            }
        }
        return total
    }

    /// Pieces each side has, as "QRBBNPPPP"-style strings for a material readout.
    func pieceLetters(for color: PieceColor) -> String {
        let order: [PieceKind] = [.queen, .rook, .bishop, .knight, .pawn]
        var counts: [PieceKind: Int] = [:]
        for i in 0..<64 {
            if let p = self[Square(index: i)!], p.color == color, p.kind != .king {
                counts[p.kind, default: 0] += 1
            }
        }
        return order.map { String(repeating: $0.sanLetter.isEmpty ? "P" : $0.sanLetter, count: counts[$0] ?? 0) }.joined()
    }
}
