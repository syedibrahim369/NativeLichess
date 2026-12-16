import AppKit
import ChessCore
import SwiftUI

struct TVView: View {
    @Environment(AppModel.self) private var app

    private var model: TVModel { app.tv }

    var body: some View {
        @Bindable var model = model
        BoardLayout {
            VStack(spacing: 8) {
                playerBar(for: model.orientation.opposite)
                BoardView(position: model.position, orientation: model.orientation, lastMove: model.lastMove)
                playerBar(for: model.orientation)
            }
        } side: {
            VStack(alignment: .leading, spacing: 12) {
                Text("Lichess TV").font(.title2.bold())
                Text("The best game being played right now on the selected channel, streamed live.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                List(TVModel.channels, id: \.0, selection: Binding<String?>(
                    get: { model.channel },
                    set: { if let v = $0 { model.channel = v } }
                )) { channel in
                    Text(channel.1).tag(channel.0)
                }
                .listStyle(.bordered)
                .frame(height: 260)
                if let status = model.status {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(status).foregroundStyle(.secondary).font(.callout)
                    }
                }
                if let id = model.gameId {
                    Button {
                        if let url = URL(string: "https://lichess.org/\(id)") { NSWorkspace.shared.open(url) }
                    } label: {
                        Label("Open game on lichess.org", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .navigationTitle("Lichess TV")
        .toolbar {
            ToolbarItem {
                Button { model.orientation = model.orientation.opposite } label: {
                    Label("Flip Board", systemImage: "arrow.up.arrow.down")
                }
            }
        }
        .task(id: model.channel) {
            await model.run()
        }
    }

    @ViewBuilder
    private func playerBar(for color: PieceColor) -> some View {
        let p = color == .white ? model.white : model.black
        PlayerBar(name: p?.displayName ?? "…",
                  title: p?.user?.title,
                  rating: p?.rating,
                  color: color,
                  secondsLeft: { date in
                      guard let secs = color == .white ? model.whiteSeconds : model.blackSeconds else { return nil }
                      let running = model.position.turn == color && model.lastMove != nil
                      return max(0, Double(secs) - (running ? date.timeIntervalSince(model.clockStamp) : 0))
                  },
                  clockActive: model.position.turn == color && model.lastMove != nil,
                  onTapName: p?.user?.name.map { name in { app.showPlayer(name) } },
                  position: model.position)
    }
}
