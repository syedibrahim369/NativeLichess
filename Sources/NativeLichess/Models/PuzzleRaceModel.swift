import ChessCore
import Foundation
import Observation

/// A timed run: solve as many puzzles as possible before the clock runs out or you make three mistakes.
@MainActor
@Observable
final class PuzzleRaceModel {
    enum Phase { case idle, loading, running, finished }

    struct Result: Identifiable {
        let id = UUID()
        let puzzle: PuzzleResponse
        let solved: Bool
    }

    static let maxStrikes = 3
    static let durations = [180, 300]

    var phase: Phase = .idle
    var duration = 180
    var endDate = Date()
    var score = 0
    var strikes = 0
    var results: [Result] = []
    var isNewBest = false
    var error: String?

    var current: PuzzleResponse?
    var line = GameLine()
    var playerColor: PieceColor = .white
    var flash: Bool?

    @ObservationIgnored private var queue: [PuzzleResponse] = []
    @ObservationIgnored private var solutionIndex = 0
    @ObservationIgnored private var usingBatch = true
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var busy = false

    var position: Position { line.current }
    var lastMove: Move? { line.moves.last }
    var canMove: Bool { phase == .running && !busy && position.turn == playerColor }

    func best(for duration: Int) -> Int { UserDefaults.standard.integer(forKey: "raceBest.\(duration)") }

    func start(loggedIn: Bool) async {
        timerTask?.cancel()
        phase = .loading
        score = 0
        strikes = 0
        results = []
        isNewBest = false
        error = nil
        queue = []
        usingBatch = loggedIn
        do {
            if loggedIn {
                queue = try await LichessAPI.shared.puzzleBatch(count: 50, difficulty: "easier")
            }
        } catch {
            usingBatch = false
        }
        if queue.isEmpty { await refill(count: 6) }
        guard !queue.isEmpty else {
            error = "Couldn't load puzzles. Check your connection and try again."
            phase = .idle
            return
        }
        // Start easy and get harder, like a race.
        queue.sort { $0.puzzle.rating < $1.puzzle.rating }
        endDate = Date().addingTimeInterval(TimeInterval(duration))
        phase = .running
        nextPuzzle()
        timerTask = Task {
            while !Task.isCancelled, self.phase == .running {
                if Date() >= self.endDate { self.finish(); break }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func stop() { finish() }

    private func refill(count: Int) async {
        for _ in 0..<count {
            if let p = try? await LichessAPI.shared.nextPuzzle(angle: nil, difficulty: "easier") {
                if !queue.contains(where: { $0.puzzle.id == p.puzzle.id }) { queue.append(p) }
            }
        }
    }

    private func nextPuzzle() {
        guard phase == .running else { return }
        if queue.count < 3 && !usingBatch {
            Task { await refill(count: 4) }
        }
        guard !queue.isEmpty else {
            current = nil
            Task {
                await refill(count: 3)
                if self.current == nil && !self.queue.isEmpty { self.nextPuzzle() }
            }
            return
        }
        let p = queue.removeFirst()
        current = p
        line = GameLine.fromSAN(p.game.pgn)
        playerColor = line.current.turn
        solutionIndex = 0
        busy = false
    }

    func userMove(_ move: Move) {
        guard canMove, let p = current, solutionIndex < p.puzzle.solution.count else { return }
        let before = line.current
        let expected = before.move(uci: p.puzzle.solution[solutionIndex])
        let after = before.applying(move)
        let isMate = after.isCheck && !after.hasLegalMoves
        Sounds.play(for: move, in: before)

        guard move == expected || isMate else {
            strikes += 1
            results.append(Result(puzzle: p, solved: false))
            flashResult(false)
            Sounds.error()
            if strikes >= Self.maxStrikes { finish() } else { advance(after: 350) }
            return
        }
        line.play(move)
        solutionIndex += 1
        if isMate || solutionIndex >= p.puzzle.solution.count {
            score += 1
            results.append(Result(puzzle: p, solved: true))
            flashResult(true)
            advance(after: 250)
            return
        }
        busy = true
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            guard self.current?.puzzle.id == p.puzzle.id,
                  let reply = self.line.current.move(uci: p.puzzle.solution[self.solutionIndex]) else { return }
            Sounds.play(for: reply, in: self.line.current)
            self.line.play(reply)
            self.solutionIndex += 1
            self.busy = false
        }
    }

    private func advance(after ms: Int) {
        busy = true
        Task {
            try? await Task.sleep(for: .milliseconds(ms))
            self.nextPuzzle()
        }
    }

    private func flashResult(_ ok: Bool) {
        flash = ok
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            self.flash = nil
        }
    }

    private func finish() {
        guard phase == .running else { return }
        timerTask?.cancel()
        phase = .finished
        busy = false
        Sounds.gameEnd()
        if score > best(for: duration) {
            UserDefaults.standard.set(score, forKey: "raceBest.\(duration)")
            isNewBest = score > 0
        }
    }
}
