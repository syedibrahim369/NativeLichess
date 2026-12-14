import ChessCore
import Foundation
import Observation

@MainActor
@Observable
final class AnalysisModel {
    var line = GameLine()
    var ply = 0
    var orientation: PieceColor = .white
    var title: String?

    var eval: CloudEval?
    var evalFEN: String?
    var evalStatus: String?

    var position: Position { line.positions[ply] }
    var lastMove: Move? { ply > 0 ? line.moves[ply - 1] : nil }

    func load(_ line: GameLine, orientation: PieceColor, title: String?, atEnd: Bool) {
        self.line = line
        self.orientation = orientation
        self.title = title
        self.ply = atEnd ? line.count : 0
    }

    func reset() {
        load(GameLine(), orientation: .white, title: nil, atEnd: true)
    }

    func play(_ move: Move) {
        Sounds.play(for: move, in: position)
        if ply < line.count {
            if line.moves[ply] == move {
                ply += 1
                return
            }
            line.truncate(to: ply)
        }
        line.play(move)
        ply = line.count
    }

    func go(to newPly: Int) { ply = min(max(0, newPly), line.count) }
    func back() { go(to: ply - 1) }
    func forward() { go(to: ply + 1) }

    /// Loads either a FEN or PGN/SAN movetext.
    func importText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pos = try? Position(fen: trimmed), trimmed.split(separator: "/").count >= 8, pos.kingSquare(.white) != nil {
            load(GameLine(initial: pos), orientation: pos.turn, title: nil, atEnd: true)
            return true
        }
        var initial = Position.start
        if let r = trimmed.range(of: #"\[FEN "([^"]+)"\]"#, options: .regularExpression) {
            let fen = trimmed[r].dropFirst(6).dropLast(2)
            if let p = try? Position(fen: String(fen)) { initial = p }
        }
        let movetext = trimmed.split(separator: "\n").filter { !$0.hasPrefix("[") }.joined(separator: " ")
        let parsed = GameLine.fromSAN(movetext, initial: initial)
        guard parsed.count > 0 else { return false }
        load(parsed, orientation: .white, title: nil, atEnd: false)
        return true
    }

    func fetchEval() async {
        let fen = position.fen
        guard evalFEN != fen else { return }
        evalStatus = "Looking up cloud analysis…"
        do {
            try await Task.sleep(for: .milliseconds(250))
            let result = try await LichessAPI.shared.cloudEval(fen: fen)
            guard fen == position.fen else { return }
            eval = result
            evalFEN = fen
            evalStatus = result == nil ? "No cloud analysis for this position" : nil
        } catch {
            if LichessAPI.isCancellation(error) { return }
            eval = nil
            evalFEN = nil
            evalStatus = error.localizedDescription
        }
    }
}

/// Converts an engine score into a 0...1 share for White, the way lichess does for its eval bar.
enum EvalMath {
    static func whiteShare(cp: Int?, mate: Int?) -> Double {
        if let mate { return mate > 0 ? 1 : 0 }
        guard let cp else { return 0.5 }
        let winning = 2 / (1 + exp(-0.00368208 * Double(cp))) - 1
        return 0.5 + 0.5 * winning
    }

    static func label(cp: Int?, mate: Int?) -> String {
        if let mate { return "#\(mate)" }
        guard let cp else { return "–" }
        let v = Double(cp) / 100
        return v > 0 ? String(format: "+%.1f", v) : String(format: "%.1f", v)
    }
}
