import ChessCore
import Foundation

// Move-generator correctness check against known perft counts.
let cases: [(String, Int, Int)] = [
    (Position.startFEN, 4, 197_281),
    ("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 3, 97_862),
    ("8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 4, 43_238),
    ("r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", 3, 9_467),
    ("rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 3, 62_379),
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
exit(ok ? 0 : 1)
