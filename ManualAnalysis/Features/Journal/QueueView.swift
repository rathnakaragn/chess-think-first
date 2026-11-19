import SwiftUI

/// The games most worth your analysis time, ranked by what your library says:
/// unfinished analyses, losses, stronger opponents, short games, your main pool,
/// recent play. Click one to open it.
struct QueueView: View {
    let store: GameStore
    var open: (UUID) -> Void
    @State private var entries: [GameStore.QueueEntry] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Up next").font(.title2.weight(.semibold))
                    Text(explainer).font(.callout).foregroundStyle(.secondary)
                        
                }
                if entries.isEmpty {
                    ContentUnavailableView("Nothing waiting", systemImage: "checkmark.seal",
                                           description: Text(store.count == 0 ? "Import some games first." : "Every game in the library is analyzed."))
                }
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                        Button { open(e.game.id) } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 22, alignment: .trailing)
                                ColorDot(color: e.game.myColor)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text("vs \(e.game.opponent)").font(.callout.weight(.semibold))
                                        if let elo = e.game.opponentElo { Text(verbatim: "(\(elo))").font(.caption).foregroundStyle(.secondary) }
                                        Image(systemName: e.game.outcome.symbol).foregroundStyle(e.game.outcome.color).font(.caption)
                                    }
                                    Text([e.game.siteLabel, e.game.opening, formatTimeControl(e.game.timeControl),
                                          e.game.date?.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                HStack(spacing: 4) {
                                    ForEach(e.reasons, id: \.self) { r in Chip(text: r, color: chipColor(r)) }
                                }
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i < entries.count - 1 { Divider() }
                    }
                }
                .card()
            }
            .padding(20)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .navigationTitle("Up next")
        .navigationSubtitle("\(store.dueReviews().count) reviews due · \(store.summaries.filter { $0.status != .done }.count.formatted()) rapid games to analyze")
        .task(id: store.revision) { entries = store.queue() }
    }

    private var explainer: String {
        "Spaced reviews first (3, 10 and 30 days after an analysis, re-guessing its critical moments blind), then games ranked by what is most likely to teach you something: analyses you started, losses, stronger opponents, games over in under 25 moves, the slower control, and recent play."
    }

    private func chipColor(_ reason: String) -> Color {
        switch reason {
        case "loss", "review due": return Theme.error
        case "in progress": return Theme.accent
        case "stronger opponent", "under 25 moves": return Theme.critical
        default: return .secondary
        }
    }
}
