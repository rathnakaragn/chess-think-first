import AppKit
import SwiftUI

/// Settings (⌘,): Profile · Analysis · Notes · About.
struct SettingsView: View {
    let store: GameStore
    let importer: ImportController

    var body: some View {
        TabView {
            ProfileSettings(store: store, importer: importer)
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
            AnalysisSettings()
                .tabItem { Label("Analysis", systemImage: "brain") }
            NotesSettings()
                .tabItem { Label("Notes", systemImage: "note.text") }
            AboutSettings(store: store)
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 600)
        .padding(.top, 4)
    }
}

/// Who you are on each site, checked against the site, with what the library holds.
private struct ProfileSettings: View {
    let store: GameStore
    let importer: ImportController
    @AppStorage(AppConfig.chesscomUserKey) private var chesscomUser = ""
    @AppStorage(AppConfig.lichessUserKey) private var lichessUser = ""
    @AppStorage(AppConfig.worldchessIdKey) private var worldchessId = ""
    @AppStorage(AppConfig.displayNameKey) private var displayName = ""
    @State private var status: [OnlineGames.Site: String] = [:]
    @State private var checking: Set<OnlineGames.Site> = []

    var body: some View {
        Form {
            Section {
                siteRow(.chesscom, $chesscomUser, prompt: "username")
                siteRow(.lichess, $lichessUser, prompt: "username")
                if AppConfig.worldchessEnabled {
                    siteRow(
                        .worldchess, $worldchessId, prompt: "username (the @name in your profile URL) or numeric id")
                }
            } header: {
                Text("Your accounts")
            } footer: {
                Text(
                    "Public profiles, read without logging in. A game's side is yours when one of these names is a player. Only rapid games are kept."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack(spacing: 10) {
                    Button {
                        importer.refresh(chesscom: chesscomUser, lichess: lichessUser, worldchess: worldchessId)
                    } label: {
                        Label("Refresh — new games from every site", systemImage: "arrow.clockwise")
                    }
                    .disabled(importer.busy || !AppConfig.identity.hasAnySite)
                    if importer.busy {
                        Button("Cancel") { importer.cancel() }
                        ProgressView().controlSize(.small)
                    }
                }
                if let p = importer.progress {
                    Text(p).font(.caption).foregroundStyle(.secondary)
                } else if let m = importer.message {
                    Label(m, systemImage: "checkmark.circle").font(.caption).foregroundStyle(Theme.praise)
                }
            } header: {
                Text("Downloads")
            } footer: {
                Text(
                    "Each account row above has a Download menu: the recent 50 rapid games, or everything. Refresh asks every site only for games newer than the library holds. ⌘R does the same from the main window."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            if AppConfig.worldchessEnabled {
                Section {
                    TextField("Display name", text: $displayName, prompt: Text(OnlineGames.worldchessMe))
                        .textFieldStyle(.roundedBorder)
                } header: {
                    Text("How you appear")
                } footer: {
                    Text(
                        "worldchess.com games carry real names, not usernames; yours is replaced with this so your side is always recognised. Leave empty for “\(OnlineGames.worldchessMe)”."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("In the library") {
                let counts = Dictionary(grouping: store.summaries, by: \.siteLabel).mapValues(\.count)
                ForEach(counts.keys.sorted(), id: \.self) { site in
                    LabeledContent(site == "pgn" || site == "paste" ? "PGN files" : site) {
                        Text("\(counts[site]!.formatted()) rapid game\(counts[site]! == 1 ? "" : "s")")
                            .monospacedDigit()
                    }
                }
                if store.summaries.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }

    private func siteRow(_ site: OnlineGames.Site, _ text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                // A visible border: in a grouped form a plain field reads as a label, not as something to type in.
                TextField(site.rawValue, text: text, prompt: Text(prompt)).textFieldStyle(.roundedBorder)
                Button("Check") { check(site, text.wrappedValue) }
                    .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty || checking.contains(site))
                if checking.contains(site) { ProgressView().controlSize(.small) }
                Menu {
                    Button("Recent 50 rapid games") {
                        importer.download(site: site, identifier: text.wrappedValue, all: false)
                    }
                    Button("Everything (all rapid games)") {
                        importer.download(site: site, identifier: text.wrappedValue, all: true)
                    }
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .menuStyle(.borderedButton)
                .fixedSize()
                .disabled(text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty || importer.busy)
                .help("Download this account's rapid games into the library")
            }
            if let line = status[site] {
                Label(line, systemImage: line.hasPrefix("✕") ? "xmark.circle" : "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(line.hasPrefix("✕") ? Theme.error : Theme.praise)
            }
        }
    }

    private func check(_ site: OnlineGames.Site, _ identifier: String) {
        checking.insert(site)
        status[site] = nil
        Task {
            defer { checking.remove(site) }
            do { status[site] = try await OnlineGames.verify(site: site, identifier: identifier) } catch {
                status[site] = "✕ " + error.localizedDescription
            }
        }
    }
}

private struct AnalysisSettings: View {
    @AppStorage(AppConfig.hideFutureKey) private var hideFuture = true
    @AppStorage(AppConfig.showMaterialKey) private var showMaterial = false
    @AppStorage(AppConfig.budgetMinutesKey) private var budgetMinutes = 45
    @AppStorage(AppConfig.autoRefreshKey) private var autoRefresh = true
    @AppStorage(AppConfig.goalRatingKey) private var goalRating = 2000
    @AppStorage(AppConfig.goalGamesKey) private var goalGames = 50

    var body: some View {
        Form {
            if AppConfig.worldchessEnabled {
                Section {
                    Stepper("Rating to reach: \(goalRating)", value: $goalRating, in: 1000...2600, step: 50)
                    Stepper("Held for \(goalGames) consecutive rapid games", value: $goalGames, in: 10...200, step: 10)
                } header: {
                    Text("Goal")
                } footer: {
                    Text(
                        "Shown at the top of the Journal from the ratings on your worldchess.com games. FIDE Online Arena titles: ACM 1100, AFM 1400, AIM 1700, AGM 2000, each held for 50 rapid games."
                            + (AppConfig.goalTitle.map { " Yours is \($0)." } ?? "")
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Check for new games when the app opens (once a day)", isOn: $autoRefresh)
            } header: {
                Text("Games")
            } footer: {
                Text("Asks each site set in Profile only for games newer than the library holds. ⌘R does it any time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Board") {
                Toggle("Hide the next moves when a game opens", isOn: $hideFuture)
                Toggle("Show material count under the board", isOn: $showMaterial)
            }
            Section {
                Stepper("Time budget per game: \(budgetMinutes) min", value: $budgetMinutes, in: 15...180, step: 5)
            } header: {
                Text("Questions timer")
            } footer: {
                Text(
                    "The book suggests 45–75 minutes for one or two questions at 1400–1600; a rapid game sits at the lower end. The timer turns orange past this."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Timer") {
                    Text("starts on your first edit; pauses after \(AnalysisModel.idleMinutes) minutes without one")
                }
                LabeledContent("Spaced review") { Text("3, 10 and 30 days after a game is marked analyzed") }
                LabeledContent("Red lights") { Text("general ones everywhere; an opening's when a game in it opens") }
            } header: {
                Text("Fixed")
            }
        }
        .formStyle(.grouped)
    }
}

private struct NotesSettings: View {
    @AppStorage(AppConfig.positionTemplateKey) private var positionTemplate = ""
    @AppStorage(AppConfig.gameTemplateKey) private var gameTemplate = ""

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Position note").font(.subheadline.weight(.medium))
                    editor($positionTemplate, placeholder: AppConfig.defaultPositionTemplate)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Game notes").font(.subheadline.weight(.medium))
                    editor($gameTemplate, placeholder: AppConfig.defaultGameTemplate)
                }
            } header: {
                Text("Templates")
            } footer: {
                Text(
                    "What the Template button inserts into an empty note. Markdown: ## heading, - list, **bold**, _italic_, `code`. Leave empty for the built-in headings."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section("Editor") {
                LabeledContent("Keys") {
                    Text(
                        "⌘B bold · ⌘I italic · ⌘← ⌘→ step the board · ⌘⇧N large editor · Return on the board focuses the note"
                    )
                }
            }
        }
        .formStyle(.grouped)
    }

    private func editor(_ text: Binding<String>, placeholder: String) -> some View {
        MarkdownEditor(text: text, placeholder: placeholder, minHeight: 90, fontSize: 13, autoGrow: true)
            .background(Theme.cardFill).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline, lineWidth: 1))
    }
}

private struct AboutSettings: View {
    /// docs/ACKNOWLEDGEMENTS.md, bundled with the app: the licences of what it is built on.
    static let acknowledgements: String =
        (Bundle.main.url(forResource: "ACKNOWLEDGEMENTS", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) })
        ?? "The acknowledgements are missing from this build."

    let store: GameStore

    var body: some View {
        Form {
            Section {
                LabeledContent("Version") {
                    Text(
                        "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"))"
                    )
                }
                LabeledContent("Library") {
                    HStack {
                        Text("\(store.count.formatted()) rapid games").monospacedDigit()
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([store.dbURL])
                        }
                        .controlSize(.small)
                    }
                }
                LabeledContent("Backups") {
                    let b = store.backups()
                    HStack {
                        Text(
                            b.isEmpty
                                ? "none yet"
                                : "\(b.count) daily cop\(b.count == 1 ? "y" : "ies"), latest \(b.first?.lastPathComponent.replacingOccurrences(of: "library-", with: "").replacingOccurrences(of: ".sqlite", with: "") ?? "")"
                        )
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([b.first ?? store.backupsDirectory])
                        }
                        .controlSize(.small).disabled(b.isEmpty)
                    }
                }
            }
            Section {
                Text(
                    "Objective: improve your critical thinking in chess. Think First never evaluates a position — no engine, no coach, no eval bar; `[%eval]` tags are dropped on import — because the judgment has to be yours for the thinking to improve. The method follows “How to Analyze Your Games — A ChessDojo Guide”, scaled to rapid games at 1400–1600."
                )
                .font(.callout)
            }
            Section {
                Text(
                    "Network is used only to download your own games from \(AppConfig.siteList("and")), and only when you ask. Nothing is uploaded, synced or sent anywhere."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                DisclosureGroup("Acknowledgements") {
                    ScrollView {
                        Text(Self.acknowledgements)
                            .font(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 220)
                }
                Text(
                    "Chess pieces by Colin M.L. Burnett (BSD licence). Storage by GRDB.swift (MIT licence). Not affiliated with \(AppConfig.sites.map(\.rawValue).joined(separator: ", ")) or ChessDojo."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
