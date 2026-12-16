import ChessCore
import SwiftUI

/// A game against the bundled Stockfish, played on this Mac without Lichess.
struct OfflineGameView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account
    @AppStorage(Prefs.premoves) private var premovesEnabled = true
    let model: OfflineGameModel
    @State private var flipped = false
    @State private var confirmResign = false

    private var orientation: PieceColor { flipped ? model.playerColor.opposite : model.playerColor }
    private var engineName: String { "Stockfish level \(model.level)" }

    var body: some View {
        BoardLayout {
            VStack(spacing: 8) {
                bar(orientation.opposite)
                BoardView(position: model.position,
                          orientation: orientation,
                          lastMove: model.lastMove,
                          movable: model.viewPly == nil && model.isMyTurn ? model.playerColor : nil,
                          premoveColor: premovesEnabled && model.viewPly == nil && !model.isOver ? model.playerColor : nil,
                          premove: model.premove,
                          arrows: model.viewPly == nil ? [model.hint].compactMap { $0 } : [],
                          onMove: { model.userMove($0) },
                          onPremove: { model.premove = $0 })
                bar(orientation)
            }
        } side: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button { app.closeOfflineGame() } label: { Label("Lobby", systemImage: "chevron.backward") }
                    Spacer()
                    Label("Offline • Level \(model.level)", systemImage: "desktopcomputer")
                        .foregroundStyle(.secondary)
                }
                if let e = model.error { ErrorBanner(message: e) }
                if let result = model.resultText {
                    Label(result, systemImage: "flag.checkered")
                        .font(.headline)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.15)))
                } else if model.thinking {
                    Label("Stockfish is thinking…", systemImage: "cpu").foregroundStyle(.secondary)
                } else if model.hint != nil {
                    Label("Hint: the arrow shows Stockfish's choice.", systemImage: "lightbulb")
                        .foregroundStyle(.secondary)
                } else if model.premove != nil {
                    Label("Premove set. Click the board to cancel.", systemImage: "forward.frame")
                        .foregroundStyle(.secondary)
                }
                MoveListView(line: model.line, currentPly: model.displayedPly) { ply in
                    model.viewPly = ply == model.line.count ? nil : ply
                }
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                NavigationControls(ply: model.displayedPly, count: model.line.count) { ply in
                    model.viewPly = ply >= model.line.count ? nil : ply
                }
                if !model.isOver {
                    MoveInputField(position: model.livePosition, enabled: model.isMyTurn && model.viewPly == nil) {
                        model.userMove($0)
                    }
                }
                if model.hintsUsed > 0 || model.takebacks > 0 {
                    Text("Hints used: \(model.hintsUsed) • Takebacks: \(model.takebacks)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                actions
            }
        }
        .navigationTitle("Play")
        .toolbar {
            ToolbarItem {
                Button { flipped.toggle() } label: { Label("Flip Board", systemImage: "arrow.up.arrow.down") }
            }
        }
        .confirmationDialog("Resign this game?", isPresented: $confirmResign) {
            Button("Resign", role: .destructive) { model.resign() }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if model.isOver {
            HStack {
                Button {
                    app.review(model.line, orientation: model.playerColor, title: model.playerColor == .white ? "You vs \(engineName)" : "\(engineName) vs You")
                } label: { Label("Review", systemImage: "chart.xyaxis.line").frame(maxWidth: .infinity) }
                .disabled(model.line.count == 0)
                Button {
                    app.playOffline(from: model.line.initial, color: model.playerColor, level: model.level)
                } label: { Label("Rematch", systemImage: "arrow.clockwise").frame(maxWidth: .infinity) }
                Button { app.closeOfflineGame() } label: { Label("New game", systemImage: "plus").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
        } else {
            HStack {
                Button { model.showHint() } label: { Label("Hint", systemImage: "lightbulb").frame(maxWidth: .infinity) }
                    .disabled(!model.isMyTurn)
                Button { model.takeback() } label: { Label("Takeback", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity) }
                    .disabled(model.line.count == 0)
                Button { confirmResign = true } label: { Label("Resign", systemImage: "flag").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
        }
    }

    private func bar(_ color: PieceColor) -> some View {
        let isPlayer = color == model.playerColor
        return PlayerBar(name: isPlayer ? (account.account?.username ?? "You") : engineName,
                         color: color,
                         clockActive: !model.isOver && model.livePosition.turn == color,
                         position: model.position)
    }
}
