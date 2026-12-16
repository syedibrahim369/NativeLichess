import ChessCore
import Foundation

// Move-generator correctness check against known perft counts.
let cases: [(String, Int, Int)] = [
    (Position.startFEN, 4, 197_281),
    ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 3, 97_862),
    ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 4, 43_238),
    ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3, 9_467),
    ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 3, 62_379),
    // Chess960, checked against Stockfish 19 (UCI_Chess960, go perft 4).
    ("bqnb1rkr/pp3ppp/3ppn2/2p5/5P2/P2P4/NPP1P1PP/BQ1BNRKR w HFhf - 2 9", 4, 326_672),
    ("2nnrbkr/p1qppppp/8/1ppb4/6PP/3PP3/PPP2P2/BQNNRBKR w HEhe - 1 9", 4, 667_366),
    ("b1q1rrkb/pppppppp/3nn3/8/P7/1PPP4/4PPPP/BQNNRKRB w GE - 1 9", 4, 273_318),
    ("1r2k1r1/8/8/8/8/8/8/R3K2R w KQkq - 0 1", 4, 369_764),
    ("rk2r3/8/8/8/8/8/8/RK2R3 w KQkq - 0 1", 4, 211_156),
]
var ok = true
for (fen, depth, expected) in cases {
    let start = Date()
    let n = try! Position(fen: fen).perft(depth)
    let pass = n == expected
    ok = ok && pass
    print("\(pass ? "PASS" : "FAIL") depth \(depth): \(n) (expected \(expected)) \(String(format: "%.2fs", Date().timeIntervalSince(start)))")
}
// SAN round-trip
let line = GameLine.fromSAN("1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 d6 8. c3 O-O 9. h3 Nb8 10. d4 Nbd7")
print("SAN parse: \(line.count == 20 ? "PASS" : "FAIL") (\(line.count) moves) -> \(line.current.fen)")
let mate = GameLine.fromSAN("f3 e5 g4 Qh4#")
print("Mate detect: \(mate.current.outcome == .checkmate(winner: .black) ? "PASS" : "FAIL") \(mate.sans)")
// Chess960 numbering: 518 is the classical setup.
let classical = Position.chess960(518).fen.hasPrefix("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR")
print("Chess960 #518: \(classical ? "PASS" : "FAIL") \(Position.chess960(518).fen)")
print("Chess960 #0: \(Position.chess960(0).fen)")
ok = ok && classical
// Chess960 castling round trip: O-O in SAN, king-takes-rook in UCI, X-FEN out.
var l960 = GameLine(initial: try! Position(fen: "1k6/8/8/8/8/8/8/RK2R3 w KQ - 0 1"))
let castled = l960.play(san: "O-O")
print("Chess960 O-O: \(castled && l960.moves.last?.uci == "b1e1" ? "PASS" : "FAIL") \(l960.moves.last?.uci ?? "-") -> \(l960.current.fen)")
ok = ok && castled && l960.moves.last?.uci == "b1e1"
// PGN with comments, clocks, variations and two games.
let pgnText = """
[Event "A"]
[White "Alice"]
[Black "Bob"]

1. e4 { [%clk 1:30:00] Best by test } 1... e5 (1... c5 2. Nf3 { sic } d6) 2. Nf3 $1 Nc6 1-0

[Event "B"]
[Variant "Chess960"]
[FEN "1k6/8/8/8/8/8/8/RK2R3 w KQ - 0 1"]

1. O-O Kc8 *
"""
let games = PGN.parse(pgnText)
let pgnOK = games.count == 2 && games[0].line.count == 4 && games[0].comments[1] == "Best by test"
    && games[0].clocks[1] == "1:30:00" && games[0].title == "Alice vs Bob" && games[1].line.count == 2
print("PGN parse: \(pgnOK ? "PASS" : "FAIL") games=\(games.count) moves=\(games.map(\.line.count)) comments=\(games.first?.comments ?? [:])")
ok = ok && pgnOK
// Optional: PGN_BENCH=/path/to/file.pgn times parsing a large PGN.
if let path = ProcessInfo.processInfo.environment["PGN_BENCH"], let text = try? String(contentsOfFile: path, encoding: .utf8) {
    let t0 = Date()
    let parsed = PGN.parse(text)
    print("PGN bench: \(parsed.count) games, \(parsed.map(\.line.count).reduce(0, +)) moves in \(String(format: "%.2f", Date().timeIntervalSince(t0)))s")
}

exit(ok ? 0 : 1)
