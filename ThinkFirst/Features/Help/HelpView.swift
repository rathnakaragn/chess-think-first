import SwiftUI

/// The help topics a ? button can open. Each is a `## ` heading in docs/METHOD.md.
enum HelpTopic: String, CaseIterable {
    case steps = "The three steps"
    case tree = "Tree, branches and lines"
    case candidates = "Candidates"
    case critical = "Critical moments"
    case think = "Think note and plan"
    case verdict = "Assessment and verdict"
    case improvement = "Improvement and reasons"
    case afterCheck = "After-check"
    case unevaluated = "Unevaluated lines"
    case questions = "Questions and tentative answers"
    case revisits = "Revisits and transitions"
    case timer = "Timer and budget"
    case lesson = "Lesson and red lights"
    case review = "Spaced review"
    case upNext = "Up next"
    case journal = "Journal"
    case lines = "Lines"
}

/// docs/METHOD.md, bundled with the app and split into sections. A paragraph that mentions
/// worldchess is left out when worldchess.com is (the App Store build), so the help never
/// describes something the build does not have.
struct HelpDoc {
    struct Section: Identifiable, Equatable {
        var title: String
        var blocks: [String]       // paragraphs; a block starting with "- " is a list
        var id: String { title }
    }

    var intro: [String]
    var sections: [Section]

    static let shared = HelpDoc(markdown: (Bundle.main.url(forResource: "METHOD", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? "# The method\n\nHelp text is missing from this build.")

    init(markdown: String, worldchess: Bool = AppConfig.worldchessEnabled) {
        var intro: [String] = []
        var sections: [Section] = []
        var current: Section?
        var block = ""
        func flush() {
            let b = block.trimmingCharacters(in: .whitespacesAndNewlines)
            if !b.isEmpty, worldchess || !b.localizedCaseInsensitiveContains("worldchess") { if current != nil { current!.blocks.append(b) } else { intro.append(b) } }
            block = ""
        }
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.hasPrefix("## ") {
                flush()
                if let c = current { sections.append(c) }
                current = Section(title: String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), blocks: [])
            } else if line.hasPrefix("# ") {
                continue
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                block += (block.isEmpty ? "" : "\n") + line
            }
        }
        flush()
        if let c = current { sections.append(c) }
        self.intro = intro
        self.sections = sections
    }

    func section(for topic: HelpTopic) -> Section? { sections.first { $0.title == topic.rawValue } }
}

/// Which section the Help window shows; set by a ? button before the window opens.
@Observable final class HelpState {
    static let shared = HelpState()
    var selection: String? = nil
}

/// A small ? that opens the Help window at `topic`.
struct HelpButton: View {
    let topic: HelpTopic
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            HelpState.shared.selection = topic.rawValue
            openWindow(id: "help")
        } label: {
            Image(systemName: "questionmark.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("What “\(topic.rawValue)” means (⌘?)")
        .accessibilityLabel("Help: \(topic.rawValue)")
    }
}

/// The Help window: sections on the left, the chosen one on the right.
struct HelpView: View {
    var doc: HelpDoc = .shared
    @State private var state = HelpState.shared

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $state.selection) {
                Text("The method").tag(String?.none)
                ForEach(doc.sections) { s in Text(s.title).tag(String?.some(s.title)) }
            }
            .listStyle(.sidebar)
            .frame(width: 220)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let title = state.selection, let s = doc.sections.first(where: { $0.title == title }) {
                        Text(s.title).font(.title2.weight(.semibold))
                        ForEach(Array(s.blocks.enumerated()), id: \.offset) { _, b in block(b) }
                    } else {
                        Text("The method").font(.title2.weight(.semibold))
                        ForEach(Array(doc.intro.enumerated()), id: \.offset) { _, b in block(b) }
                        Text("Pick a term on the left, or press the ? next to a panel in the app.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
        .frame(minWidth: 680, minHeight: 440)
        .navigationTitle("Think First Help")
    }

    @ViewBuilder private func block(_ text: String) -> some View {
        if text.hasPrefix("- ") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(text.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                        Text(inline(String(line.dropFirst(2))))
                    }
                }
            }
        } else {
            Text(inline(text.replacingOccurrences(of: "\n", with: " ")))
        }
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}
