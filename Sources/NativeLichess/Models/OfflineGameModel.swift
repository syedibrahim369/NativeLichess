import ChessCore
import Foundation
import Observation

/// A game against the bundled Stockfish that runs entirely on this Mac: no account or network.
@MainActor
@Observable
final class OfflineGameModel {
    /// Strength presets: Stockfish's Skill Level plus a search depth and time cap.
    struct Level {
        let skill: Int
        let depth: Int
        let movetimeMs: Int
    }

    static let levels: [Level] = [
        Level(skill: 0, depth: 1, movetimeMs: 50),
        Level(skill: 3, depth: 2, movetimeMs: 100),
        Level(skill: 6, depth: 4, movetimeMs: 150),
        Level(skill: 9, depth: 6, movetimeMs: 250),
        Level(skill: 12, depth: 8, movetimeMs: 400),
        Level(skill: 15, depth: 11, movetimeMs: 600),
        Level(skill: 18, depth: 14, movetimeMs: 900),
        Level(skill: 20, depth: 20, movetimeMs: 1500),
    ]

    let level: Int
    let playerColor: PieceColor
    private(set) var line: GameLine
    var viewPly: Int?
    private(set) var thinking = false
    private(set) var hint: Move?
    /// A move queued while Stockfish is thinking.
    var premove: Move?
    private(set) var hintsUsed = 0
    private(set) var takebacks = 0
    private(set) var resigned = false
    var error: String?

    @ObservationIgnored private var engine: StockfishEngine?
    @ObservationIgnored private var engineTask: Task<Void, Never>?

    init(start: Position = .start, playerColor: PieceColor, level: Int, moves: [String] = [],
         hintsUsed: Int = 0, takebacks: Int = 0) {
        var line = GameLine(initial: start)
        for uci in moves { if !line.play(uci: uci) { break } }
        self.line = line
        self.playerColor = playerColor
        self.level = min(max(level, 1), Self.levels.count)
        self.hintsUsed = hintsUsed
        self.takebacks = takebacks
        do {
            engine = try StockfishEngine()
        } catch {
            self.error = error.localizedDescription
        }
        save()
        if line.current.turn != playerColor && line.current.outcome == nil { engineMove() }
    }

    // MARK: Saving

    /// What's needed to resume an unfinished game after the app quits.
    private struct Saved: Codable {
        let startFEN: String
        let moves: [String]
        let playerColor: String
        let level: Int
        let hintsUsed: Int
        let takebacks: Int
        var chess960: Bool? = nil
    }

    private static let saveKey = "offlineGame"

    /// The unfinished offline game from the last session, if there is one.
    static func restore() -> OfflineGameModel? {
        guard let data = UserDefaults.standard.data(forKey: saveKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              let start = try? Position(fen: saved.startFEN, chess960: saved.chess960 ?? false),
              let color = PieceColor(name: saved.playerColor),
              StockfishEngine.isAvailable else { return nil }
        return OfflineGameModel(start: start, playerColor: color, level: saved.level, moves: saved.moves,
                                hintsUsed: saved.hintsUsed, takebacks: saved.takebacks)
    }

    static func clearSaved() {
        UserDefaults.standard.removeObject(forKey: saveKey)
    }

    private func save() {
        guard !isOver else { Self.clearSaved(); return }
        let saved = Saved(startFEN: line.initial.fen, moves: line.moves.map(\.uci),
                          playerColor: playerColor.name, level: level,
                          hintsUsed: hintsUsed, takebacks: takebacks, chess960: line.initial.chess960)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.saveKey)
        }
    }

    var livePosition: Position { line.current }
    var displayedPly: Int { viewPly ?? line.count }
    var position: Position { line.positions[displayedPly] }
    var lastMove: Move? { displayedPly > 0 ? line.moves[displayedPly - 1] : nil }
    var isOver: Bool { resigned || livePosition.outcome != nil }
    var isMyTurn: Bool { !isOver && !thinking && livePosition.turn == playerColor }

    var resultText: String? {
        if resigned { return "You resigned • Stockfish wins" }
        guard let outcome = livePosition.outcome else { return nil }
        switch outcome {
        case .checkmate(let winner):
            return winner == playerColor ? "Checkmate • You win!" : "Checkmate • Stockfish wins"
        default:
            return outcome.description
        }
    }

    func userMove(_ move: Move) {
        guard isMyTurn, viewPly == nil else { return }
        Sounds.play(for: move, in: livePosition)
        line.play(move)
        hint = nil
        save()
        if livePosition.outcome != nil { Sounds.gameEnd(); return }
        engineMove()
    }

    private func engineMove() {
        guard let engine else { return }
        let lvl = Self.levels[level - 1]
        let fen = livePosition.fen
        let is960 = livePosition.chess960
        thinking = true
        engineTask = Task {
            let started = Date()
            do {
                try await engine.setOption("Skill Level", "\(lvl.skill)")
                let best = try await engine.search(fen: fen, go: "depth \(lvl.depth) movetime \(lvl.movetimeMs)", chess960: is960)
                // A short minimum pause so instant replies don't feel jarring.
                let elapsed = Date().timeIntervalSince(started)
                if elapsed < 0.35 { try await Task.sleep(for: .milliseconds(Int((0.35 - elapsed) * 1000))) }
                try Task.checkCancellation()
                guard self.livePosition.fen == fen, let uci = best, let move = self.livePosition.move(uci: uci) else {
                    self.thinking = false
                    return
                }
                Sounds.play(for: move, in: self.livePosition)
                self.line.play(move)
                self.save()
                if self.livePosition.outcome != nil { Sounds.gameEnd() }
                self.thinking = false
                if let pm = self.premove {
                    self.premove = nil
                    if self.viewPly == nil, let legal = self.livePosition.move(uci: pm.uci) { self.userMove(legal) }
                }
                return
            } catch {
                if error is CancellationError { return }
                self.error = error.localizedDescription
            }
            self.thinking = false
        }
    }

    /// Shows the move full-strength Stockfish would play here.
    func showHint() {
        guard isMyTurn, let engine else { return }
        let fen = livePosition.fen
        let is960 = livePosition.chess960
        thinking = true
        Task {
            defer { self.thinking = false }
            do {
                try await engine.setOption("Skill Level", "20")
                let best = try await engine.search(fen: fen, go: "depth 16 movetime 800", chess960: is960)
                guard self.livePosition.fen == fen, let uci = best else { return }
                self.hint = self.livePosition.move(uci: uci)
                self.hintsUsed += 1
                self.save()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Takes back your last move (and Stockfish's reply to it).
    func takeback() {
        guard !resigned, line.count > 0 else { return }
        engineTask?.cancel()
        thinking = false
        // On your turn, undo Stockfish's reply and your move; while it is thinking, just yours.
        let plies = livePosition.turn == playerColor ? 2 : 1
        line.truncate(to: max(0, line.count - plies))
        viewPly = nil
        hint = nil
        premove = nil
        takebacks += 1
        save()
        if livePosition.turn != playerColor && livePosition.outcome == nil { engineMove() }
    }

    func resign() {
        guard !isOver else { return }
        engineTask?.cancel()
        thinking = false
        resigned = true
        premove = nil
        save()
        Sounds.gameEnd()
    }

    func stop() {
        engineTask?.cancel()
        Task { await engine?.stop() }
    }
}
