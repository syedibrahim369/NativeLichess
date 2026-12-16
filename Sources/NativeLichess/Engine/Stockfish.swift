import ChessCore
import Foundation
import SwiftUI

/// An engine evaluation from White's point of view.
struct EngineScore: Hashable {
    var cp: Int?
    var mate: Int?

    /// Centipawns clamped to ±1000, with mates as ±1000 (Lichess convention for win chances).
    var clampedCP: Int {
        if let mate { return mate > 0 ? 1000 : -1000 }
        return min(1000, max(-1000, cp ?? 0))
    }

    /// Winning chances in -1...1 for White.
    var winningChances: Double { 2 / (1 + exp(-0.00368208 * Double(clampedCP))) - 1 }

    var label: String { EvalMath.label(cp: cp, mate: mate) }
}

/// Runs a Stockfish process and speaks UCI to it.
///
/// One process serves many searches: a single reader task owns stdout and resumes whoever is
/// waiting, so cancelling a search (when the user moves on) sends `stop` instead of tearing
/// down the pipe.
actor StockfishEngine {
    /// Threads to use unless the user picks a number: leave a couple of cores for the app.
    static var defaultThreads: Int { max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2)) }
    static var maxThreads: Int { max(1, ProcessInfo.processInfo.activeProcessorCount) }

    struct Analysis {
        let score: EngineScore   // White's point of view
        let bestMove: String?
        let pv: [String]
    }

    /// One principal variation from a search in progress.
    struct Line: Hashable, Sendable {
        var multipv: Int
        var depth: Int
        var score: EngineScore   // White's point of view
        var pv: [String]
    }

    enum EngineError: LocalizedError {
        case notFound
        case crashed

        var errorDescription: String? {
            switch self {
            case .notFound: return "Stockfish wasn't found in the app bundle."
            case .crashed: return "Stockfish stopped unexpectedly."
            }
        }
    }

    /// The engine bundled next to the app executable, or a Homebrew install as a fallback.
    static var executableURL: URL? {
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "stockfish"),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }
        for path in ["/opt/homebrew/bin/stockfish", "/usr/local/bin/stockfish"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    static var isAvailable: Bool { executableURL != nil }

    private let process = Process()
    private let stdin = Pipe()
    private let stdout = Pipe()
    private let output: AsyncStream<String>
    private var reader: Task<Void, Never>?
    private var started = false
    private var dead = false

    private var waiters: [(prefix: String, cont: CheckedContinuation<Bool, Never>)] = []
    private var searching = false
    private var searchDone: CheckedContinuation<String?, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var whiteToMove = true
    private var chess960Mode = false
    private var lines: [Int: Line] = [:]
    private var onUpdate: (@Sendable ([Line]) -> Void)?
    private var lastUpdate = Date.distantPast

    init() throws {
        guard let url = Self.executableURL else { throw EngineError.notFound }
        process.executableURL = url
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        var continuation: AsyncStream<String>.Continuation!
        output = AsyncStream<String>(bufferingPolicy: .unbounded) { continuation = $0 }
        let cont = continuation!
        let splitter = LineSplitter()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                cont.finish()
                handle.readabilityHandler = nil
                return
            }
            for line in splitter.feed(chunk) { cont.yield(line) }
        }
        try process.run()
    }

    deinit {
        reader?.cancel()
        if process.isRunning {
            try? stdin.fileHandleForWriting.write(contentsOf: Data("quit\n".utf8))
            process.terminate()
        }
    }

    // MARK: Plumbing

    private func send(_ command: String) {
        try? stdin.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
    }

    private func startReader() {
        guard reader == nil else { return }
        let stream = output
        reader = Task { [weak self] in
            for await line in stream {
                guard let self else { return }
                await self.handle(line)
            }
            await self?.processEnded()
        }
    }

    private func handle(_ line: String) {
        if line.hasPrefix("bestmove") {
            let best = line.split(separator: " ").dropFirst().first.map(String.init)
            publish(force: true)
            searching = false
            onUpdate = nil
            searchDone?.resume(returning: best == "(none)" ? nil : best)
            searchDone = nil
            let idle = idleWaiters
            idleWaiters = []
            idle.forEach { $0.resume() }
            return
        }
        if line.hasPrefix("info "), searching, let parsed = parseInfo(line) {
            lines[parsed.multipv] = parsed
            publish(force: false)
            return
        }
        if let i = waiters.firstIndex(where: { line.hasPrefix($0.prefix) }) {
            waiters.remove(at: i).cont.resume(returning: true)
        }
    }

    private func processEnded() {
        dead = true
        waiters.forEach { $0.cont.resume(returning: false) }
        waiters = []
        searchDone?.resume(returning: nil)
        searchDone = nil
        idleWaiters.forEach { $0.resume() }
        idleWaiters = []
        searching = false
    }

    /// Sends the current lines to the observer, at most ~8 times a second.
    private func publish(force: Bool) {
        guard let onUpdate, !lines.isEmpty else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastUpdate) > 0.12 else { return }
        lastUpdate = now
        onUpdate(lines.values.sorted { $0.multipv < $1.multipv })
    }

    private func parseInfo(_ line: String) -> Line? {
        let parts = line.split(separator: " ").map(String.init)
        guard !parts.contains("lowerbound"), !parts.contains("upperbound"),
              let si = parts.firstIndex(of: "score"), si + 2 < parts.count, let v = Int(parts[si + 2]),
              let pi = parts.firstIndex(of: "pv"), pi + 1 < parts.count
        else { return nil }
        func int(_ key: String) -> Int? {
            parts.firstIndex(of: key).flatMap { $0 + 1 < parts.count ? Int(parts[$0 + 1]) : nil }
        }
        let sign = whiteToMove ? 1 : -1
        let score = parts[si + 1] == "mate" ? EngineScore(mate: v * sign) : EngineScore(cp: v * sign)
        return Line(multipv: int("multipv") ?? 1, depth: int("depth") ?? 0, score: score, pv: Array(parts[(pi + 1)...]))
    }

    private func waitFor(_ prefix: String) async throws {
        if dead { throw EngineError.crashed }
        let ok = await withCheckedContinuation { cont in waiters.append((prefix, cont)) }
        if !ok { throw EngineError.crashed }
    }

    private func startIfNeeded() async throws {
        if dead { throw EngineError.crashed }
        guard !started else { return }
        startReader()
        send("uci")
        try await waitFor("uciok")
        send("setoption name Threads value \(Self.defaultThreads)")
        send("setoption name Hash value 128")
        send("isready")
        try await waitFor("readyok")
        started = true
    }

    /// Stops any running search and waits until the engine has answered with `bestmove`.
    private func stopAndWait() async {
        while searching && !dead {
            send("stop")
            await withCheckedContinuation { idleWaiters.append($0) }
        }
    }

    // MARK: API

    func newGame() async throws {
        try await startIfNeeded()
        await stopAndWait()
        send("ucinewgame")
        send("isready")
        try await waitFor("readyok")
    }

    func setOption(_ name: String, _ value: String) async throws {
        try await startIfNeeded()
        await stopAndWait()
        send("setoption name \(name) value \(value)")
    }

    /// Stops the current search, if any. The search's caller still gets its best move.
    func stop() {
        if searching { send("stop") }
    }

    /// Searches a position. `go` is the UCI limit, e.g. "depth 22" or "movetime 300".
    /// `onUpdate` receives the principal variations as they improve. Cancelling the calling
    /// task stops the search early. Returns the best move in UCI, or nil if there is none.
    @discardableResult
    func search(fen: String, multiPV: Int = 1, go: String, chess960: Bool = false,
                onUpdate: (@Sendable ([Line]) -> Void)? = nil) async throws -> String? {
        try await startIfNeeded()
        await stopAndWait()
        try Task.checkCancellation()
        // Chess960 positions need it (castling is king-takes-rook); a FEN that only works
        // as Chess960 switches it on too.
        let want960 = chess960 || ((try? Position(fen: fen))?.chess960 ?? false)
        if want960 != chess960Mode {
            send("setoption name UCI_Chess960 value \(want960)")
            chess960Mode = want960
        }
        send("setoption name MultiPV value \(multiPV)")
        send("position fen \(fen)")
        whiteToMove = fen.split(separator: " ").dropFirst().first != "b"
        lines = [:]
        lastUpdate = .distantPast
        self.onUpdate = onUpdate
        searching = true
        send("go \(go)")
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if searching { searchDone = cont } else { cont.resume(returning: nil) }
            }
        } onCancel: {
            Task { await self.stop() }
        }
    }

    /// The deepest lines of the last search.
    var lastLines: [Line] { lines.values.sorted { $0.multipv < $1.multipv } }

    /// Analyses a position for a fixed time and returns the final score and best move.
    func analyse(fen: String, movetimeMs: Int, chess960: Bool = false) async throws -> Analysis {
        let best = try await search(fen: fen, go: "movetime \(movetimeMs)", chess960: chess960)
        let top = lines[1]
        return Analysis(score: top?.score ?? EngineScore(cp: 0), bestMove: best, pv: top?.pv ?? [])
    }
}

/// Splits a byte stream into lines. Only used from the pipe's serial readability handler.
private final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()

    func feed(_ chunk: Data) -> [String] {
        buffer.append(chunk)
        var lines: [String] = []
        while let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces))
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        return lines
    }
}

// MARK: - Game review

enum MoveJudgement: String {
    case best, good, inaccuracy, mistake, blunder

    var symbol: String {
        switch self {
        case .best: return "★"
        case .good: return "✓"
        case .inaccuracy: return "?!"
        case .mistake: return "?"
        case .blunder: return "??"
        }
    }

    var title: String { rawValue.capitalized }
    var plural: String { self == .inaccuracy ? "inaccuracies" : rawValue + "s" }

    var color: Color {
        switch self {
        case .best: return Color(hex: 0x2E9E4F)
        case .good: return Color(hex: 0x6E9B3A)
        case .inaccuracy: return Color(hex: 0xD6A72B)
        case .mistake: return Color(hex: 0xE07B2A)
        case .blunder: return Color(hex: 0xD03030)
        }
    }

    var isError: Bool { self == .inaccuracy || self == .mistake || self == .blunder }
}

struct GameReview {
    /// Evaluation of every position (index = ply), White's point of view.
    var evals: [EngineScore?]
    /// Engine's best move (UCI) in every position.
    var bestMoves: [String?]
    /// Judgement of the move that led to position ply+1 (index = move index).
    var judgements: [MoveJudgement?]
    var analysedPlies: Int
    var totalPlies: Int

    init(plies: Int) {
        evals = Array(repeating: nil, count: plies + 1)
        bestMoves = Array(repeating: nil, count: plies + 1)
        judgements = Array(repeating: nil, count: plies)
        analysedPlies = 0
        totalPlies = plies + 1
    }

    var isComplete: Bool { analysedPlies >= totalPlies }
    var progress: Double { totalPlies == 0 ? 1 : Double(analysedPlies) / Double(totalPlies) }

    /// Lichess-style move accuracy from win-percentage loss.
    static func moveAccuracy(winBefore: Double, winAfter: Double) -> Double {
        let loss = max(0, winBefore - winAfter)
        return min(100, max(0, 103.1668 * exp(-0.04354 * loss) - 3.1669))
    }

    func accuracy(for color: PieceColor, line: GameLine) -> Double? {
        var values: [Double] = []
        for i in 0..<judgements.count {
            guard let before = evals[i], let after = evals[i + 1] else { continue }
            let mover = line.positions[i].turn
            guard mover == color else { continue }
            let sign: Double = mover == .white ? 1 : -1
            let wb = 50 + 50 * before.winningChances * sign
            let wa = 50 + 50 * after.winningChances * sign
            values.append(Self.moveAccuracy(winBefore: wb, winAfter: wa))
        }
        guard !values.isEmpty else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let harmonic = Double(values.count) / values.reduce(0) { $0 + 1 / max($1, 1) }
        return (mean + harmonic) / 2
    }

    func count(_ judgement: MoveJudgement, for color: PieceColor, line: GameLine) -> Int {
        judgements.enumerated().filter { $0.element == judgement && line.positions[$0.offset].turn == color }.count
    }

    /// Fills in the judgement for a move once both surrounding evaluations are known.
    mutating func judge(move index: Int, line: GameLine) {
        guard index < judgements.count, let before = evals[index], let after = evals[index + 1] else { return }
        let mover = line.positions[index].turn
        let sign: Double = mover == .white ? 1 : -1
        let drop = (before.winningChances - after.winningChances) * sign
        if bestMoves[index] == line.moves[index].uci {
            judgements[index] = .best
        } else if drop >= 0.3 {
            judgements[index] = .blunder
        } else if drop >= 0.2 {
            judgements[index] = .mistake
        } else if drop >= 0.1 {
            judgements[index] = .inaccuracy
        } else {
            judgements[index] = .good
        }
    }
}
