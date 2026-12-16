import AppKit
import ChessCore
import Foundation
import Observation
import UserNotifications

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case play, tournaments, puzzles, race, training, tv, broadcasts, analysis, editor, studies, players, friends

    /// Sidebar groups, in order.
    static let sections: [(String, [SidebarItem])] = [
        ("Play", [.play, .tournaments]),
        ("Learn", [.puzzles, .race, .training]),
        ("Watch", [.tv, .broadcasts]),
        ("Study", [.analysis, .editor, .studies]),
        ("Community", [.players, .friends]),
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .play: return "Play"
        case .tournaments: return "Tournaments"
        case .puzzles: return "Puzzles"
        case .race: return "Timed & Streak"
        case .training: return "Training"
        case .tv: return "Lichess TV"
        case .broadcasts: return "Broadcasts"
        case .analysis: return "Analysis Board"
        case .editor: return "Board Editor"
        case .studies: return "Studies"
        case .players: return "Players"
        case .friends: return "Friends"
        }
    }

    var icon: String {
        switch self {
        case .play: return "play.circle"
        case .tournaments: return "trophy"
        case .puzzles: return "puzzlepiece"
        case .race: return "timer"
        case .training: return "target"
        case .tv: return "tv"
        case .broadcasts: return "dot.radiowaves.left.and.right"
        case .analysis: return "magnifyingglass"
        case .editor: return "square.grid.3x3.square"
        case .studies: return "book.closed"
        case .players: return "person.2"
        case .friends: return "person.2.wave.2"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var selection: SidebarItem? = .puzzles
    var activeGameId: String?
    /// A game against the bundled Stockfish, played without Lichess.
    var offlineGame: OfflineGameModel? = OfflineGameModel.restore()

    /// Real-time or correspondence games against humans that are still running.
    /// While any exist, engine help (cloud eval, review) is switched off.
    var liveGames: Set<String> = []
    var liveGameInProgress: Bool { !liveGames.isEmpty }

    var incomingChallenges: [Challenge] = []
    var outgoingChallenges: [Challenge] = []
    var challengeNotice: String?

    /// Games already running when the event stream connected; Lichess replays a gameStart
    /// for each of them, which shouldn't pull the user into the Play tab.
    @ObservationIgnored private var knownGames: Set<String> = []

    let analysis = AnalysisModel()
    let puzzles = PuzzleModel()
    let race = PuzzleRaceModel()
    let tv = TVModel()
    let lobby = LobbyModel()
    let players = PlayersModel()
    let bots = BotsModel()
    let broadcasts = BroadcastsModel()
    let studies = StudiesModel()
    let tournaments = TournamentsModel()
    let friends = FriendsModel()

    func openGame(_ id: String) {
        activeGameId = id
        selection = .play
    }

    func playOffline(from start: Position = .start, color: PieceColor, level: Int) {
        offlineGame?.stop()
        offlineGame = OfflineGameModel(start: start, playerColor: color, level: level)
        activeGameId = nil
        selection = .play
    }

    func closeOfflineGame() {
        offlineGame?.stop()
        offlineGame = nil
        OfflineGameModel.clearSaved()
    }

    func analyze(_ line: GameLine, orientation: PieceColor = .white, title: String? = nil, atEnd: Bool = true) {
        analysis.load(line, orientation: orientation, title: title, atEnd: atEnd)
        selection = .analysis
    }

    func review(_ line: GameLine, orientation: PieceColor, title: String?) {
        analyze(line, orientation: orientation, title: title, atEnd: false)
        if !liveGameInProgress { analysis.startReview() }
    }

    func showPlayer(_ username: String) {
        players.show(username)
        selection = .players
    }

    func challengePlayer(_ username: String) {
        lobby.friendName = username
        lobby.tab = .friends
        activeGameId = nil
        selection = .play
    }

    func gameStateChanged(id: String, over: Bool, againstHuman: Bool) {
        if over || !againstHuman { liveGames.remove(id) } else { liveGames.insert(id) }
    }

    // MARK: Challenges

    func sendChallenge(to username: String) async {
        let s = lobby.challengeSettings
        do {
            let c = try await LichessAPI.shared.challenge(username, rated: s.rated, color: s.color,
                                                          clockLimit: s.clockLimit, increment: s.increment, days: s.days,
                                                          variant: lobby.variant)
            if !outgoingChallenges.contains(where: { $0.id == c.id }) { outgoingChallenges.append(c) }
            challengeNotice = "Challenge sent to \(c.destUser?.displayName ?? username). Waiting for them to accept…"
        } catch {
            challengeNotice = error.localizedDescription
        }
    }

    func accept(_ c: Challenge) async {
        do {
            try await LichessAPI.shared.acceptChallenge(c.id)
            incomingChallenges.removeAll { $0.id == c.id }
        } catch {
            challengeNotice = error.localizedDescription
        }
    }

    func decline(_ c: Challenge) async {
        try? await LichessAPI.shared.declineChallenge(c.id)
        incomingChallenges.removeAll { $0.id == c.id }
    }

    func cancel(_ c: Challenge) async {
        try? await LichessAPI.shared.cancelChallenge(c.id)
        outgoingChallenges.removeAll { $0.id == c.id }
        challengeNotice = nil
    }

    // MARK: Account event stream

    /// Listens to the signed-in account's event stream for game starts and challenges.
    func runEvents(myId: String) async {
        let api = LichessAPI.shared
        if let list = try? await api.challenges() {
            incomingChallenges = list.in
            outgoingChallenges = list.out
        }
        Notifier.requestAuthorizationIfNeeded()

        while !Task.isCancelled {
            if let playing = try? await api.nowPlaying() {
                knownGames = Set(playing.map(\.gameId))
                for g in playing where g.opponent?.ai == nil && g.speed != "correspondence" {
                    liveGames.insert(g.gameId)
                }
            }
            do {
                for try await raw in api.stream("/api/stream/event") {
                    guard let ev = try? JSONDecoder().decode(StreamEvent.self, from: Data(raw.utf8)) else { continue }
                    handle(ev, myId: myId.lowercased())
                }
            } catch {
                if LichessAPI.isCancellation(error) { return }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func handle(_ ev: StreamEvent, myId: String) {
        switch ev.type {
        case "gameStart":
            guard let id = ev.game?.gameId ?? ev.game?.id else { return }
            if ev.game?.opponent?.ai == nil && ev.game?.speed != "correspondence" { liveGames.insert(id) }
            if knownGames.contains(id) { return }
            knownGames.insert(id)
            outgoingChallenges.removeAll { $0.id == id }
            incomingChallenges.removeAll { $0.id == id }
            lobby.cancelSeek()
            challengeNotice = nil
            if activeGameId == nil || activeGameId == id || selection != .play {
                openGame(id)
            }
            Notifier.post(title: "Game started", body: "vs \(ev.game?.opponent?.username ?? "opponent")")
        case "gameFinish":
            if let id = ev.game?.gameId ?? ev.game?.id { liveGames.remove(id) }
        case "challenge":
            guard let c = ev.challenge else { return }
            if c.destUser?.id.lowercased() == myId {
                if !incomingChallenges.contains(where: { $0.id == c.id }) {
                    incomingChallenges.append(c)
                    Notifier.post(title: "\(c.challenger?.displayName ?? "Someone") challenges you",
                                  body: c.summary)
                }
            } else if c.challenger?.id.lowercased() == myId,
                      !outgoingChallenges.contains(where: { $0.id == c.id }) {
                outgoingChallenges.append(c)
            }
        case "challengeCanceled":
            guard let c = ev.challenge else { return }
            incomingChallenges.removeAll { $0.id == c.id }
            outgoingChallenges.removeAll { $0.id == c.id }
        case "challengeDeclined":
            guard let c = ev.challenge else { return }
            outgoingChallenges.removeAll { $0.id == c.id }
            let reason = c.declineReason.map { ": \($0)" } ?? "."
            challengeNotice = "\(c.destUser?.displayName ?? "They") declined your challenge\(reason)"
        default:
            break
        }
    }

    func clearAccountState() {
        incomingChallenges = []
        outgoingChallenges = []
        liveGames = []
        challengeNotice = nil
    }
}

/// Local notifications for challenges and game starts while the app is in the background.
enum Notifier {
    static func requestAuthorizationIfNeeded() {
        guard Prefs.bool(Prefs.notifications, default: true) else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    @MainActor
    static func post(title: String, body: String) {
        guard Prefs.bool(Prefs.notifications, default: true), !NSApp.isActive else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

enum Prefs {
    static let boardTheme = "boardTheme"
    static let pieceSet = "pieceSet"
    static let coordinates = "showCoordinates"
    static let sound = "soundEnabled"
    static let cloudEval = "cloudEvalEnabled"
    static let showLegalMoves = "showLegalMoves"
    static let animateMoves = "animateMoves"
    static let autoQueen = "autoQueen"
    static let confirmMoves = "confirmMoves"
    static let premoves = "premovesEnabled"
    static let notifications = "notificationsEnabled"
    static let materialDiff = "showMaterialDiff"
    static let engineLines = "engineLines"
    static let engineDepth = "engineDepth"      // 0 = no limit
    static let engineThreads = "engineThreads"  // 0 = automatic

    static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }
}

enum Sounds {
    static func play(for move: Move, in position: Position) {
        guard Prefs.bool(Prefs.sound, default: true) else { return }
        let after = position.applying(move)
        let name: String
        if after.isCheck { name = "Purr" }
        else if position.isCapture(move) { name = "Pop" }
        else { name = "Tink" }
        (NSSound(named: name)?.copy() as? NSSound)?.play()
    }

    static func gameEnd() {
        guard Prefs.bool(Prefs.sound, default: true) else { return }
        (NSSound(named: "Glass")?.copy() as? NSSound)?.play()
    }

    static func error() {
        guard Prefs.bool(Prefs.sound, default: true) else { return }
        (NSSound(named: "Basso")?.copy() as? NSSound)?.play()
    }
}
