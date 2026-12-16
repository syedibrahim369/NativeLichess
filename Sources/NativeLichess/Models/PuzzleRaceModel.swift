import ChessCore
import Foundation
import Observation

/// Two ways to run through puzzles. Timed: solve as many as possible before the clock runs
/// out or you make three mistakes. Streak: no clock, puzzles get harder as you go, and one
/// mistake ends the run (with one skip allowed).
@MainActor
@Observable
final class PuzzleRaceModel {
    enum Phase { case idle, loading, running, finished }
    enum Mode: String, CaseIterable, Identifiable {
        case timed, streak
        var id: String { rawValue }
        var title: String { self == .timed ? "Timed" : "Streak" }
    }
    static let streakTiers = ["easiest", "easier", "normal", "harder", "hardest"]

    struct Result: Identifiable {
        let id = UUID()
        let puzzle: PuzzleResponse
        let solved: Bool
    }

    static let maxStrikes = 3
    static let durations = [180, 300]

    var phase: Phase = .idle
    var mode: Mode = .timed
    var skipUsed = false
    @ObservationIgnored private var tier = 0
    @ObservationIgnored private var fetchingTier = false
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
    var streakBest: Int { UserDefaults.standard.integer(forKey: "streakBest") }
    private var bestKey: String { mode == .streak ? "streakBest" : "raceBest.\(duration)" }

    func start(loggedIn: Bool) async {
        timerTask?.cancel()
        phase = .loading
        score = 0
        strikes = 0
        results = []
        isNewBest = false
        error = nil
        queue = []
        skipUsed = false
        tier = 0
        usingBatch = loggedIn
        let firstTier = mode == .streak ? Self.streakTiers[0] : "easier"
        do {
            if loggedIn {
                queue = try await LichessAPI.shared.puzzleBatch(count: mode == .streak ? 15 : 50, difficulty: firstTier)
            }
        } catch {
            usingBatch = false
        }
        if queue.isEmpty { await refill(count: 6, difficulty: firstTier) }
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
        guard mode == .timed else { return }
        timerTask = Task {
            while !Task.isCancelled, self.phase == .running {
                if Date() >= self.endDate { self.finish(); break }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func stop() { finish() }

    private func refill(count: Int, difficulty: String = "easier") async {
        for _ in 0..<count {
            if let p = try? await LichessAPI.shared.nextPuzzle(angle: nil, difficulty: difficulty) {
                if !queue.contains(where: { $0.puzzle.id == p.puzzle.id }) { queue.append(p) }
            }
        }
    }

    private func nextPuzzle() {
        guard phase == .running else { return }
        if mode == .streak {
            if queue.count < 4 { Task { await loadNextTier() } }
        } else if queue.count < 3 && !usingBatch {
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
            if mode == .streak {
                results.append(Result(puzzle: p, solved: false))
                flashResult(false)
                Sounds.error()
                finish()
                return
            }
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

    /// Streak: the next, harder batch of puzzles.
    private func loadNextTier() async {
        guard !fetchingTier, tier + 1 < Self.streakTiers.count || queue.isEmpty else { return }
        fetchingTier = true
        defer { fetchingTier = false }
        tier = min(tier + 1, Self.streakTiers.count - 1)
        let difficulty = Self.streakTiers[tier]
        var more: [PuzzleResponse] = []
        if usingBatch, let batch = try? await LichessAPI.shared.puzzleBatch(count: 15, difficulty: difficulty) {
            more = batch
        }
        if more.isEmpty {
            for _ in 0..<5 {
                if let p = try? await LichessAPI.shared.nextPuzzle(angle: nil, difficulty: difficulty) { more.append(p) }
            }
        }
        let seen = Set(results.map(\.puzzle.puzzle.id) + queue.map(\.puzzle.id))
        queue += more.filter { !seen.contains($0.puzzle.id) }.sorted { $0.puzzle.rating < $1.puzzle.rating }
        if current == nil, phase == .running { nextPuzzle() }
    }

    /// Streak: skip the current puzzle once per run.
    func skip() {
        guard mode == .streak, !skipUsed, phase == .running else { return }
        skipUsed = true
        advance(after: 0)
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
        if score > UserDefaults.standard.integer(forKey: bestKey) {
            UserDefaults.standard.set(score, forKey: bestKey)
            isNewBest = score > 0
        }
    }
}
