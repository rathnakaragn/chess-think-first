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
                    HStack { Text("Up next").font(.title2.weight(.semibold)); HelpButton(topic: .upNext) }
                    Text(explainer).font(.callout).foregroundStyle(.secondary).prose()
                    // What the chip colours mean; `chipColor` below decides which reason gets which.
                    FlowLayout(spacing: 14, lineSpacing: 4) {
                        legend(Theme.error, "comes first")
                        legend(Theme.accent, "already started")
                        legend(Theme.praise, "counts for studying it")
                        legend(Theme.critical, "counts against")
                        legend(.secondary, "for information")
                    }
                    .padding(.top, 4)
                }
                if entries.isEmpty {
                    ContentUnavailableView("Nothing waiting", systemImage: "checkmark.seal",
                                           description: Text(store.count == 0 ? "Import some games first." : "Every game in the library is analyzed."))
                }
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, e in
                        Button { open(e.game.id) } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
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
                                    // Every reason, wrapping onto more lines when needed: nothing is behind a hover.
                                    FlowLayout(spacing: 4, lineSpacing: 4) {
                                        ForEach(e.reasons, id: \.self) { r in Chip(text: r, color: chipColor(r)) }
                                    }
                                    .padding(.top, 2)
                                }
                                Spacer(minLength: 0)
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
        "Spaced reviews first, then second passes, then games ranked by what is likely to teach you something, judged without an engine: decided on the board rather than on the clock, 25–60 moves, an opponent within reach, where you spent time thinking, where material swung, in the openings you play most, played recently. Losses first. Each row lists all of its reasons."
    }

    private func legend(_ color: Color, _ meaning: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(meaning).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func chipColor(_ reason: String) -> Color {
        if reason == "loss" || reason == "review due" { return Theme.error }
        if reason == "in progress" || reason.hasPrefix("second pass") { return Theme.accent }
        if reason.contains("long think") || reason.contains("material swung") || reason == "your opening" || reason == "decided on the board" { return Theme.praise }
        if reason.contains("clock") || reason == "abandoned" || reason.hasPrefix("over in") || reason == "weaker opponent" || reason == "no long thinks" { return Theme.critical }
        return .secondary
    }
}
