import ChessCore
import Observation
import SwiftUI

/// The players you follow on Lichess, who's online, and quick ways to challenge, watch or message them.
@MainActor
@Observable
final class FriendsModel {
    var following: [User] = []
    var status: [String: UserStatus] = [:]
    var loaded = false
    var error: String?

    func load() async {
        do {
            following = try await LichessAPI.shared.following()
            loaded = true
            error = nil
            await refreshStatus()
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func refreshStatus() async {
        guard let list = try? await LichessAPI.shared.onlineStatus(following.map(\.id)) else { return }
        status = Dictionary(list.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
    }

    func isOnline(_ u: User) -> Bool { status[u.id.lowercased()]?.online == true }
    func playingId(_ u: User) -> String? { status[u.id.lowercased()]?.playingId }

    /// Online first, then alphabetical.
    var sorted: [User] {
        following.sorted {
            let a = isOnline($0), b = isOnline($1)
            if a != b { return a }
            return $0.username.lowercased() < $1.username.lowercased()
        }
    }

    func setFollowing(_ username: String, _ follow: Bool) async throws {
        if follow { try await LichessAPI.shared.follow(username) } else { try await LichessAPI.shared.unfollow(username) }
        await load()
    }

    func isFollowing(_ username: String) -> Bool {
        following.contains { $0.username.lowercased() == username.lowercased() }
    }
}

struct FriendsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account
    @State private var messageTo: String?

    private var model: FriendsModel { app.friends }

    var body: some View {
        Group {
            if !account.isLoggedIn {
                SignInPrompt()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if let e = model.error {
                        PermissionNotice(feature: "your friends list", error: e)
                    }
                    List(model.sorted) { u in row(u) }
                        .overlay {
                            if model.loaded && model.following.isEmpty {
                                ContentUnavailableView("You don't follow anyone yet",
                                                       systemImage: "person.2",
                                                       description: Text("Open a player's profile and choose Follow."))
                            } else if !model.loaded && model.error == nil {
                                ProgressView()
                            }
                        }
                }
                .padding(20)
            }
        }
        .navigationTitle("Friends")
        .toolbar {
            Button { Task { await model.load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
        .task(id: account.account?.id) {
            guard account.isLoggedIn else { return }
            await model.load()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await model.refreshStatus()
            }
        }
        .sheet(item: Binding(get: { messageTo.map { MessageTarget(name: $0) } }, set: { messageTo = $0?.name })) { t in
            MessageSheet(username: t.name)
        }
    }

    private func row(_ u: User) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.isOnline(u) ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 9, height: 9)
                .accessibilityLabel(model.isOnline(u) ? "Online" : "Offline")
            TitleBadge(title: u.title)
            Button(u.username) { app.showPlayer(u.username) }.buttonStyle(.link).font(.headline)
            if let r = u.perfs?["blitz"]?.rating ?? u.perfs?["rapid"]?.rating {
                Text("\(r)").foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            if let gid = model.playingId(u) {
                Button {
                    if let url = URL(string: "https://lichess.org/\(gid)") { NSWorkspace.shared.open(url) }
                } label: { Label("Playing", systemImage: "eye") }
                .help("Watch their game on lichess.org")
            }
            Button { app.challengePlayer(u.username) } label: { Label("Challenge", systemImage: "bolt") }
            Button { messageTo = u.username } label: { Label("Message", systemImage: "envelope") }
        }
        .labelStyle(.titleAndIcon)
        .padding(.vertical, 2)
    }
}

struct MessageTarget: Identifiable { let name: String; var id: String { name } }

/// Writes a Lichess private message. Replies arrive in the lichess.org inbox.
struct MessageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let username: String
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Message \(username)").font(.title3.bold())
            TextEditor(text: $text)
                .font(.body)
                .frame(width: 420, height: 140)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            if let error {
                if PermissionNotice.isPermissionError(error) {
                    PermissionNotice(feature: "sending messages", error: error)
                } else {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }
            Text("Replies appear in your inbox on lichess.org.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(sending ? "Sending…" : "Send") {
                    sending = true
                    Task {
                        do {
                            try await LichessAPI.shared.sendMessage(to: username, text: text)
                            dismiss()
                        } catch {
                            self.error = error.localizedDescription
                        }
                        sending = false
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
            }
        }
        .padding(20)
    }
}
