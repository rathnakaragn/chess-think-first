# Think First (macOS)

Display name **Think First**; App Store name **Chess Think First**; GitHub repository
`chess-think-first`; code module and target `ThinkFirst`. The bundle id remains
`com.cybersecify.manualanalysis`, because the library lives under it.

**Objective: improve the owner's critical thinking in chess.** Everything in the app is
judged by that: does it make you decide, or does it decide for you?

Native SwiftUI desktop app — **universal (Apple silicon + Intel), macOS 14+** — for
analyzing your own chess games **by hand**. No engine, no coach, no evaluations: the
app gives you the board, your games, a place to write your thinking, and a drill that
checks your judgment only against what you actually played. The goal is to train your
own critical thinking, not to borrow a machine's.

It is the sibling of `../ChessAnalysis` (the engine-backed client) and shares its
rules engine (`ChessKit.swift`), board, tooling and conventions.

## Build & run

Requires Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) and
[`just`](https://github.com/casey/just) (`brew install xcodegen just`). The project
file is generated:

```sh
just generate      # project.yml → ThinkFirst.xcodeproj
just run           # build the Debug app and launch it
just ci            # generate → build → test (pre-push gate)
just release       # Release build into ./dist/ThinkFirst.app
just notarize 1    # Developer ID build, notarized, as dist/ThinkFirst-<ver>-1.dmg — installs anywhere
just dmg 1         # quick DMG of a Release build (this Mac only; elsewhere right-click → Open)
just appstore 1    # Mac App Store build (no worldchess.com): signed .pkg in /tmp/ThinkFirst-appstore
```

Submitting to the Mac App Store is described in [docs/APP_STORE.md](docs/APP_STORE.md);
the privacy policy is [docs/PRIVACY.md](docs/PRIVACY.md).

or `open ThinkFirst.xcodeproj` after generating.

## What's in the window

The app is built around one loop: get the game in, hide what comes next, think,
reveal, judge, write the lesson, move on.

- **Rapid only.** The library holds rapid games and nothing else. chess.com archives
  are filtered by their own `time_class`, lichess by `perfType=rapid`, worldchess.com
  by the listing's control name, and every PGN import by its TimeControl tag (a PGN
  with no tag is let in). Anything else is counted and left out; a game of another
  class found in the library at launch is removed.
- **Daily refresh on launch** (Settings → Analysis, on by default): once a day when the
  app opens, every site you set up is asked for new games. **Daily backup**: a copy of
  the library is written to `backups/` beside it on each first launch of the day, the
  newest seven kept (About shows them). **Idle timer**: the analysis timer pauses after
  ten minutes without an edit or a board move and resumes with the next one.
- **Refresh** (↻ in the sidebar toolbar, ⌘R, the welcome page, the + menu) — asks
  every site you set up for games newer than the library holds: chess.com month by
  month until a month brings nothing new (an unchanged month answers 304 to its ETag
  and ends the walk), lichess with `since` the newest stored game, worldchess.com page
  by page until the page reaches games older than the newest stored one. Reports per
  site. worldchess.com takes your username or numeric id, and says so when a player's
  games are hidden.
- **Welcome** — your chess.com / lichess usernames and worldchess player id, each with a
  Download menu (recent 50 rapid games, or everything). One main button: "Get my recent
  games" while the library is empty (the latest 50 from each account), then the review that
  is due or the game that is up next; import and paste buttons beside it. Downloads and imports show a status bar at the
  bottom of the window with a Cancel button, and the outcome stays until dismissed.
- **Undo** — ⌘Z reverses any discrete edit: a played move, a deleted or promoted
  line, a verdict, a tag, a critical flag, a candidate, a protocol step, the status.
  The board goes back to where you were. Typing in a text field has the field's own undo.
- **Spaced review** — 3, 10 and 30 days after you mark a game analyzed, it comes back
  (sidebar badge, top of Up next, the welcome screen): with the next moves hidden you
  revisit its critical moments (your flagged moves on the main line, else your ? / ??
  moves) and choose a move. The answer is the **improvement you found** when there is
  one, else the move you played; choosing the old mistake again is counted. → for the
  next; at the end you see the score and your lesson to confirm or rewrite. Three
  reviews and the game retires.
- **Library (sidebar)** — every imported game: opponent and rating, your color,
  result, opening, time control, date, analysis status, critical-moment flag and the
  lesson once written. Search (opponent, opening, lesson, date) and filter by color /
  result / status. Games arrive by **Import PGN files…** (⌘O), **Paste PGN** (⌘⇧V),
  drag-and-drop onto the sidebar, opening a `.pgn` from the Finder, or **Download
  recent / all games** from chess.com, lichess or worldchess.com (public APIs, no
  login; set your usernames / worldchess player id in Settings). These are the same
  endpoints and manners as the backend's downloaders: descriptive User-Agent, 30 s per
  request, retries with backoff, chess.com's `Retry-After` honoured, lichess's minute
  after a 429, chess variants skipped, worldchess games fetched one PGN at a time with
  a pause. Parsing runs on every core with a progress line; a
  whole history of thousands of games takes well under a minute. Your side is told
  from the names in Settings; if neither player matches, the app asks once per
  import. Duplicates are skipped by game link. Search also hits your notes and
  comments (full-text).
- **The loop on screen** — three steps across the top of the right column: **Play
  through · Think and judge · Lesson**. The current step is the first unticked one;
  clicking a step sets the board and panel up for it (Play through starts autoplay from
  the start with the next moves hidden; Lesson opens the Game tab with the cursor in
  the lesson); **Done** ticks it and moves on. Everything else from the method lives
  under "More from the method" in the Game tab. Under the board a progress line shows where you are without
  revealing a move. **⌥→** jumps to your next decision, showing the opponent's reply in
  passing; **space** plays the game through at one move a second. The timer starts on
  your first edit and shows in the toolbar.
- **Think follows the turn.** At your move: candidates, thinking, assessment. After →
  reveals what you played: the verdict block first, with the candidates you had listed,
  the six verdict buttons, the better move and the reasons; then one line of thinking
  about what the opponent wants. The board frame turns blue in candidate mode, orange in
  improvement mode, green during a review.
- **Board** — click a piece, click a square; promotions ask which piece. Any move
  you play that isn't the game move becomes a **variation** in the tree (re-playing
  an existing move just follows it). Last move highlighted; player bars show names,
  ratings, who is to move and the clocks from `[%clk]`. Material count under the
  board (Settings toggle).
- **Moves** — the whole tree, variations indented, sized to its content so the notes
  below get the space. Its header holds the **Hide next** switch and the line menu
  (delete, promote, make main line). Click to jump; right-click for
  verdict, critical flag, promote / make main line / delete from here. With **Hide
  next moves** (H, on by default for every game you open) only the path to the
  current position is shown, so you cannot peek.
- **Clock story** — under the board: how long the move took, what was left, and
  "fast" (under 3 s after the opening) or "time pressure" (under a minute). The move
  list marks both with a bolt and an hourglass.
- **Think** — for the current position: candidate moves entered **on the board**
  (turn on "Add from board", ⌘K or C, then play each move you would consider; click a
  chip to explore it as a variation), why you chose them, the opponent's threats, your
  then one **note** per position in a Bear-style Markdown editor: headings, lists that
  continue on Return, **bold**, _italic_, `code`, ⌘B / ⌘I, markers hidden except on the
  line you are editing, no spell check (moves are not typos), growing with its content.
  Return on the board puts the cursor in the note; ⌘← / ⌘→ step the board without
  leaving it. Template inserts your headings (editable in Settings). The expand button
  or ⌘⇧N opens the **large editor beside the board** in place of the move list.
- **Notes tab** — every note in the game, first line each, click to jump; Copy as
  Markdown. The Share menu also exports the whole game's notes as a `.md` file.
  Your assessment (Informator symbols) and the red lights for this game sit under it. Once a move is revealed the panel says
  whether it was among the candidates you listed before it. A verdict of ?!, ? or ??
  asks for the **better move** first: pick a line you already looked at or play it on
  the board, say why it is better, then why you missed it (reasons grouped as the book
  does: material, time, quality of position, thought process, knowledge).
  Later, after checking elsewhere, mark the improvement **confirmed** or **refuted**;
  the app never checks anything itself. For the move just played: your verdict
  (!!, !, !?, ?!, ?, ??) and, for errors, *why* (missed threat, calculation, wrong plan,
  time pressure, …). Press **M** to flag a critical moment; ⌘⇧[ ⌘⇧] jump between them.
- **Up next first.** Once the library has games the app opens on Up next, not the
  welcome page.
- **Revisit marks and the second pass** — press R (or the bookmark button) on anything
  you are not sure about and move on; the first pass should not stall. The protocol's
  "Come back later" step, ideally after sleeping on it, jumps through the marks and
  the lines that end without an evaluation. A game with marks waiting ranks higher in
  Up next, and higher still once a night has passed ("second pass: marked yesterday").
- **Lines must end in an evaluation.** A variation whose last position has neither an
  assessment symbol nor a word is flagged ∅ in the move list, counted in its header
  (click to jump), and listed before "Mark analyzed". The book's rule: no chicken scratch.
- **Transitions** — the positions the book says to evaluate are found from the game:
  your first decision from move 10 (out of the opening), moves of yours that gave
  material away (commitments, up to three), and the first position with both queens
  gone (into the endgame). Each shows a prompt with the book's question in the Think
  panel, and the Game tab lists them with whether you assessed them.
- **Three steps** — Play through (next moves hidden, one move a second), Think and
  judge (candidates before the reveal, verdict after, a better move and a reason for
  a mistake, questions with tentative answers against the 45-minute budget), Lesson
  (one sentence, a red light if it keeps coming back, "Mark analyzed"). Done moves
  between steps and says what is missing; it never blocks.
- **Guess the move** — retired: hide-next plus candidates measures the same thing better.
- **Up next** — the queue: reviews due and second passes first, then unanalyzed games
  ranked by what is likely to teach you something, judged without an engine: losses
  and draws; decided on the board rather than on the clock (Termination tag); 25–60
  moves; an opponent within reach; where your clock went (main-line moves that took a
  minute or more, from the `[%clk]` tags); whether the material lead changed hands; the
  openings you play most; recent play. Each row lists all of its reasons.
  The per-game signals are computed at import and stored (`longThinks`,
  `materialSwings`, `termination`), the score when the queue is built.
- **Red lights** — your rules, distilled from lessons: a card in the Journal to add,
  edit and remove them, a "Before you play" card on the welcome screen, and the
  matching ones inside each game's Think tab.
- **Reached in your other games** (under the move list) — the same position by any move
  order in the first 12 moves of your games with the same color, and what you played from
  it with the score for each. Shown after you reveal your move, never before.
- **Help** (Help menu, ⌘?, or the ? beside a panel) — the method and every term in it,
  from `docs/METHOD.md`, bundled with the app and readable on GitHub.
- **Journal** — opens with the **goal line**: your worldchess rapid rating against
  Arena Grandmaster (2000 held for 50 games), change over 30 days, peak, and the streak
  once you are over the line. Then **Watch for today**, the two-minute read: your red lights,
  the reason you give most this month against last month, your candidate hit rate and
  its trend, the weakest line in your repertoire (with a jump to Lines), games lost on
  the clock in 30 days, and the next game to analyze. Below it, across the games in focus: counts, candidate hit rate, mistakes with
  an improvement found, time on the timer, open questions (each opening its game),
  a **Lines** card (the first moves of your games as a tree, per color, with games and
  score on every branch, expandable, with a minimum-games threshold), a month-by-month table and chart (games, analyzed, critical, your mistakes,
  guess and candidate rates, most common reason), an opening-by-opening table (score,
  analyzed, your mistakes, most common reason), your verdict tallies, a bar per
  mistake reason, and every lesson in one list, each opening its game.
- **Export** — Copy PGN with analysis (⌘⇧C), Copy FEN, Export PGN… The exported PGN
  carries your comments, NAGs, variations, and your think notes / tags written into the
  comments, so it reads in any PGN viewer.

Keys on the board: ← → step · ↑ ↓ start / end · Esc back to the main line · V next
alternative · H hide / show next moves · M critical · F flip. The Game menu has ⌘
equivalents (⌘1…⌘6 set a verdict, ⌘0 clears it).

## Settings (⌘,)

- **Profile** — your chess.com, lichess and worldchess.com identities, each with a
  Check button that asks the site (exists, months of games / rapid rating / player id
  and name, or "hidden") and a **Download** menu (recent 50, or everything); a Refresh
  button with progress and Cancel; your display name for worldchess games; what the
  library holds per site.
- **Analysis** — hide next moves on open, material readout, the questions timer budget.
- **Notes** — the two note templates; the editor's keys.
- **About** — version, library location (Show in Finder), the no-engine statement.

## Layout

```
ThinkFirst/
├── App/            entry (Window + Settings scenes, Finder-open handling), Game menu, main split view + welcome
├── Core/           AppConfig (settings keys), StoredGame (a game + your notes), Database (SQLite schema,
│                   GRDB records), GameStore (summaries in memory, trees on demand, Journal queries),
│                   GameImporter (parallel PGN → games, side detection), OnlineGames (chess.com /
│                   lichess / worldchess.com downloaders mirroring the backend's)
├── Chess/          ChessKit (rules engine, byte-identical to the sibling apps), ChessKit+FEN,
│                   GameTree (moves, variations, your notes), PGN (tree parser / writer), BoardView
├── DesignSystem/   theme, chips, flow layout
└── Features/       Library (sidebar, filters, import), Analysis (model, board screen, move tree, notes),
                    Journal, Settings
```

Notes:
- Storage is one SQLite file in the app's sandbox container
  (`Application Support/ManualAnalysis/library.sqlite`), via [GRDB](https://github.com/groue/GRDB.swift):
  a `game` row per game with the move tree as a JSON blob, plus `annotation`, `guess`
  and an FTS5 `note` table that the Journal and search query without loading trees.
  Only the sidebar summaries live in memory; a tree loads when you open the game.
  Nothing is synced or uploaded.
- `[%eval]` and other engine tags in imported PGNs are dropped on import. There is no
  engine in the app and none will be added — see `CLAUDE.md`.
- Sandboxed (`network.client`, `files.user-selected.read-write`); hardened runtime on.

## Credits

Chess pieces by Colin M.L. Burnett (Wikimedia Commons), used under the 3-clause BSD
licence. SQLite storage by [GRDB.swift](https://github.com/groue/GRDB.swift) (MIT). The
full notices are in [docs/ACKNOWLEDGEMENTS.md](docs/ACKNOWLEDGEMENTS.md), which ships
inside the app (Settings → About). Think First is not affiliated with chess.com, lichess,
worldchess.com or ChessDojo.
