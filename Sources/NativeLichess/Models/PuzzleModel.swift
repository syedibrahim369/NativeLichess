import ChessCore
import Foundation
import Observation

@MainActor
@Observable
final class PuzzleModel {
    enum Feedback: Equatable {
        case loading
        case yourTurn
        case correct
        case wrong
        case solved
        case solutionShown
        case error(String)
    }

    /// Lichess puzzle themes ("angles"), grouped roughly like lichess.org/training/themes.
    static let themes: [(String, String)] = [
        ("mix", "Healthy mix"),
        // Phases
        ("opening", "Opening"), ("middlegame", "Middlegame"), ("endgame", "Endgame"),
        ("rookEndgame", "Rook endgame"), ("pawnEndgame", "Pawn endgame"), ("queenEndgame", "Queen endgame"),
        ("bishopEndgame", "Bishop endgame"), ("knightEndgame", "Knight endgame"), ("queenRookEndgame", "Queen and rook"),
        // Motifs
        ("fork", "Fork"), ("pin", "Pin"), ("skewer", "Skewer"), ("discoveredAttack", "Discovered attack"),
        ("doubleCheck", "Double check"), ("hangingPiece", "Hanging piece"), ("trappedPiece", "Trapped piece"),
        ("sacrifice", "Sacrifice"), ("deflection", "Deflection"), ("attraction", "Attraction"),
        ("clearance", "Clearance"), ("interference", "Interference"), ("intermezzo", "Intermezzo"),
        ("xRayAttack", "X-ray attack"), ("zugzwang", "Zugzwang"), ("quietMove", "Quiet move"),
        ("defensiveMove", "Defensive move"), ("capturingDefender", "Capture the defender"),
        ("exposedKing", "Exposed king"), ("kingsideAttack", "Kingside attack"), ("queensideAttack", "Queenside attack"),
        ("attackingF2F7", "Attacking f2 or f7"), ("advancedPawn", "Advanced pawn"), ("promotion", "Promotion"),
        ("underPromotion", "Underpromotion"), ("enPassant", "En passant"), ("castling", "Castling"),
        // Mates
        ("mate", "Checkmate"), ("mateIn1", "Mate in 1"), ("mateIn2", "Mate in 2"), ("mateIn3", "Mate in 3"),
        ("mateIn4", "Mate in 4"), ("mateIn5", "Mate in 5 or more"), ("backRankMate", "Back rank mate"),
        ("smotheredMate", "Smothered mate"), ("anastasiaMate", "Anastasia's mate"), ("arabianMate", "Arabian mate"),
        ("bodenMate", "Boden's mate"), ("doubleBishopMate", "Double bishop mate"), ("dovetailMate", "Dovetail mate"),
        ("hookMate", "Hook mate"),
        // Goals and lengths
        ("advantage", "Advantage"), ("crushing", "Crushing"), ("equality", "Equality"),
        ("oneMove", "One-move puzzle"), ("short", "Short puzzle"), ("long", "Long puzzle"), ("veryLong", "Very long puzzle"),
        // Origin
        ("master", "Master games"), ("masterVsMaster", "Master vs master"), ("superGM", "Super GM games"),
    ]
    static let difficulties = ["easiest", "easier", "normal", "harder", "hardest"]

    var puzzle: PuzzleResponse?
    var line = GameLine()
    var displayPly = 0
    var startPly = 0
    var playerColor: PieceColor = .white
    var solutionIndex = 0
    var feedback: Feedback = .loading
    var failed = false
    var hint: Square?
    var transient: (position: Position, move: Move)?
    var theme = "mix"
    var difficulty = "normal"
    var streakSolved = 0
    var isLoggedIn = false

    var position: Position { transient?.position ?? line.positions[displayPly] }
    var lastMove: Move? {
        if let t = transient { return t.move }
        return displayPly > 0 ? line.moves[displayPly - 1] : nil
    }
    var atLiveEnd: Bool { displayPly == line.count && transient == nil }
    var canMove: Bool { (feedback == .yourTurn || feedback == .correct) && atLiveEnd && position.turn == playerColor }
    var isFinished: Bool { feedback == .solved || feedback == .solutionShown }

    func load(daily: Bool = false) async {
        feedback = .loading
        hint = nil
        transient = nil
        do {
            let api = LichessAPI.shared
            let p = daily ? try await api.dailyPuzzle() : try await api.nextPuzzle(angle: theme, difficulty: difficulty)
            setUp(p)
        } catch {
            if !LichessAPI.isCancellation(error) { feedback = .error(error.localizedDescription) }
        }
    }

    private func setUp(_ p: PuzzleResponse) {
        let gameLine = GameLine.fromSAN(p.game.pgn)
        puzzle = p
        line = gameLine
        startPly = gameLine.count
        playerColor = gameLine.current.turn
        solutionIndex = 0
        failed = false
        // Show the position before the opponent's last move, then animate it in.
        displayPly = max(0, gameLine.count - 1)
        feedback = .yourTurn
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if self.puzzle?.puzzle.id == p.puzzle.id, self.displayPly == gameLine.count - 1 {
                if let m = gameLine.moves.last { Sounds.play(for: m, in: gameLine.positions[gameLine.count - 1]) }
                self.displayPly = gameLine.count
            }
        }
    }

    func userMove(_ move: Move) {
        guard canMove, let p = puzzle, solutionIndex < p.puzzle.solution.count else { return }
        let current = line.current
        let expected = current.move(uci: p.puzzle.solution[solutionIndex])
        let after = current.applying(move)
        let isMate = after.isCheck && !after.hasLegalMoves
        hint = nil

        guard move == expected || isMate else {
            failed = true
            feedback = .wrong
            Sounds.play(for: move, in: current)
            transient = (after, move)
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                self.transient = nil
            }
            return
        }

        Sounds.play(for: move, in: current)
        line.play(move)
        displayPly = line.count
        solutionIndex += 1
        if isMate || solutionIndex >= p.puzzle.solution.count {
            finish(win: !failed)
            return
        }
        feedback = .correct
        let puzzleId = p.puzzle.id
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard self.puzzle?.puzzle.id == puzzleId, self.solutionIndex < p.puzzle.solution.count,
                  let reply = self.line.current.move(uci: p.puzzle.solution[self.solutionIndex]) else { return }
            Sounds.play(for: reply, in: self.line.current)
            self.line.play(reply)
            self.displayPly = self.line.count
            self.solutionIndex += 1
            if self.solutionIndex >= p.puzzle.solution.count {
                self.finish(win: !self.failed)
            } else if self.feedback == .correct {
                self.feedback = .yourTurn
            }
        }
    }

    func showHint() {
        guard let p = puzzle, solutionIndex < p.puzzle.solution.count,
              let m = line.current.move(uci: p.puzzle.solution[solutionIndex]) else { return }
        failed = true
        hint = m.from
    }

    func viewSolution() async {
        guard let p = puzzle else { return }
        failed = true
        hint = nil
        transient = nil
        displayPly = line.count
        feedback = .solutionShown
        let id = p.puzzle.id
        while solutionIndex < p.puzzle.solution.count {
            guard puzzle?.puzzle.id == id, let m = line.current.move(uci: p.puzzle.solution[solutionIndex]) else { break }
            Sounds.play(for: m, in: line.current)
            line.play(m)
            displayPly = line.count
            solutionIndex += 1
            try? await Task.sleep(for: .milliseconds(550))
        }
        await submit(win: false)
    }

    private func finish(win: Bool) {
        feedback = .solved
        streakSolved = win ? streakSolved + 1 : 0
        Task { await submit(win: win) }
    }

    private func submit(win: Bool) async {
        guard isLoggedIn, let id = puzzle?.puzzle.id else { return }
        try? await LichessAPI.shared.submitPuzzle(id: id, win: win)
    }

    func go(to ply: Int) {
        guard isFinished || ply <= line.count else { return }
        displayPly = min(max(0, ply), line.count)
    }
}
