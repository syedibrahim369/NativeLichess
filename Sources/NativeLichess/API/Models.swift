import Foundation

// All fields are optional where Lichess may omit them, so decoding stays resilient.

struct LightUser: Codable, Hashable, Identifiable {
    let id: String?
    let name: String?
    let title: String?
    let online: Bool?
    let patron: Bool?

    var displayName: String { name ?? id ?? "?" }
}

struct AutocompleteResult: Decodable { let result: [LightUser] }

struct Perf: Codable, Hashable {
    let games: Int?
    let rating: Int?
    let rd: Int?
    let prog: Int?
    let prov: Bool?
    // puzzle storm / racer / streak
    let runs: Int?
    let score: Int?
}

struct UserProfile: Codable, Hashable {
    let bio: String?
    let flag: String?
    let location: String?
    let realName: String?
    let fideRating: Int?
    let links: String?
}

struct UserCount: Codable, Hashable {
    let all: Int?
    let rated: Int?
    let win: Int?
    let loss: Int?
    let draw: Int?
    let playing: Int?
}

struct PlayTime: Codable, Hashable {
    let total: Int?
    let tv: Int?
}

struct User: Codable, Identifiable, Hashable {
    let id: String
    let username: String
    let title: String?
    let perfs: [String: Perf]?
    let createdAt: Double?
    let seenAt: Double?
    let profile: UserProfile?
    let count: UserCount?
    let playTime: PlayTime?
    let online: Bool?
    let patron: Bool?
    let disabled: Bool?
    let tosViolation: Bool?
    let playing: String?
}

struct LeaderPerf: Decodable, Hashable { let rating: Int?; let progress: Int? }

struct LeaderUser: Decodable, Identifiable, Hashable {
    let id: String
    let username: String
    let title: String?
    let online: Bool?
    let perfs: [String: LeaderPerf]?
}

struct GameExport: Decodable, Identifiable, Hashable {
    struct Player: Decodable, Hashable {
        let user: LightUser?
        let rating: Int?
        let ratingDiff: Int?
        let aiLevel: Int?

        var displayName: String {
            if let aiLevel { return "Stockfish level \(aiLevel)" }
            return user?.displayName ?? "Anonymous"
        }
    }
    struct Players: Decodable, Hashable { let white: Player; let black: Player }
    struct Opening: Decodable, Hashable { let eco: String?; let name: String? }
    struct Clock: Decodable, Hashable { let initial: Int?; let increment: Int? }

    let id: String
    let rated: Bool?
    let variant: String?
    let speed: String?
    let perf: String?
    let createdAt: Double?
    let status: String?
    let players: Players
    let winner: String?
    let moves: String?
    let opening: Opening?
    let initialFen: String?
    let clock: Clock?
}

// MARK: Puzzles

struct PuzzleResponse: Decodable, Hashable {
    struct Game: Decodable, Hashable {
        struct Player: Decodable, Hashable {
            let name: String?
            let color: String?
            let rating: Int?
            let title: String?
        }
        struct PerfRef: Decodable, Hashable { let key: String?; let name: String? }
        let id: String
        let pgn: String
        let players: [Player]?
        let perf: PerfRef?
        let clock: String?
        let rated: Bool?
    }
    struct Puzzle: Decodable, Hashable {
        let id: String
        let rating: Int
        let plays: Int?
        let solution: [String]
        let themes: [String]
        let initialPly: Int?
    }
    let game: Game
    let puzzle: Puzzle
}

// MARK: TV

struct TVEvent: Decodable {
    struct Player: Decodable, Hashable {
        let color: String
        let user: LightUser?
        let rating: Int?
        let seconds: Int?
        let ai: Int?

        var displayName: String {
            if let ai { return "Stockfish level \(ai)" }
            return user?.displayName ?? "Anonymous"
        }
    }
    struct Payload: Decodable {
        let id: String?
        let orientation: String?
        let players: [Player]?
        let fen: String?
        let lm: String?
        let wc: Int?
        let bc: Int?
    }
    let t: String
    let d: Payload
}

// MARK: Board API

struct BoardPlayer: Decodable, Hashable {
    let id: String?
    let name: String?
    let title: String?
    let rating: Int?
    let provisional: Bool?
    let aiLevel: Int?

    var displayName: String {
        if let aiLevel { return "Stockfish level \(aiLevel)" }
        return name ?? id ?? "Anonymous"
    }
}

struct BoardClock: Decodable, Hashable { let initial: Int?; let increment: Int? }

/// Flattened shape covering `gameFull`, `gameState`, `chatLine` and `opponentGone` events.
struct BoardEvent: Decodable {
    let type: String
    // gameFull
    let id: String?
    let rated: Bool?
    let speed: String?
    let white: BoardPlayer?
    let black: BoardPlayer?
    let initialFen: String?
    let variant: Challenge.Variant?
    let clock: BoardClock?
    let state: BoardState?
    // gameState
    let moves: String?
    let wtime: Int?
    let btime: Int?
    let status: String?
    let winner: String?
    let wdraw: Bool?
    let bdraw: Bool?
    let wtakeback: Bool?
    let btakeback: Bool?
    // chatLine
    let username: String?
    let text: String?
    let room: String?
    // opponentGone
    let gone: Bool?
    let claimWinInSeconds: Int?

    var asState: BoardState? {
        guard let moves else { return nil }
        return BoardState(moves: moves, wtime: wtime, btime: btime, status: status, winner: winner,
                          wdraw: wdraw, bdraw: bdraw, wtakeback: wtakeback, btakeback: btakeback)
    }
}

struct BoardState: Decodable {
    let moves: String
    let wtime: Int?
    let btime: Int?
    let status: String?
    let winner: String?
    let wdraw: Bool?
    let bdraw: Bool?
    let wtakeback: Bool?
    let btakeback: Bool?
}

struct StreamEvent: Decodable {
    struct Opponent: Decodable { let id: String?; let username: String?; let ai: Int? }
    struct Game: Decodable { let gameId: String?; let id: String?; let opponent: Opponent?; let source: String?; let speed: String? }
    let type: String
    let game: Game?
    let challenge: Challenge?
}

struct Challenge: Decodable, Identifiable, Hashable {
    struct Player: Decodable, Hashable {
        let id: String
        let name: String?
        let rating: Int?
        let title: String?
        let online: Bool?
        let provisional: Bool?
        var displayName: String { name ?? id }
    }
    struct TimeControl: Decodable, Hashable {
        let type: String?
        let limit: Int?
        let increment: Int?
        let show: String?
        let daysPerTurn: Int?

        var label: String {
            if let show { return show }
            if let d = daysPerTurn { return "\(d) day\(d == 1 ? "" : "s")/move" }
            return type == "unlimited" ? "Unlimited" : "?"
        }
    }
    struct Variant: Decodable, Hashable { let key: String?; let name: String? }

    let id: String
    let status: String?
    let challenger: Player?
    let destUser: Player?
    let variant: Variant?
    let rated: Bool?
    let speed: String?
    let timeControl: TimeControl?
    let color: String?
    let declineReason: String?

    var summary: String {
        [timeControl?.label, rated == true ? "Rated" : "Casual", variant?.key == "standard" ? nil : variant?.name]
            .compactMap { $0 }.joined(separator: " • ")
    }
}

struct ChallengeList: Decodable {
    let `in`: [Challenge]
    let out: [Challenge]
}

struct ChallengeEnvelope: Decodable { let challenge: Challenge? }

struct PuzzleBatch: Decodable { let puzzles: [PuzzleResponse] }

struct RatingHistory: Decodable, Identifiable {
    let name: String
    let points: [[Int]]
    var id: String { name }

    /// Points as (date, rating). Lichess months are 0-based.
    var entries: [(date: Date, rating: Int)] {
        points.compactMap { p in
            guard p.count == 4, let d = DateComponents(calendar: .current, year: p[0], month: p[1] + 1, day: p[2]).date
            else { return nil }
            return (d, p[3])
        }
    }
}

struct NowPlaying: Decodable, Identifiable, Hashable {
    struct Opponent: Decodable, Hashable { let id: String?; let username: String?; let rating: Int?; let ai: Int? }
    let gameId: String
    let color: String?
    let fen: String?
    let lastMove: String?
    let opponent: Opponent?
    let isMyTurn: Bool?
    let secondsLeft: Int?
    let speed: String?
    var id: String { gameId }
}

struct NowPlayingResponse: Decodable { let nowPlaying: [NowPlaying] }

struct CreatedGame: Decodable { let id: String }

// MARK: Cloud eval

struct CloudEval: Decodable, Hashable {
    struct PV: Decodable, Hashable {
        let moves: String
        let cp: Int?
        let mate: Int?
    }
    let fen: String?
    let knodes: Int?
    let depth: Int?
    let pvs: [PV]
}

struct TokenResponse: Decodable { let access_token: String }

// MARK: Display helpers

enum PerfInfo {
    static let order = ["ultraBullet", "bullet", "blitz", "rapid", "classical", "correspondence", "chess960", "puzzle"]

    static func name(_ key: String) -> String {
        switch key {
        case "ultraBullet": return "UltraBullet"
        case "bullet": return "Bullet"
        case "blitz": return "Blitz"
        case "rapid": return "Rapid"
        case "classical": return "Classical"
        case "correspondence": return "Correspondence"
        case "chess960": return "Chess960"
        case "puzzle": return "Puzzles"
        case "kingOfTheHill": return "King of the Hill"
        case "threeCheck": return "Three-check"
        case "racingKings": return "Racing Kings"
        default: return key.prefix(1).uppercased() + key.dropFirst()
        }
    }

    static func icon(_ key: String) -> String {
        switch key {
        case "ultraBullet": return "bolt.horizontal.fill"
        case "bullet": return "bolt.fill"
        case "blitz": return "flame.fill"
        case "rapid": return "hare.fill"
        case "classical": return "tortoise.fill"
        case "correspondence": return "envelope.fill"
        case "chess960": return "die.face.5.fill"
        case "puzzle": return "puzzlepiece.fill"
        default: return "checkerboard.rectangle"
        }
    }
}

extension Double {
    var lichessDate: Date { Date(timeIntervalSince1970: self / 1000) }
}

// MARK: Opening explorer

enum ExplorerSource: String, CaseIterable, Identifiable {
    case masters, lichess
    var id: String { rawValue }
    var title: String { self == .masters ? "Masters" : "Lichess" }
}

struct ExplorerResult: Decodable {
    struct Opening: Decodable, Hashable { let eco: String; let name: String }
    struct Player: Decodable, Hashable { let name: String?; let rating: Int? }
    struct Game: Decodable, Hashable, Identifiable {
        let id: String
        let winner: String?
        let white: Player
        let black: Player
        let year: Int?
        let uci: String?
    }
    struct MoveStat: Decodable, Hashable, Identifiable {
        let uci: String
        let san: String
        let averageRating: Int?
        let white: Int
        let draws: Int
        let black: Int
        var id: String { uci }
        var total: Int { white + draws + black }
    }

    let white: Int
    let draws: Int
    let black: Int
    let moves: [MoveStat]
    let topGames: [Game]?
    let opening: Opening?

    var total: Int { white + draws + black }
}

// MARK: Puzzle stats

struct PuzzlePerformance: Decodable, Hashable {
    let firstWins: Int
    let nb: Int
    let performance: Int
    let puzzleRatingAvg: Int
    let replayWins: Int
    var winRate: Double { nb > 0 ? Double(firstWins + replayWins) / Double(nb) : 0 }
}

struct PuzzleDashboard: Decodable {
    struct Theme: Decodable { let results: PuzzlePerformance; let theme: String }
    let days: Int
    let global: PuzzlePerformance
    let themes: [String: Theme]
}

// MARK: Broadcasts

struct BroadcastTourInfo: Decodable, Hashable, Identifiable {
    struct Info: Decodable, Hashable {
        let format: String?
        let tc: String?
        let location: String?
        let players: String?
    }
    let id: String
    let name: String
    let slug: String
    let info: Info?
    let tier: Int?
    let description: String?
}

struct BroadcastRoundInfo: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let slug: String
    let ongoing: Bool?
    let finished: Bool?
    let startsAt: Double?
}

/// What's needed to fetch a round's page.
struct BroadcastRoundRef: Hashable {
    let tourSlug: String
    let slug: String
    let id: String
}

struct BroadcastEntry: Decodable, Hashable, Identifiable {
    let tour: BroadcastTourInfo
    let round: BroadcastRoundInfo?
    var id: String { tour.id }
}

struct BroadcastTop: Decodable {
    struct Page: Decodable { let currentPageResults: [BroadcastEntry] }
    let active: [BroadcastEntry]
    let upcoming: [BroadcastEntry]?
    let past: Page?
}

struct BroadcastTour: Decodable {
    let tour: BroadcastTourInfo
    let rounds: [BroadcastRoundInfo]
}

struct BroadcastRoundPage: Decodable {
    struct Player: Decodable, Hashable {
        let name: String?
        let title: String?
        let rating: Int?
        let fed: String?
        let clock: Int?
    }
    struct Game: Decodable, Hashable, Identifiable {
        let id: String
        let name: String?
        let fen: String?
        let players: [Player]?
        let lastMove: String?
        let status: String?
    }
    let round: BroadcastRoundInfo
    let tour: BroadcastTourInfo
    let games: [Game]
}

// MARK: Studies

struct StudyInfo: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let createdAt: Double?
    let updatedAt: Double?
}

// MARK: Tournaments

struct Arena: Decodable, Hashable, Identifiable {
    struct Clock: Decodable, Hashable { let limit: Int; let increment: Int }
    struct Perf: Decodable, Hashable { let key: String?; let name: String? }
    struct Variant: Decodable, Hashable { let key: String?; let name: String? }
    let id: String
    let fullName: String
    let minutes: Int?
    let clock: Clock?
    let rated: Bool?
    let nbPlayers: Int?
    let variant: Variant?
    let startsAt: Double?
    let finishesAt: Double?
    let status: Int?
    let perf: Perf?
    let secondsToStart: Int?

    var timeControl: String {
        guard let c = clock else { return "" }
        let minutes = Double(c.limit) / 60
        let m = minutes == minutes.rounded() ? "\(Int(minutes))" : String(format: "%g", minutes)
        return "\(m)+\(c.increment)"
    }
}

struct ArenaList: Decodable {
    let created: [Arena]
    let started: [Arena]
    let finished: [Arena]
}

struct ArenaDetail: Decodable {
    struct Standing: Decodable {
        struct Player: Decodable, Hashable, Identifiable {
            let name: String
            let title: String?
            let rank: Int?
            let rating: Int?
            let score: Int?
            var id: String { name }
        }
        let page: Int?
        let players: [Player]
    }
    let id: String
    let fullName: String
    let nbPlayers: Int?
    let isStarted: Bool?
    let isFinished: Bool?
    let secondsToStart: Int?
    let secondsToFinish: Int?
    let me: Me?
    let standing: Standing?
    struct Me: Decodable { let rank: Int?; let withdraw: Bool? }
}

// MARK: Friends

struct UserStatus: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let title: String?
    let online: Bool?
    let playing: Bool?
    let playingId: String?
}
