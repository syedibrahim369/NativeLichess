import Foundation

enum LichessError: LocalizedError {
    case http(Int, String)
    case notLoggedIn
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .http(429, _): return "Lichess is rate-limiting requests. Please wait a minute and try again."
        case .http(let code, let msg): return "Lichess error \(code): \(msg)"
        case .notLoggedIn: return "You need to sign in to Lichess first."
        case .decoding(let msg): return "Unexpected response from Lichess (\(msg))"
        }
    }

    var statusCode: Int? {
        if case .http(let c, _) = self { return c }
        return nil
    }
}

/// Thin client over the public Lichess HTTP API (https://lichess.org/api).
final class LichessAPI: @unchecked Sendable {
    static let shared = LichessAPI()

    let baseURL = URL(string: "https://lichess.org")!
    var token: String?

    private let session: URLSession
    private let streamSession: URLSession

    private init() {
        let headers = ["User-Agent": "NativeLichess/0.1 (macOS; SwiftUI)"]
        let c = URLSessionConfiguration.default
        c.httpAdditionalHeaders = headers
        c.timeoutIntervalForRequest = 30
        session = URLSession(configuration: c)

        let s = URLSessionConfiguration.default
        s.httpAdditionalHeaders = headers
        s.timeoutIntervalForRequest = 600
        s.timeoutIntervalForResource = 60 * 60 * 24 * 7
        streamSession = URLSession(configuration: s)
    }

    // MARK: Requests

    func makeRequest(_ path: String,
                     method: String = "GET",
                     query: [String: String] = [:],
                     form: [String: String]? = nil,
                     json: Data? = nil,
                     accept: String = "application/json",
                     authorized: Bool = true,
                     base: URL? = nil) -> URLRequest {
        var comps = URLComponents(url: base ?? baseURL, resolvingAgainstBaseURL: false)!
        comps.path = path
        if !query.isEmpty {
            comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var req = URLRequest(url: comps.url!)
        // Lichess serves HTTP/3; trying QUIC first is faster and also survives networks
        // that reset TCP+TLS connections to lichess.org. URLSession falls back to h2 if needed.
        req.assumesHTTP3Capable = true
        req.httpMethod = method
        req.setValue(accept, forHTTPHeaderField: "Accept")
        if authorized, let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let form {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = Self.formEncode(form).data(using: .utf8)
        } else if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = json
        }
        return req
    }

    static func formEncode(_ form: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }

    static func validate(_ response: URLResponse, _ data: Data?) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        var message = HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        if let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let e = obj["error"] as? String {
                message = e
            } else if let e = obj["error"] as? [String: Any] {
                message = e.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            } else if let e = obj["error_description"] as? String {
                message = e
            }
        }
        throw LichessError.http(http.statusCode, message)
    }

    func data(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        // A token without a scope an endpoint checks (e.g. study:read on broadcasts, for
        // sign-ins made before that scope was requested) is refused even for public data.
        // Public reads still work anonymously, so retry those without the token.
        if (response as? HTTPURLResponse)?.statusCode == 403,
           request.httpMethod ?? "GET" == "GET",
           request.value(forHTTPHeaderField: "Authorization") != nil,
           String(decoding: data.prefix(500), as: UTF8.self).localizedCaseInsensitiveContains("missing scope") {
            var anonymous = request
            anonymous.setValue(nil, forHTTPHeaderField: "Authorization")
            let (data2, response2) = try await session.data(for: anonymous)
            if let http = response2 as? HTTPURLResponse, (200..<300).contains(http.statusCode) { return data2 }
        }
        try Self.validate(response, data)
        return data
    }

    func decode<T: Decodable>(_ type: T.Type = T.self, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw LichessError.decoding(String(describing: error).prefix(200).description)
        }
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        try decode(from: try await data(makeRequest(path, query: query)))
    }

    @discardableResult
    func post(_ path: String, form: [String: String] = [:]) async throws -> Data {
        try await data(makeRequest(path, method: "POST", form: form))
    }

    /// Fetches an NDJSON endpoint fully and decodes every line that matches `T`.
    func ndjson<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> [T] {
        let d = try await data(makeRequest(path, query: query, accept: "application/x-ndjson"))
        let decoder = JSONDecoder()
        return d.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(T.self, from: Data($0)) }
    }

    /// Streams the non-empty lines of a long-lived NDJSON response.
    func lines(_ request: URLRequest) -> AsyncThrowingStream<String, Error> {
        let session = streamSession
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body = Data()
                        for try await b in bytes {
                            body.append(b)
                            if body.count > 16_000 { break }
                        }
                        try Self.validate(response, body)
                    }
                    for try await line in bytes.lines {
                        let trimmed = line.trimmingCharacters(in: .whitespaces)
                        if !trimmed.isEmpty { continuation.yield(trimmed) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func stream(_ path: String, method: String = "GET", form: [String: String]? = nil) -> AsyncThrowingStream<String, Error> {
        lines(makeRequest(path, method: method, form: form, accept: "application/x-ndjson"))
    }

    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let u = error as? URLError, u.code == .cancelled { return true }
        return false
    }
}

// MARK: - Endpoints

extension LichessAPI {
    func account() async throws -> User { try await get("/api/account") }

    func user(_ username: String) async throws -> User { try await get("/api/user/\(username)") }

    func autocomplete(_ term: String) async throws -> [LightUser] {
        let r: AutocompleteResult = try await get("/api/player/autocomplete", query: ["term": term, "object": "true"])
        return r.result
    }

    func leaderboards() async throws -> [String: [LeaderUser]] { try await get("/api/player") }

    func games(of username: String, max: Int = 20) async throws -> [GameExport] {
        try await ndjson("/api/games/user/\(username)", query: ["max": "\(max)", "opening": "true", "moves": "true"])
    }

    func dailyPuzzle() async throws -> PuzzleResponse { try await get("/api/puzzle/daily") }

    func nextPuzzle(angle: String?, difficulty: String?) async throws -> PuzzleResponse {
        var q: [String: String] = [:]
        if let angle, angle != "mix" { q["angle"] = angle }
        if let difficulty, difficulty != "normal" { q["difficulty"] = difficulty }
        return try await get("/api/puzzle/next", query: q)
    }

    func submitPuzzle(id: String, win: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["solutions": [["id": id, "win": win, "rated": true]]])
        _ = try await data(makeRequest("/api/puzzle/batch/mix", method: "POST", json: body))
    }

    func cloudEval(fen: String, multiPv: Int = 3) async throws -> CloudEval? {
        do {
            return try await get("/api/cloud-eval", query: ["fen": fen, "multiPv": "\(multiPv)"])
        } catch LichessError.http(404, _) {
            return nil
        }
    }

    func nowPlaying() async throws -> [NowPlaying] {
        let r: NowPlayingResponse = try await get("/api/account/playing")
        return r.nowPlaying
    }

    func challengeAI(level: Int, color: String, clockLimit: Int?, increment: Int?,
                     variant: String = "standard") async throws -> String {
        var form = ["level": "\(level)", "color": color, "variant": variant]
        if let clockLimit, let increment {
            form["clock.limit"] = "\(clockLimit)"
            form["clock.increment"] = "\(increment)"
        }
        let d = try await post("/api/challenge/ai", form: form)
        return try decode(CreatedGame.self, from: d).id
    }

    func boardMove(_ gameId: String, uci: String) async throws {
        try await post("/api/board/game/\(gameId)/move/\(uci)")
    }

    func boardAction(_ gameId: String, _ action: String) async throws {
        try await post("/api/board/game/\(gameId)/\(action)")
    }

    // MARK: Puzzle stats

    func puzzleDashboard(days: Int) async throws -> PuzzleDashboard {
        try await get("/api/puzzle/dashboard/\(days)")
    }

    // MARK: Broadcasts

    func topBroadcasts() async throws -> BroadcastTop { try await get("/api/broadcast/top") }

    func broadcastTour(_ id: String) async throws -> BroadcastTour { try await get("/api/broadcast/\(id)") }

    func broadcastRound(_ round: BroadcastRoundRef) async throws -> BroadcastRoundPage {
        try await get("/api/broadcast/\(round.tourSlug)/\(round.slug)/\(round.id)")
    }

    func broadcastRoundPGN(_ roundId: String) async throws -> String {
        let req = makeRequest("/api/broadcast/round/\(roundId).pgn", accept: "application/x-chess-pgn")
        return String(decoding: try await data(req), as: UTF8.self)
    }

    // MARK: Studies

    func studies(by username: String) async throws -> [StudyInfo] {
        try await ndjson("/api/study/by/\(username)")
    }

    func studyPGN(_ id: String) async throws -> String {
        let req = makeRequest("/api/study/\(id).pgn", query: ["clocks": "false", "comments": "true", "variations": "true"],
                              accept: "application/x-chess-pgn")
        return String(decoding: try await data(req), as: UTF8.self)
    }

    // MARK: Tournaments

    func arenas() async throws -> ArenaList { try await get("/api/tournament") }

    func arena(_ id: String) async throws -> ArenaDetail { try await get("/api/tournament/\(id)") }

    func joinArena(_ id: String) async throws { try await post("/api/tournament/\(id)/join") }

    func withdrawArena(_ id: String) async throws { try await post("/api/tournament/\(id)/withdraw") }

    // MARK: Friends and messages

    func following() async throws -> [User] { try await ndjson("/api/rel/following") }

    func follow(_ username: String) async throws { try await post("/api/rel/follow/\(username)") }

    func unfollow(_ username: String) async throws { try await post("/api/rel/unfollow/\(username)") }

    func onlineStatus(_ ids: [String]) async throws -> [UserStatus] {
        guard !ids.isEmpty else { return [] }
        return try await get("/api/users/status", query: ["ids": ids.prefix(100).joined(separator: ","), "withGameIds": "true"])
    }

    func sendMessage(to username: String, text: String) async throws {
        try await post("/inbox/\(username)", form: ["text": text])
    }

    // MARK: Opening explorer

    static let explorerURL = URL(string: "https://explorer.lichess.ovh")!

    /// Moves played from a position, from the masters database or the Lichess games database
    /// (the latter needs a signed-in token).
    func explorer(_ source: ExplorerSource, fen: String) async throws -> ExplorerResult {
        var query = ["fen": fen, "moves": "12"]
        switch source {
        case .masters:
            query["topGames"] = "8"
        case .lichess:
            query["variant"] = "standard"
            query["speeds"] = "blitz,rapid,classical"
            query["ratings"] = "1800,2000,2200,2500"
            query["topGames"] = "4"
            query["recentGames"] = "0"
        }
        let req = makeRequest("/" + source.rawValue, query: query, base: Self.explorerURL)
        return try decode(from: try await data(req))
    }

    func mastersPGN(_ id: String) async throws -> String {
        let req = makeRequest("/masters/pgn/\(id)", accept: "application/x-chess-pgn", base: Self.explorerURL)
        return String(decoding: try await data(req), as: UTF8.self)
    }

    func gamePGN(_ id: String) async throws -> String {
        let req = makeRequest("/game/export/\(id)", query: ["clocks": "false", "evals": "false"],
                              accept: "application/x-chess-pgn")
        return String(decoding: try await data(req), as: UTF8.self)
    }

    // MARK: Challenges & bots

    func challenges() async throws -> ChallengeList { try await get("/api/challenge") }

    /// Challenges a player (or bot). `days` makes it a correspondence game; neither gives unlimited time.
    func challenge(_ username: String, rated: Bool, color: String,
                   clockLimit: Int?, increment: Int?, days: Int?,
                   variant: String = "standard") async throws -> Challenge {
        var form = ["rated": rated ? "true" : "false", "color": color, "variant": variant]
        if let clockLimit, let increment {
            form["clock.limit"] = "\(clockLimit)"
            form["clock.increment"] = "\(increment)"
        } else if let days {
            form["days"] = "\(days)"
        }
        let d = try await post("/api/challenge/\(username)", form: form)
        if let env = try? JSONDecoder().decode(ChallengeEnvelope.self, from: d), let c = env.challenge { return c }
        return try decode(Challenge.self, from: d)
    }

    func acceptChallenge(_ id: String) async throws { try await post("/api/challenge/\(id)/accept") }
    func declineChallenge(_ id: String, reason: String = "generic") async throws {
        try await post("/api/challenge/\(id)/decline", form: ["reason": reason])
    }
    func cancelChallenge(_ id: String) async throws { try await post("/api/challenge/\(id)/cancel") }

    func onlineBots(count: Int = 50) async throws -> [User] {
        try await ndjson("/api/bot/online", query: ["nb": "\(count)"])
    }

    func ratingHistory(_ username: String) async throws -> [RatingHistory] {
        try await get("/api/user/\(username)/rating-history")
    }

    func puzzleBatch(count: Int, difficulty: String) async throws -> [PuzzleResponse] {
        let b: PuzzleBatch = try await get("/api/puzzle/batch/mix", query: ["nb": "\(count)", "difficulty": difficulty])
        return b.puzzles
    }

    func boardChat(_ gameId: String, text: String) async throws {
        try await post("/api/board/game/\(gameId)/chat", form: ["room": "player", "text": text])
    }
}
