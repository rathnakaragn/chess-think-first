import SwiftUI

/// The game as an indented tree: main line, then each variation on its own
/// indented row. Click a move to go there; right-click for line edits.
struct MoveTreePane: View {
    @Bindable var model: AnalysisModel
    @Binding var confirmDelete: Bool
    var onInteract: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.rows) { row in
                            FlowLayout(spacing: 3, lineSpacing: 2) {
                                ForEach(row.tokens) { token in tokenView(token, depth: row.depth) }
                            }
                            .padding(.leading, CGFloat(row.depth) * 16 + 8)
                            .padding(.trailing, 8)
                            .padding(.vertical, row.depth == 0 ? 2 : 0)
                        }
                        if model.rows.isEmpty {
                            Text("No moves yet. Play on the board to start a line.")
                                .font(.callout).foregroundStyle(.secondary).padding(8)
                        }
                        Text(model.game.result).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 8).padding(.top, 6)
                        sightingFooter
                    }
                    .padding(.vertical, 6)
                }
                .onChange(of: model.current, initial: true) { _, id in
                    withAnimation { proxy.scrollTo(id.uuidString, anchor: .center) }
                }
            }
        }
    }

    /// Your other games that reached this position, and what you played from it.
    /// Kept quiet until you have revealed your move here, so it cannot act as a hint.
    @ViewBuilder private var sightingFooter: some View {
        let s = model.sighting
        if s.games > 0 {
            let hidden = model.hideFuture && model.canForward && model.isMyTurn
            VStack(alignment: .leading, spacing: 3) {
                Divider().padding(.vertical, 4)
                HStack(spacing: 4) {
                    Image(systemName: "rectangle.stack").font(.caption2)
                    Text("Reached in \(s.games) other game\(s.games == 1 ? "" : "s") as \(model.myColor == .white ? "White" : "Black")")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.secondary)
                if hidden {
                    Text("What you played from here shows after you reveal this move.").font(.caption).foregroundStyle(.secondary)
                } else {
                    FlowLayout(spacing: 6, lineSpacing: 3) {
                        ForEach(s.continuations.prefix(6)) { c in
                            HStack(spacing: 3) {
                                Text(c.san.isEmpty ? "game over" : c.san).font(.caption.weight(.medium))
                                Text("\(c.games) · \(c.scorePct)%").font(.caption2.monospacedDigit())
                                    .foregroundStyle(c.games >= 3 && c.scorePct < 45 ? Theme.error : c.games >= 3 && c.scorePct >= 55 ? Theme.praise : .secondary)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.fill, in: Capsule())
                            .help("\(c.wins) won, \(c.draws) drawn, \(c.losses) lost")
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 8)
            .help("Same position by any move order, in the first \(PositionRow.depth / 2) moves of your games. Your own games, nothing else.")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Label("Moves", systemImage: "list.bullet.indent").font(.headline)
                .help(model.timeControlParts != nil ? "⚡ played in under 3 seconds after the opening · ⌛ under a minute on the clock · ∅ line ends without an evaluation" : "")
            let c = model.criticalIDs.count
            if c > 0 {
                Label("\(c)", systemImage: "flag.fill").font(.caption).foregroundStyle(Theme.critical).help("\(c) critical moments")
            }
            let r = model.revisitIDs.count
            if r > 0 {
                Button { model.nextRevisit() } label: { Label("\(r)", systemImage: "bookmark.fill") }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.accent)
                    .help("\(r) position\(r == 1 ? "" : "s") to revisit — click to go to the next")
            }
            let u = model.unevaluatedIDs.count
            if u > 0 {
                Button { model.nextUnevaluated() } label: { Label("\(u) ∅", systemImage: "questionmark.diamond") }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Theme.critical)
                    .help("\(u) line\(u == 1 ? "" : "s") end\(u == 1 ? "s" : "") without an evaluation — click to go to the next. Add an assessment or a word.")
            }
            Spacer()
            HelpButton(topic: .tree)
            Toggle(isOn: $model.hideFuture) {
                Label(model.hideFuture ? "Next hidden" : "Hide next", systemImage: model.hideFuture ? "eye.slash" : "eye")
            }
            .toggleStyle(.button).controlSize(.small)
            .tint(model.hideFuture ? Theme.accent : .secondary)
            .help(model.hideFuture ? "Only the moves played so far are shown — → reveals the next one (H)" : "Hide the moves that come next (H)")
            Menu {
                Button("Delete from here…") { confirmDelete = true }.disabled(!model.canDeleteLine)
                Button("Promote this line") { model.promoteCurrentLine() }.disabled(!model.canPromote)
                Button("Make this the main line") { model.makeCurrentMainLine() }.disabled(!model.inVariation)
                Divider()
                Button("Back to the main line") { model.exitVariation() }.disabled(!model.inVariation)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Line actions for the current move")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder private func tokenView(_ token: AnalysisModel.Token, depth: Int) -> some View {
        switch token.kind {
        case .comment(let text):
            // Notes can be long Markdown: show the first real line, the rest on hover.
            let firstLine = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }?
                .replacingOccurrences(of: #"^(#{1,3}\s+|[-*]\s+|\d+\.\s+)"#, with: "", options: .regularExpression) ?? ""
            Label(firstLine.count > 48 ? String(firstLine.prefix(47)) + "…" : firstLine, systemImage: "note.text")
                .font(.caption)
                .italic()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(text)
        case .move(let node, let label):
            let current = node.id == model.current
            let onPath = !current && model.pathIDs.contains(node.id)
            Button {
                model.go(to: node.id)
                onInteract()
            } label: {
                HStack(spacing: 3) {
                    Text(label)
                        .font(depth == 0 ? .callout.weight(current ? .bold : .medium) : .callout.weight(current ? .semibold : .regular))
                        .foregroundStyle(node.verdict?.color ?? (depth == 0 ? Color.primary : Color.primary.opacity(0.85)))
                    if node.critical {
                        Image(systemName: "flag.fill").font(.system(size: 8)).foregroundStyle(Theme.critical)
                    }
                    if let t = node.think, !t.isEmpty {
                        Image(systemName: "brain").font(.system(size: 8)).foregroundStyle(Theme.accent)
                    }
                    if node.revisit {
                        Image(systemName: "bookmark.fill").font(.system(size: 8)).foregroundStyle(Theme.accent)
                    }
                    if model.isUnevaluatedLeaf(node.id) {
                        Text("∅").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.critical)
                            .help("This line ends without an evaluation")
                    }
                    if model.isUnderPressure(node.id) {
                        Image(systemName: "hourglass").font(.system(size: 8)).foregroundStyle(Theme.error)
                    } else if model.isFast(node.id) {
                        Image(systemName: "bolt.fill").font(.system(size: 7)).foregroundStyle(Theme.critical)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(current ? Theme.accent.opacity(0.25) : (onPath ? Theme.fill : Color.clear),
                            in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id(node.id.uuidString)
            .help(helpText(node))
            .contextMenu {
                Button("Go here") { model.go(to: node.id) }
                Divider()
                Button(node.critical ? "Unmark critical" : "Mark critical") {
                    model.go(to: node.id); model.toggleCritical()
                }
                Button(node.revisit ? "Clear revisit" : "Mark to revisit") {
                    model.go(to: node.id); model.toggleRevisit()
                }
                Menu("Verdict") {
                    ForEach(MoveVerdict.ordered) { v in
                        Button("\(v.symbol)  \(v.label)") { model.go(to: node.id); model.verdict = v }
                    }
                    Divider()
                    Button("Clear") { model.go(to: node.id); model.verdict = nil }
                }
                Divider()
                Button("Promote this line") { model.go(to: node.id); model.promoteCurrentLine() }
                    .disabled(model.tree[node.parent ?? node.id]?.children.first == node.id)
                Button("Make this the main line") { model.go(to: node.id); model.makeCurrentMainLine() }
                    .disabled(model.tree.isMainLine(node.id))
                Button("Delete from here", role: .destructive) { model.go(to: node.id); model.deleteCurrentLine() }
            }
        }
    }

    private func helpText(_ node: GameNode) -> String {
        var parts = [node.label(withNumber: true)]
        if let v = node.verdict { parts.append(v.label) }
        if node.critical { parts.append("Critical moment") }
        if node.revisit { parts.append("Revisit") }
        if let t = model.spent(on: node.id) { parts.append("took \(formatSeconds(t))") }
        if let c = node.clock { parts.append("\(formatClock(c)) left") }
        if model.isUnderPressure(node.id) { parts.append("time pressure") } else if model.isFast(node.id) { parts.append("played fast") }
        if let t = node.think, !t.isEmpty { parts.append("Has thinking notes") }
        return parts.joined(separator: " · ")
    }
}
