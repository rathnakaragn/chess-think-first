import AppKit
import XCTest
@testable import ManualAnalysis

/// Rules-engine tests: perft node counts (movegen correctness) + SAN round-trips.
final class ChessKitTests: XCTestCase {

    private func perft(_ pos: Position, _ depth: Int) -> Int {
        if depth == 0 { return 1 }
        var nodes = 0
        for move in pos.legalMoves() {
            nodes += perft(pos.applying(move), depth - 1)
        }
        return nodes
    }

    // MARK: Move generation (perft)

    func testPerftInitialPosition() {
        let start = Position.start
        XCTAssertEqual(perft(start, 1), 20)
        XCTAssertEqual(perft(start, 2), 400)
        XCTAssertEqual(perft(start, 3), 8902)
    }

    func testPerftKiwipete() {
        let kiwi = Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")!
        XCTAssertEqual(perft(kiwi, 1), 48)
        XCTAssertEqual(perft(kiwi, 2), 2039)
    }

    func testPerftEnPassantPosition() {
        let pos3 = Position(fen: "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1")!
        XCTAssertEqual(perft(pos3, 1), 14)
        XCTAssertEqual(perft(pos3, 2), 191)
        XCTAssertEqual(perft(pos3, 3), 2812)
    }

    // MARK: SAN parsing

    func testSANParsing() {
        let start = Position.start
        XCTAssertEqual(start.move(fromSAN: "e4")?.uci, "e2e4")
        XCTAssertEqual(start.move(fromSAN: "Nf3")?.uci, "g1f3")
        XCTAssertEqual(start.move(fromSAN: "e2e4")?.uci, "e2e4")
    }

    func testCastlingSAN() {
        let pos = Position(fen: "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1")!
        let oo = pos.move(fromSAN: "O-O")
        XCTAssertEqual(oo?.uci, "e1g1")
        XCTAssertEqual(pos.san(for: oo!), "O-O")
        XCTAssertEqual(pos.move(fromSAN: "O-O-O")?.uci, "e1c1")
    }

    func testDisambiguation() {
        let pos = Position(fen: "4k3/8/8/8/8/5N2/8/1N2K3 w - - 0 1")!
        let nbd2 = pos.move(fromSAN: "Nbd2")
        XCTAssertEqual(nbd2?.uci, "b1d2")
        XCTAssertEqual(pos.san(for: nbd2!), "Nbd2")
    }

    func testPromotionWithCapture() {
        let pos = Position(fen: "1n2k3/P7/8/8/8/8/8/4K3 w - - 0 1")!
        let move = pos.move(fromSAN: "axb8=Q")
        XCTAssertEqual(move?.uci, "a7b8q")
        XCTAssertEqual(pos.san(for: move!), "axb8=Q+")
    }

    func testEnPassantSAN() {
        let pos = Position(fen: "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 2")!
        let move = pos.move(fromSAN: "exd6")
        XCTAssertEqual(move?.uci, "e5d6")
        XCTAssertTrue(pos.isCapture(move!))
    }

    // MARK: Game state

    func testCheckAndMateSuffixes() {
        let checkPos = Position(fen: "4k3/8/8/8/8/8/8/R3K3 w - - 0 1")!
        XCTAssertEqual(checkPos.san(for: checkPos.move(fromSAN: "Ra8")!), "Ra8+")

        let matePos = Position(fen: "6k1/5ppp/8/8/8/8/8/R3K3 w - - 0 1")!
        let mate = matePos.move(fromSAN: "Ra8")!
        XCTAssertEqual(matePos.san(for: mate), "Ra8#")
        XCTAssertTrue(matePos.applying(mate).isCheckmate)
    }

    func testStalemate() {
        let pos = Position(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")!
        XCTAssertTrue(pos.isStalemate)
        XCTAssertFalse(pos.isCheckmate)
    }

    // MARK: Formatter helpers

    func testSanEq() {
        XCTAssertTrue(sanEq("Re1+", "Re1"))
        XCTAssertTrue(sanEq("Qxf7#", "Qxf7"))
        XCTAssertFalse(sanEq("Nf3", "Nc3"))
        XCTAssertFalse(sanEq(nil, "e4"))
    }

    func testPieceImageAssetsExist() {
        for color in [PieceColor.white, .black] {
            for kind in PieceKind.allCases {
                let piece = Piece(kind: kind, color: color)
                XCTAssertNotNil(NSImage(named: piece.assetName), "missing asset \(piece.assetName)")
            }
        }
    }

    func testFormatters() {
        XCTAssertEqual(formatTimeControl("900+10"), "15|10")
        XCTAssertEqual(formatTimeControl("600"), "10|0")
        XCTAssertEqual(formatClock(879), "14:39")
        XCTAssertEqual(formatClock(3909), "1:05:09")
        XCTAssertEqual(formatClock(9), "0:09")
        XCTAssertEqual(formatClock(nil), "--:--")
    }
}
