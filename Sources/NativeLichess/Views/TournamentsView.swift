import ChessCore
import Observation
import SwiftUI

/// Lichess arena tournaments: browse, join and withdraw. Paired games arrive through the
/// account event stream and open in Play like any other game.
@MainActor
@Observable
final class TournamentsModel {
    var list: ArenaList?
    var selected: Arena?
    var detail: ArenaDetail?
    var joined: Set<String> = []
    var error: String?
    var busy = false

    func load() async {
        do {
            list = try await LichessAPI.shared.arenas()
            error = nil
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func select(_ a: Arena) async {
        selected = a
        detail = nil
        await refreshDetail()
    }

    func refreshDetail() async {
        guard let a = selected else { return }
        if let d = try? await LichessAPI.shared.arena(a.id), selected?.id == a.id {
            detail = d
            if d.me != nil && d.me?.withdraw != true { joined.insert(a.id) } else { joined.remove(a.id) }
        }
    }

    func join(_ a: Arena) async {
        busy = true
        defer { busy = false }
        do {
            try await LichessAPI.shared.joinArena(a.id)
            joined.insert(a.id)
            error = nil
            await refreshDetail()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func withdraw(_ a: Arena) async {
        busy = true
        defer { busy = false }
        do {
            try await LichessAPI.shared.withdrawArena(a.id)
            joined.remove(a.id)
            await refreshDetail()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct TournamentsView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account
    private var model: TournamentsModel { app.tournaments }

    var body: some View {
        HSplitView {
            list
                .frame(minWidth: 380, idealWidth: 460)
            detail
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Tournaments")
        .toolbar {
            Button { Task { await model.load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
        .task {
            await model.load()
            // Keep "starts in" and player counts fresh.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await model.load()
                await model.refreshDetail()
            }
        }
    }

    private var list: some View {
        List(selection: Binding(get: { model.selected?.id }, set: { id in
            let all = (model.list?.started ?? []) + (model.list?.created ?? []) + (model.list?.finished ?? [])
            if let a = all.first(where: { $0.id == id }) { Task { await model.select(a) } }
        })) {
            if let e = model.error, model.selected == nil { ErrorBanner(message: e) }
            if let l = model.list {
                section("Playing now", l.started)
                section("Starting soon", l.created.sorted { ($0.startsAt ?? 0) < ($1.startsAt ?? 0) })
                section("Finished", Array(l.finished.prefix(15)))
            } else if model.error == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ arenas: [Arena]) -> some View {
        if !arenas.isEmpty {
            Section(title) {
                ForEach(arenas) { a in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(a.fullName).font(.headline)
                                if model.joined.contains(a.id) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("You've joined")
                                }
                            }
                            Text(subtitle(a)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Label("\(a.nbPlayers ?? 0)", systemImage: "person.2").font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(a.id)
                }
            }
        }
    }

    private func subtitle(_ a: Arena) -> String {
        var parts = [a.timeControl, a.rated == true ? "Rated" : "Casual"]
        if let v = a.variant?.name, a.variant?.key != "standard" { parts.append(v) }
        if let m = a.minutes { parts.append("\(m) min") }
        if let s = a.secondsToStart, s > 0 { parts.append("starts in \(s / 60 + 1) min") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private var detail: some View {
        if let a = model.selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(a.fullName).font(.title2.bold())
                    Text(subtitle(a)).foregroundStyle(.secondary)
                    if let e = model.error {
                        PermissionNotice(feature: "joining tournaments", error: e)
                    }
                    if !account.isLoggedIn {
                        Text("Sign in to join tournaments.").foregroundStyle(.secondary)
                    } else if a.status != 30 {
                        HStack {
                            if model.joined.contains(a.id) {
                                Button(role: .destructive) { Task { await model.withdraw(a) } } label: {
                                    Label("Withdraw", systemImage: "xmark.circle")
                                }
                            } else {
                                Button { Task { await model.join(a) } } label: {
                                    Label("Join Tournament", systemImage: "person.badge.plus")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .controlSize(.large)
                        .disabled(model.busy)
                        Text("Once the arena starts, Lichess pairs you automatically and your games open in Play. Withdraw any time to stop being paired.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let players = model.detail?.standing?.players, !players.isEmpty {
                        Text("Standings").font(.headline)
                        ForEach(players) { p in
                            HStack {
                                Text("\(p.rank ?? 0).").monospacedDigit().frame(width: 30, alignment: .trailing)
                                TitleBadge(title: p.title)
                                Button(p.name) { app.showPlayer(p.name) }.buttonStyle(.link)
                                if let r = p.rating { Text("\(r)").foregroundStyle(.secondary).monospacedDigit() }
                                Spacer()
                                Text("\(p.score ?? 0)").font(.body.monospacedDigit().bold())
                            }
                        }
                    }
                    Button("Open on lichess.org") {
                        if let url = URL(string: "https://lichess.org/tournament/\(a.id)") { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(.link)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Choose a tournament").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
