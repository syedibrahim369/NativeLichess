import ChessCore
import Foundation
import Observation

@MainActor
@Observable
final class TVModel {
    static let channels: [(String, String)] = [
        ("best", "Top Rated"), ("bullet", "Bullet"), ("blitz", "Blitz"), ("rapid", "Rapid"),
        ("classical", "Classical"), ("ultraBullet", "UltraBullet"), ("chess960", "Chess960"),
        ("bot", "Bot"), ("computer", "Computer"),
    ]

    var channel = "best"
    var gameId: String?
    var position = Position.start
    var lastMove: Move?
    var orientation: PieceColor = .white
    var white: TVEvent.Player?
    var black: TVEvent.Player?
    var whiteSeconds: Int?
    var blackSeconds: Int?
    var clockStamp = Date()
    var status: String?

    /// Streams the selected channel until cancelled, reconnecting if the feed drops.
    func run() async {
        let channel = self.channel
        while !Task.isCancelled {
            status = "Connecting…"
            do {
                for try await line in LichessAPI.shared.stream("/api/tv/\(channel)/feed") {
                    guard let event = try? JSONDecoder().decode(TVEvent.self, from: Data(line.utf8)) else { continue }
                    status = nil
                    handle(event)
                }
            } catch {
                if LichessAPI.isCancellation(error) { return }
                status = error.localizedDescription
                if (error as? LichessError)?.statusCode == 429 {
                    try? await Task.sleep(for: .seconds(60))
                }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func handle(_ event: TVEvent) {
        let d = event.d
        if event.t == "featured" {
            gameId = d.id
            orientation = PieceColor(name: d.orientation ?? "white") ?? .white
            white = d.players?.first { $0.color == "white" }
            black = d.players?.first { $0.color == "black" }
            whiteSeconds = white?.seconds
            blackSeconds = black?.seconds
            lastMove = nil
        } else {
            lastMove = d.lm.flatMap { Move(uciUnchecked: $0) }
            if let wc = d.wc { whiteSeconds = wc }
            if let bc = d.bc { blackSeconds = bc }
        }
        if let fen = d.fen, let pos = try? Position(fen: fen) {
            position = pos
        }
        clockStamp = Date()
    }
}
