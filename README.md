# NativeLichess

A fully native macOS client for [Lichess](https://lichess.org), written in SwiftUI with no web views.

## Features

- **Puzzles**: personalized next puzzle or the daily puzzle, with theme and difficulty filters, hints, the solution, and results sent to your account when you're signed in.
- **Play**: play Stockfish (levels 1–8) or find a human opponent through quick pairing via the Board API. Live clocks, draw, takeback, resign, abort and chat. Resume your ongoing games.
- **Lichess TV**: live streams of the top game on each channel.
- **Analysis board**: drag-and-drop or click-to-move, Lichess cloud evaluation with an eval bar and best-move arrows, FEN/PGN import and export.
- **Players**: search with autocomplete, profiles with ratings and stats, recent games that open in the analysis board, leaderboards.
- Sign in with Lichess through OAuth (PKCE), or paste a personal API token in Settings. The token is stored in the Keychain.
- Board themes, coordinates and move sounds are set in Settings (⌘,).

## Build & run

Requires macOS 14+ and Xcode (the SwiftUI macros ship with Xcode; the script finds `/Applications/Xcode.app` on its own).

```bash
./scripts/build-app.sh          # builds build/NativeLichess.app (release)
open build/NativeLichess.app
```

Optional, once per Mac: `./scripts/setup-signing.sh` creates a local self-signed signing certificate. Builds then keep the same identity, so macOS doesn't ask again for Keychain access to your saved Lichess token after every rebuild. Without it, builds are signed ad hoc.

To work on it in Xcode, open `Package.swift`, choose the `NativeLichess` scheme and run.

## Layout

- `Sources/ChessCore`: the chess rules engine (FEN, legal move generation, SAN/UCI, game outcomes). Run `swift run -c release perft` to check it against standard perft counts.
- `Sources/NativeLichess/API`: Lichess HTTP and NDJSON streaming client, models, and OAuth/Keychain.
- `Sources/NativeLichess/Models`: observable state for each section.
- `Sources/NativeLichess/Views`: SwiftUI views, including the Canvas-drawn `BoardView`.

Network note: requests prefer HTTP/3 (QUIC), which Lichess supports and which also works on networks that reset TCP/TLS connections to lichess.org.
