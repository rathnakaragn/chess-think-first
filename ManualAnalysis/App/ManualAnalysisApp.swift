import SwiftUI

@main
struct ManualAnalysisApp: App {
    @State private var store: GameStore
    @State private var importer: ImportController
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        let store = GameStore()
        _store = State(initialValue: store)
        _importer = State(initialValue: ImportController(store: store))
        AppDelegate.onTerminate = { store.flush() }
    }

    var body: some Scene {
        Window("Think First", id: "main") {
            MainView(store: store, importer: importer)
                .tint(Theme.accent)
                .frame(minWidth: 1000, minHeight: 640)
        }
        .defaultSize(width: 1360, height: 880)
        .commands {
            GameCommands()
            CommandGroup(after: .toolbar) {
                Button("Refresh Games") {
                    NotificationCenter.default.post(name: .refreshRequested, object: nil)
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        Window("Think First Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 820, height: 600)
        .commands { HelpCommands() }

        Settings {
            SettingsView(store: store, importer: importer)
        }
    }
}

/// Help menu: the method, ⌘?.
struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Think First Help") {
                HelpState.shared.selection = nil
                openWindow(id: "help")
            }
            .keyboardShortcut("?", modifiers: .command)
        }
    }
}

/// Files opened from the Finder arrive here; the main view picks them up. The store's
/// last debounced save is flushed here too, whether or not a window is still open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var onTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppDelegate.onTerminate?() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        NotificationCenter.default.post(name: .openPGNFiles, object: urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

extension Notification.Name {
    static let openPGNFiles = Notification.Name("manualanalysis.openPGNFiles")
    /// ⌘R / the ↻ button: ask every linked site for games newer than the library holds.
    static let refreshRequested = Notification.Name("manualanalysis.refreshRequested")
}
