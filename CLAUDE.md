# ManualAnalysis macOS — project conventions

The app is called **Think First** to users (`CFBundleDisplayName`, window title, About);
the App Store name is **Chess Think First** (decided 2026-11-19). The module, target,
bundle id and this repository keep the name ManualAnalysis — do not rename those: the
bundle id is where the library lives.

Native SwiftUI macOS app (universal, macOS 14+) for analyzing your own chess games
**by hand**: no engine, no coach, no evaluations of any kind. The point of the app is to
train the owner's own judgment. Sibling of `../ChessAnalysis` (the engine-backed client);
same tooling, same `ChessKit.swift`, different purpose.

## Objective

**Improve the owner's critical thinking in chess.** Stated by the owner 2026-11-19. Every
feature is judged by one question: does it make the owner decide, or decide for them?
Features that answer for the owner (engines, hints, "best move", auto-verdicts) fail it.
Features that make the owner commit before looking (hide-next, candidates, verdict
before reveal, questions with tentative answers, revisit on the second pass) pass it.

## Method

The app follows "How to Analyze Your Games — A ChessDojo Guide" (Kraai, Pruess,
Kavutskiy; the owner's copy is in `~/Downloads`), scaled to the owner's level
(1400-1600) and format (rapid): one or two questions per game with a 45-minute
budget and tentative answers; critical moments with candidates, threats, plan and
an own assessment; a mistake counts only when a better move is found and explained;
reasons in the book's dimensions (material, time, quality of position, thought
process); a lesson; spaced review. When adding a feature, ask what the book says first.

## Scope: rapid only

The owner plays rapid and analyzes rapid (decision 2026-11-19). `AppConfig.timeClass`
is the single class; `GameImporter.isAllowed` drops everything else at import, each site
client filters at the source, and `GameStore.purgeNonRapid()` removes strays at launch.
There is no time-class filter, focus switch or "all games" view — do not add one. A PGN
with no TimeControl tag is let in (OTB games).

## Hard rule

**Nothing in this app may evaluate a position or suggest a move.** No Stockfish, lc0,
Maia, UCI, remote analysis API, LLM coach, opening-book "best move", or eval bar. PGN
`[%eval]` tags are stripped on import and never shown. The only comparisons allowed are
against what was actually played in the game (guess-the-move) and the user's own notes.
Owner's decision, 2026-11-18. If a feature needs an engine to work, it does not belong here.

## Solo workflow

Solo project — commit directly to `main`. No branches, no PRs. Tag at milestones
(semver: `feat:` → minor, `fix:` → patch) and keep `MARKETING_VERSION` in `project.yml`
in step with the latest tag. Commit prefixes: `feat:` and `fix:`.

## CI & tests

`just ci` is the pre-push gate: `xcodegen generate` → build → XCTest.

```
edit → just ci (green) → git commit (feat:/fix:) → git push → [milestone] git tag
```

- The `.xcodeproj` is gitignored and generated from `project.yml`; run `just generate`
  after adding or removing source files.
- Tests (`ManualAnalysisTests`): ChessKit rules (perft, SAN), PGN tree parse/write
  round-trips (variations, comments, NAGs, clocks), FEN export, tree editing, parse
  throughput, the SQLite store (round-trip, dedup, Journal queries, FTS search, cascade
  delete), the analysis model (navigation, variations, annotations, guess-the-move).
- No remote CI — everything runs locally in seconds.
- **Seeing the UI**: `ManualAnalysisTests/SnapshotTests.swift` renders the real views into
  an offscreen window and writes PNGs to the app container's `tmp/` (paths printed as
  `SNAPSHOT name: …`). Run `just snapshots` and open the files. Use this instead of
  screenshots (the terminal has no screen-recording permission) and after any change to
  a view inside `NavigationSplitView`.

## Code shape

- `AnalysisModel` is one class in five files: the core (state, persistence, undo,
  navigation, annotation, export) and extensions `+Loop` (steps, timer, autoplay,
  questions), `+Judging` (candidates, improvements), `+Insights` (revisit, unevaluated
  lines, transitions, move rows, notes overview — all cached by `treeVersion`, which
  `save()` and `refresh` bump), `+Review`. Members are internal, not private, for that
  reason. Add a stored property to the core file only.
- Debounced saves run off the main thread (`GameStore.saveInBackground`); the pending copy
  stays until the write lands. `flush()` is the synchronous path for quit and tests.
- Who the owner is lives in `AppConfig.identity` (sites, display name, the names that mark
  their side). Do not read the username defaults anywhere else.
- Logging: `Log.store`, `Log.net`, `Log.importer` (`os.Logger`, subsystem
  `com.cybersecify.manualanalysis`).
- `LiveSiteTests` are skipped unless their env var is set; `SnapshotTests` render PNGs.

## SwiftUI pitfall (cost a day, 2026-11-18)

**Never use `.fixedSize(horizontal: false, vertical: true)` on anything inside the
`NavigationSplitView`.** On macOS 15 / Xcode 26 a `Text` with that modifier in the
detail column blanks the entire split view, sidebar included, with no log output and no
crash — the window shows only the toolbar. `Text` wraps on its own; drop the modifier.
The snapshot tests catch this: a blank `snapshot-main.png` means it is back.

## Distribution

`just notarize <build>` = `xcodegen` → Release archive (`generic/platform=macOS`, universal)
→ `-exportArchive` with `ExportOptions-DeveloperID.plist` (Xcode cloud-signs with the
team's Developer ID; the identity is not in the local keychain, which is fine) →
`notarytool` with the App Store Connect key `XXXXXXXXXX` (`~/.appstoreconnect/private_keys`)
→ staple → DMG with an Applications link → notarize and staple the DMG →
`dist/ManualAnalysis-<version>-<build>.dmg`. The build number must go up every time.
No App Store / TestFlight record exists for this app (bundle
`com.cybersecify.manualanalysis`); direct download is the only channel.

## Project facts

- `ManualAnalysis/Chess/ChessKit.swift` must stay byte-identical to
  `../ChessAnalysis/ChessAnalysis/Chess/ChessKit.swift` (and the iOS copy). Anything this
  app needs on top goes in `ChessKit+FEN.swift`.
- Storage: SQLite through GRDB (SPM, `project.yml` `packages:`), one file at
  `~/Library/Containers/com.cybersecify.manualanalysis/Data/Library/Application Support/
  ManualAnalysis/library.sqlite`. Schema and migrations in `Core/Database.swift`
  (`DatabaseMigrator`; add a new `registerMigration` for every schema change, never edit
  an existing one — six so far: `v1`, `v2-candidates`, `v3-reviews`, `v4-timeclass`,
  `v5-questions-improvements`, `v6-redlights-aftercheck`, `v7-revisit`, `v8-revisit-date`).
- The `timeClass` column stays (it is what the purge and the import filter read). The owner has ~5,000 games, so: keep trees out of memory until a game opens,
  keep Journal numbers as SQL over `annotation` / `guess`, and keep import parallel.
  The first build stored JSON files under `games/`; `GameStore` migrates those once.
  Nothing syncs anywhere.
- Network is used for exactly one thing: downloading your own PGNs from the public
  chess.com (`api.chess.com/pub`), lichess (`lichess.org/api/games/user`) and
  worldchess.com (`api.worldchess.com/api/gaming/...`) endpoints. No login, no tokens,
  and no calls to the cybersecify backend. `Core/OnlineGames.swift` mirrors
  `backend/apps/chess/{chesscom,lichess,worldchess}/downloader.py` (retry policy,
  variant filter, worldchess name/tag rewriting) — when the backend changes a site
  client, change it here too. The CLIs in `~/project/chess/downloads/{chess,worldchess}`
  are the same clients as command-line tools; what they do that the app also does:
  worldchess username → id through the profile route, `games_hidden` / 403
  `profile_activity_hidden` reported by name, refresh stops at games older than the
  newest stored minus an hour, chess.com monthly archives revalidated with ETags on
  refresh (304 = nothing new). None of the three sites needs a login for this.
  worldchess.com's PGN endpoint answers 406 unless the
  request sends `Accept: */*`. A live check exists:
  `TEST_RUNNER_MA_LIVE_WORLDCHESS=<player id> just test` runs
  `OnlineGamesTests.testLiveWorldchessDownload` against the site (skipped otherwise).
- Signing: team `SC273R5D22`, bundle `com.cybersecify.manualanalysis`, App Sandbox +
  hardened runtime; entitlements `network.client` and `files.user-selected.read-write`
  (PGN import/export panels).
- Universal binary (`ARCHS_STANDARD`); Debug builds compile only the active arch.
