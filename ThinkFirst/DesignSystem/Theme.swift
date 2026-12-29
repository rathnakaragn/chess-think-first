import SwiftUI

enum Theme {
    /// Slate blue — deliberately not the green of the engine-backed sibling app.
    static let accent = Color(red: 0.27, green: 0.42, blue: 0.62)

    static let critical = Color.orange
    static let praise = Color.green
    static let error = Color.red

    /// Card surface over the window background.
    static let cardFill = Color(nsColor: .controlBackgroundColor)
    /// Subtle track / chip fill.
    static let fill = Color.primary.opacity(0.08)
    static let hairline = Color.primary.opacity(0.09)

    /// A score says nothing over a handful of games, so it is coloured only from this many on.
    static let scoreSampleMin = 5

    /// Green from 55%, red under 45%, plain between; grey while the sample is too small to mean anything.
    static func scoreColor(pct: Int, games: Int) -> Color {
        guard games >= scoreSampleMin else { return .secondary }
        return pct >= 55 ? praise : pct < 45 ? error : .primary
    }

    /// The widest a paragraph of explanation runs (about 90 characters at callout size);
    /// past that the eye loses the start of the next line.
    static let proseWidth: CGFloat = 640

    static let cardRadius: CGFloat = 10
    static let sectionSpacing: CGFloat = 16
}

/// Colorblind-safe styling for a game result — color AND an SF Symbol.
enum ResultStyle {
    case win, loss, draw, unknown

    var color: Color {
        switch self {
        case .win: return .green
        case .loss: return .red
        case .draw: return .orange
        case .unknown: return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .win: return "checkmark.circle.fill"
        case .loss: return "xmark.circle.fill"
        case .draw: return "equal.circle.fill"
        case .unknown: return "circle"
        }
    }

    var label: String {
        switch self {
        case .win: return "Won"
        case .loss: return "Lost"
        case .draw: return "Draw"
        case .unknown: return "Unfinished"
        }
    }
}

extension MoveVerdict {
    var color: Color {
        switch self {
        case .brilliant, .good: return Theme.praise
        case .interesting: return Theme.accent
        case .dubious: return .yellow
        case .mistake: return .orange
        case .blunder: return Theme.error
        }
    }
}

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(Theme.cardFill)
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius).stroke(Theme.hairline, lineWidth: 1))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
    /// Keeps a paragraph to a readable line length, left-aligned in whatever is wider.
    func prose() -> some View { frame(maxWidth: Theme.proseWidth, alignment: .leading) }
}

/// Small colored capsule.
struct Chip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
            .fixedSize()
    }
}

/// Side-to-move / player-color dot.
struct ColorDot: View {
    let color: PieceColor
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(color == .white ? Color.white : Color.black)
            .overlay(Circle().stroke(Color.secondary, lineWidth: 1))
            .frame(width: size, height: size)
    }
}

/// Wraps its children onto as many lines as needed (the move list).
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0; y += lineHeight + lineSpacing; lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: width == .infinity ? maxX : width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0, x + size.width > bounds.width {
                x = 0; y += lineHeight + lineSpacing; lineHeight = 0
            }
            s.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
