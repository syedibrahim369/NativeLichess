# NativeLichess

A fully native macOS client for [Lichess](https://lichess.org), written in SwiftUI with no web views.

## Features

- **Play**:
  - Play Stockfish (levels 1–8), challenge a friend by username, challenge Lichess bots, or find a human opponent through quick pairing. Standard chess or Chess960.
  - Play Stockfish offline on your Mac, with no account or internet: untimed, with hints and takebacks. You can also start from any position on the analysis board. An unfinished offline game resumes the next time you open the app.
  - Player bars show captured pieces and who is up material.
  - Incoming challenges show up in the app with a notification. Accept or decline them there.
  - In games: live clocks, premoves, an optional move confirmation, draw, takeback, resign, abort and chat. You can resume ongoing games.
  - Type moves instead of dragging (`e4`, `nf3`, `O-O` or `e2e4`) in games and on the analysis board.
- **Tournaments**: browse Lichess arenas that are playing now, starting soon or finished, with live standings. Join or withdraw, and your paired games open in Play.
- **Game review**: after a game, Stockfish runs on your Mac and checks every move.
  - You get an accuracy score for each side, counts of inaccuracies, mistakes and blunders, and an evaluation graph you can click to jump to a move.
  - It shows the best move wherever you went wrong.
  - Engine help is switched off while you have a game in progress against a person.
- **Puzzles**: your personalized next puzzle or the daily puzzle, with 60 themes, difficulty filters, hints and the solution. Results are sent to your account when you're signed in.
  - Puzzle Stats shows your results over 7, 30 or 90 days by theme, with a button to practise your weakest ones.
- **Timed & Streak**:
  - Timed: solve as many puzzles as you can in 3 or 5 minutes. They get harder as you go, and three mistakes end the run.
  - Streak: no clock. Puzzles start easy and get harder, one mistake ends it, and you can skip one puzzle per run.
  - Personal bests are kept for both.
- **Training** (works offline):
  - Coordinates: click the named square, as many as you can in 30 seconds, from White's or Black's side.
  - Endgames: ten classic positions (basic mates, king and pawn, Lucena, Philidor, queen against rook) to play out against Stockfish.
- **Lichess TV**: live streams of the top game on each channel.
- **Broadcasts**: follow live over-the-board events relayed on Lichess. Pick a round and a game; live rounds update every 10 seconds, with any position one click from the analysis board.
- **Analysis board**: Stockfish 19 runs live on your Mac, showing three lines to depth 24 with an eval bar and best-move arrows. FEN and PGN import and export too. Without Stockfish it falls back to Lichess cloud evaluation.
- **PGN files**: open games with File > Open (⌘O), by double-clicking a .pgn file, or by dropping one on the analysis board. Save with ⌘S, and copy or paste a FEN or PGN with ⇧⌘C and ⇧⌘V.
- **Board editor**: set up any position by placing, dragging and removing pieces. Choose the side to move and castling rights, load or copy a FEN, or start from a random Chess960 position. Then analyse it or play it against Stockfish.
- **Studies**: browse anyone's public Lichess studies, or open one from a link, and step through its chapters with their comments.
- **Opening explorer**: the moves played from any position in master games or on Lichess (signed in), with the opening name, win/draw/loss bars, and top games you can open.
- **Players**:
  - Search with autocomplete. Profiles show ratings, a rating-history graph and a win/draw/loss breakdown.
  - Recent games open in the analysis board, and there are leaderboards.
  - Challenge, follow or message a player from their profile.
- **Friends**: the players you follow, who's online and who's playing, with buttons to challenge or message them. Replies to messages arrive in your lichess.org inbox.
- **Board**:
  - Drag-and-drop or click-to-move, with animated moves.
  - Right-click to draw arrows and circles. Hold Shift, Option or both for other colors.
  - Choose whether to show legal moves and whether to always promote to a queen.
  - Ten board themes, six piece sets, coordinates, sounds, and engine lines, depth and CPU threads are in Settings (⌘,). The Analysis menu has shortcuts for the engine (⌘E), the best move (⌘↩) and the explorer (⌥⌘2).
- Sign in with Lichess through OAuth (PKCE), or paste a personal API token in Settings. The token is stored in the Keychain.
  - Friends, messages and joining tournaments need permissions that sign-ins from before version 0.2 didn't ask for. Those screens show a **Sign In Again** button.
- **Updates**: the app checks GitHub for a newer release once a day (you can turn this off in Settings > About) and offers to open the download page. Nothing installs by itself.

## Build & run

Requires macOS 14+ and Xcode (the SwiftUI macros ship with Xcode; the script finds `/Applications/Xcode.app` on its own).

```bash
./scripts/build-app.sh          # builds build/NativeLichess.app (release)
open build/NativeLichess.app
```

Optional, once per Mac: `./scripts/setup-signing.sh` creates a local self-signed signing certificate. Builds then keep the same identity, so macOS doesn't ask again for Keychain access to your saved Lichess token after every rebuild. Without it, builds are signed ad hoc.

Game review, live analysis and offline play need Stockfish. Install it with `brew install stockfish` before building, and the script copies it into the app bundle (or set `STOCKFISH=/path/to/stockfish`).

To work on it in Xcode, open `Package.swift`, choose the `NativeLichess` scheme and run.

The app icon is drawn in code by `scripts/draw-icon.swift`. After changing it, run `./scripts/make-icon.sh` to rebuild `Resources/AppIcon.icns`.

To make a disk image for sharing, run `./scripts/make-dmg.sh`, which writes `build/NativeLichess-<version>.dmg`. GitHub Actions builds the DMG and runs the move-generator tests on every push (`.github/workflows/build.yml`).

The app isn't notarized by Apple, since that needs a paid Apple Developer account. The first time someone opens a downloaded copy, macOS blocks it: they can right-click the app and choose **Open**, or allow it under System Settings > Privacy & Security.

## Layout

- `Sources/ChessCore`: the chess rules engine (FEN and X-FEN, legal move generation including Chess960 castling, SAN/UCI, a PGN reader, game outcomes). Run `swift run -c release perft` to check it against standard and Chess960 perft counts.
- `Sources/NativeLichess/API`: Lichess HTTP and NDJSON streaming client, models, and OAuth/Keychain.
- `Sources/NativeLichess/Models`: observable state for each section.
- `Sources/NativeLichess/Engine`: the UCI bridge to Stockfish and the game-review scoring (accuracy and move classification).
- `Sources/NativeLichess/Views`: SwiftUI views, including the Canvas-drawn `BoardView`.

Network note: requests prefer HTTP/3 (QUIC), which Lichess supports and which also works on networks that reset TCP/TLS connections to lichess.org.

## License

NativeLichess is free software under the [GNU General Public License v3](LICENSE).

The app bundles [Stockfish](https://github.com/official-stockfish/Stockfish), which is also GPLv3. The Stockfish source is available from that repository; the bundled build is Stockfish 19.

The piece sets come from the Lichess project and their authors under GPL, Apache 2.0 and MIT licenses. See [Resources/Pieces/README.md](Resources/Pieces/README.md) for credits.

This project is not affiliated with lichess.org.
