import SwiftUI

struct AnalysisModelKey: FocusedValueKey {
    typealias Value = AnalysisModel
}

extension FocusedValues {
    var analysisModel: AnalysisModel? {
        get { self[AnalysisModelKey.self] }
        set { self[AnalysisModelKey.self] = newValue }
    }
}

/// Game menu: every board action with a discoverable shortcut. ⌘-based so they
/// never fight the search field for the bare keys (which still work on the board).
struct GameCommands: Commands {
    @FocusedValue(\.analysisModel) private var model

    var body: some Commands {
        CommandMenu("Game") {
            Button("Next Move") { model?.forward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(model?.canForward != true)
            Button("Previous Move") { model?.back() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(model?.canBack != true)
            Button("First Move") { model?.toStart() }
                .keyboardShortcut(.upArrow, modifiers: .command)
                .disabled(model == nil)
            Button("Last Move") { model?.toEnd() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(model == nil)
            Button("Back to Main Line") { model?.exitVariation() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(model?.inVariation != true)
            Button("Next Alternative") { model?.nextVariation() }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(model == nil)
            Button("Next Decision") { model?.nextDecision() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(model?.canForward != true)
            Button("Previous Decision") { model?.previousDecision() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(model?.canBack != true)
            Button(model?.autoplay == true ? "Pause Replay" : "Play Through") { model?.toggleAutoplay() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(model == nil)

            Divider()

            Button("Next Critical Moment") { model?.nextCritical() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(model?.hasNextCritical != true)
            Button("Previous Critical Moment") { model?.previousCritical() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(model?.hasPreviousCritical != true)
            Button(model?.critical == true ? "Unmark Critical Moment" : "Mark Critical Moment") { model?.toggleCritical() }
                .keyboardShortcut("m", modifiers: .command)
                .disabled(model == nil || model?.atRoot == true)
            Button(model?.revisit == true ? "Clear Revisit Mark" : "Mark to Revisit") { model?.toggleRevisit() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model == nil || model?.atRoot == true)
            Button("Next Revisit Mark") { model?.nextRevisit() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled((model?.revisitIDs.isEmpty ?? true))
            Button("Next Unevaluated Line") { model?.nextUnevaluated() }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled((model?.unevaluatedIDs.isEmpty ?? true))

            Divider()

            Menu("Verdict on This Move") {
                ForEach(Array(MoveVerdict.ordered.enumerated()), id: \.element) { i, v in
                    Button("\(v.symbol)  \(v.label)") { model?.verdict = v }
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                }
                Divider()
                Button("Clear Verdict") { model?.verdict = nil }
                    .keyboardShortcut("0", modifiers: .command)
            }
            .disabled(model == nil || model?.atRoot == true)

            Divider()

            Button(model?.largeNote == true ? "Close Large Note" : "Write Note in Large Editor") { model?.largeNote.toggle() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button(model?.timerRunning == true ? "Pause Analysis Timer" : "Start Analysis Timer") { model?.toggleTimer() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(model == nil)
            Button(model?.enteringCandidates == true ? "Stop Adding Candidates" : "Add Candidates From Board") { model?.enteringCandidates.toggle() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(model == nil)
            Button(model?.hideFuture == true ? "Show Next Moves" : "Hide Next Moves") { model?.hideFuture.toggle() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button(model?.reviewRunning == true ? "Stop Review" : "Review Critical Moments") {
                if model?.reviewRunning == true { model?.stopReview() } else { model?.startReview() }
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .disabled(model?.canReview != true && model?.reviewRunning != true)
            Button("Flip Board") { model?.flipped.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model == nil)

            Divider()

            Button("Copy PGN With Analysis") { model?.copyPGN() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model == nil)
            Button("Copy FEN") { model?.copyFEN() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(model == nil)
        }
    }
}
