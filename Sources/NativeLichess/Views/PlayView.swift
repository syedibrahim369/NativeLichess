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
            } else if let game = app.offlineGame {
                OfflineGameView(model: game)
            } else {
                LobbyView()
            }
        }
        .navigationTitle("Play")
    }
}

// MARK: - Lobby

struct LobbyView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account
    @AppStorage("playOffline") private var offline = false
    @State private var ratedSeek = false

    /// Offline play is the only option until you sign in.
    private var playingOffline: Bool { offline || !account.isLoggedIn }

    private var lobby: LobbyModel { app.lobby }

    var body: some View {
        @Bindable var lobby = lobby
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !account.isLoggedIn {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.questionmark").font(.title2)
                        Text("Sign in with Lichess to play people, bots and friends. You can play Stockfish offline right now.")
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(account.isWorking ? "Signing in…" : "Sign In") { account.login() }
                            .buttonStyle(.borderedProminent)
                            .disabled(account.isWorking)
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
                }
                ChallengesPanel()
                if let e = lobby.error, account.isLoggedIn { ErrorBanner(message: e) }

                HStack(spacing: 12) {
                    Picker("Mode", selection: $lobby.tab) {
                        ForEach(LobbyModel.Tab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Picker("Variant", selection: $lobby.variant) {
                        Text("Standard").tag("standard")
                        Text("Chess960").tag("chess960")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                    .help("Chess960 shuffles the back-rank pieces at the start of every game.")
                }

                switch lobby.tab {
                case .computer: computerCard
                case .pairing where account.isLoggedIn: pairingCard
                case .friends where account.isLoggedIn: FriendChallengeCard()
                case .bots where account.isLoggedIn: BotsCard()
                default: SignInPrompt().frame(minHeight: 240)
                }

                if account.isLoggedIn { ongoingCard }
            }
            .padding(24)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
        .task(id: account.isLoggedIn) { if account.isLoggedIn { await lobby.loadOngoing() } }
    }

    private var computerCard: some View {
        @Bindable var lobby = lobby
        return GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                LabeledContent("Where") {
                    Picker("Where", selection: Binding(get: { playingOffline }, set: { offline = $0 })) {
                        Text("On Lichess").tag(false)
                        Text("Offline on this Mac").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 320)
                    .disabled(!account.isLoggedIn)
                }
                LabeledContent("Strength") {
                    Picker("Strength", selection: $lobby.aiLevel) {
                        ForEach(1...8, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if !playingOffline {
                    LabeledContent("Time control") {
                        Picker("Time control", selection: $lobby.aiClock) {
                            ForEach(LobbyModel.aiClocks, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                LabeledContent("Play as") {
                    ColorPicker3(selection: $lobby.aiColor)
                }
                HStack {
                    if playingOffline {
                        Text(StockfishEngine.isAvailable
                             ? "Untimed, with hints and takebacks. Runs on your Mac, no internet needed."
                             : "Stockfish isn't available in this build.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if playingOffline {
                            let color: PieceColor = switch lobby.aiColor {
                            case "white": .white
                            case "black": .black
                            default: Bool.random() ? .white : .black
                            }
                            let start = lobby.variant == "chess960" ? Position.chess960(Int.random(in: 0..<960)) : .start
                            app.playOffline(from: start, color: color, level: lobby.aiLevel)
                        } else {
                            Task {
                                if let id = await lobby.startAIGame() { app.openGame(id) }
                            }
                        }
                    } label: {
                        Text(lobby.isStarting ? "Starting…" : "Play Stockfish").padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(lobby.isStarting || (playingOffline && !StockfishEngine.isAvailable))
                }
            }
            .padding(8)
        } label: {
            Label("Play the computer", systemImage: "cpu").font(.headline)
        }
    }

    private var pairingCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                Text("Find an opponent in the Lichess lobby. Third-party apps can play rapid and classical games in the lobby; challenge friends or bots for faster games.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 12) {
                    ForEach(LobbyModel.seekPresets) { preset in
                        Button {
                            lobby.seek(minutes: preset.minutes, increment: preset.increment, rated: ratedSeek)
                        } label: {
                            VStack(spacing: 2) {
                                Text(preset.id).font(.title2.weight(.semibold))
                                Text(preset.minutes * 60 + preset.increment * 40 >= 1500 ? "Classical" : "Rapid")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 64)
                        }
                        .buttonStyle(.bordered)
                        .disabled(lobby.isSeeking)
                    }
                }
                HStack {
                    Toggle("Rated", isOn: $ratedSeek)
                    Spacer()
                    if lobby.isSeeking {
                        ProgressView().controlSize(.small)
                        Text("Waiting for an opponent (\(lobby.seekLabel ?? ""))…").foregroundStyle(.secondary)
                        Button("Cancel") { lobby.cancelSeek() }
                    }
                }
            }
            .padding(8)
        } label: {
            Label("Quick pairing", systemImage: "person.2.fill").font(.headline)
        }
    }

    private var ongoingCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 0) {
                if lobby.ongoing.isEmpty {
                    Text("No games in progress.").foregroundStyle(.secondary).padding(8)
                }
                ForEach(lobby.ongoing) { g in
                    HStack {
                        Circle()
                            .fill(g.color == "white" ? Color.white : Color.black)
                            .overlay(Circle().stroke(Color.secondary))
                            .frame(width: 10, height: 10)
                        Text("vs \(g.opponent?.ai.map { "Stockfish level \($0)" } ?? g.opponent?.username ?? "?")")
                            .font(.body.weight(.medium))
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
                    .help("Refresh")
            }
        }
    }
}

/// White / Random / Black segmented picker.
struct ColorPicker3: View {
    @Binding var selection: String

    var body: some View {
        Picker("Play as", selection: $selection) {
            Text("White").tag("white")
            Text("Random").tag("random")
            Text("Black").tag("black")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 260)
    }
}

/// Time control, color and rated settings shared by friend and bot challenges.
struct ChallengeSettingsForm: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var lobby = app.lobby
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Time control") {
                Picker("Time control", selection: $lobby.challengeSettings.timeControl) {
                    ForEach(LobbyModel.ChallengeSettings.options, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 140)
            }
            LabeledContent("Play as") {
                ColorPicker3(selection: $lobby.challengeSettings.color)
            }
            Toggle("Rated", isOn: $lobby.challengeSettings.rated)
        }
    }
}

struct FriendChallengeCard: View {
    @Environment(AppModel.self) private var app
    @State private var suggestions: [LightUser] = []
    @State private var sending = false

    var body: some View {
        @Bindable var lobby = app.lobby
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    TextField("Lichess username", text: $lobby.friendName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(send)
                    if !suggestions.isEmpty && !suggestions.contains(where: { $0.displayName.lowercased() == lobby.friendName.lowercased() }) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(suggestions.prefix(6).enumerated()), id: \.offset) { _, s in
                                Button {
                                    lobby.friendName = s.displayName
                                    suggestions = []
                                } label: {
                                    HStack(spacing: 6) {
                                        Circle().fill(s.online == true ? Color.green : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                                        TitleBadge(title: s.title)
                                        Text(s.displayName)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .controlBackgroundColor)).shadow(radius: 2))
                    }
                }
                ChallengeSettingsForm()
                HStack {
                    Spacer()
                    Button(action: send) {
                        Text(sending ? "Sending…" : "Send Challenge").padding(.horizontal, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(lobby.friendName.trimmingCharacters(in: .whitespaces).isEmpty || sending)
                }
            }
            .padding(8)
        } label: {
            Label("Challenge a friend", systemImage: "person.crop.circle.badge.plus").font(.headline)
        }
        .task(id: lobby.friendName) {
            let term = lobby.friendName.trimmingCharacters(in: .whitespaces)
            guard term.count >= 3 else { suggestions = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
            suggestions = (try? await LichessAPI.shared.autocomplete(term)) ?? []
        }
    }

    private func send() {
        let name = app.lobby.friendName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        sending = true
        Task {
            await app.sendChallenge(to: name)
            sending = false
        }
    }
}

struct BotsCard: View {
    @Environment(AppModel.self) private var app
    @State private var filter = ""

    private var bots: [User] {
        let f = filter.lowercased()
        return app.bots.bots.filter { f.isEmpty || $0.username.lowercased().contains(f) }
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("Bots are computer programs with their own Lichess accounts and playing styles. Each bot decides which time controls it accepts.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ChallengeSettingsForm()
                Divider()
                HStack {
                    TextField("Filter bots", text: $filter).textFieldStyle(.roundedBorder).frame(width: 200)
                    Spacer()
                    if app.bots.isLoading { ProgressView().controlSize(.small) }
                    Button { Task { await app.bots.load() } } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("Refresh")
                }
                if let e = app.bots.error { ErrorBanner(message: e) }
                ForEach(bots) { bot in
                    HStack(spacing: 10) {
                        Image(systemName: "cpu").foregroundStyle(.purple)
                        Button(bot.username) { app.showPlayer(bot.username) }
                            .buttonStyle(.link)
                            .font(.body.weight(.medium))
                        Spacer()
                        ForEach(["bullet", "blitz", "rapid"], id: \.self) { key in
                            if let r = bot.perfs?[key]?.rating, (bot.perfs?[key]?.games ?? 0) > 0 {
                                Label("\(r)", systemImage: PerfInfo.icon(key))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .help(PerfInfo.name(key))
                            }
                        }
                        Button("Challenge") { Task { await app.sendChallenge(to: bot.username) } }
                    }
                    .padding(.vertical, 2)
                }
                if bots.isEmpty && !app.bots.isLoading {
                    Text("No bots online.").foregroundStyle(.secondary)
                }
            }
            .padding(8)
        } label: {
            Label("Play a bot", systemImage: "cpu").font(.headline)
        }
        .task { if app.bots.bots.isEmpty { await app.bots.load() } }
    }
}

/// Incoming and outgoing challenges, shown at the top of the lobby.
struct ChallengesPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let notice = app.challengeNotice {
                HStack {
                    Image(systemName: "info.circle")
                    Text(notice).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { app.challengeNotice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12)))
            }
            ForEach(app.incomingChallenges) { c in
                HStack(spacing: 10) {
                    Image(systemName: "bolt.horizontal.circle.fill").foregroundStyle(.orange).font(.title2)
                    VStack(alignment: .leading) {
                        HStack(spacing: 4) {
                            TitleBadge(title: c.challenger?.title)
                            Text(c.challenger?.displayName ?? "Someone").bold()
                            if let r = c.challenger?.rating { Text("(\(r))").foregroundStyle(.secondary) }
                            Text("challenges you")
                        }
                        Text(c.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Decline") { Task { await app.decline(c) } }
                    Button("Accept") { Task { await app.accept(c) } }
                        .buttonStyle(.borderedProminent)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }
            ForEach(app.outgoingChallenges) { c in
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(c.destUser?.displayName ?? "opponent") to accept").bold()
                    Text(c.summary).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { Task { await app.cancel(c) } }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            }
        }
    }
}

// MARK: - Live game

struct GameView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.premoves) private var premovesEnabled = true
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
    private var isAI: Bool { model.white?.aiLevel != nil || model.black?.aiLevel != nil }

    /// While a move awaits confirmation, show it on the board.
    private var boardPosition: Position {
        if let pm = model.pendingMove, model.viewPly == nil { return model.livePosition.applying(pm) }
        return model.position
    }

    var body: some View {
        BoardLayout {
            VStack(spacing: 8) {
                playerBar(orientation.opposite)
                BoardView(position: boardPosition,
                          orientation: orientation,
                          lastMove: model.pendingMove ?? model.lastMove,
                          movable: model.viewPly == nil && model.isMyTurn && model.pendingMove == nil ? model.myColor : nil,
                          premoveColor: premovesEnabled && model.viewPly == nil && model.pendingMove == nil && model.isPlayer && !model.isOver ? model.myColor : nil,
                          premove: model.premove,
                          onMove: { model.userMove($0) },
                          onPremove: { model.premove = $0 })
                if model.pendingMove != nil {
                    HStack {
                        Button { model.pendingMove = nil } label: {
                            Label("Cancel", systemImage: "xmark").frame(maxWidth: .infinity)
                        }
                        .keyboardShortcut(.escape, modifiers: [])
                        Button { model.confirmPendingMove() } label: {
                            Label("Confirm move", systemImage: "checkmark").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: [])
                    }
                    .controlSize(.large)
                    .frame(maxWidth: 420)
                }
                playerBar(orientation)
            }
        } side: {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let e = model.error {
                    ErrorBanner(message: e).onTapGesture { model.error = nil }
                }
                if let result = model.resultText {
                    Label(result, systemImage: "flag.checkered")
                        .font(.headline)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.15)))
                }
                if model.premove != nil {
                    Label("Premove set. Click the board to cancel.", systemImage: "forward.frame")
                        .font(.callout).foregroundStyle(.secondary)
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
                if model.isPlayer && !model.isOver {
                    MoveInputField(position: model.livePosition,
                                   enabled: model.isMyTurn && model.viewPly == nil && model.pendingMove == nil) {
                        model.userMove($0)
                    }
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
        .onChange(of: model.isOver) { reportState() }
        .onChange(of: model.white) { reportState() }
        .confirmationDialog("Resign this game?", isPresented: $confirmResign) {
            Button("Resign", role: .destructive) { model.action("resign") }
        }
    }

    private func reportState() {
        guard model.white != nil else { return }
        app.gameStateChanged(id: model.gameId, over: model.isOver,
                             againstHuman: !isAI && model.isPlayer && model.speed != "correspondence")
    }

    private var header: some View {
        HStack {
            Button { app.activeGameId = nil } label: { Label("Lobby", systemImage: "chevron.backward") }
            Spacer()
            if let speed = model.speed {
                Text("\(model.rated ? "Rated" : "Casual") • \(speed.capitalized)").foregroundStyle(.secondary)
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
            offerRow("Your opponent offers a draw", yes: "draw/yes", no: "draw/no")
        }
        if !model.isOver, let from = model.takebackOffer, from != model.myColor, model.isPlayer {
            offerRow("Your opponent proposes a takeback", yes: "takeback/yes", no: "takeback/no")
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

    private func offerRow(_ text: String, yes: String, no: String) -> some View {
        HStack {
            Text(text)
            Spacer()
            Button("Accept") { model.action(yes) }
            Button("Decline") { model.action(no) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.15)))
    }

    @ViewBuilder
    private var gameActions: some View {
        if model.isOver {
            HStack {
                Button {
                    app.review(model.line, orientation: model.myColor, title: gameTitle)
                } label: { Label("Review", systemImage: "chart.xyaxis.line").frame(maxWidth: .infinity) }
                .disabled(model.line.count == 0)
                Button {
                    app.analyze(model.line, orientation: model.myColor, title: gameTitle)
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

    private var gameTitle: String {
        "\(model.white?.displayName ?? "White") vs \(model.black?.displayName ?? "Black")"
    }

    @ViewBuilder
    private var chat: some View {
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
                         onTapName: p?.name.map { name in { app.showPlayer(name) } },
                         position: model.position)
    }
}
