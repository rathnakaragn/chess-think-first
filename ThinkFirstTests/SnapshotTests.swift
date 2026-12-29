import AppKit
import SwiftUI
import XCTest
@testable import ThinkFirst

/// Renders the real views into an offscreen window and writes PNGs, so the UI can be
/// looked at without screen-recording permission. Paths are printed; nothing is asserted
/// beyond "it rendered something".
@MainActor
final class SnapshotTests: XCTestCase {
    private let samplePGN = """
    [White "me"]
    [Black "them"]
    [Result "0-1"]
    [TimeControl "600"]
    [Opening "Italian Game: Two Knights Defense"]
    [Date "2025.11.02"]

    1. e4 {[%clk 0:09:58]} e5 {[%clk 0:09:57]} 2. Nf3 {[%clk 0:09:50]} Nc6 {[%clk 0:09:54]} 3. Bc4 {[%clk 0:09:40]} Nf6 {[%clk 0:09:52]} 4. Ng5 {[%clk 0:09:30]} d5 {[%clk 0:09:48]} 5. exd5 {[%clk 0:09:28]} Nxd5 {[%clk 0:09:45]} 6. Nxf7 {[%clk 0:08:20]} Kxf7 {[%clk 0:09:44]} 0-1
    """

    private func snapshot<V: View>(_ view: V, size: CGSize, name: String) throws -> URL {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
        window.layoutIfNeeded()
        // Let SwiftUI settle: a few run-loop turns.
        for _ in 0..<12 { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        let content = try XCTUnwrap(window.contentView)
        let rep: NSBitmapImageRep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        let data: Data = try XCTUnwrap(rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]))
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("snapshot-\(name).png")
        try data.write(to: url)
        print("SNAPSHOT \(name): \(url.path)")
        window.orderOut(nil)
        return url
    }

    func testRenderMainWindowAndAnalysis() throws {
        let store = GameStore(inMemory: true)
        store.addNow(GameImporter.parse(samplePGN, source: "pgn", myNames: ["me"]).games)
        _ = try snapshot(MainView(store: store, importer: ImportController(store: store)).frame(width: 1300, height: 860), size: CGSize(width: 1300, height: 860), name: "main")
        let model = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        model.forward(); model.forward(); model.forward()
        _ = try snapshot(AnalysisView(model: model).frame(width: 1300, height: 860), size: CGSize(width: 1300, height: 860), name: "analysis")
    }

    func testRenderPieces() throws {
        let store = GameStore(inMemory: true)
        store.addNow(GameImporter.parse(samplePGN, source: "pgn", myNames: ["me"]).games)
        let importer = ImportController(store: store)
        _ = try snapshot(SettingsView(store: store, importer: importer), size: CGSize(width: 600, height: 560), name: "settings")
        HelpState.shared.selection = HelpTopic.candidates.rawValue
        _ = try snapshot(HelpView(doc: HelpDoc(markdown: try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/METHOD.md"), encoding: .utf8))).frame(width: 820, height: 600), size: CGSize(width: 820, height: 600), name: "help")
        _ = try snapshot(WelcomeView(store: store, importer: importer, open: { _ in }).frame(width: 900, height: 700),
                         size: CGSize(width: 900, height: 700), name: "welcome")
        let empty = GameStore(inMemory: true)
        _ = try snapshot(WelcomeView(store: empty, importer: ImportController(store: empty), open: { _ in }).frame(width: 900, height: 700),
                         size: CGSize(width: 900, height: 700), name: "welcome-empty")
        let library = LibraryModel()
        _ = try snapshot(NavigationSplitView { LibrarySidebar(selection: .constant(nil), store: store, library: library, importer: importer) } detail: { Text("detail") }
                            .frame(width: 900, height: 700), size: CGSize(width: 900, height: 700), name: "sidebar")
        _ = try snapshot(NavigationSplitView { Text("side") } detail: { Text("detail") }.frame(width: 900, height: 700),
                         size: CGSize(width: 900, height: 700), name: "splitplain")
    }

    struct SplitProbe<D: View>: View {
        let store: GameStore; let importer: ImportController; let library: LibraryModel; let detail: () -> D
        @State private var selection: SidebarItem? = .journal
        var body: some View {
            NavigationSplitView { LibrarySidebar(selection: $selection, store: store, library: library, importer: importer) } detail: { detail() }
        }
    }

    func testRenderScreensInSplit() throws {
        let store = GameStore(inMemory: true)
        store.addNow(GameImporter.parse(samplePGN, source: "pgn", myNames: ["me"]).games)
        let importer = ImportController(store: store)
        let size = CGSize(width: 1300, height: 860)
        store.addRedLight("Count the defenders before taking on f7", opening: "Italian Game", from: store.summaries[0].id)
        _ = try snapshot(SplitProbe(store: store, importer: importer, library: LibraryModel()) { JournalView(store: store) { _ in } }, size: size, name: "journal")
        _ = try snapshot(SplitProbe(store: store, importer: importer, library: LibraryModel()) { QueueView(store: store) { _ in } }, size: size, name: "queue")
        let model = AnalysisModel(game: store.load(store.summaries[0].id)!, store: store, hideFuture: false)
        model.toEnd(); model.back(); model.verdict = .mistake
        model.comment = "## Candidates\n- Nxf7 wins the exchange **if** the king must take\n- Qf3 keeps the pin\n\n## Threats\nNothing concrete; _h6_ comes next\n\n## Plan\nTrade into the endgame with `Nxf7`?"
        _ = try snapshot(SplitProbe(store: store, importer: importer, library: LibraryModel()) { AnalysisView(model: model) }, size: size, name: "analysis-playthrough")
        model.toggle(.play)                              // step 1 done: the judging panel
        _ = try snapshot(SplitProbe(store: store, importer: importer, library: LibraryModel()) { AnalysisView(model: model) }, size: size, name: "analysis-split")
        model.forward()                                  // 6... Kxf7: now my turn
        _ = try snapshot(SplitProbe(store: store, importer: importer, library: LibraryModel()) { AnalysisView(model: model) }, size: size, name: "analysis-myturn")
        model.back()
        model.largeNote = true
        _ = try snapshot(SplitProbe(store: store, importer: importer, library: LibraryModel()) { AnalysisView(model: model) }, size: size, name: "analysis-largenote")
        model.largeNote = false
    }
}
