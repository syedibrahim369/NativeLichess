import AppKit
import ChessCore
import Foundation
import Observation

enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case play, puzzles, tv, analysis, players

    var id: String { rawValue }

    var title: String {
        switch self {
        case .play: return "Play"
        case .puzzles: return "Puzzles"
        case .tv: return "Lichess TV"
        case .analysis: return "Analysis Board"
        case .players: return "Players"
        }
    }

    var icon: String {
        switch self {
        case .play: return "play.circle"
        case .puzzles: return "puzzlepiece"
        case .tv: return "tv"
        case .analysis: return "magnifyingglass"
        case .players: return "person.2"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var selection: SidebarItem? = .puzzles
    var activeGameId: String?

    let analysis = AnalysisModel()
    let puzzles = PuzzleModel()
    let tv = TVModel()
    let lobby = LobbyModel()
    let players = PlayersModel()

    func openGame(_ id: String) {
        activeGameId = id
        selection = .play
    }

    func analyze(_ line: GameLine, orientation: PieceColor = .white, title: String? = nil, atEnd: Bool = true) {
        analysis.load(line, orientation: orientation, title: title, atEnd: atEnd)
        selection = .analysis
    }

    func showPlayer(_ username: String) {
        players.show(username)
        selection = .players
    }
}

enum Prefs {
    static let boardTheme = "boardTheme"
    static let coordinates = "showCoordinates"
    static let sound = "soundEnabled"
    static let cloudEval = "cloudEvalEnabled"
}

enum Sounds {
    static func play(for move: Move, in position: Position) {
        guard UserDefaults.standard.object(forKey: Prefs.sound) as? Bool ?? true else { return }
        let after = position.applying(move)
        let name: String
        if after.isCheck { name = "Purr" }
        else if position.isCapture(move) { name = "Pop" }
        else { name = "Tink" }
        (NSSound(named: name)?.copy() as? NSSound)?.play()
    }

    static func gameEnd() {
        guard UserDefaults.standard.object(forKey: Prefs.sound) as? Bool ?? true else { return }
        (NSSound(named: "Glass")?.copy() as? NSSound)?.play()
    }
}
