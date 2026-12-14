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
                    .badge(item == .play && app.activeGameId != nil ? Text("Live") : nil)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { AccountBadge().padding(10) }
        } detail: {
            switch app.selection ?? .puzzles {
            case .play: PlayView()
            case .puzzles: PuzzleView()
            case .tv: TVView()
            case .analysis: AnalysisView()
            case .players: PlayersView()
            }
        }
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
        }
        .frame(width: 480, height: 460)
    }
}
