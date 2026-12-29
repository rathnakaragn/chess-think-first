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
    @State private var linesTick = 0  // forces the outline to rebuild after a prune
    @State private var watch: [WatchLine] = []
    @State private var goal = GameStore.GoalProgress(
        games: 0, current: nil, peak: nil, monthAgo: nil, streak: 0, lastDate: nil)

    struct WatchLine: Identifiable {
        let id = UUID()
        let symbol: String
        let text: String
        let color: Color
        var action: (() -> Void)? = nil
        var actionLabel: String? = nil
    }

    /// The two-minute read: what to watch for today, from your own data.
    private func buildWatch() -> [WatchLine] {
        var out: [WatchLine] = []
        let now = Date()
        let month = Calendar.current.date(byAdding: .day, value: -30, to: now)!
        let before = Calendar.current.date(byAdding: .day, value: -60, to: now)!
        // Red lights first: the rules you already made.
        if !store.redLights.isEmpty {
            out.append(
                WatchLine(
                    symbol: "octagon.fill",
                    text: store.redLights.prefix(2).map(\.text).joined(separator: " · ")
                        + (store.redLights.count > 2 ? " · +\(store.redLights.count - 2) more" : ""), color: Theme.error
                ))
        }
        // Reasons: this month against the month before.
        let recent = store.tagCounts(from: month)
        if let top = recent.first {
            let prev = store.tagCounts(from: before, to: month).first { $0.0 == top.0 }?.1 ?? 0
            let total = recent.reduce(0) { $0 + $1.1 }
            let trend =
                prev == 0
                ? ""
                : top.1 > prev ? ", up from \(prev)" : top.1 < prev ? ", down from \(prev)" : ", same as last month"
            out.append(
                WatchLine(
                    symbol: "chart.bar.fill",
                    text: "\(top.0.label): \(top.1) of your \(total) reasons in 30 days\(trend).", color: Theme.critical
                ))
        }
        // Candidates: are they getting better?
        let cNow = store.candidateStats(from: month)
        let cBefore = store.candidateStats(from: before, to: month)
        if cNow.scored >= 3 {
            let pct = Int(Double(cNow.hits) / Double(cNow.scored) * 100)
            var text = "Candidates included the game move \(pct)% of the time (\(cNow.hits) of \(cNow.scored))"
            if cBefore.scored >= 3 {
                text += ", \(Int(Double(cBefore.hits) / Double(cBefore.scored) * 100))% the month before"
            }
            out.append(WatchLine(symbol: "square.stack.3d.up", text: text + ".", color: Theme.praise))
        }
        // The line that bleeds.
        if let w = store.worstLines(limit: 1).first {
            out.append(
                WatchLine(
                    symbol: "arrow.triangle.branch",
                    text:
                        "Weakest line as \(w.color == .white ? "White" : "Black"): \(w.moves) — \(w.scorePct)% over \(w.games) games.",
                    color: Theme.error,
                    action: {
                        linesColor = w.color
                        reloadLines(color: w.color)
                    }, actionLabel: "Open in Lines"))
        }
        // The clock.
        let clock = store.clockLosses(from: month)
        if clock > 0 {
            out.append(
                WatchLine(
                    symbol: "hourglass", text: "\(clock) game\(clock == 1 ? "" : "s") lost on the clock in 30 days.",
                    color: Theme.critical))
        }
        // Next.
        if let next = store.queue(limit: 1).first {
            out.append(
                WatchLine(
                    symbol: "arrow.right.circle",
                    text: "Next: vs \(next.game.opponent) — " + next.reasons.prefix(3).joined(separator: ", ") + ".",
                    color: Theme.accent,
                    action: { open(next.game.id) }, actionLabel: "Open"))
        }
        if stats.done == 0 {
            out.insert(
                WatchLine(
                    symbol: "lightbulb",
                    text:
                        "Nothing analyzed yet. The reasons, candidate rate and lessons here fill in from your first finished games; the lines and clock come from the games themselves.",
                    color: .secondary), at: 0)
        }
        return out
    }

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
                if AppConfig.worldchessEnabled { goalCard }
                watchCard
                HStack(alignment: .top, spacing: 12) {
                    stat("Games", stats.games.formatted(), "in the library")
                    stat("Analyzed", stats.done.formatted(), "\(stats.inProgress.formatted()) in progress")
                    stat("Critical moments", stats.critical.formatted(), "flagged by you")
                    stat(
                        "Candidates",
                        candidates.scored == 0
                            ? "–" : "\(Int((Double(candidates.hits) / Double(candidates.scored) * 100).rounded()))%",
                        candidates.scored == 0
                            ? "list candidates before you look"
                            : "game move among them, \(candidates.hits.formatted()) of \(candidates.scored.formatted())"
                    )
                    stat(
                        "Improvements",
                        stats.mistakes == 0 ? "–" : "\(stats.improved.formatted()) of \(stats.mistakes.formatted())",
                        stats.mistakes == 0
                            ? "no mistakes judged yet"
                            : (stats.confirmed + stats.refuted == 0
                                ? "mistakes with a better move found"
                                : "found · checked: \(stats.confirmed) confirmed, \(stats.refuted) refuted"))
                }
                HStack(spacing: 16) {
                    Label("\(stats.analysisMinutes.formatted()) min of analysis on the timer", systemImage: "timer")
                    if stats.openQuestions > 0 {
                        Label(
                            "\(stats.openQuestions.formatted()) open question\(stats.openQuestions == 1 ? "" : "s")",
                            systemImage: "questionmark.circle")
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
            watch = buildWatch()
            goal = store.goalProgress()
        }
    }

    private func stat(_ title: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.semibold).monospacedDigit())
            // Two lines reserved, so a caption that wraps does not make its card taller than the rest.
            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// The goal line: where your worldchess rapid rating stands against Arena Grandmaster.
    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    "Goal: " + (AppConfig.goalTitle ?? "\(AppConfig.goalRating) on worldchess.com"),
                    systemImage: "trophy"
                ).font(.headline)
                HelpButton(topic: .journal)
                Spacer()
                Text("\(AppConfig.goalRating) held for \(AppConfig.goalGames) rapid games on worldchess.com")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let current = goal.current {
                let fraction = min(1, Double(current) / Double(AppConfig.goalRating))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.fill)
                        Capsule().fill(current >= AppConfig.goalRating ? Theme.praise : Theme.accent).frame(
                            width: max(6, geo.size.width * fraction))
                    }
                }
                .frame(height: 8)
                HStack(spacing: 14) {
                    Text("\(current)").font(.title3.weight(.semibold).monospacedDigit())
                    Text(
                        current >= AppConfig.goalRating
                            ? "\(goal.streak) of \(AppConfig.goalGames) games held"
                            : "\(AppConfig.goalRating - current) to go"
                    )
                    .font(.callout).foregroundStyle(current >= AppConfig.goalRating ? Theme.praise : .secondary)
                    if let m = goal.monthAgo, m != current {
                        Text("\(current > m ? "+" : "")\(current - m) in 30 days").font(.callout.monospacedDigit())
                            .foregroundStyle(current > m ? Theme.praise : Theme.error)
                    } else if goal.monthAgo != nil {
                        Text("unchanged in 30 days").font(.callout).foregroundStyle(.secondary)
                    }
                    if let p = goal.peak {
                        Text("peak \(p)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(
                        "\(goal.games.formatted()) rated games"
                            + (goal.lastDate.map { ", last \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(
                    "Arena titles are earned on worldchess.com. Set your worldchess id in Profile and download your games; your rating from each game shows here."
                )
                .font(.callout).foregroundStyle(.secondary).prose()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var watchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Watch for today", systemImage: "eye").font(.headline)
                Spacer()
                Text("two minutes before you play or analyze").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(watch) { line in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: line.symbol).foregroundStyle(line.color).frame(width: 18).padding(.top, 2)
                    Text(line.text).font(.callout).prose()
                    Spacer()
                    if let a = line.action, let label = line.actionLabel {
                        Button(label, action: a).controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var redLightsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Red lights", systemImage: "octagon.fill").font(.headline).foregroundStyle(Theme.error)
            Text(
                "Rules distilled from your lessons. Read them before you play; the ones tied to an opening also show when you open a game in it."
            )
            .font(.caption).foregroundStyle(.secondary).prose()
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
                    Button {
                        store.deleteRedLight(r.id)
                    } label: {
                        Image(systemName: "xmark").font(.caption2)
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove")
                }
            }
            HStack(spacing: 6) {
                TextField(
                    store.redLights.isEmpty
                        ? "e.g. Before a pawn break: does it help my worst piece?" : "Another rule…", text: $newRedLight
                )
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    store.addRedLight(newRedLight)
                    newRedLight = ""
                }
                Button("Add") {
                    store.addRedLight(newRedLight)
                    newRedLight = ""
                }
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
                    Text("Questions you asked and have not answered yet. A tentative answer counts.").font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(open.prefix(12)) { g in
                        Button {
                            self.open(g.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: g.outcome.symbol).foregroundStyle(g.outcome.color)
                                Text("vs \(g.opponent)").font(.callout)
                                Text("· \(g.openQuestions) open").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text(g.date?.formatted(date: .abbreviated, time: .omitted) ?? "").font(.caption)
                                    .foregroundStyle(.secondary)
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
                                LineMark(
                                    x: .value("Month", m.label), y: .value("%", c),
                                    series: .value("Series", "Game move among candidates")
                                )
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
                            Text("\(o.scorePct)%").foregroundStyle(Theme.scoreColor(pct: o.scorePct, games: o.games))
                            Text("\(o.wins) / \(o.losses)")
                            Text(o.analyzed.formatted())
                            Text(o.mistakes.formatted())
                            Text(o.topTag?.label ?? "–").foregroundStyle(.secondary).lineLimit(1)
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
                Text(
                    "Score counts a draw as half, and is coloured from \(Theme.scoreSampleMin) games on: green at 55% or more, red under 45%. Mistakes are your own ? and ?? verdicts on your moves; the reason is the tag you gave most often in that opening."
                )
                .font(.caption).foregroundStyle(.secondary).prose()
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
                HelpButton(topic: .lines)
                Spacer()
                Picker("", selection: $linesColor) {
                    Text("As White").tag(PieceColor.white)
                    Text("As Black").tag(PieceColor.black)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                .onChange(of: linesColor) { _, c in reloadLines(color: c) }
                Stepper(
                    "at least \(linesMinGames) games", value: $linesMinGames, in: 1...50,
                    step: linesMinGames >= 10 ? 5 : 1
                )
                .font(.caption)
                .onChange(of: linesMinGames) { _, _ in
                    linesRoot?.prune(minGames: linesMinGames)
                    linesTick += 1
                }
            }
            Text(
                "The first moves of your games, as a tree. Each branch: games, then your score (a draw counts half). Open a branch to see what came next. Score counts the whole game, so a line that scores badly is where to look."
            )
            .font(.caption).foregroundStyle(.secondary)
            if let root = linesRoot, let top = root.visibleChildren {
                HStack(spacing: 10) {
                    Text("Move").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("Games").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(
                        width: 56, alignment: .trailing)
                    Text("Score").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(
                        width: 48, alignment: .trailing)
                    Text("W / D / L").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(
                        width: 90, alignment: .trailing)
                }
                OutlineGroup(top, id: \.id, children: \.visibleChildren) { node in
                    HStack(spacing: 10) {
                        Text(node.label).font(.callout.monospacedDigit().weight(node.ply <= 2 ? .semibold : .regular))
                        Spacer()
                        Text(node.games.formatted()).font(.callout.monospacedDigit()).frame(
                            width: 56, alignment: .trailing)
                        Text("\(node.scorePct)%").font(.callout.monospacedDigit().weight(.medium))
                            .foregroundStyle(Theme.scoreColor(pct: node.scorePct, games: node.games))
                            .frame(width: 48, alignment: .trailing)
                        Text("\(node.wins) / \(node.draws) / \(node.losses)").font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 90, alignment: .trailing)
                    }
                    .padding(.vertical, 1)
                }
                Text(
                    "Root: \(root.games.formatted()) games as \(linesColor == .white ? "White" : "Black"), \(root.scorePct)%."
                )
                .font(.caption).foregroundStyle(.secondary)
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
                Button {
                    open(g.id)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: g.outcome.symbol).foregroundStyle(g.outcome.color).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(g.lesson).font(.callout)

                            Text(
                                "vs \(g.opponent) · \(g.outcome.label.lowercased()) · \(g.date?.formatted(date: .abbreviated, time: .omitted) ?? "")"
                            )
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
