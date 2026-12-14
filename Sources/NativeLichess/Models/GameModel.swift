import ChessCore
import Foundation
import Observation

/// A live game played through the Lichess Board API.
@MainActor
@Observable
final class GameModel {
    struct ChatLine: Identifiable, Hashable {
        let id = UUID()
        let user: String
        let text: String
    }

    let gameId: String
    var white: BoardPlayer?
    var black: BoardPlayer?
    var myColor: PieceColor = .white
    var isPlayer = true
    var speed: String?
    var rated = false
    var line = GameLine()
    var viewPly: Int?
    var status = "created"
    var winner: String?
    var wtime: Int?
    var btime: Int?
    var hasClock = false
    var stamp = Date()
    var drawOffer: PieceColor?
    var takebackOffer: PieceColor?
    var opponentGone = false
    var chat: [ChatLine] = []
    var error: String?
    var connected = false

    @ObservationIgnored private var serverMoves: [String] = []

    init(gameId: String) {
        self.gameId = gameId
    }

    var isOver: Bool { !["created", "started"].contains(status) }
    var livePosition: Position { line.current }
    var displayedPly: Int { viewPly ?? line.count }
    var position: Position { line.positions[displayedPly] }
    var lastMove: Move? { displayedPly > 0 ? line.moves[displayedPly - 1] : nil }
    var isMyTurn: Bool { isPlayer && !isOver && livePosition.turn == myColor }
    var clockRunning: Bool { status == "started" && line.count >= 2 }
    var opponent: BoardPlayer? { myColor == .white ? black : white }
    var me: BoardPlayer? { myColor == .white ? white : black }

    var resultText: String? {
        guard isOver else { return nil }
        let w = winner.map { $0 == "white" ? "White" : "Black" }
        switch status {
        case "mate": return "Checkmate • \(w ?? "?") is victorious"
        case "resign": return "\(winner == "white" ? "Black" : "White") resigned • \(w ?? "?") is victorious"
        case "outoftime", "timeout": return w.map { "Time out • \($0) is victorious" } ?? "Time out • Draw"
        case "stalemate": return "Stalemate • Draw"
        case "draw": return "Draw"
        case "aborted": return "Game aborted"
        case "noStart": return "Game didn't start"
        case "cheat": return "Cheat detected"
        case "variantEnd": return "Variant ending • \(w ?? "Draw")"
        default: return w.map { "\($0) is victorious" } ?? status.capitalized
        }
    }

    func run(myId: String?) async {
        while !Task.isCancelled {
            do {
                for try await raw in LichessAPI.shared.stream("/api/board/game/stream/\(gameId)") {
                    connected = true
                    guard let event = try? JSONDecoder().decode(BoardEvent.self, from: Data(raw.utf8)) else { continue }
                    handle(event, myId: myId)
                }
            } catch {
                if LichessAPI.isCancellation(error) { return }
                self.error = error.localizedDescription
            }
            connected = false
            if isOver { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func handle(_ e: BoardEvent, myId: String?) {
        switch e.type {
        case "gameFull":
            white = e.white
            black = e.black
            speed = e.speed
            rated = e.rated ?? false
            hasClock = e.clock != nil
            let me = myId?.lowercased()
            if let me, e.black?.id?.lowercased() == me { myColor = .black; isPlayer = true }
            else if let me, e.white?.id?.lowercased() == me { myColor = .white; isPlayer = true }
            else { myColor = .white; isPlayer = false }
            var initial = Position.start
            if let fen = e.initialFen, fen != "startpos", let p = try? Position(fen: fen) { initial = p }
            if line.initial != initial { line = GameLine(initial: initial); serverMoves = [] }
            if let s = e.state { apply(s, silent: true) }
        case "gameState":
            if let s = e.asState { apply(s, silent: false) }
        case "chatLine":
            if let u = e.username, let t = e.text { chat.append(ChatLine(user: u, text: t)) }
        case "opponentGone":
            opponentGone = e.gone ?? false
        default:
            break
        }
    }

    private func apply(_ s: BoardState, silent: Bool) {
        let ucis = s.moves.split(separator: " ").map(String.init)
        let wasOver = isOver
        serverMoves = ucis
        let localUcis = line.moves.map(\.uci)
        if ucis.count >= localUcis.count, Array(ucis.prefix(localUcis.count)) == localUcis {
            for u in ucis.dropFirst(localUcis.count) {
                let before = line.current
                guard let m = before.move(uci: u) else { break }
                if !silent { Sounds.play(for: m, in: before) }
                line.play(m)
            }
        } else {
            line = GameLine.fromUCI(ucis, initial: line.initial)
        }
        wtime = s.wtime
        btime = s.btime
        stamp = Date()
        if let st = s.status { status = st }
        winner = s.winner
        drawOffer = s.wdraw == true ? .white : (s.bdraw == true ? .black : nil)
        takebackOffer = s.wtakeback == true ? .white : (s.btakeback == true ? .black : nil)
        if !wasOver && isOver && !silent { Sounds.gameEnd() }
        if viewPly != nil && viewPly! >= line.count { viewPly = nil }
    }

    func play(_ move: Move) {
        guard isMyTurn else { return }
        Sounds.play(for: move, in: line.current)
        // Optimistic update; the next gameState confirms or corrects it.
        line.play(move)
        // Account for the time we spent on this move so the clock doesn't jump.
        if clockRunning || line.count == 2 {
            let elapsed = Int(Date().timeIntervalSince(stamp) * 1000)
            if myColor == .white, let w = wtime { wtime = max(0, w - elapsed) }
            if myColor == .black, let b = btime { btime = max(0, b - elapsed) }
        }
        stamp = Date()
        viewPly = nil
        Task {
            do {
                try await LichessAPI.shared.boardMove(gameId, uci: move.uci)
            } catch {
                self.error = error.localizedDescription
                self.line = GameLine.fromUCI(self.serverMoves, initial: self.line.initial)
            }
        }
    }

    func action(_ path: String) {
        Task {
            do { try await LichessAPI.shared.boardAction(gameId, path) }
            catch { self.error = error.localizedDescription }
        }
    }

    func sendChat(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Task {
            do { try await LichessAPI.shared.boardChat(gameId, text: t) }
            catch { self.error = error.localizedDescription }
        }
    }

    func timeLeft(for color: PieceColor, at date: Date) -> Double? {
        guard hasClock, let ms = color == .white ? wtime : btime else { return nil }
        var secs = Double(ms) / 1000
        if clockRunning, livePosition.turn == color {
            secs -= date.timeIntervalSince(stamp)
        }
        return max(0, secs)
    }
}

@MainActor
@Observable
final class LobbyModel {
    var ongoing: [NowPlaying] = []
    var isSeeking = false
    var seekLabel: String?
    var isStarting = false
    var error: String?

    var aiLevel = 3
    var aiColor = "random"
    var aiClock = "10+0"

    static let aiClocks = ["3+2", "5+3", "10+0", "10+5", "15+10", "30+0", "Unlimited"]
    static let seekPresets: [SeekPreset] = [
        SeekPreset(minutes: 10, increment: 0), SeekPreset(minutes: 10, increment: 5),
        SeekPreset(minutes: 15, increment: 10), SeekPreset(minutes: 30, increment: 0),
        SeekPreset(minutes: 30, increment: 20),
    ]

    @ObservationIgnored private var seekTask: Task<Void, Never>?

    func loadOngoing() async {
        do { ongoing = try await LichessAPI.shared.nowPlaying() }
        catch { if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription } }
    }

    func startAIGame() async -> String? {
        isStarting = true
        error = nil
        defer { isStarting = false }
        var limit: Int?
        var inc: Int?
        let parts = aiClock.split(separator: "+").compactMap { Int($0) }
        if parts.count == 2 { limit = parts[0] * 60; inc = parts[1] }
        do {
            return try await LichessAPI.shared.challengeAI(level: aiLevel, color: aiColor, clockLimit: limit, increment: inc)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// Creates a public seek and waits for the matching `gameStart` event.
    func seek(minutes: Int, increment: Int, rated: Bool, onGame: @escaping @MainActor (String) -> Void) {
        cancelSeek()
        error = nil
        isSeeking = true
        seekLabel = "\(minutes)+\(increment)"
        seekTask = Task {
            enum Outcome { case game(String), failed(String), ended }
            let api = LichessAPI.shared
            let outcome: Outcome = await withTaskGroup(of: Outcome.self) { group in
                group.addTask {
                    do {
                        for try await raw in api.stream("/api/stream/event") {
                            if let ev = try? JSONDecoder().decode(StreamEvent.self, from: Data(raw.utf8)),
                               ev.type == "gameStart", let id = ev.game?.gameId ?? ev.game?.id {
                                return .game(id)
                            }
                        }
                        return .ended
                    } catch {
                        return LichessAPI.isCancellation(error) ? .ended : .failed(error.localizedDescription)
                    }
                }
                group.addTask {
                    do {
                        // Lichess keeps the seek alive only while this request stays open.
                        for try await _ in api.stream("/api/board/seek", method: "POST", form: [
                            "rated": rated ? "true" : "false",
                            "time": "\(minutes)",
                            "increment": "\(increment)",
                            "variant": "standard",
                            "color": "random",
                        ]) {}
                        try await Task.sleep(for: .seconds(15))
                        return .ended
                    } catch {
                        return LichessAPI.isCancellation(error) ? .ended : .failed(error.localizedDescription)
                    }
                }
                var result: Outcome = .ended
                for await r in group {
                    switch r {
                    case .game, .failed:
                        result = r
                        group.cancelAll()
                    case .ended:
                        continue
                    }
                    break
                }
                return result
            }
            await MainActor.run {
                self.isSeeking = false
                self.seekLabel = nil
                switch outcome {
                case .game(let id): onGame(id)
                case .failed(let msg): self.error = msg
                case .ended: break
                }
            }
        }
    }

    func cancelSeek() {
        seekTask?.cancel()
        seekTask = nil
        isSeeking = false
        seekLabel = nil
    }
}

@MainActor
@Observable
final class PlayersModel {
    var query = ""
    var suggestions: [LightUser] = []
    var user: User?
    var games: [GameExport] = []
    var leaderboards: [String: [LeaderUser]] = [:]
    var isLoading = false
    var error: String?

    func show(_ username: String) {
        query = username
        suggestions = []
        Task { await load(username) }
    }

    func load(_ username: String) async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            let u = try await LichessAPI.shared.user(username)
            user = u
            games = []
            games = try await LichessAPI.shared.games(of: u.username, max: 20)
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func updateSuggestions() async {
        let term = query.trimmingCharacters(in: .whitespaces)
        guard term.count >= 3 else { suggestions = []; return }
        do {
            try await Task.sleep(for: .milliseconds(250))
            suggestions = try await LichessAPI.shared.autocomplete(term)
        } catch {}
    }

    func loadLeaderboards() async {
        guard leaderboards.isEmpty else { return }
        do { leaderboards = try await LichessAPI.shared.leaderboards() }
        catch { if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription } }
    }
}

struct SeekPreset: Identifiable, Hashable {
    let minutes: Int
    let increment: Int
    var id: String { "\(minutes)+\(increment)" }
}
