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

    var review: GameReview?
    var reviewError: String?
    var isReviewing = false
    @ObservationIgnored private var reviewTask: Task<Void, Never>?

    /// Live Stockfish lines for the current position (best first).
    var engineLines: [StockfishEngine.Line] = []
    var engineFEN: String?
    var engineError: String?
    @ObservationIgnored private var engine: StockfishEngine?
    @ObservationIgnored private var engineThreads = 0

    /// Analysis settings, from the Engine pane in Settings.
    struct EngineSettings: Hashable {
        var lines = 3
        var depth = 24        // 0 = keep searching until you move on
        var threads = 0       // 0 = automatic

        static var current: EngineSettings {
            let d = UserDefaults.standard
            return EngineSettings(lines: d.object(forKey: Prefs.engineLines) as? Int ?? 3,
                                  depth: d.object(forKey: Prefs.engineDepth) as? Int ?? 24,
                                  threads: d.object(forKey: Prefs.engineThreads) as? Int ?? 0)
        }
    }

    var explorer: ExplorerResult?
    var explorerKey: String?
    var explorerStatus: String?
    @ObservationIgnored private var explorerCache: [String: ExplorerResult] = [:]

    var position: Position { line.positions[ply] }
    var lastMove: Move? { ply > 0 ? line.moves[ply - 1] : nil }

    func load(_ line: GameLine, orientation: PieceColor, title: String?, atEnd: Bool) {
        cancelReview()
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
        cancelReview()
        line.play(move)
        ply = line.count
    }

    func go(to newPly: Int) { ply = min(max(0, newPly), line.count) }
    func back() { go(to: ply - 1) }
    func forward() { go(to: ply + 1) }

    // MARK: Game review

    func cancelReview() {
        reviewTask?.cancel()
        reviewTask = nil
        review = nil
        reviewError = nil
        isReviewing = false
    }

    /// Runs Stockfish over every position of the line and classifies each move.
    func startReview(movetimeMs: Int = 250) {
        cancelReview()
        let line = self.line
        guard line.count > 0 else { return }
        review = GameReview(plies: line.count)
        isReviewing = true
        reviewTask = Task {
            do {
                let engine = try StockfishEngine()
                try await engine.newGame()
                for ply in 0...line.count {
                    try Task.checkCancellation()
                    let pos = line.positions[ply]
                    var score = EngineScore(cp: 0)
                    var best: String?
                    switch pos.outcome {
                    case .checkmate(let winner)?:
                        score = EngineScore(mate: winner == .white ? 1 : -1)
                    case .some:
                        score = EngineScore(cp: 0)
                    case nil:
                        let a = try await engine.analyse(fen: pos.fen, movetimeMs: movetimeMs, chess960: pos.chess960)
                        score = a.score
                        best = a.bestMove
                    }
                    try Task.checkCancellation()
                    guard self.line == line, self.review != nil else { return }
                    self.review?.evals[ply] = score
                    self.review?.bestMoves[ply] = best
                    self.review?.analysedPlies = ply + 1
                    if ply > 0 { self.review?.judge(move: ply - 1, line: line) }
                }
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                self.reviewError = error.localizedDescription
            }
            if !Task.isCancelled { self.isReviewing = false }
        }
    }

    /// Loads either a FEN or PGN/SAN movetext.
    /// A PGN file can hold many games: only the first is loaded. The title comes from its
    /// White and Black tags, else `title`.
    func importText(_ text: String, title fallbackTitle: String? = nil) -> Bool {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pos = try? Position(fen: trimmed), trimmed.split(separator: "/").count >= 8, pos.kingSquare(.white) != nil {
            load(GameLine(initial: pos), orientation: pos.turn, title: nil, atEnd: true)
            return true
        }
        if let first = trimmed.range(of: "[Event "),
           let second = trimmed.range(of: "\n[Event ", range: first.upperBound..<trimmed.endIndex) {
            trimmed = String(trimmed[..<second.lowerBound])
        }
        func tag(_ name: String) -> String? {
            guard let r = trimmed.range(of: "\\[\(name) \"([^\"]*)\"\\]", options: .regularExpression) else { return nil }
            let value = String(trimmed[r].dropFirst(name.count + 3).dropLast(2))
            return value.isEmpty || value == "?" ? nil : value
        }
        let tagTitle = tag("White").flatMap { w in tag("Black").map { "\(w) vs \($0)" } }
        var initial = Position.start
        if let r = trimmed.range(of: #"\[FEN "([^"]+)"\]"#, options: .regularExpression) {
            let fen = trimmed[r].dropFirst(6).dropLast(2)
            if let p = try? Position(fen: String(fen)) { initial = p }
        }
        let movetext = trimmed.split(separator: "\n").filter { !$0.hasPrefix("[") }.joined(separator: " ")
        let parsed = GameLine.fromSAN(movetext, initial: initial)
        guard parsed.count > 0 else { return false }
        load(parsed, orientation: .white, title: tagTitle ?? fallbackTitle, atEnd: false)
        return true
    }

    // MARK: Local engine

    /// Runs Stockfish on the current position until it reaches the set depth or the task is cancelled.
    func runEngine() async {
        let pos = position
        let fen = pos.fen
        engineFEN = fen
        engineLines = []
        engineError = nil
        guard pos.outcome == nil else { return }
        do {
            try await Task.sleep(for: .milliseconds(120))  // don't start a search for every key repeat
            if engine == nil { engine = try StockfishEngine(); engineThreads = 0 }
            let settings = EngineSettings.current
            let threads = settings.threads > 0 ? settings.threads : StockfishEngine.defaultThreads
            if threads != engineThreads {
                try await engine?.setOption("Threads", "\(threads)")
                engineThreads = threads
            }
            let go = settings.depth > 0 ? "depth \(settings.depth)" : "infinite"
            try await engine?.search(fen: fen, multiPV: max(1, min(5, settings.lines)), go: go,
                                     chess960: pos.chess960) { [weak self] lines in
                Task { @MainActor in
                    guard let self, self.engineFEN == fen else { return }
                    self.engineLines = lines
                }
            }
        } catch is CancellationError {
        } catch {
            engineError = error.localizedDescription
            engine = nil
        }
    }

    /// Plays the engine's top move, if it has one for this position.
    func playBestMove() {
        guard engineFEN == position.fen, let uci = engineLines.first?.pv.first,
              let move = position.move(uci: uci) else { return }
        play(move)
    }

    // MARK: Opening explorer

    func fetchExplorer(source: ExplorerSource, signedIn: Bool) async {
        let fen = position.fen
        let src: ExplorerSource = source == .lichess && !signedIn ? .masters : source
        let key = src.rawValue + "|" + fen
        if let cached = explorerCache[key] {
            explorer = cached
            explorerKey = key
            explorerStatus = nil
            return
        }
        explorerStatus = "Loading…"
        do {
            try await Task.sleep(for: .milliseconds(200))
            let result = try await LichessAPI.shared.explorer(src, fen: fen)
            explorerCache[key] = result
            guard position.fen == fen else { return }
            explorer = result
            explorerKey = key
            explorerStatus = nil
        } catch {
            if LichessAPI.isCancellation(error) || error is CancellationError { return }
            explorer = nil
            explorerKey = nil
            explorerStatus = error.localizedDescription
        }
    }

    /// Opens a game from the explorer's list of top games.
    func openExplorerGame(_ game: ExplorerResult.Game, source: ExplorerSource) async {
        do {
            let pgn = source == .masters
                ? try await LichessAPI.shared.mastersPGN(game.id)
                : try await LichessAPI.shared.gamePGN(game.id)
            if importText(pgn) {
                title = "\(game.white.name ?? "?") vs \(game.black.name ?? "?")"
                ply = 0
            }
        } catch {
            explorerStatus = error.localizedDescription
        }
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
