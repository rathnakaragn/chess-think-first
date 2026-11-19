import AppKit
import SwiftUI

/// A Bear-style note editor: plain Markdown text, styled as you type (headings,
/// bold, italic, code, bullets), markers hidden on every line but the one you are
/// editing, lists that continue on Return, ⌘B / ⌘I, ⌘← / ⌘→ handed to the caller
/// (step the board without leaving the note). Grows with its content when
/// `autoGrow` is set; otherwise scrolls. No spell check: chess moves are not typos.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""
    var minHeight: CGFloat = 120
    var fontSize: CGFloat = 15
    var autoGrow = true
    /// Bump to move keyboard focus into this editor.
    var focusToken = 0
    var onNavigate: ((Int) -> Void)? = nil

    @State private var measuredHeight: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = !autoGrow
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = autoGrow ? .none : .automatic

        let view = MarkdownTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 6, height: 8)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        view.placeholder = placeholder
        view.baseSize = fontSize
        view.onNavigate = onNavigate
        view.string = text
        view.restyle()
        scroll.documentView = view
        context.coordinator.lastFocusToken = focusToken
        DispatchQueue.main.async { context.coordinator.measure(view) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? MarkdownTextView else { return }
        context.coordinator.parent = self
        view.placeholder = placeholder
        view.onNavigate = onNavigate
        if view.string != text {
            let sel = view.selectedRange()
            view.string = text
            view.restyle()
            view.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
            DispatchQueue.main.async { context.coordinator.measure(view) }
        }
        if focusToken != context.coordinator.lastFocusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let height = autoGrow ? max(minHeight, measuredHeight) : max(minHeight, proposal.height ?? minHeight)
        return CGSize(width: proposal.width ?? 300, height: height)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        var lastFocusToken = 0
        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? MarkdownTextView else { return }
            parent.text = view.string
            view.restyleAroundSelection()
            measure(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let view = notification.object as? MarkdownTextView else { return }
            view.restyleAroundSelection()
        }

        func measure(_ view: MarkdownTextView) {
            guard parent.autoGrow, let lm = view.layoutManager, let tc = view.textContainer else { return }
            lm.ensureLayout(for: tc)
            let h = lm.usedRect(for: tc).height + view.textContainerInset.height * 2 + 2
            if abs(h - parent.measuredHeight) > 0.5 { parent.measuredHeight = h }
        }
    }
}

/// The text view: live styling, list continuation, placeholder, ⌘B / ⌘I, ⌘← / ⌘→.
final class MarkdownTextView: NSTextView {
    var placeholder = ""
    var baseSize: CGFloat = 15
    var onNavigate: ((Int) -> Void)?

    override func draw(_ rect: NSRect) {
        super.draw(rect)
        if string.isEmpty, !placeholder.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: baseSize), .foregroundColor: NSColor.placeholderTextColor]
            (placeholder as NSString).draw(in: NSRect(x: textContainerInset.width + 5, y: textContainerInset.height,
                                                      width: bounds.width - textContainerInset.width * 2 - 10, height: 60), withAttributes: attrs)
        }
    }

    // MARK: Styling

    private static func italic(_ size: CGFloat) -> NSFont {
        let desc = NSFont.systemFont(ofSize: size).fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: desc, size: size) ?? NSFont.systemFont(ofSize: size)
    }

    private static func boldItalic(_ size: CGFloat) -> NSFont {
        let desc = NSFont.systemFont(ofSize: size, weight: .bold).fontDescriptor.withSymbolicTraits([.italic, .bold])
        return NSFont(descriptor: desc, size: size) ?? NSFont.systemFont(ofSize: size, weight: .bold)
    }

    /// The paragraph the cursor was in when we last styled, so leaving it can
    /// hide its markers again.
    private var lastCurrentLine = NSRange(location: 0, length: 0)

    /// Style the whole text (on load, or when text is replaced from outside).
    func restyle() {
        guard let storage = textStorage else { return }
        restyle(range: NSRange(location: 0, length: storage.length))
    }

    /// After typing or a cursor move: restyle only the paragraphs involved — the one
    /// being edited and the one just left — instead of the whole note.
    func restyleAroundSelection() {
        let ns = string as NSString
        guard ns.length > 0 else { restyle(); return }
        let sel = NSRange(location: min(selectedRange().location, ns.length), length: 0)
        let currentLine = ns.lineRange(for: sel)
        var union = currentLine
        if lastCurrentLine.location < ns.length {
            let old = ns.lineRange(for: NSRange(location: lastCurrentLine.location, length: 0))
            union = NSUnionRange(union, old)
        }
        lastCurrentLine = currentLine
        restyle(range: union)
    }

    private func restyle(range target: NSRange) {
        guard let storage = textStorage else { return }
        let ns = string as NSString
        guard target.location + target.length <= ns.length else { restyle(); return }
        // Widen to whole paragraphs so line patterns (headings, lists) see their start.
        let range = ns.paragraphRange(for: target)
        let base = NSFont.systemFont(ofSize: baseSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 4
        let currentLine = ns.length == 0 ? NSRange(location: 0, length: 0) : ns.lineRange(for: NSRange(location: min(selectedRange().location, ns.length), length: 0))
        storage.beginEditing()
        storage.setAttributes([.font: base, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph], range: range)
        func apply(_ pattern: String, options: NSRegularExpression.Options = [.anchorsMatchLines], _ attrs: [NSAttributedString.Key: Any]) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for m in re.matches(in: string, range: range) { storage.addAttributes(attrs, range: m.range) }
        }
        apply(#"^#\s.*$"#, [.font: NSFont.systemFont(ofSize: baseSize + 8, weight: .bold)])
        apply(#"^##\s.*$"#, [.font: NSFont.systemFont(ofSize: baseSize + 4, weight: .bold)])
        apply(#"^###\s.*$"#, [.font: NSFont.systemFont(ofSize: baseSize + 1, weight: .semibold)])
        apply(#"^(\s*)([-*]|\d+\.)\s"#, [.foregroundColor: NSColor.secondaryLabelColor])
        apply(#"\*\*[^*\n]+\*\*"#, options: [], [.font: NSFont.systemFont(ofSize: baseSize, weight: .bold)])
        apply(#"(?<!\*)\*[^*\n]+\*(?!\*)|(?<!\w)_[^_\n]+_(?!\w)"#, options: [], [.font: Self.italic(baseSize)])
        apply(#"`[^`\n]+`"#, options: [], [.font: NSFont.monospacedSystemFont(ofSize: baseSize - 1, weight: .regular),
                                            .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.25)])
        apply(#"^>\s.*$"#, [.foregroundColor: NSColor.secondaryLabelColor])
        // Markers: quiet on the line being edited, hidden everywhere else.
        if let re = try? NSRegularExpression(pattern: #"^#{1,3}(?=\s)|\*\*|(?<!\*)\*(?!\*)|(?<!\w)_(?=\S)|(?<=\S)_(?!\w)|`"#, options: [.anchorsMatchLines]) {
            for m in re.matches(in: string, range: range) {
                if NSIntersectionRange(m.range, currentLine).length > 0 || currentLine.location == m.range.location {
                    storage.addAttributes([.foregroundColor: NSColor.tertiaryLabelColor], range: m.range)
                } else {
                    storage.addAttributes([.foregroundColor: NSColor.clear, .font: NSFont.systemFont(ofSize: 0.5)], range: m.range)
                }
            }
        }
        storage.endEditing()
        needsDisplay = true
    }

    // MARK: Lists continue on Return

    override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        let line = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
        if let re = try? NSRegularExpression(pattern: #"^(\s*)([-*]|(\d+)\.)\s(.*)$"#),
           let m = re.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
            let indent = (line as NSString).substring(with: m.range(at: 1))
            let marker = (line as NSString).substring(with: m.range(at: 2))
            let rest = (line as NSString).substring(with: m.range(at: 4))
            if rest.trimmingCharacters(in: .whitespaces).isEmpty {
                let start = lineRange.location
                let length = sel.location - start
                if shouldChangeText(in: NSRange(location: start, length: length), replacementString: "") {
                    replaceCharacters(in: NSRange(location: start, length: length), with: "")
                    didChangeText()
                }
                return
            }
            let next: String
            if let n = Int(marker.replacingOccurrences(of: ".", with: "")) { next = "\(n + 1)." } else { next = marker }
            insertText("\n\(indent)\(next) ", replacementRange: sel)
            return
        }
        super.insertNewline(sender)
    }

    // MARK: ⌘B / ⌘I / ⌘← ⌘→

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch event.keyCode {
        case 123: onNavigate?(-1); return onNavigate != nil     // ⌘←
        case 124: onNavigate?(1); return onNavigate != nil      // ⌘→
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "b": wrapSelection(with: "**"); return true
        case "i": wrapSelection(with: "_"); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    private func wrapSelection(with mark: String) {
        let sel = selectedRange()
        let selected = (string as NSString).substring(with: sel)
        let replacement = mark + (selected.isEmpty ? "text" : selected) + mark
        guard shouldChangeText(in: sel, replacementString: replacement) else { return }
        replaceCharacters(in: sel, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: sel.location + mark.count, length: selected.isEmpty ? 4 : selected.count))
    }
}

/// A note with a title row, Template, and Expand (which the owner handles, so the
/// large editor can sit beside the board rather than over it).
struct NoteField: View {
    let title: String
    let symbol: String
    @Binding var text: String
    var placeholder: String
    var template: String? = nil
    var minHeight: CGFloat = 120
    var focusToken = 0
    var onNavigate: ((Int) -> Void)? = nil
    var onExpand: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: symbol).font(.subheadline.weight(.medium))
                Spacer()
                if let template, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("Template") { text = template }.controlSize(.small).help("Start from headings")
                }
                if let onExpand {
                    Button { onExpand() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .controlSize(.small).help("Write in the large editor beside the board (⌘⇧N)")
                }
            }
            MarkdownEditor(text: $text, placeholder: placeholder, minHeight: minHeight, autoGrow: true,
                           focusToken: focusToken, onNavigate: onNavigate)
                .background(Theme.cardFill)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
        }
    }
}
