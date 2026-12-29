import AppKit
import SwiftUI

/// The analysis screen: board on the left, move tree and your notes on the right.
/// ← → step, ↑ ↓ jump to start / end, Esc back to the main line, F flips,
/// H hides / shows what comes next, M flags a critical moment. The Game menu
/// mirrors all of it with ⌘ shortcuts.
struct AnalysisView: View {
    @Bindable var model: AnalysisModel
    @FocusState private var focused: Bool
    @AppStorage(AppConfig.showMaterialKey) private var showMaterial = false
    @State private var confirmDelete = false
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        HSplitView {
            boardColumn
                .frame(minWidth: 460, idealWidth: 680, maxWidth: .infinity)
            Group {
                if model.largeNote {
                    LargeNoteView(model: model)
                } else {
                    VStack(spacing: 0) {
                        StepStrip(model: model)
                        Divider()
                        VSplitView {
                            MoveTreePane(model: model, confirmDelete: $confirmDelete) { focused = true }
                                .frame(minHeight: 110, idealHeight: model.treeIdealHeight)
                            NotesPane(model: model)
                                .frame(minHeight: 260, idealHeight: 600)
                        }
                    }
                }
            }
            .frame(minWidth: 340, idealWidth: model.largeNote ? 560 : 420, maxWidth: model.largeNote ? 760 : 600)
            .background(Theme.cardFill)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .focusedSceneValue(\.analysisModel, model)
        .onKeyPress(.leftArrow, phases: .down) { press in
            if press.modifiers.contains(.option) { model.previousDecision() } else { model.back() }
            return .handled
        }
        .onKeyPress(.rightArrow, phases: .down) { press in
            if press.modifiers.contains(.option) { model.nextDecision() } else { model.forward() }
            return .handled
        }
        .onKeyPress(.space) { model.toggleAutoplay(); return .handled }
        .onKeyPress(.upArrow) { model.toStart(); return .handled }
        .onKeyPress(.downArrow) { model.toEnd(); return .handled }
        .onKeyPress(.escape) {
            if model.enteringImprovementFor != nil { model.cancelImprovementEntry() }
            else if model.largeNote { model.largeNote = false }
            else { model.exitVariation() }
            return .handled
        }
        .onKeyPress(.return) { model.focusNote(); return .handled }
        .onKeyPress(characters: .init(charactersIn: "fF")) { _ in model.flipped.toggle(); return .handled }
        .onKeyPress(characters: .init(charactersIn: "hH")) { _ in model.hideFuture.toggle(); return .handled }
        .onKeyPress(characters: .init(charactersIn: "mM")) { _ in model.toggleCritical(); return .handled }
        .onKeyPress(characters: .init(charactersIn: "vV")) { _ in model.nextVariation(); return .handled }
        .onKeyPress(characters: .init(charactersIn: "cC")) { _ in model.enteringCandidates.toggle(); return .handled }
        .onKeyPress(characters: .init(charactersIn: "rR")) { _ in model.toggleRevisit(); return .handled }
        .navigationTitle(model.title)
        .navigationSubtitle(model.subtitle)
        .toolbar { toolbar }
        .onAppear { focused = true; model.undoManager = undoManager }
        .onDisappear { model.stopTimer() }
        .task(id: model.game.id) {
            // The idle check: every 30 s while the screen is open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                model.pauseIfIdle()
            }
        }
        .onChange(of: undoManager == nil) { _, _ in model.undoManager = undoManager }
        .sheet(isPresented: Binding(get: { model.review?.finished == true }, set: { if !$0 { model.dismissReview() } })) {
            reviewSummary
        }
        .alert("Delete this line?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { model.deleteCurrentLine() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes \(model.node.label(withNumber: true)) and every move after it in this line.")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Menu {
                Picker("Status", selection: Binding(get: { model.status }, set: { model.status = $0 })) {
                    ForEach(AnalysisStatus.allCases) { s in Label(s.label, systemImage: s.symbol).tag(s) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("I played", selection: Binding(get: { model.myColor }, set: { model.setMyColor($0) })) {
                    Text("White").tag(PieceColor.white)
                    Text("Black").tag(PieceColor.black)
                }
                .pickerStyle(.inline)
            } label: {
                Label(model.status.label, systemImage: model.status.symbol)
            }
            .help("Analysis status of this game")

            Toggle(isOn: $model.hideFuture) {
                Label("Hide next moves", systemImage: model.hideFuture ? "eye.slash" : "eye")
            }
            .toggleStyle(.button)
            .help(model.hideFuture ? "Showing only what has been played so far (H)" : "Hide the moves that come next (H)")

            if model.reviewRunning {
                Button { model.stopReview() } label: { Label("Stop review", systemImage: "stop.circle") }
                    .help("End the review")
            } else if model.canReview {
                Button { model.startReview() } label: {
                    Label(model.reviewDue ? "Review due" : "Review", systemImage: model.reviewDue ? "clock.badge.exclamationmark" : "clock.arrow.circlepath")
                }
                .tint(model.reviewDue ? Theme.critical : nil)
                .help("\(model.reviewLabel): re-guess this game's critical moments blind (⌘⇧G)")
            }
            if model.status != .done {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let secs = model.analysisSeconds
                    let over = secs > AnalysisModel.budgetMinutes * 60
                    Button { model.toggleTimer() } label: {
                        Label(String(format: "%d:%02d", secs / 60, secs % 60), systemImage: model.timerRunning ? "pause.circle" : "play.circle")
                            .labelStyle(.titleAndIcon)
                            .monospacedDigit()
                            .foregroundStyle(over ? Theme.critical : .primary)
                    }
                    .help(model.timerRunning ? "Analysis timer running — click to pause (⌘T). Budget \(AnalysisModel.budgetMinutes) min." : "Analysis timer paused — click to run (⌘T). It also starts on your first edit.")
                }
            }

            Button { model.flipped.toggle() } label: { Label("Flip board", systemImage: "arrow.up.arrow.down") }
                .help("Flip the board (F)")

            Menu {
                Button("Copy PGN with analysis") { model.copyPGN() }
                Button("Copy notes as Markdown") { model.copyMarkdown() }
                Button("Copy FEN") { model.copyFEN() }
                Divider()
                Button("Export PGN…") { exportPGN() }
                Button("Export notes as Markdown…") { exportMarkdown() }
                if let link = model.game.link, let url = URL(string: link) {
                    Divider()
                    Link("Open on \(model.game.siteLabel)", destination: url)
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .help("Copy or export this game as PGN")
        }
    }

    private func exportPGN() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "pgn") ?? .plainText]
        panel.nameFieldStringValue = "\(model.game.me) vs \(model.game.opponent).pgn"
            .replacingOccurrences(of: "/", with: "-")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? model.exportPGN().write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func exportMarkdown() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "\(model.game.me) vs \(model.game.opponent).md".replacingOccurrences(of: "/", with: "-")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? model.exportMarkdown().write(to: url, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Board column

    private var boardColumn: some View {
        VStack(spacing: 10) {
            playerBar(side: model.orientation.other)
            // A square that takes the width it is given (or the height, when that is the smaller),
            // so the player bars sit against the board and spare height collects below the caption.
            BoardView(position: model.position,
                      orientation: model.orientation,
                      tints: model.tints,
                      interactive: true,
                      onMove: { model.play($0) })
                .overlay {
                    if let c = model.boardModeColor {
                        RoundedRectangle(cornerRadius: 6).stroke(c, lineWidth: 4)
                    }
                }
                .frame(minWidth: 160, minHeight: 160)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 780)      // no maxHeight: a height limit here would stretch the frame, not the board
                .layoutPriority(1)
            playerBar(side: model.orientation)
            progressLine
            controls
            caption
            Spacer(minLength: 0)
        }
        .padding()
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    private func playerBar(side: PieceColor) -> some View {
        HStack(spacing: 8) {
            ColorDot(color: side, size: 12)
            Text(model.name(for: side)).font(.headline).lineLimit(1)
            if let elo = model.elo(for: side) { Text(verbatim: "(\(elo))").foregroundStyle(.secondary) }
            if side == model.myColor { Chip(text: "you", color: Theme.accent) }
            Spacer()
            if model.position.sideToMove == side, model.gameOver == nil {
                Text("to move").font(.caption).foregroundStyle(.secondary)
            }
            if let clock = model.clock(for: side) {
                Text(formatClock(clock))
                    .font(.callout.monospacedDigit())
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.fill, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .frame(maxWidth: 780)
    }

    /// Where you are in the game, without revealing a move.
    private var progressLine: some View {
        HStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.fill)
                    Capsule().fill(model.inVariation ? Theme.critical : Theme.accent)
                        .frame(width: max(4, geo.size.width * model.progress))
                }
            }
            .frame(height: 4)
            Text(model.currentStep == .think && model.decisionCount > 0
                 ? "decision \(model.decisionIndex) of \(model.decisionCount)"
                 : "move \(model.currentMoveNumber) of \(model.mainLineMoveCount)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if model.autoplay {
                Label("playing", systemImage: "play.fill").font(.caption2).foregroundStyle(Theme.accent)
            }
        }
        .frame(maxWidth: 780)
        .help("Progress through the game; ⌥→ jumps to your next decision, space plays through")
    }

    /// How much of the row under the board is spelled out. The row picks the fullest one that fits.
    private enum ControlLabels { case all, main, none }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            controlRow(.all)
            controlRow(.main)
            controlRow(.none)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(maxWidth: 780)
    }

    private func controlRow(_ labels: ControlLabels) -> some View {
        let alternatives = (model.node.parent.flatMap { model.tree[$0]?.children.count } ?? 0) >= 2
        return HStack(spacing: 6) {
            stepButton("backward.end.fill", "First move (↑)") { model.toStart() }.disabled(!model.canBack)
            stepButton("chevron.left", "Previous move (←)") { model.back() }.disabled(!model.canBack)
            stepButton("chevron.right", "Next move (→)") { model.forward() }.disabled(!model.canForward)
            stepButton("forward.end.fill", "Last move (↓)") { model.toEnd() }.disabled(!model.canForward)
            stepButton(model.autoplay ? "pause.fill" : "play.fill", model.autoplay ? "Pause (space)" : "Play through (space)") { model.toggleAutoplay() }
                .disabled(!model.canForward && !model.autoplay)
            Divider().frame(height: 18)
            controlButton("Next decision", "figure.walk.motion", text: labels != .none,
                          help: "Your next move, revealing the opponent's reply in passing (⌥→)") { model.nextDecision() }
                .disabled(!model.canForward)
            // The two variation buttons appear only where they do something.
            if model.inVariation || alternatives { Divider().frame(height: 18) }
            if model.inVariation {
                controlButton("Main line", "arrow.uturn.backward", text: labels == .all, help: "Back to the main line (Esc)") { model.exitVariation() }
            }
            if alternatives {
                controlButton("Alternative", "arrow.triangle.branch", text: labels == .all, help: "Next alternative at this point (V)") { model.nextVariation() }
            }
            Spacer(minLength: 0)
            controlButton("Critical", model.critical ? "flag.fill" : "flag", text: labels != .none,
                          help: "Flag this position as a critical moment (M)") { model.toggleCritical() }
                .tint(Theme.critical)
                .disabled(model.atRoot)
            controlButton("Revisit", model.revisit ? "bookmark.fill" : "bookmark", text: labels == .all,
                          help: "Come back to this later (R)") { model.toggleRevisit() }
                .tint(Theme.accent)
                .disabled(model.atRoot)
        }
    }

    /// A button under the board: icon and words when there is room, the icon alone when not.
    /// Either way it has a tooltip and a name for VoiceOver.
    private func controlButton(_ title: String, _ symbol: String, text: Bool, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if text {
                Label(title, systemImage: symbol).labelStyle(.titleAndIcon).lineLimit(1)
            } else {
                Image(systemName: symbol).frame(width: 18)
            }
        }
        .help(help)
        .accessibilityLabel(title)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if model.atRoot {
                    Text("Starting position").font(.title3.weight(.semibold))
                } else {
                    Text(model.node.label(withNumber: true)).font(.title3.weight(.semibold))
                    VerdictChip(model: model)
                    if model.critical { Chip(text: "critical", color: Theme.critical) }
                    if model.revisit { Chip(text: "revisit", color: Theme.accent) }
                    if model.inVariation { Chip(text: "variation", color: .secondary) }
                    if model.isUnevaluatedLeaf(model.current) { Chip(text: "line ends without an evaluation", color: Theme.critical) }
                }
                if let over = model.gameOver { Chip(text: over, color: Theme.error) }
                if let story = model.clockStory {
                    Label(story, systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(model.isUnderPressure(model.current) ? Theme.error : (model.isFast(model.current) ? Theme.critical : Color.secondary))
                }
                Spacer()
                if showMaterial {
                    Text(model.materialLine).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            if model.enteringImprovementFor != nil {
                Label("Improvement mode: play the move that was better. Esc or Cancel to stop.", systemImage: "arrow.turn.up.right")
                    .font(.callout).foregroundStyle(Theme.accent)
            } else if model.enteringCandidates {
                Label("Candidate mode: moves you play are listed, not played. Click “Add from board” again to stop.", systemImage: "square.stack.3d.up")
                    .font(.callout).foregroundStyle(Theme.accent)
            } else if let f = model.feedback {
                Label(f, systemImage: model.review?.revealed == true && !f.hasPrefix("Yes") && !f.hasPrefix("Found") ? "arrow.triangle.branch" : "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(model.review?.revealed == true && !f.hasPrefix("Yes") && !f.hasPrefix("Found") ? Theme.critical : Theme.praise)
            } else if model.hideFuture, model.canForward {
                Text("Next move hidden — think first, then → to reveal.").font(.callout).foregroundStyle(.secondary)
            }
            Text("→ reveal · ⌥→ your next move · space play · Return write · M critical · R revisit · H hide next")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: 780, minHeight: 60, alignment: .topLeading)
    }

    private var reviewSummary: some View {
        let r = model.review
        return VStack(alignment: .leading, spacing: 14) {
            Text("\(model.reviewLabel) — \(r?.matched ?? 0) of \(r?.asked ?? 0) critical moments answered").font(.title3.weight(.semibold))
            if let rep = r?.repeated, rep > 0 {
                Text("\(rep) time\(rep == 1 ? "" : "s") you chose the game move again where your analysis had found something better. Those are the positions to look at once more.")
                    .font(.callout).foregroundStyle(Theme.critical)
            }
            Text("Your lesson from this game:").font(.subheadline).foregroundStyle(.secondary)
            TextField("Lesson…", text: $model.lesson, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4)
            Text("Still true? Edit it if the review changed your mind. " +
                 (model.game.reviewDue.map { "Next review \($0.formatted(date: .abbreviated, time: .omitted))." } ?? "No more reviews scheduled for this game."))
                .font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { model.dismissReview() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func stepButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 18) }
            .help(help)
            .accessibilityLabel(help)
    }
}

/// The verdict badge for the current move. An error verdict is a claim until a better move
/// backs it, so without an improvement it says so, in grey.
struct VerdictChip: View {
    let model: AnalysisModel

    var body: some View {
        if let v = model.verdict {
            if v.isError, model.improvement == nil {
                Chip(text: "\(v.label) · no better move yet", color: .secondary)
                    .help("A move is only a mistake if a better one existed. Find it under “Better was”.")
            } else {
                Chip(text: v.label, color: v.color)
            }
        }
    }
}

/// The note on the current position, large, beside the board (⌘⇧N). ⌘← ⌘→ step
/// the board without leaving the text; Esc or Done returns to the move list.
struct LargeNoteView: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(model.noteTitle, systemImage: "note.text").font(.title3.weight(.semibold))
                Spacer()
                Button { model.back() } label: { Image(systemName: "chevron.left") }.help("Previous move (⌘←)")
                Button { model.forward() } label: { Image(systemName: "chevron.right") }.help("Next move (⌘→)")
                Button("Done") { model.largeNote = false }.keyboardShortcut(.cancelAction)
            }
            Text("# heading · - list · **bold** · _italic_ · `code` · ⌘B ⌘I · ⌘← ⌘→ step the board")
                .font(.caption).foregroundStyle(.secondary)
            MarkdownEditor(text: $model.comment,
                           placeholder: model.atRoot ? "About the game as a whole…" : "Candidates and why, the opponent's threats, your plan…",
                           minHeight: 300, fontSize: 16, autoGrow: false,
                           focusToken: model.noteFocusToken,
                           onNavigate: { step in if step > 0 { model.forward() } else { model.back() }; model.focusNote() })
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
            if !model.atRoot {
                HStack(spacing: 8) {
                    VerdictChip(model: model)
                    if model.critical { Chip(text: "critical", color: Theme.critical) }
                    Text(model.candidates.isEmpty ? "" : "candidates: " + model.candidates.map(\.san).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }
        }
        .padding(12)
        .onAppear { model.focusNote() }
    }
}

/// The protocol as a path across the top of the right column: click a step to set the
/// board and panel up for it; the current step is the first unticked one.
struct StepStrip: View {
    @Bindable var model: AnalysisModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(ChecklistStep.allCases.enumerated()), id: \.element) { i, step in
                let done = model.isDone(step)
                let current = model.currentStep == step
                Button { model.startStep(step) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: done ? "checkmark.circle.fill" : "\(i + 1).circle")
                            .foregroundStyle(done ? Theme.praise : (current ? Theme.accent : .secondary))
                        Text(step.title).lineLimit(1)
                    }
                    .font(.callout.weight(current ? .semibold : .regular))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(current ? Theme.accent.opacity(0.14) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(step.detail)
            }
            Spacer()
            HelpButton(topic: .steps)
            if model.status == .done {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.praise).help("Analyzed")
            } else if let step = model.currentStep {
                Button { model.completeCurrentStep() } label: { Label("Done", systemImage: "checkmark") }
                    .controlSize(.small)
                    .help("Tick “\(step.title)” and move to the next step")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}
