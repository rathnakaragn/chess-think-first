import SwiftUI

/// Square highlight kinds.
enum SquareTint {
    case lastMove   // the move that led to this position
    case selected   // piece picked up

    /// (light-square, dark-square) fills.
    var colors: (Color, Color) {
        switch self {
        case .lastMove: return (Color(hex: 0xCDD16F), Color(hex: 0xAAA23A))
        case .selected: return (Color(hex: 0xCDD16F), Color(hex: 0xAAA23A))
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Chess.com-style board. When `interactive`, pieces of the side to move can be
/// click-selected; legal targets show dots and a click submits the (legal) move.
/// A promotion asks which piece. Give it a square frame; it centers the largest
/// square that fits otherwise.
struct BoardView: View {
    let position: Position
    var orientation: PieceColor = .white
    var tints: [Square: SquareTint] = [:]
    var arrows: [UCIMove] = []
    var interactive: Bool = false
    var onMove: ((UCIMove) -> Void)?

    @State private var selected: Square?
    @State private var legalTargets: Set<Square> = []
    @State private var pendingPromotion: (from: Square, to: Square)?

    private let lightColor = Color(hex: 0xF0D9B5)
    private let darkColor = Color(hex: 0xB58863)

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height) / 8
            ZStack {
                squaresLayer(size: size)
                piecesLayer(size: size)
                ForEach(Array(arrows.enumerated()), id: \.offset) { _, a in arrowLayer(a, size: size) }
                if let p = pendingPromotion { promotionPicker(p, size: size) }
            }
            .frame(width: size * 8, height: size * 8)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onChange(of: position) { _, _ in
            selected = nil
            legalTargets = []
            pendingPromotion = nil
        }
    }

    private func point(for square: Square, size: CGFloat) -> CGPoint {
        let file = orientation == .white ? square.file : 7 - square.file
        let rank = orientation == .white ? 7 - square.rank : square.rank
        return CGPoint(x: (CGFloat(file) + 0.5) * size, y: (CGFloat(rank) + 0.5) * size)
    }

    private func fill(for square: Square) -> Color {
        if selected == square {
            let (light, dark) = SquareTint.selected.colors
            return square.isLight ? light : dark
        }
        if let tint = tints[square] {
            let (light, dark) = tint.colors
            return square.isLight ? light : dark
        }
        return square.isLight ? lightColor : darkColor
    }

    private func squaresLayer(size: CGFloat) -> some View {
        ForEach(0..<64, id: \.self) { i in
            let square = Square(index: i)!
            Rectangle()
                .fill(fill(for: square))
                .overlay {
                    if legalTargets.contains(square) {
                        if position[square] != nil {
                            Circle()
                                .stroke(Color.black.opacity(0.25), lineWidth: size * 0.09)
                                .padding(size * 0.06)
                        } else {
                            Circle()
                                .fill(Color.black.opacity(0.22))
                                .frame(width: size * 0.3, height: size * 0.3)
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    coordinateLabel(for: square, size: size)
                }
                .frame(width: size, height: size)
                .position(point(for: square, size: size))
                .onTapGesture { tapped(square) }
                .allowsHitTesting(interactive && pendingPromotion == nil)
        }
    }

    @ViewBuilder
    private func coordinateLabel(for square: Square, size: CGFloat) -> some View {
        let showFile = square.rank == (orientation == .white ? 0 : 7)
        let showRank = square.file == (orientation == .white ? 7 : 0)
        if showFile || showRank {
            Text(showFile ? String(square.algebraic.prefix(1)) : String(square.rank + 1))
                .font(.system(size: max(8, size * 0.17), weight: .semibold, design: .rounded))
                .foregroundStyle(square.isLight ? darkColor : lightColor)
                .padding(2)
        }
    }

    private func piecesLayer(size: CGFloat) -> some View {
        ForEach(0..<64, id: \.self) { i in
            let square = Square(index: i)!
            if let piece = position[square] {
                Image(piece.assetName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .position(point(for: square, size: size))
                    .allowsHitTesting(false)
            }
        }
    }

    private func arrowLayer(_ move: UCIMove, size: CGFloat) -> some View {
        let from = point(for: move.from, size: size)
        let to = point(for: move.to, size: size)
        return ArrowShape(from: from, to: to, headLength: size * 0.35)
            .fill(Theme.accent.opacity(0.7))
            .allowsHitTesting(false)
    }

    /// Four pieces stacked from the promotion square inward.
    private func promotionPicker(_ p: (from: Square, to: Square), size: CGFloat) -> some View {
        let color = position.sideToMove
        let kinds: [PieceKind] = [.queen, .knight, .rook, .bishop]
        let origin = point(for: p.to, size: size)
        let dir: CGFloat = (orientation == .white) == (color == .white) ? 1 : -1
        return ZStack {
            Rectangle().fill(Color.black.opacity(0.35))
                .frame(width: size * 8, height: size * 8)
                .position(x: size * 4, y: size * 4)
                .onTapGesture { pendingPromotion = nil; selected = nil; legalTargets = [] }
            ForEach(Array(kinds.enumerated()), id: \.offset) { i, kind in
                Image(Piece(kind: kind, color: color).assetName)
                    .resizable().scaledToFit()
                    .padding(size * 0.08)
                    .background(Circle().fill(Color.white).shadow(radius: 3))
                    .frame(width: size, height: size)
                    .position(x: origin.x, y: origin.y + dir * size * CGFloat(i))
                    .onTapGesture {
                        if let move = position.legalMove(from: p.from, to: p.to, promotion: kind) {
                            pendingPromotion = nil; selected = nil; legalTargets = []
                            onMove?(move)
                        }
                    }
            }
        }
    }

    private func tapped(_ square: Square) {
        guard interactive, onMove != nil else { return }
        if let from = selected {
            if from == square {
                selected = nil
                legalTargets = []
            } else if position[square]?.color == position[from]?.color && position[square] != nil {
                select(square)
            } else if legalTargets.contains(square) {
                let candidates = position.legalMoves().filter { $0.from == from && $0.to == square }
                if candidates.count > 1 {
                    pendingPromotion = (from, square)
                } else if let move = candidates.first {
                    selected = nil
                    legalTargets = []
                    onMove?(move)
                }
            }
        } else if let piece = position[square], piece.color == position.sideToMove {
            select(square)
        }
    }

    private func select(_ square: Square) {
        selected = square
        legalTargets = Set(position.legalMoves(from: square).map(\.to))
    }
}

struct ArrowShape: Shape {
    let from: CGPoint
    let to: CGPoint
    let headLength: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let angle = atan2(to.y - from.y, to.x - from.x)
        let lineWidth = headLength * 0.35
        let headWidth = headLength * 0.8
        let shaftEnd = CGPoint(
            x: to.x - headLength * cos(angle),
            y: to.y - headLength * sin(angle)
        )
        let perp = CGPoint(x: -sin(angle), y: cos(angle))

        path.move(to: CGPoint(x: from.x + perp.x * lineWidth / 2, y: from.y + perp.y * lineWidth / 2))
        path.addLine(to: CGPoint(x: shaftEnd.x + perp.x * lineWidth / 2, y: shaftEnd.y + perp.y * lineWidth / 2))
        path.addLine(to: CGPoint(x: shaftEnd.x + perp.x * headWidth / 2, y: shaftEnd.y + perp.y * headWidth / 2))
        path.addLine(to: to)
        path.addLine(to: CGPoint(x: shaftEnd.x - perp.x * headWidth / 2, y: shaftEnd.y - perp.y * headWidth / 2))
        path.addLine(to: CGPoint(x: shaftEnd.x - perp.x * lineWidth / 2, y: shaftEnd.y - perp.y * lineWidth / 2))
        path.addLine(to: CGPoint(x: from.x - perp.x * lineWidth / 2, y: from.y - perp.y * lineWidth / 2))
        path.closeSubpath()
        return path
    }
}

#Preview {
    BoardView(position: .start, interactive: true, onMove: { _ in })
        .padding()
        .frame(width: 480, height: 480)
}
