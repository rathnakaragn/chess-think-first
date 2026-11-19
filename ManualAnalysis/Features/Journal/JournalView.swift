import Charts
import SwiftUI

/// What your own analysis says about you, across every game: how much is done,
/// where your mistakes cluster (by your tags), how often you find your own
/// moves blind, and every lesson in one place.
struct JournalView: View {
    let store: GameStore
    var open: (UUID) -> Void
    @State private var stats = GameStore.Stats()
    @State private var tagCounts: [(MistakeTag, Int)] = []
    @State private var verdicts: [MoveVerdict: Int] = [:]
    @State private var candidates = GameStore.CandidateStats()
    @State private var months: [GameStore.MonthStat] = []
    @State private var openings: [GameStore.OpeningStat] = []
    @State private var linesColor: PieceColor = .white
    @State private var linesRoot: GameStore.LineNode?
    @State private var linesMinGames = 5
    @State private var linesTick = 0      // forces the outline to rebuild after a prune

    private func reloadLines(color: PieceColor) {
        let root = store.lines(as: color)
        root.prune(minGames: linesMinGames)
        linesRoot = root
        linesTick += 1
    }
    @State private var newRedLight = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                HStack(alignment: .top, spacing: 12) {
                    stat("Games", stats.games.formatted(), "in the library")
                    stat("Analyzed", stats.done.formatted(), "\(stats.inProgress.formatted()) in progress")
                    stat("Critical moments", stats.critical.formatted(), "flagged by you")
                    stat("Candidates", candidates.scored == 0 ? "–" : "\(Int((Double(candidates.hits) / Double(candidates.scored) * 100).rounded()))%",
                         candidates.scored == 0 ? "list candidates before you look" : "game move among them, \(candidates.hits.formatted()) of \(candidates.scored.formatted())")
                    stat("Improvements", stats.mistakes == 0 ? "–" : "\(stats.improved.formatted()) of \(stats.mistakes.formatted())",
                         stats.mistakes == 0 ? "no mistakes judged yet"
                         : (stats.confirmed + stats.refuted == 0 ? "mistakes with a better move found" : "found · checked: \(stats.confirmed) confirmed, \(stats.refuted) refuted"))
                }
                HStack(spacing: 16) {
                    Label("\(stats.analysisMinutes.formatted()) min of analysis on the timer", systemImage: "timer")
                    if stats.openQuestions > 0 {
                        Label("\(stats.openQuestions.formatted()) open question\(stats.openQuestions == 1 ? "" : "s")", systemImage: "questionmark.circle")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)

                redLightsCard
                questionsCard
                monthsCard
                openingsCard
                linesCard

                tagsCard
                verdictsCard
                lessonsCard
            }
            .padding(20)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .navigationTitle("Journal")
        .navigationSubtitle("Your own findings, no engine")
        .task(id: store.revision) {
            stats = store.stats()
            tagCounts = store.tagCounts()
            verdicts = store.verdictCounts()
            candidates = store.candidateStats()
            months = store.monthly()
            openings = store.byOpening()
            reloadLines(color: linesColor)
        }
    }

    private func stat(_ title: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.semibold).monospacedDigit())
            Text(sub).font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var redLightsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Red lights", systemImage: "octagon.fill").font(.headline).foregroundStyle(Theme.error)
            Text("Rules distilled from your lessons. Read them before you play; the ones tied to an opening also show when you open a game in it.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(store.redLights) { r in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "octagon.fill").foregroundStyle(Theme.error).font(.caption).padding(.top, 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text).font(.callout)
                        HStack(spacing: 6) {
                            Text(r.opening ?? "General").font(.caption).foregroundStyle(.secondary)
                            if let g = r.gameId, let s = store.summary(g) {
                                Button("vs \(s.opponent)") { open(g) }.buttonStyle(.link).font(.caption)
                            }
                        }
                    }
                    Spacer()
                    Button { store.deleteRedLight(r.id) } label: { Image(systemName: "xmark").font(.caption2) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove")
                }
            }
            HStack(spacing: 6) {
                TextField(store.redLights.isEmpty ? "e.g. Before a pawn break: does it help my worst piece?" : "Another rule…", text: $newRedLight)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { store.addRedLight(newRedLight); newRedLight = "" }
                Button("Add") { store.addRedLight(newRedLight); newRedLight = "" }
                    .disabled(newRedLight.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var questionsCard: some View {
        let open = store.withOpenQuestions()
        return Group {
            if !open.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Open questions", systemImage: "questionmark.circle").font(.headline)
                    Text("Questions you asked and have not answered yet. A tentative answer counts.").font(.caption).foregroundStyle(.secondary)
                    ForEach(open.prefix(12)) { g in
                        Button { self.open(g.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: g.outcome.symbol).foregroundStyle(g.outcome.color)
                                Text("vs \(g.opponent)").font(.callout)
                                Text("· \(g.openQuestions) open").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(g.date?.formatted(date: .abbreviated, time: .omitted) ?? "").font(.caption).foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .card()
            }
        }
    }

    private var monthsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("By month", systemImage: "calendar").font(.headline)
            if months.isEmpty {
                Text("Nothing yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                let series = months.reversed().filter { $0.candPct != nil }
                if series.count >= 2 {
                    Chart {
                        ForEach(series) { m in
                            if let c = m.candPct {
                                LineMark(x: .value("Month", m.label), y: .value("%", c), series: .value("Series", "Game move among candidates"))
                                    .foregroundStyle(by: .value("Series", "Game move among candidates"))
                                PointMark(x: .value("Month", m.label), y: .value("%", c))
                                    .foregroundStyle(by: .value("Series", "Game move among candidates"))
                            }
                        }
                    }
                    .chartYScale(domain: 0...100)
                    .chartForegroundStyleScale(["Game move among candidates": Theme.praise])
                    .chartLegend(position: .top, alignment: .leading)
                    .frame(height: 160)
                }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    GridRow {
                        Text("Month").gridColumnAlignment(.leading)
                        Text("Games").gridColumnAlignment(.trailing)
                        Text("Analyzed").gridColumnAlignment(.trailing)
                        Text("Critical").gridColumnAlignment(.trailing)
                        Text("My mistakes").gridColumnAlignment(.trailing)
                        Text("Candidates").gridColumnAlignment(.trailing)
                        Text("Most common reason").gridColumnAlignment(.leading)
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Divider()
                    ForEach(months) { m in
                        GridRow {
                            Text(m.label)
                            Text(m.games.formatted())
                            Text(m.analyzed.formatted())
                            Text(m.critical.formatted())
                            Text(m.mistakes.formatted())
                            Text(m.candPct.map { "\(Int($0.rounded()))%" } ?? "–")
                            Text(m.topTag?.label ?? "–").foregroundStyle(.secondary).lineLimit(1)
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
            }
        }
        .card()
    }

    private var openingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("By opening", systemImage: "book").font(.headline)
            if openings.isEmpty {
                Text("Nothing yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    GridRow {
                        Text("Opening").gridColumnAlignment(.leading)
                        Text("Games").gridColumnAlignment(.trailing)
                        Text("Score").gridColumnAlignment(.trailing)
                        Text("W / L").gridColumnAlignment(.trailing)
                        Text("Analyzed").gridColumnAlignment(.trailing)
                        Text("My mistakes").gridColumnAlignment(.trailing)
                        Text("Most common reason").gridColumnAlignment(.leading)
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Divider()
                    ForEach(openings) { o in
                        GridRow {
                            Text(o.family).lineLimit(1)
                            Text(o.games.formatted())
                            Text("\(o.scorePct)%").foregroundStyle(o.scorePct >= 50 ? Theme.praise : Theme.error)
                            Text("\(o.wins) / \(o.losses)")
                            Text(o.analyzed.formatted())
                            Text(o.mistakes.formatted())
                            Text(o.topTag?.label ?? "–").foregroundStyle(.secondary).lineLimit(1)
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
                Text("Score counts a draw as half. Mistakes are your own ? and ?? verdicts on your moves; the reason is the tag you gave most often in that opening.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Your repertoire as a tree: every branch with its games and your score.
    private var linesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Lines", systemImage: "arrow.triangle.branch").font(.headline)
                Spacer()
                Picker("", selection: $linesColor) {
                    Text("As White").tag(PieceColor.white)
                    Text("As Black").tag(PieceColor.black)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                .onChange(of: linesColor) { _, c in reloadLines(color: c) }
                Stepper("at least \(linesMinGames) games", value: $linesMinGames, in: 1...50, step: linesMinGames >= 10 ? 5 : 1)
                    .font(.caption)
                    .onChange(of: linesMinGames) { _, _ in linesRoot?.prune(minGames: linesMinGames); linesTick += 1 }
            }
            Text("The first moves of your games, as a tree. Each branch: games, then your score (a draw counts half). Open a branch to see what came next. Score counts the whole game, so a line that scores badly is where to look.")
                .font(.caption).foregroundStyle(.secondary)
            if let root = linesRoot, let top = root.visibleChildren {
                HStack(spacing: 10) {
                    Text("Move").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("Games").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                    Text("Score").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                    Text("W / D / L").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
                }
                OutlineGroup(top, id: \.id, children: \.visibleChildren) { node in
                    HStack(spacing: 10) {
                        Text(node.label).font(.callout.monospacedDigit().weight(node.ply <= 2 ? .semibold : .regular))
                        Spacer()
                        Text(node.games.formatted()).font(.callout.monospacedDigit()).frame(width: 56, alignment: .trailing)
                        Text("\(node.scorePct)%").font(.callout.monospacedDigit().weight(.medium))
                            .foregroundStyle(node.scorePct >= 55 ? Theme.praise : node.scorePct < 45 ? Theme.error : Color.primary)
                            .frame(width: 48, alignment: .trailing)
                        Text("\(node.wins) / \(node.draws) / \(node.losses)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 90, alignment: .trailing)
                    }
                    .padding(.vertical, 1)
                }
                Text("Root: \(root.games.formatted()) games as \(linesColor == .white ? "White" : "Black"), \(root.scorePct)%.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .id(linesTick)
            } else {
                Text("No lines with that many games yet.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var tagsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Why my moves go wrong", systemImage: "chart.bar.fill").font(.headline)
            let counts = tagCounts
            if counts.isEmpty {
                Text("Mark a move ?, ?! or ?? in a game and pick a reason; the reasons add up here.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                let maxCount = counts.first?.1 ?? 1
                ForEach(counts, id: \.0) { tag, count in
                    HStack(spacing: 10) {
                        Text(tag.label).font(.callout).frame(width: 190, alignment: .leading)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Theme.accent.opacity(0.75))
                                .frame(width: max(4, geo.size.width * CGFloat(count) / CGFloat(maxCount)))
                        }
                        .frame(height: 14)
                        Text("\(count)").font(.callout.monospacedDigit()).frame(width: 30, alignment: .trailing)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var verdictsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("My verdicts on my own moves", systemImage: "checkmark.seal").font(.headline)
            let counts = verdicts
            if counts.isEmpty {
                Text("Nothing judged yet.").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(MoveVerdict.ordered) { v in
                        if let c = counts[v] { Chip(text: "\(c) \(v.symbol) \(v.label.lowercased())", color: v.color) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var lessonsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Lessons", systemImage: "lightbulb").font(.headline)
            let withLesson = store.lessons()
            if withLesson.isEmpty {
                Text("Finish a game's protocol and the lesson lands here. Reread this list before you play.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(withLesson) { g in
                Button { open(g.id) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: g.outcome.symbol).foregroundStyle(g.outcome.color).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.lesson).font(.callout)
                                
                            Text("vs \(g.opponent) · \(g.outcome.label.lowercased()) · \(g.date?.formatted(date: .abbreviated, time: .omitted) ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if g.id != withLesson.last?.id { Divider() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}
