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
actor StockfishEngine {
    struct Analysis {
        let score: EngineScore   // White's point of view
        let bestMove: String?
        let pv: [String]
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
    private var lines: AsyncStream<String>.Iterator
    private var started = false

    init() throws {
        guard let url = Self.executableURL else { throw EngineError.notFound }
        process.executableURL = url
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice

        var continuation: AsyncStream<String>.Continuation!
        let stream = AsyncStream<String> { continuation = $0 }
        lines = stream.makeAsyncIterator()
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
        if process.isRunning {
            try? stdin.fileHandleForWriting.write(contentsOf: Data("quit\n".utf8))
            process.terminate()
        }
    }

    private func send(_ command: String) {
        try? stdin.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
    }

    private func nextLine() async throws -> String {
        var it = lines
        let line = await it.next()
        lines = it
        guard let line else { throw EngineError.crashed }
        return line
    }

    private func waitFor(_ prefix: String) async throws {
        while true {
            if try await nextLine().hasPrefix(prefix) { return }
        }
    }

    private func startIfNeeded() async throws {
        guard !started else { return }
        send("uci")
        try await waitFor("uciok")
        let threads = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
        send("setoption name Threads value \(threads)")
        send("setoption name Hash value 64")
        send("isready")
        try await waitFor("readyok")
        started = true
    }

    func newGame() async throws {
        try await startIfNeeded()
        send("ucinewgame")
        send("isready")
        try await waitFor("readyok")
    }

    /// Analyses a position for a fixed time and returns the final score and best move.
    func analyse(fen: String, movetimeMs: Int) async throws -> Analysis {
        try await startIfNeeded()
        let whiteToMove = fen.split(separator: " ").dropFirst().first != "b"
        send("position fen \(fen)")
        send("go movetime \(movetimeMs)")
        var score = EngineScore(cp: 0)
        var pv: [String] = []
        while true {
            let line = try await nextLine()
            if line.hasPrefix("info "), line.contains(" score ") {
                let parts = line.split(separator: " ").map(String.init)
                if let i = parts.firstIndex(of: "score"), i + 2 < parts.count, let v = Int(parts[i + 2]) {
                    let sign = whiteToMove ? 1 : -1
                    score = parts[i + 1] == "mate" ? EngineScore(mate: v * sign) : EngineScore(cp: v * sign)
                }
                if let i = parts.firstIndex(of: "pv") { pv = Array(parts[(i + 1)...]) }
            } else if line.hasPrefix("bestmove") {
                let best = line.split(separator: " ").dropFirst().first.map(String.init)
                return Analysis(score: score, bestMove: best == "(none)" ? nil : best, pv: pv)
            }
        }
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
