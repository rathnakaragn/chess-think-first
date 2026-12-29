import SwiftUI

/// Your thinking about the current position, the analysis protocol for the
/// game, and the game-level notes — three tabs under the move list.
struct NotesPane: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $model.panel) {
                ForEach(AnalysisModel.Panel.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            ScrollView {
                switch model.panel {
                case .think: ThinkForm(model: model)
                case .notes: NotesOverview(model: model) { model.panel = .think }
                case .game: GameForm(model: model)
                }
            }
        }
    }
}

/// Candidates, threats, plan, your assessment — then, once you have looked at
/// the move actually played, your verdict on it and why it went wrong.
private struct ThinkForm: View {
    @Bindable var model: AnalysisModel
    @State private var showOpponentVerdict = false

    private var think: Binding<ThinkNote> {
        Binding(get: { model.think }, set: { model.think = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.atRoot {
                rootSection
            } else if model.currentStep == .play {
                playThroughSection
            } else if model.isMyTurn {
                myTurnSection
            } else {
                afterMyMoveSection
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // The game has not started: a note, and the rules that apply to it.
    private var rootSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Before the game").font(.headline)
                Spacer()
                Text("→ or space to replay").font(.caption).foregroundStyle(.secondary)
            }
            if !model.redLights.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Red lights", systemImage: "octagon.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.error)
                    ForEach(model.redLights.prefix(6)) { r in
                        Text("• \(r.text)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            NoteField(title: "Game notes", symbol: "doc.text", text: $model.impressions,
                      placeholder: "First impressions, where it turned…", template: AnalysisModel.gameTemplate, minHeight: 120,
                      focusToken: model.noteFocusToken,
                      onNavigate: { step in if step > 0 { model.forward() } else { model.back() }; model.focusNote() })
        }
    }

    // First pass: watch, mark where it turned, write a line. Candidates, verdicts and
    // reasons belong to "Think and judge" and stay out of the way until this step is done.
    private var playThroughSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Play through").font(.headline)
                HelpButton(topic: .steps)
                Spacer()
                Text("→ or space to play on").font(.caption).foregroundStyle(.secondary)
            }
            Text("Watch the game once without judging it. Mark the positions where it turned and move on.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Toggle(isOn: Binding(get: { model.revisit }, set: { _ in model.toggleRevisit() })) {
                    Label(model.revisit ? "Marked to come back to" : "Come back to this position", systemImage: model.revisit ? "bookmark.fill" : "bookmark")
                }
                .toggleStyle(.button).controlSize(.small)
                .tint(model.revisit ? Theme.accent : .secondary)
                .help("Mark this position for the second pass (R)")
                if !model.revisitIDs.isEmpty {
                    Text("\(model.revisitIDs.count) marked").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            NoteField(title: "Game notes", symbol: "doc.text", text: $model.impressions,
                      placeholder: "First impressions, where it turned…", template: AnalysisModel.gameTemplate, minHeight: 120,
                      focusToken: model.noteFocusToken,
                      onNavigate: { step in if step > 0 { model.forward() } else { model.back() }; model.focusNote() })
            Text("Candidates, verdicts and reasons come in “Think and judge”. Press Done above when you have watched the game.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // Your decision: think before you look.
    private var myTurnSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Your move \((model.node.ply + 2) / 2)").font(.headline)
                HelpButton(topic: .candidates)
                Spacer()
                Text(model.hideFuture && model.canForward ? "→ reveals what you played" : "")
                    .font(.caption).foregroundStyle(.secondary)
            }
            transitionPrompt
            candidatesSection
            NoteField(title: "Thinking", symbol: "note.text", text: $model.comment,
                      placeholder: "Why these candidates; the opponent's threats; your plan. ## heading · - list · **bold**",
                      template: AnalysisModel.positionTemplate, minHeight: 130,
                      focusToken: model.noteFocusToken,
                      onNavigate: { step in if step > 0 { model.forward() } else { model.back() }; model.focusNote() },
                      onExpand: { model.largeNote = true })
            assessmentRow
            DisclosureGroup(isExpanded: $showOpponentVerdict) {
                verdictBlock(title: "Opponent's move \(model.node.san)").padding(.top, 6)
            } label: {
                HStack(spacing: 6) {
                    Text("Opponent played \(model.node.label(withNumber: true))").font(.caption).foregroundStyle(.secondary)
                    if let v = model.verdict { Chip(text: v.symbol, color: v.color) }
                    if model.critical { Chip(text: "critical", color: Theme.critical) }
                }
            }
            .font(.caption)
        }
    }

    // You just played: judge it first, then think about what the opponent wants.
    private var afterMyMoveSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            verdictBlock(title: "You played \(model.node.label(withNumber: true))")
            Divider()
            transitionPrompt
            HStack {
                Text("Opponent to move").font(.subheadline.weight(.medium))
                Spacer()
                Text("what does this threaten?").font(.caption).foregroundStyle(.secondary)
            }
            NoteField(title: "Thinking", symbol: "note.text", text: $model.comment,
                      placeholder: "What the opponent wants next; anything about \(model.node.san).",
                      minHeight: 90,
                      focusToken: model.noteFocusToken,
                      onNavigate: { step in if step > 0 { model.forward() } else { model.back() }; model.focusNote() },
                      onExpand: { model.largeNote = true })
            assessmentRow
        }
    }

    @ViewBuilder private var transitionPrompt: some View {
        if let t = model.transitionHere {
            let assessed = model.think.assessment != .unsure
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: assessed ? "checkmark.circle.fill" : "scalemass.fill")
                    .foregroundStyle(assessed ? Theme.praise : Theme.critical)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.label).font(.subheadline.weight(.semibold))
                    Text(t.question).font(.caption).foregroundStyle(.secondary)
                    if t == .commitment {
                        Text("Material for you: " + model.materialLine(from: model.current))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .help("Mine minus theirs in pawn units, before the move and after each of the next four plies")
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((assessed ? Theme.praise : Theme.critical).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        if model.isUnevaluatedLeaf(model.current) {
            Label("This line ends here without an evaluation. Give it a symbol or a sentence, or delete it.", systemImage: "questionmark.diamond")
                .font(.caption).foregroundStyle(Theme.critical)
        }
    }

    private var assessmentRow: some View {
        HStack(spacing: 10) {
            Label("My assessment", systemImage: "scalemass").font(.subheadline.weight(.medium))
            Picker("", selection: think.assessment) {
                ForEach(Assessment.allCases) { a in Text("\(a.symbol)  \(a.label)").tag(a) }
            }
            .labelsHidden()
            .frame(maxWidth: 240)
            Spacer()
        }
    }

    /// Verdict on the current move, with what you listed before it, the improvement when
    /// it is a mistake, and why it went wrong.
    private func verdictBlock(title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: "checkmark.seal").font(.subheadline.weight(.medium))
                Spacer()
                Toggle(isOn: Binding(get: { model.critical }, set: { _ in model.toggleCritical() })) {
                    Label("Critical", systemImage: "flag")
                }
                .toggleStyle(.button).controlSize(.small).tint(Theme.critical)
            }
            if let was = model.currentMoveWasCandidate {
                HStack(spacing: 6) {
                    Image(systemName: was ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(was ? Theme.praise : Theme.critical)
                    Text("Your candidates were \(model.candidatesBeforeCurrent.joined(separator: ", ")).")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(was ? "Among them." : "Not among them.").font(.caption).foregroundStyle(was ? Theme.praise : Theme.critical)
                }
            } else if model.currentIsMyMove {
                Text("No candidates were listed before this move.").font(.caption).foregroundStyle(.tertiary)
            }
            HStack(spacing: 4) {
                ForEach(MoveVerdict.ordered) { v in
                    Button {
                        model.verdict = model.verdict == v ? nil : v
                    } label: {
                        VStack(spacing: 1) {
                            Text(v.symbol).font(.callout.weight(.semibold).monospaced())
                            Text(v.label.split(separator: " ").first.map(String.init) ?? "").font(.system(size: 9))
                        }
                        .frame(minWidth: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(model.verdict == v ? v.color : .secondary)
                    .controlSize(.small)
                    .help(v.label)
                }
                Spacer()
            }
            if model.verdict?.isError == true {
                improvementSection
                Text("Why did it go wrong?").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                ForEach(MistakeTag.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.rawValue).font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        FlowLayout(spacing: 4, lineSpacing: 4) {
                            ForEach(MistakeTag.tags(in: group)) { tag in
                                let on = model.tags.contains(tag)
                                Button(tag.label) { model.toggleTag(tag) }
                                    .buttonStyle(.bordered)
                                    .tint(on ? Theme.accent : .secondary)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
    }

    /// A mistake needs a better move: pick a line already looked at, or play one.
    private var improvementSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Better was", systemImage: "arrow.turn.up.right").font(.subheadline.weight(.medium))
                Spacer()
                if model.enteringImprovement {
                    Button("Cancel") { model.cancelImprovementEntry() }.controlSize(.small)
                } else {
                    Button { model.beginImprovementFromBoard() } label: {
                        Label("Play it on the board", systemImage: "plus.square.on.square")
                    }
                    .controlSize(.small)
                    .help("The board goes to the position before this move; the move you play becomes the improvement")
                }
            }
            if model.enteringImprovement {
                Text("Play the better move on the board.").font(.caption).foregroundStyle(Theme.accent)
            }
            let alts = model.alternativeLines
            if alts.isEmpty, model.improvement == nil {
                Text("No alternative looked at yet. A move is only a mistake if a better one existed — find it first.")
                    .font(.caption).foregroundStyle(Theme.critical)
            } else {
                FlowLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(alts) { a in
                        let chosen = model.improvement?.uci == a.uci
                        Button {
                            model.chooseImprovement(chosen ? nil : a.uci)
                        } label: {
                            Label(a.san, systemImage: chosen ? "checkmark.circle.fill" : "circle")
                                .font(.callout.weight(chosen ? .semibold : .regular))
                        }
                        .buttonStyle(.bordered)
                        .tint(chosen ? Theme.praise : .secondary)
                        .controlSize(.small)
                        .help(chosen ? "This is the improvement. Click to clear." : "Mark \(a.san) as the better move")
                    }
                }
                if let imp = model.improvement {
                    HStack(spacing: 6) {
                        Text("Instead of \(model.node.san), \(imp.san).").font(.caption).foregroundStyle(Theme.praise)
                        Button("Look at it") { model.exploreImprovement() }.buttonStyle(.link).font(.caption)
                    }
                    TextField("Why is it better? One sentence, or a line that ends in an evaluation.",
                              text: Binding(get: { model.improvementWhy }, set: { model.improvementWhy = $0 }), axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...4)
                    HStack(spacing: 6) {
                        Text("Checked elsewhere later?").font(.caption).foregroundStyle(.secondary)
                        Picker("", selection: Binding(get: { model.improvementCheck }, set: { model.improvementCheck = $0 })) {
                            Text("Not yet").tag(ImprovementCheck?.none)
                            ForEach(ImprovementCheck.allCases) { c in Text(c.label).tag(ImprovementCheck?.some(c)) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240)
                        .help("Only after the lesson is written: did an engine or a stronger player agree that \(imp.san) was better? The app never checks — you record it.")
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private var candidatesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Candidate moves", systemImage: "square.stack.3d.up").font(.subheadline.weight(.medium))
                Spacer()
                Toggle(isOn: $model.enteringCandidates) {
                    Label(model.enteringCandidates ? "Playing adds candidates" : "Add from board", systemImage: "plus.square.on.square")
                }
                .toggleStyle(.button).controlSize(.small)
                .tint(model.enteringCandidates ? Theme.accent : .secondary)
                .help("While on, moves you play on the board are listed here instead of being played (⌘K)")
                .disabled(model.gameOver != nil)
            }
            if model.candidates.isEmpty {
                Text(model.enteringCandidates ? "Play each move you would consider on the board." : "Nothing listed yet. Turn on “Add from board”, then play the moves you would consider.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(model.candidates) { c in
                        HStack(spacing: 2) {
                            Button(c.san) { model.exploreCandidate(c.uci) }
                                .buttonStyle(.plain)
                                .font(.callout.weight(.semibold))
                                .help("Look at \(c.san) on the board")
                            Button { model.removeCandidate(c.uci) } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Remove")
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.14), in: Capsule())
                    }
                }
                if let hit = model.candidateHitHere, !model.hideFuture {
                    Label(hit ? "The game move is among them." : "The game move is not among them.",
                          systemImage: hit ? "checkmark.circle.fill" : "xmark.circle")
                        .font(.caption).foregroundStyle(hit ? Theme.praise : Theme.critical)
                }
            }
        }
    }

}

/// Every note in the game, first line each; click to jump to the position.
private struct NotesOverview: View {
    @Bindable var model: AnalysisModel
    var goToThink: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Notes in this game").font(.headline)
                Spacer()
                Button { model.copyMarkdown() } label: { Label("Copy as Markdown", systemImage: "doc.on.doc") }
                    .controlSize(.small).help("The whole game's notes as one Markdown text")
            }
            let entries = model.notesOverview
            if entries.isEmpty {
                Text("Nothing written yet. Press Return on the board to start a note on the current position.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(entries) { e in
                Button {
                    model.go(to: e.id)
                    goToThink()
                    model.focusNote()
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Text(e.label).font(.callout.weight(.semibold).monospacedDigit()).frame(width: 90, alignment: .leading)
                        Text(e.firstLine.isEmpty ? "…" : e.firstLine).font(.callout).lineLimit(2).foregroundStyle(.primary)
                        Spacer()
                        if !e.mainLine { Chip(text: "variation", color: .secondary) }
                        if e.id == model.current { Image(systemName: "arrow.left").font(.caption).foregroundStyle(Theme.accent) }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
            }
            if !model.game.impressions.isEmpty {
                Text("Game notes").font(.subheadline.weight(.medium)).padding(.top, 4)
                Text(model.game.impressions).font(.callout).foregroundStyle(.secondary).lineLimit(6)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The game: lesson and done; facts; and, under More, the optional parts of the method.
private struct GameForm: View {
    @Bindable var model: AnalysisModel
    @State private var newQuestion = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            lessonSection
            factsSection
            Label("More from the method", systemImage: "book").font(.subheadline.weight(.medium))
            more("Questions", count: model.questions.count, open: model.game.openQuestions, symbol: "questionmark.circle") { questionsSection }
            more("Transitions", count: model.transitions.count, open: model.transitions.count - model.transitionsAssessed, symbol: "scalemass") { transitionsSection }
            more("Second pass", count: model.revisitIDs.count + model.unevaluatedIDs.count, open: model.revisitIDs.count + model.unevaluatedIDs.count, symbol: "bookmark") { secondPassSection }
            more("Critical moments", count: model.criticalIDs.count, open: 0, symbol: "flag") { criticalSection }
            more("After the check", count: 0, open: 0, symbol: "checkmark.shield") { afterCheckSection }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @State private var opened: Set<String> = []

    /// One collapsed row per optional part, with what is waiting in it.
    private func more<Content: View>(_ title: String, count: Int, open: Int, symbol: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { opened.contains(title) }, set: { if $0 { opened.insert(title) } else { opened.remove(title) } })) {
            content().padding(.top, 6).padding(.leading, 4)
        } label: {
            HStack(spacing: 6) {
                Label(title, systemImage: symbol).font(.callout)
                Spacer()
                if open > 0 { Chip(text: "\(open) open", color: Theme.critical) }
                else if count > 0 { Chip(text: "\(count)", color: .secondary) }
            }
        }
    }

    private var lessonSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack { Label("Lesson", systemImage: "lightbulb").font(.headline); HelpButton(topic: .lesson) }
            MarkdownEditor(text: $model.lesson, placeholder: "One sentence you can apply next game…", minHeight: 40, autoGrow: true,
                           focusToken: model.lessonFocusToken)
                .background(Theme.cardFill)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
            if !model.game.lesson.isEmpty {
                HStack(spacing: 8) {
                    Text("Make it a red light:").font(.caption).foregroundStyle(.secondary)
                    Button("General") { model.makeRedLight(forOpening: false) }.controlSize(.small)
                    Button("In the \(model.openingFamilyName)") { model.makeRedLight(forOpening: true) }.controlSize(.small)
                        .disabled(model.game.opening == nil)
                }
                .help("A rule you will see before you play, and when you open a game in this opening")
            }
            HStack {
                if model.status == .done {
                    Label("Analyzed\(model.game.analyzedAt.map { " " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "")" +
                          (model.game.reviewDue.map { " · review \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""),
                          systemImage: "checkmark.seal.fill")
                        .font(.callout).foregroundStyle(Theme.praise)
                } else {
                    let open = model.unevaluatedIDs.count
                    let rev = model.revisitIDs.count
                    if open + rev > 0 {
                        Text([rev > 0 ? "\(rev) to revisit" : nil, open > 0 ? "\(open) line\(open == 1 ? "" : "s") unevaluated" : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Theme.critical)
                    }
                    Spacer()
                    Button { model.markAnalyzed() } label: { Label("Mark analyzed", systemImage: "checkmark.seal") }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.game.lesson.isEmpty)
                        .help(model.game.lesson.isEmpty ? "Write the lesson first" : "Done — the game comes back for a review in 3 days")
                }
            }
        }
    }

    private var factsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(model.game.white) – \(model.game.black)").font(.subheadline.weight(.semibold))
            HStack(spacing: 6) {
                Image(systemName: model.game.outcome.symbol).foregroundStyle(model.game.outcome.color)
                Text("\(model.game.outcome.label) (\(model.game.result))")
                if let t = model.game.headers.termination { Text("· \(t)").foregroundStyle(.secondary).lineLimit(1) }
            }
            .font(.caption)
            HStack(spacing: 6) {
                if let o = model.game.opening { Text(o) }
                if let eco = model.game.headers.eco { Text("· \(eco)") }
                if let tc = formatTimeControl(model.game.headers.timeControl) { Label(tc, systemImage: "clock") }
                if let d = model.game.date { Text("· \(d.formatted(date: .abbreviated, time: .shortened))") }
                Text("· \(model.game.siteLabel)")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// One or two questions, a timer against the budget, a tentative answer each.
    private var questionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Questions").font(.headline)
                HelpButton(topic: .questions)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let secs = model.analysisSeconds
                    let over = secs > AnalysisModel.budgetMinutes * 60
                    Text("\(secs / 60) of \(AnalysisModel.budgetMinutes) min")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(over ? Theme.critical : .secondary)
                        .help(over ? "Over the budget for a rapid game — wrap up with tentative answers" : "Time on this game's analysis")
                }
                Button { model.toggleTimer() } label: {
                    Label(model.timerRunning ? "Pause" : "Start", systemImage: model.timerRunning ? "pause.fill" : "play.fill")
                }
                .controlSize(.small)
                .tint(model.timerRunning ? Theme.accent : nil)
                .help("Analysis timer (⌘T)")
            }
            Text("What do you want to know about this game? One or two questions. Finish each with a tentative answer, even if you are not sure.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(model.questions) { q in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: q.isAnswered ? "checkmark.circle.fill" : "questionmark.circle")
                            .foregroundStyle(q.isAnswered ? Theme.praise : Theme.accent).padding(.top, 3)
                        TextField("Question", text: Binding(get: { q.text }, set: { model.setQuestion(q.id, text: $0) }), axis: .vertical)
                            .textFieldStyle(.plain).font(.callout.weight(.medium)).lineLimit(1...3)
                        Button { model.removeQuestion(q.id) } label: { Image(systemName: "xmark").font(.caption2) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove")
                    }
                    MarkdownEditor(text: Binding(get: { q.answer }, set: { model.setQuestion(q.id, answer: $0) }),
                                   placeholder: "Tentative answer…", minHeight: 48, fontSize: 14, autoGrow: true)
                        .background(Theme.cardFill)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
                        .padding(.leading, 22)
                }
            }
            HStack(spacing: 6) {
                TextField(model.questions.isEmpty ? "e.g. Was 14.Nxe5 sound? What should I do after …Nd4?" : "Another question…",
                          text: $newQuestion)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.addQuestion(newQuestion); newQuestion = "" }
                Button("Add") { model.addQuestion(newQuestion); newQuestion = "" }
                    .disabled(newQuestion.trimmingCharacters(in: .whitespaces).isEmpty || model.questions.count >= 3)
            }
            if model.questions.count >= 3 {
                Text("Three is plenty for one game. Answer these before asking more.").font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }

    private var transitionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Transitions to evaluate", systemImage: "scalemass").font(.subheadline.weight(.medium))
            Text("Out of the opening, a commitment you cannot take back, into the endgame: give an assessment there.")
                .font(.caption).foregroundStyle(.secondary)
            let ts = model.transitions
            if ts.isEmpty { Text("None found in this game.").font(.caption).foregroundStyle(.tertiary) }
            ForEach(Array(ts.enumerated()), id: \.offset) { _, t in
                if let n = model.tree[t.id] {
                    let a = n.think?.assessment ?? .unsure
                    Button { model.go(to: t.id); model.panel = .think } label: {
                        HStack(spacing: 6) {
                            Image(systemName: a == .unsure ? "circle" : "checkmark.circle.fill").foregroundStyle(a == .unsure ? Color.secondary : Theme.praise)
                            Text(t.kind.label).font(.callout)
                            Text("after \(n.label(withNumber: true))").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(a == .unsure ? "not assessed" : a.symbol).font(.caption.monospaced()).foregroundStyle(a == .unsure ? Theme.critical : .primary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var secondPassSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Second pass", systemImage: "bookmark").font(.subheadline.weight(.medium))
            Text("Ideally after sleeping on it: the positions you marked R, and lines that end without an evaluation.")
                .font(.caption).foregroundStyle(.secondary)
            let revisits = model.revisitIDs
            let open = model.unevaluatedIDs
            if revisits.isEmpty && open.isEmpty { Text("Nothing waiting.").font(.caption).foregroundStyle(.tertiary) }
            ForEach(revisits, id: \.self) { id in
                if let n = model.tree[id] {
                    Button { model.go(to: id); model.panel = .think } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bookmark.fill").foregroundStyle(Theme.accent)
                            Text(n.label(withNumber: true)).font(.callout)
                            if !n.comment.isEmpty { Text(n.comment.split(whereSeparator: \.isNewline).first.map(String.init) ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !open.isEmpty {
                Button { model.nextUnevaluated(); model.panel = .think } label: {
                    Label("\(open.count) line\(open.count == 1 ? "" : "s") end\(open.count == 1 ? "s" : "") without an evaluation", systemImage: "questionmark.diamond")
                        .font(.callout).foregroundStyle(Theme.critical)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var criticalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Critical moments", systemImage: "flag.fill").font(.subheadline.weight(.medium))
            let ids = model.criticalIDs
            if ids.isEmpty { Text("None flagged. Press M on a position that decided something.").font(.caption).foregroundStyle(.tertiary) }
            ForEach(ids, id: \.self) { id in
                if let n = model.tree[id] {
                    Button { model.go(to: id); model.panel = .think } label: {
                        HStack(spacing: 6) {
                            Text(n.label(withNumber: true)).font(.callout.weight(.medium))
                            if let v = n.verdict { Text(v.label).font(.caption).foregroundStyle(v.color) }
                            if !n.tags.isEmpty { Text(n.tags.map(\.label).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            Spacer()
                            if !model.tree.isMainLine(id) { Chip(text: "variation", color: .secondary) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var afterCheckSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("After the check", systemImage: "checkmark.shield").font(.subheadline.weight(.medium))
            Text("Only once the lesson is written: check your lines elsewhere, then note what changed under “After the check” in the game notes, and mark each improvement confirmed or refuted in Think.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

}
