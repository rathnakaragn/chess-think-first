# Think First (macOS) — project conventions

The app is called **Think First** to users (`CFBundleDisplayName`, window title, About);
the App Store name is **Chess Think First** (decided 2026-11-19). The GitHub repository
is `rathnakaragn/chess-think-first` (renamed 2026-12-29 to match the App Store name). The
module, target, scheme and source folder are `ThinkFirst` (renamed from ManualAnalysis
2026-12-29). Three things keep the old name and must not be renamed, because the library
lives under them: the bundle id `com.cybersecify.manualanalysis`, the data folder
`Application Support/ManualAnalysis/` (`GameStore.swift`) and the log subsystem. The
local checkout folder may still be called ManualAnalysis; git does not care.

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
Kavutskiy; the book is not in the repository), scaled to the owner's level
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

Solo project — commit directly to `main`. No branches, no PRs, no remote CI.

### Three rules

1. **Always on `main`** — never create a branch; commit directly to `main`.
2. **Push often** — `git push` after every commit or two (GitHub is the backup).
3. **Deploy / tag at milestones** — build the DMG (`just notarize <build>`) when a
   feature is done and working; `git tag` when a meaningful set of features is complete,
   not on every build.

### Commits

Two prefixes only:

- `feat:` — new features
- `fix:` — everything else (bugs, deps, config, refactor, docs, cleanup)

### Tagging (semver)

- `feat:` work → bump **minor** (v0.1.0 → v0.2.0)
- `fix:`-only work → bump **patch** (v0.1.0 → v0.1.1)

```sh
git tag vX.Y.Z && git push origin vX.Y.Z
git describe --tags --abbrev=0   # latest tag
```

Keep `MARKETING_VERSION` in `project.yml` equal to the latest tag; the build number
passed to `just notarize` must go up on every build.

## CI

`just ci` is the local pre-push gate — nothing reaches `main` without it green:

```
edit → just ci (green) → git commit (feat:/fix:) → git push → [milestone] tag → [DMG]
```

- The `ci` recipe chains **generate** (xcodegen, the install step) → **build** (the
  compiler is the lint) → **test** (XCTest).
- No GitHub Actions — deliberate for a solo project. The discipline is: don't push
  without `just ci` green.
- The `.xcodeproj` is gitignored and generated from `project.yml`; run `just generate`
  after adding or removing source files.
- Tests (`ThinkFirstTests`): ChessKit rules (perft, SAN), PGN tree parse/write
  round-trips, FEN export, tree editing, parse throughput, the SQLite store (round-trip,
  dedup, Journal queries, FTS search, cascade delete), the analysis model (navigation,
  variations, annotations, candidates, improvements, review, steps, timer), site
  clients' pure parts. `LiveSiteTests` run only with their env var set; `SnapshotTests`
  render PNGs.
- **Seeing the UI**: `just snapshots` renders the real views into an offscreen window
  and prints PNG paths in the app container's `tmp/`. Use it instead of screenshots (the
  terminal has no screen-recording permission) and after any change to a view inside
  `NavigationSplitView`.

## Project facts

- `ThinkFirst/Chess/ChessKit.swift` must stay byte-identical to
  `../ChessAnalysis/ChessAnalysis/Chess/ChessKit.swift` (and the iOS copy). Anything this
  app needs on top goes in `ChessKit+FEN.swift`.
- Storage: SQLite through GRDB (SPM, `project.yml` `packages:`), one file at
  `~/Library/Containers/com.cybersecify.manualanalysis/Data/Library/Application Support/
  ManualAnalysis/library.sqlite`. Schema and migrations in `Core/Database.swift`
  (`DatabaseMigrator`; add a new `registerMigration` for every schema change, never edit
  an existing one — twelve so far, `v1` through `v12-note-orphans`; the list is the
  `registerMigration` calls in that file).
- `position` table: one row per main-line position of each game for the first 24 plies,
  keyed by FEN without move counters (`PositionRow.key`), so transpositions match; written
  in `Database.save`, cascade-deleted with the game. `GameStore.sighting` is the only reader.
- `docs/METHOD.md` is the in-app help (Help menu, ⌘?, the ? buttons): one `## ` section
  per `HelpTopic` case in `Features/Help/HelpView.swift`; a test checks every case has a
  section. A paragraph that mentions worldchess is dropped from the App Store build's help
  (`HelpDoc`), so keep such sentences in a paragraph of their own. Bundled as a resource through `project.yml`; edit the Markdown, not Swift.
- `Core/GameStore.swift` is persistence only; the Journal queries, the Lines tree and
  position search, the goal line and the Up next ranking are extensions in
  `GameStore+Journal/Lines/Goal/Queue.swift`; `openingFamily` is `Core/OpeningFamily.swift`.
- `Core/GameQuality.swift` is the engine-free "is this game worth analyzing" ranking
  for Up next: signals (`longThinks`, `materialSwings`, `termination`) computed once at
  import and stored on the game row; the score computed per queue build. Anything that
  would need an engine to judge a game does not belong there.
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
- Mac App Store: `just appstore <build>` exports a signed `.pkg` with
  `ExportOptions-AppStore.plist`; `appstore-validate` / `appstore-upload` send it.
  That build is compiled with `APPSTORE` (`STORE_FLAGS=APPSTORE`) and leaves
  worldchess.com out (owner's decision 2026-12-29: its API is not documented for third
  parties): `AppConfig.worldchessEnabled` / `AppConfig.sites` gate the account row,
  download, refresh, display name and the Journal goal line. Anything new that touches
  worldchess must go through those two; `just test-appstore` tests the variant.
  `docs/APP_STORE.md` holds the listing answers and the reviewer notes;
  `docs/PRIVACY.md` is the privacy policy the listing links to;
  `ThinkFirst/PrivacyInfo.xcprivacy` is the privacy manifest (UserDefaults only).
- `docs/ACKNOWLEDGEMENTS.md` (piece set, GRDB) is bundled and shown in Settings → About;
  add a section there when a dependency or an asset with a licence is added.
- `Core/SampleGame.swift` is a public-domain game offered on the welcome screen only
  while the library is empty, so the app can be tried (and reviewed) with no account.
- Notarization reads `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH` from a `.env`
  next to the justfile (gitignored; `.env.example` shows the shape).
- Signing: team `SC273R5D22`, bundle `com.cybersecify.manualanalysis`, App Sandbox +
  hardened runtime; entitlements `network.client` and `files.user-selected.read-write`
  (PGN import/export panels).
- Universal binary (`ARCHS_STANDARD`); Debug builds compile only the active arch.
