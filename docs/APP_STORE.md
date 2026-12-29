# Submitting to the Mac App Store

What to enter in App Store Connect, and the order to do it in. The build side is three
recipes: `just appstore <build>`, `just appstore-validate`, `just appstore-upload`.

## Before the first upload

1. App Store Connect → Apps → New App: platform macOS, name **Chess Think First**,
   bundle id `com.cybersecify.manualanalysis`, SKU of your choice. The name is reserved
   at this step; if it is taken, pick another here and update `CLAUDE.md` / `README.md`.
2. `.env` holds `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH` (the same key as
   notarization; it needs the App Manager role to upload).
3. `just appstore <build>` → a signed `.pkg` in `/tmp/ManualAnalysis-appstore`. The
   build number must be higher than any uploaded before.
4. `just appstore-validate`, then `just appstore-upload`.

## App information

- **Category**: Games → Board (matches `LSApplicationCategoryType`). Education is a
  reasonable secondary category.
- **Privacy policy URL**:
  `https://github.com/rathnakaragn/chess-think-first/blob/main/docs/PRIVACY.md`
- **Age rating**: answer "none" to every content question (4+).
- **Price**: your decision.

## App privacy (the "nutrition label")

Answer **No, we do not collect data from this app**. The app has no account, analytics
or server; the usernames you type go only to the game site being asked, as part of
fetching public games, and are not collected by the developer.

## Wording rules for name, subtitle, keywords and screenshots

- Do not use "chess.com", "lichess", "worldchess", "ChessDojo" or the book's title or
  authors in the name, subtitle or keywords. They may appear in the description as plain
  facts ("downloads your own games from chess.com and lichess").
- Do not call it a beta, a preview or a test in any field.
- Screenshots should show the sample game or games with the opponent names you are
  happy to publish.

## Notes for the reviewer (paste into "App Review Information → Notes")

> Think First is a tool for reviewing your own chess games by hand. It has no account
> and no login.
>
> To try it without any chess account: on the first screen click "Try a sample game",
> then pick the game in the sidebar. Press → to reveal moves one at a time; at each of
> White's moves you can list candidate moves on the board, reveal what was played and
> record your own verdict and notes. Settings (⌘,) and Help (⌘?) explain the rest.
>
> The app uses the network only when the user asks it to download their own public
> games from chess.com or lichess by username, through those sites' public APIs; no
> login is involved. PGN files can also be imported from disk or pasted.
>
> The app deliberately contains no chess engine and gives no move suggestions.

## worldchess.com is not in this build

chess.com and lichess publish documented public APIs. The worldchess.com endpoint the
app uses is not documented for third parties, so the App Store build leaves the site out
(decided 2026-12-29): `just appstore` compiles with `APPSTORE`, which removes its account
row, downloads, refresh, the display-name setting and the Journal goal line. The DMG
build keeps all three sites; both builds share one library, so worldchess games already
in it stay visible. `just test-appstore` runs the tests against this variant.

Two leftovers to know about: the Help text (`docs/METHOD.md`, Journal section) still
mentions the worldchess goal line, and the privacy policy lists worldchess.com as a site
the direct-download build can contact.
