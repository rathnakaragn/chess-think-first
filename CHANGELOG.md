# Changelog

## Unreleased

Play through shows its own panel (revisit mark and game notes); candidates, verdicts
and reasons appear from Think and judge on.
Reason groups follow the book: Material, Time, Quality of position, Thought process,
Knowledge; the help names the same five.
Welcome: the Up next button shows three reasons and no longer cuts off. Journal: the
five stat cards are the same height. One Critical button (under the board), not two.
Captions and hints use the secondary text colour instead of the paler tertiary one;
the shortcut line under the board is a size larger. The board sits directly between
the two player bars; spare height goes below the caption.
The buttons under the board show their names when there is room (Next decision, Main
line, Alternative, Critical, Revisit) and all have VoiceOver names; the two variation
buttons appear only where they apply. Up next rows list every reason, wrapped, instead
of four and a hover.
Journal scores (By opening, Lines) are coloured only from five games on: green at 55%,
red under 45%. Up next has a key for its chip colours.
Welcome: one main button. With an empty library it is “Get my recent games” (the latest
50 from each account); with games it is the review or Up next button, now above the
import card. Each account row has one Download menu instead of two buttons. Settings:
the account name fields have a border so they read as fields.
An error verdict with no improvement shows as “Mistake · no better move yet” in grey
under the board. Help: candidates are played on the board, not typed. Explanatory
paragraphs in the Journal and Up next stop at a readable width.

## 0.4.0 — 2026-12-29

Help: the Journal's goal-line paragraph is left out of the App Store build, which has
no goal line.
Mac App Store readiness: `just appstore` (signed .pkg), validate and upload recipes;
the store build leaves worldchess.com out (no row, download, refresh or goal line);
privacy manifest; privacy policy (docs/PRIVACY.md); listing answers and reviewer notes
(docs/APP_STORE.md).
Acknowledgements in Settings → About: the piece set (Colin M.L. Burnett, BSD) and
GRDB.swift (MIT), with the licence texts bundled.
"Try a sample game" on the welcome screen while the library is empty.
Pre-commit hooks and swift-format config. GitHub repository renamed chess-think-first.
Code names renamed from ManualAnalysis to ThinkFirst (source folder, target, module,
scheme, .app and DMG names). The bundle id and the data folder are unchanged.

## 0.3.0 — 2026-11-20

Review pass: load errors shown, backup before purge off the main thread, a savepoint
per imported game, deletes safe from queued saves, uncapped refresh with ETags only for
whole months, flush on quit, one definition of mistake, cached search, MIT licence,
no personal ids in the repo, goal as a setting, store split into extensions, migration
and importer tests (schema v12).
Commitment prompts need the material deficit to last four plies, and show the
material line, so a trade in progress no longer reads as a sacrifice.
Position search: the move list shows your other games that reached this position
(any move order, first 12 moves) and what you played from it (schema v11).
Help window (⌘?) with a ? beside each panel, from docs/METHOD.md.
Journal shows the Arena Grandmaster goal line from your worldchess ratings.
Journal opens with "Watch for today": red lights, top reason with trend, candidate
rate with trend, weakest line, clock losses, next game.
Automation: refresh on launch once a day, daily library backups (seven kept), the
timer pauses after ten idle minutes; the "your opening" bonus is per color.
Lines card in the Journal: your repertoire as a tree with score per branch (schema v10).
Up next ranks by game quality without an engine: how the game ended, length, opponent
in range, long thinks from the clocks, material swings, your main openings, recency.
Signals stored per game (schema v9, backfilled). Downloads on the Profile tab.

## 0.2.0 — 2026-11-19

Display name: Think First (App Store: Chess Think First). Bundle id unchanged.

Notes editor: no spell check, real italic, markers hidden off the current line, grows
with content, ⌘← ⌘→ step the board, Return focuses the note, ⌘⇧N large editor beside
the board, Notes tab overview, lesson in the same editor, Markdown export, templates in
Settings.
Notes: one Markdown editor per position and per game (live styling, lists, ⌘B/⌘I,
template, expand to a large window) replaces the small text fields; old candidates /
threats / plan text and after-check notes are merged into the notes under headings.
Review pass: model split into five files with a tree-walk cache; saves off the main
thread; one Identity; os.Logger; editor restyles only changed paragraphs; drill code
and other leftovers removed; importer outcomes explicit; live tests isolated. Flow:
replay auto-ticks and opens the game notes, "decision n of m" under the board, method
items collapsible with counts, revisit marks dated ("marked yesterday" in Up next,
schema v8), reviews fall back to transitions, the app opens on Up next once it has games.
Simplified: three steps (Play through · Think and judge · Lesson) with a Done button,
three tabs (Think · Notes · Game); questions, transitions, second pass, critical list
and after-check folded under "More from the method" in the Game tab; lighter controls
and move-list header.
From the book: revisit marks (R) and a second-pass step, unevaluated lines flagged ∅,
transition prompts (out of the opening, commitments, into the endgame). Schema v7.
Flow: Think panel follows the turn (verdict first after a reveal, with the candidates
you listed), step strip with click-to-set-up steps, progress line, ⌥→ next decision,
space autoplay, auto-starting timer in the toolbar, board frame tinted per mode, red
lights at the start only, guess-the-move drill retired from the UI.
Settings split into Profile (identities with Check, display name, library counts),
Analysis (timer budget added), Notes (templates), About.
worldchess.com: username or id accepted (profile route), hidden games reported by
name, refresh stops by time like the backend; chess.com refresh uses ETags.
Refresh (↻, ⌘R): incremental fetch of new rapid games from every configured site.
Fix: worldchess.com downloads failed on every game (406 to the PGN Accept header) and
worldchess games were labeled chess.com.

Rapid only: other time classes are filtered at each site and at import, purged from
the library at launch; the Rapid focus switch, time-control filter and Rapid / All
view are gone.

## 0.1.0 — 2026-11-18

Right column: move list sized to content, Hide-next switch and line menu in its header,
the note moved into Think. After-check reflection per game and confirmed / refuted on
each improvement (schema v6). Red lights: rules from lessons, shown before you play and
in games of the same opening.

Fix: the main window rendered blank (toolbar only) because of a `fixedSize` modifier on a
text in the split view's detail; removed everywhere. Snapshot tests render every screen
to PNG so the UI can be checked without screen-recording permission.

After reading "How to Analyze Your Games" (ChessDojo): rapid focus, clock story per
move (fast / time pressure), mistake reasons in the book's dimensions, queue weights
without the main-pool bonus, material readout off by default; questions per game with
a 45-minute timer and tentative answers; improvement before verdict (a mistake needs a
better move, picked from a line or played on the board, with why); explicit "Mark
analyzed"; spaced review now asks for the improvement and counts repeated mistakes.
Schema v4 (timeClass) and v5 (questions, analysis time, improved).

Onboarding on the welcome screen (site identifiers + download), a persistent import
status bar with Cancel, undo/redo for every discrete edit, spaced re-analysis at 3 / 10
/ 30 days (re-guess critical moments blind, confirm the lesson). Schema v3.

Candidate moves entered on the board and scored against the move played (think panel,
guess-the-move, Journal). Journal trends by month (table + chart) and by opening.
"Up next" queue ranking unanalyzed games by loss / opponent strength / length / main
pool / recency. Time-control filter in the sidebar.

Site downloads aligned with the backend's clients (retry / Retry-After / lichess
minute, chess.com variants skipped) and worldchess.com added (player id → paged
listing → per-game PGN, tags rewritten from the listing).

SQLite library (GRDB): summaries in memory, trees on demand, Journal as SQL,
full-text search over notes; parallel PGN import with progress; download the whole
chess.com / lichess history. Built for a library of ~5,000 games.

First build. Library (PGN files, paste, drag-drop, Finder open, chess.com / lichess
download), game tree with variations / comments / NAGs, hide-next-moves, think notes
(candidates / threats / plan / assessment), verdicts and mistake tags, critical moments,
six-step protocol, guess-the-move drill, Journal, PGN export with the analysis inlined.
