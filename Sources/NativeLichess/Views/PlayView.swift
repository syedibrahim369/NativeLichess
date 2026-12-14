import AppKit
import ChessCore
import SwiftUI

struct PlayView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    var body: some View {
        Group {
            if let id = app.activeGameId {
                GameView(gameId: id, myId: account.account?.id)
                    .id(id)
            } else if !account.isLoggedIn {
                SignInPrompt()
            } else {
                LobbyView()
            }
        }
        .navigationTitle("Play")
    }
}

struct LobbyView: View {
    @Environment(AppModel.self) private var app
    @State private var ratedSeek = false

    private var lobby: LobbyModel { app.lobby }

    var body: some View {
        @Bindable var lobby = lobby
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let e = lobby.error { ErrorBanner(message: e) }

                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        LabeledContent("Strength") {
                            Picker("Strength", selection: $lobby.aiLevel) {
                                ForEach(1...8, id: \.self) { Text("\($0)").tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        LabeledContent("Time control") {
                            Picker("Time control", selection: $lobby.aiClock) {
                                ForEach(LobbyModel.aiClocks, id: \.self) { Text($0).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        LabeledContent("Play as") {
                            Picker("Play as", selection: $lobby.aiColor) {
                                Text("White").tag("white")
                                Text("Random").tag("random")
                                Text("Black").tag("black")
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 260)
                        }
                        HStack {
                            Spacer()
                            Button {
                                Task {
                                    if let id = await lobby.startAIGame() { app.openGame(id) }
                                }
                            } label: {
                                Text(lobby.isStarting ? "Starting…" : "Play Stockfish")
                                    .padding(.horizontal, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(lobby.isStarting)
                        }
                    }
                    .padding(8)
                } label: {
                    Label("Play the computer", systemImage: "cpu").font(.headline)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Find an opponent in the Lichess lobby. Third-party clients can play rapid and classical games.")
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                            ForEach(LobbyModel.seekPresets) { preset in
                                seekButton(preset.minutes, preset.increment)
                            }
                        }
                        HStack {
                            Toggle("Rated", isOn: $ratedSeek)
                            Spacer()
                            if lobby.isSeeking {
                                ProgressView().controlSize(.small)
                                Text("Waiting for an opponent (\(lobby.seekLabel ?? ""))…")
                                    .foregroundStyle(.secondary)
                                Button("Cancel") { lobby.cancelSeek() }
                            }
                        }
                    }
                    .padding(8)
                } label: {
                    Label("Quick pairing", systemImage: "person.2.fill").font(.headline)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 0) {
                        if lobby.ongoing.isEmpty {
                            Text("No games in progress.")
                                .foregroundStyle(.secondary)
                                .padding(8)
                        }
                        ForEach(lobby.ongoing) { g in
                            HStack {
                                Circle()
                                    .fill(g.color == "white" ? Color.white : Color.black)
                                    .overlay(Circle().stroke(Color.secondary))
                                    .frame(width: 10, height: 10)
                                Text("vs \(opponentName(g))").font(.body.weight(.medium))
                                if let r = g.opponent?.rating { Text("\(r)").foregroundStyle(.secondary) }
                                if let s = g.speed { Text(s.capitalized).foregroundStyle(.secondary) }
                                Spacer()
                                if g.isMyTurn == true {
                                    Text("Your turn")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(Capsule().fill(Color.green.opacity(0.25)))
                                }
                                Button("Resume") { app.openGame(g.gameId) }
                            }
                            .padding(8)
                            Divider()
                        }
                    }
                } label: {
                    HStack {
                        Label("Your ongoing games", systemImage: "clock.arrow.circlepath").font(.headline)
                        Spacer()
                        Button { Task { await lobby.loadOngoing() } } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .task { await lobby.loadOngoing() }
    }

    private func opponentName(_ g: NowPlaying) -> String {
        if let ai = g.opponent?.ai { return "Stockfish level \(ai)" }
        return g.opponent?.username ?? "?"
    }

    private func seekButton(_ minutes: Int, _ inc: Int) -> some View {
        Button {
            lobby.seek(minutes: minutes, increment: inc, rated: ratedSeek) { id in app.openGame(id) }
        } label: {
            VStack(spacing: 2) {
                Text("\(minutes)+\(inc)").font(.title2.weight(.semibold))
                Text(minutes * 60 + inc * 40 >= 1500 ? "Classical" : "Rapid")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(.bordered)
        .disabled(lobby.isSeeking)
    }
}

struct GameView: View {
    @Environment(AppModel.self) private var app
    @State private var model: GameModel
    @State private var chatText = ""
    @State private var orientationFlipped = false
    @State private var confirmResign = false
    let myId: String?

    init(gameId: String, myId: String?) {
        _model = State(initialValue: GameModel(gameId: gameId))
        self.myId = myId
    }

    private var orientation: PieceColor { orientationFlipped ? model.myColor.opposite : model.myColor }

    var body: some View {
        BoardLayout {
            VStack(spacing: 8) {
                playerBar(orientation.opposite)
                BoardView(position: model.position,
                          orientation: orientation,
                          lastMove: model.lastMove,
                          movable: model.viewPly == nil && model.isMyTurn ? model.myColor : nil,
                          onMove: { model.play($0) })
                playerBar(orientation)
            }
        } side: {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let e = model.error {
                    ErrorBanner(message: e)
                        .onTapGesture { model.error = nil }
                }
                if let result = model.resultText {
                    Label(result, systemImage: "flag.checkered")
                        .font(.headline)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.15)))
                }
                offers
                MoveListView(line: model.line, currentPly: model.displayedPly) { ply in
                    model.viewPly = ply == model.line.count ? nil : ply
                }
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                NavigationControls(ply: model.displayedPly, count: model.line.count) { ply in
                    model.viewPly = ply >= model.line.count ? nil : ply
                }
                gameActions
                chat
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { orientationFlipped.toggle() } label: { Label("Flip Board", systemImage: "arrow.up.arrow.down") }
                Button {
                    if let url = URL(string: "https://lichess.org/\(model.gameId)") { NSWorkspace.shared.open(url) }
                } label: { Label("Open on lichess.org", systemImage: "safari") }
            }
        }
        .task { await model.run(myId: myId) }
        .confirmationDialog("Resign this game?", isPresented: $confirmResign) {
            Button("Resign", role: .destructive) { model.action("resign") }
        }
    }

    private var header: some View {
        HStack {
            Button {
                app.activeGameId = nil
            } label: {
                Label("Lobby", systemImage: "chevron.backward")
            }
            Spacer()
            if let speed = model.speed {
                Text("\(model.rated ? "Rated" : "Casual") • \(speed.capitalized)")
                    .foregroundStyle(.secondary)
            }
            if !model.isOver {
                Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 8, height: 8)
                    .help(model.connected ? "Connected" : "Reconnecting…")
            }
        }
    }

    @ViewBuilder
    private var offers: some View {
        if !model.isOver, let from = model.drawOffer, from != model.myColor, model.isPlayer {
            HStack {
                Text("Your opponent offers a draw")
                Spacer()
                Button("Accept") { model.action("draw/yes") }
                Button("Decline") { model.action("draw/no") }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.15)))
        }
        if !model.isOver, let from = model.takebackOffer, from != model.myColor, model.isPlayer {
            HStack {
                Text("Your opponent proposes a takeback")
                Spacer()
                Button("Accept") { model.action("takeback/yes") }
                Button("Decline") { model.action("takeback/no") }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.15)))
        }
        if model.opponentGone && !model.isOver {
            HStack {
                Text("Your opponent left the game.")
                Spacer()
                Button("Claim victory") { model.action("claim-victory") }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.15)))
        }
    }

    @ViewBuilder
    private var gameActions: some View {
        if model.isOver {
            HStack {
                Button {
                    app.analyze(model.line, orientation: model.myColor,
                                title: "\(model.white?.displayName ?? "White") vs \(model.black?.displayName ?? "Black")")
                } label: { Label("Analyze", systemImage: "magnifyingglass").frame(maxWidth: .infinity) }
                Button { app.activeGameId = nil } label: { Label("New game", systemImage: "plus").frame(maxWidth: .infinity) }
            }
            .controlSize(.large)
        } else if model.isPlayer {
            HStack {
                if model.line.count < 2 {
                    Button { model.action("abort") } label: { Label("Abort", systemImage: "xmark").frame(maxWidth: .infinity) }
                } else {
                    Button { model.action("takeback/yes") } label: { Label("Takeback", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity) }
                        .disabled(model.takebackOffer == model.myColor)
                    Button { model.action("draw/yes") } label: { Label("Draw", systemImage: "equal").frame(maxWidth: .infinity) }
                        .disabled(model.drawOffer == model.myColor)
                    Button { confirmResign = true } label: { Label("Resign", systemImage: "flag").frame(maxWidth: .infinity) }
                }
            }
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private var chat: some View {
        let isAI = model.white?.aiLevel != nil || model.black?.aiLevel != nil
        if !isAI && model.isPlayer {
            VStack(alignment: .leading, spacing: 4) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(model.chat) { c in
                            (Text(c.user).bold() + Text(" \(c.text)")).font(.callout)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 70)
                TextField("Chat with your opponent", text: $chatText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        model.sendChat(chatText)
                        chatText = ""
                    }
            }
        }
    }

    private func playerBar(_ color: PieceColor) -> some View {
        let p = color == .white ? model.white : model.black
        return PlayerBar(name: p?.displayName ?? "…",
                         title: p?.title,
                         rating: p?.rating,
                         color: color,
                         secondsLeft: model.hasClock ? { date in model.timeLeft(for: color, at: date) } : nil,
                         clockActive: model.clockRunning && model.livePosition.turn == color,
                         onTapName: p?.name.map { name in { app.showPlayer(name) } })
    }
}
