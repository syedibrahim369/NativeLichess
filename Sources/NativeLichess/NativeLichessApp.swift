import AppKit
import SwiftUI

@main
struct NativeLichessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel()
    @State private var account = AccountStore()

    var body: some Scene {
        Window("NativeLichess", id: "main") {
            ContentView()
                .environment(app)
                .environment(account)
                .frame(minWidth: 960, minHeight: 640)
                .onAppear { appDelegate.app = app }
        }
        .defaultSize(width: 1240, height: 840)
        .commands {
            SidebarCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await UpdateChecker.check(userInitiated: true) } }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Analysis Board") {
                    app.analysis.reset()
                    app.selection = .analysis
                }
                .keyboardShortcut("n")
                Button("Open PGN…") { PGNFiles.choose(for: app) }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save PGN…") { PGNFiles.save(app.analysis) }
                    .keyboardShortcut("s")
                    .disabled(app.analysis.line.count == 0)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy PGN") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(PGNFiles.pgn(for: app.analysis), forType: .string)
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                Button("Paste FEN or PGN") {
                    if let text = NSPasteboard.general.string(forType: .string), app.analysis.importText(text) {
                        app.selection = .analysis
                    } else {
                        NSSound.beep()
                    }
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            AnalysisCommands(app: app)
            CommandMenu("Go") {
                ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { i, item in
                    if i < 9 {
                        Button(item.title) { app.selection = item }
                            .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    } else {
                        Button(item.title) { app.selection = item }
                    }
                }
            }
            CommandMenu("Puzzles") {
                Button("Next Puzzle") {
                    app.selection = .puzzles
                    Task { await app.puzzles.load() }
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Daily Puzzle") {
                    app.selection = .puzzles
                    Task { await app.puzzles.load(daily: true) }
                }
            }
        }

        Settings {
            SettingsView()
                .environment(account)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once the window appears; files opened before then wait in `pending`.
    @MainActor var app: AppModel? {
        didSet { openPending() }
    }
    @MainActor private var pending: [URL] = []

    /// PGN files opened from Finder or dropped on the Dock icon.
    @MainActor func application(_ application: NSApplication, open urls: [URL]) {
        pending += urls.filter(\.isFileURL)
        openPending()
    }

    @MainActor private func openPending() {
        guard let app, let url = pending.last else { return }
        pending.removeAll()
        PGNFiles.open(url, in: app)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Makes `swift run` behave like a regular app (Dock icon, focus).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Task { @MainActor in UpdateChecker.checkInBackground() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            List(selection: $app.selection) {
                ForEach(SidebarItem.sections, id: \.0) { section in
                    Section(section.0) {
                        ForEach(section.1) { item in
                            Label(item.title, systemImage: item.icon)
                                .badge(badge(for: item))
                                .tag(item)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { AccountBadge().padding(10) }
        } detail: {
            switch app.selection ?? .puzzles {
            case .play: PlayView()
            case .tournaments: TournamentsView()
            case .puzzles: PuzzleView()
            case .race: PuzzleRaceView()
            case .training: TrainingView()
            case .tv: TVView()
            case .broadcasts: BroadcastsView()
            case .analysis: AnalysisView()
            case .editor: BoardEditorView()
            case .studies: StudiesView()
            case .players: PlayersView()
            case .friends: FriendsView()
            }
        }
        // One event stream per signed-in account: game starts and challenges.
        .task(id: account.account?.id) {
            app.clearAccountState()
            guard let id = account.account?.id else { return }
            await app.runEvents(myId: id)
        }
    }

    private func badge(for item: SidebarItem) -> Text? {
        guard item == .play else { return nil }
        if !app.incomingChallenges.isEmpty { return Text("\(app.incomingChallenges.count)") }
        return app.activeGameId != nil ? Text("Live") : nil
    }
}

struct AccountBadge: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    var body: some View {
        if let me = account.account {
            Menu {
                Button("My Profile") { app.showPlayer(me.username) }
                Button("Open on lichess.org") {
                    if let url = URL(string: "https://lichess.org/@/\(me.username)") { NSWorkspace.shared.open(url) }
                }
                Divider()
                Button("Sign Out") { Task { await account.logout() } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.fill").font(.title2)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            TitleBadge(title: me.title)
                            Text(me.username).font(.headline).lineLimit(1)
                        }
                        if let r = me.perfs?["blitz"]?.rating ?? me.perfs?["rapid"]?.rating {
                            Text("\(r)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
        } else {
            Button {
                account.login()
            } label: {
                Label(account.isWorking ? "Signing in…" : "Sign in with Lichess", systemImage: "person.crop.circle.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .disabled(account.isWorking)
        }
    }
}

struct SettingsView: View {
    @Environment(AccountStore.self) private var account
    @AppStorage(Prefs.boardTheme) private var themeName = BoardTheme.brown.rawValue
    @AppStorage(Prefs.pieceSet) private var pieceSetName = PieceSet.cburnett.rawValue
    @AppStorage(Prefs.coordinates) private var showCoordinates = true
    @AppStorage(Prefs.sound) private var soundEnabled = true
    @AppStorage(Prefs.showLegalMoves) private var showLegalMoves = true
    @AppStorage(Prefs.animateMoves) private var animateMoves = true
    @AppStorage(Prefs.autoQueen) private var autoQueen = false
    @AppStorage(Prefs.confirmMoves) private var confirmMoves = false
    @AppStorage(Prefs.premoves) private var premoves = true
    @AppStorage(Prefs.notifications) private var notifications = true
    @AppStorage(Prefs.materialDiff) private var materialDiff = true
    @AppStorage(Prefs.engineLines) private var engineLines = 3
    @AppStorage(Prefs.engineDepth) private var engineDepth = 24
    @AppStorage(Prefs.engineThreads) private var engineThreads = 0
    @State private var tokenText = ""

    var body: some View {
        TabView {
            Form {
                Picker("Board theme", selection: $themeName) {
                    ForEach(BoardTheme.allCases) { theme in
                        HStack {
                            HStack(spacing: 0) {
                                Rectangle().fill(theme.light)
                                Rectangle().fill(theme.dark)
                            }
                            .frame(width: 28, height: 14)
                            Text(theme.name)
                        }
                        .tag(theme.rawValue)
                    }
                }
                Picker("Pieces", selection: $pieceSetName) {
                    ForEach(PieceSet.allCases) { Text($0.name).tag($0.rawValue) }
                }
                Toggle("Show board coordinates", isOn: $showCoordinates)
                Toggle("Show captured pieces and material", isOn: $materialDiff)
                Toggle("Play move sounds", isOn: $soundEnabled)
                BoardView(position: .start)
                    .frame(width: 200, height: 200)
                    .frame(maxWidth: .infinity)
            }
            .formStyle(.grouped)
            .tabItem { Label("Board", systemImage: "checkerboard.rectangle") }

            Form {
                Section {
                    Toggle("Show legal moves", isOn: $showLegalMoves)
                    Toggle("Animate piece movement", isOn: $animateMoves)
                    Toggle("Always promote to queen", isOn: $autoQueen)
                } header: {
                    Text("Moving pieces")
                } footer: {
                    Text("Right-click and drag on the board to draw arrows, or right-click a square to circle it. Hold Shift for red, Option for blue, or both for yellow.")
                        .foregroundStyle(.secondary)
                }
                Section("Live games") {
                    Toggle("Allow premoves", isOn: $premoves)
                    Toggle("Confirm moves before sending", isOn: $confirmMoves)
                    Toggle("Notify me about challenges", isOn: $notifications)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Gameplay", systemImage: "gamecontroller") }

            Form {
                Section {
                    Picker("Lines to show", selection: $engineLines) {
                        ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Search depth", selection: $engineDepth) {
                        Text("18 (fast)").tag(18)
                        Text("24").tag(24)
                        Text("30").tag(30)
                        Text("No limit").tag(0)
                    }
                    Picker("CPU threads", selection: $engineThreads) {
                        Text("Automatic (\(StockfishEngine.defaultThreads))").tag(0)
                        ForEach(1...StockfishEngine.maxThreads, id: \.self) { Text("\($0)").tag($0) }
                    }
                } header: {
                    Text("Analysis board")
                } footer: {
                    Text("Stockfish runs on your Mac. More lines, depth and threads give better analysis but use more battery. With no limit, Stockfish keeps searching until you move on.")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Engine", value: StockfishEngine.isAvailable ? "Stockfish 19 (bundled)" : "Not found")
            }
            .formStyle(.grouped)
            .tabItem { Label("Engine", systemImage: "cpu") }

            Form {
                if let me = account.account {
                    LabeledContent("Signed in as", value: me.username)
                    Button("Sign Out") { Task { await account.logout() } }
                } else {
                    Button(account.isWorking ? "Signing in…" : "Sign in with Lichess…") { account.login() }
                        .disabled(account.isWorking)
                    Section {
                        SecureField("Personal API token", text: $tokenText)
                        Button("Use Token") {
                            Task {
                                await account.useToken(tokenText)
                                tokenText = ""
                            }
                        }
                        .disabled(tokenText.isEmpty)
                    } header: {
                        Text("Or use a personal API token")
                    } footer: {
                        Text("Create one at lichess.org/account/oauth/token with the board:play, challenge, puzzle, follow, msg:write, tournament:write and study:read scopes. It is stored in your Keychain.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let e = account.error {
                    Text(e).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Account", systemImage: "person.crop.circle") }

            AboutPane()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 500)
    }
}

struct AboutPane: View {
    @AppStorage(UpdateChecker.autoKey) private var autoUpdate = true
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                Link("Source code on GitHub", destination: URL(string: "https://github.com/syedibrahim369/NativeLichess")!)
                Toggle("Check for updates automatically", isOn: $autoUpdate)
                Button("Check for Updates…") { Task { await UpdateChecker.check(userInitiated: true) } }
            } footer: {
                Text("NativeLichess is free software under the GNU General Public License v3. It is not affiliated with lichess.org.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Engine", value: StockfishEngine.isAvailable ? "Stockfish (bundled)" : "Not found")
                Link("Stockfish source code", destination: URL(string: "https://github.com/official-stockfish/Stockfish")!)
            } header: {
                Text("Chess engine")
            } footer: {
                Text("Analysis, game review and offline games use Stockfish, which is free software licensed under the GNU GPL v3. It runs on your Mac and is turned off while you have a live game in progress.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct AnalysisCommands: Commands {
    let app: AppModel
    @AppStorage(Prefs.cloudEval) private var engineOn = true
    @AppStorage("analysisPanel") private var panelName = AnalysisPanel.engine.rawValue

    var body: some Commands {
        CommandMenu("Analysis") {
            let locked = app.liveGameInProgress
            Toggle("Engine", isOn: $engineOn)
                .keyboardShortcut("e")
                .disabled(locked)
            Button("Play Best Move") { app.analysis.playBestMove() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(locked || !engineOn || app.selection != .analysis)
            Divider()
            Button("Show Engine Lines") {
                panelName = AnalysisPanel.engine.rawValue
                app.selection = .analysis
            }
            .keyboardShortcut("1", modifiers: [.command, .option])
            Button("Show Opening Explorer") {
                panelName = AnalysisPanel.explorer.rawValue
                app.selection = .analysis
            }
            .keyboardShortcut("2", modifiers: [.command, .option])
            Divider()
            Button(app.analysis.review != nil ? "Close Review" : "Review Game") {
                if app.analysis.review != nil { app.analysis.cancelReview() } else { app.analysis.startReview() }
                app.selection = .analysis
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(app.analysis.review == nil && (app.analysis.line.count == 0 || locked || !StockfishEngine.isAvailable))
            Button("Flip Board") { app.analysis.orientation = app.analysis.orientation.opposite }
            Divider()
            Button("Play from Here vs Stockfish") {
                app.playOffline(from: app.analysis.position, color: app.analysis.position.turn, level: app.lobby.aiLevel)
            }
            .disabled(app.analysis.position.outcome != nil || !StockfishEngine.isAvailable)
        }
    }
}
