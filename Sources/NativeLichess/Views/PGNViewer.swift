import ChessCore
import SwiftUI

/// Shows one game from a PGN (a study chapter or a broadcast game): board, moves, comments
/// for the current move, and buttons to open it in the analysis board.
struct PGNViewer: View {
    @Environment(AppModel.self) private var app
    let game: PGNGame
    @Binding var ply: Int
    var orientation: PieceColor = .white
    /// Stay on the last move as new moves arrive (live broadcasts).
    var followLive = false

    private var position: Position { game.line.positions[min(ply, game.line.count)] }
    private var lastMove: Move? { ply > 0 && ply <= game.line.count ? game.line.moves[ply - 1] : nil }

    var body: some View {
        BoardLayout {
            VStack(spacing: 8) {
                header(for: orientation.opposite)
                BoardView(position: position, orientation: orientation, lastMove: lastMove)
                header(for: orientation)
            }
        } side: {
            VStack(alignment: .leading, spacing: 10) {
                if let t = game.title { Text(t).font(.headline).lineLimit(2) }
                if let opening = game.tag("Opening") {
                    Text([game.tag("ECO"), opening].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let result = game.tag("Result"), result != "*" {
                    Label(result, systemImage: "flag.checkered").font(.callout.weight(.semibold))
                }
                if let comment = game.comments[ply] {
                    ScrollView {
                        Text(comment)
                            .font(.callout)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 140)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.1)))
                }
                MoveListView(line: game.line, currentPly: ply) { ply = $0 }
                    .frame(maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                NavigationControls(ply: ply, count: game.line.count) { ply = min(max(0, $0), game.line.count) }
                Button {
                    app.analyze(game.line, orientation: orientation, title: game.title, atEnd: false)
                    app.analysis.go(to: ply)
                } label: { Label("Analyze This Position", systemImage: "magnifyingglass").frame(maxWidth: .infinity) }
                .controlSize(.large)
            }
        }
        .onChange(of: game.line.count) { old, new in
            if followLive && (ply == old || ply > new) { ply = new }
            if ply > new { ply = new }
        }
    }

    private func header(for color: PieceColor) -> some View {
        let prefix = color == .white ? "White" : "Black"
        let name = game.tag(prefix) ?? prefix
        let title = game.tag(prefix + "Title")
        let elo = game.tag(prefix + "Elo").flatMap(Int.init)
        return PlayerBar(name: name, title: title, rating: elo, color: color, position: position)
    }
}

/// Shown when a feature needs a Lichess permission the current sign-in didn't grant.
struct PermissionNotice: View {
    @Environment(AccountStore.self) private var account
    let feature: String
    let error: String

    static func isPermissionError(_ message: String) -> Bool {
        let m = message.lowercased()
        return m.contains("403") || m.contains("401") || m.contains("scope") || m.contains("forbidden")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if Self.isPermissionError(error) {
                Label("Lichess needs your permission for \(feature).", systemImage: "lock.shield")
                    .font(.headline)
                Text("Your current sign-in was made before this feature existed. Sign in again and approve the new permissions.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Sign In Again") {
                    Task {
                        await account.logout()
                        account.login()
                    }
                }
                .buttonStyle(.borderedProminent)
            } else {
                ErrorBanner(message: error)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
    }
}
