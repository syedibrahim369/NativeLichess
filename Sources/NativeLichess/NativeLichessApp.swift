import AppKit
import SwiftUI

@main
struct NativeLichessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel()
    @State private var account = AccountStore()

    var body: some Scene {
        WindowGroup("NativeLichess", id: "main") {
            ContentView()
                .environment(app)
                .environment(account)
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1240, height: 840)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Go") {
                ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { i, item in
                    Button(item.title) { app.selection = item }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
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
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Makes `swift run` behave like a regular app (Dock icon, focus).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $app.selection) { item in
                Label(item.title, systemImage: item.icon)
                    .badge(badge(for: item))
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { AccountBadge().padding(10) }
        } detail: {
            switch app.selection ?? .puzzles {
            case .play: PlayView()
            case .puzzles: PuzzleView()
            case .race: PuzzleRaceView()
            case .tv: TVView()
            case .analysis: AnalysisView()
            case .players: PlayersView()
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
    @AppStorage(Prefs.coordinates) private var showCoordinates = true
    @AppStorage(Prefs.sound) private var soundEnabled = true
    @AppStorage(Prefs.showLegalMoves) private var showLegalMoves = true
    @AppStorage(Prefs.animateMoves) private var animateMoves = true
    @AppStorage(Prefs.autoQueen) private var autoQueen = false
    @AppStorage(Prefs.confirmMoves) private var confirmMoves = false
    @AppStorage(Prefs.premoves) private var premoves = true
    @AppStorage(Prefs.notifications) private var notifications = true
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
                Toggle("Show board coordinates", isOn: $showCoordinates)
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
                        Text("Create one at lichess.org/account/oauth/token with the board:play, challenge:write and puzzle scopes. It is stored in your Keychain.")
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
        .frame(width: 500, height: 480)
    }
}

struct AboutPane: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                Link("Source code on GitHub", destination: URL(string: "https://github.com/syedibrahim369/NativeLichess")!)
            } footer: {
                Text("NativeLichess is free software under the GNU General Public License v3. It is not affiliated with lichess.org.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Engine", value: StockfishEngine.isAvailable ? "Stockfish (bundled)" : "Not found")
                Link("Stockfish source code", destination: URL(string: "https://github.com/official-stockfish/Stockfish")!)
            } header: {
                Text("Game review engine")
            } footer: {
                Text("Game review uses Stockfish, which is free software licensed under the GNU GPL v3. It runs on your Mac and is never used during your live games.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
