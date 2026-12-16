import ChessCore
import Observation
import SwiftUI

/// Live and recent over-the-board events relayed on Lichess.
@MainActor
@Observable
final class BroadcastsModel {
    var top: BroadcastTop?
    var tour: BroadcastTour?
    var round: BroadcastRoundInfo?
    var games: [PGNGame] = []
    var selectedGame = 0
    var ply = 0
    var error: String?
    var loading = false

    func loadTop() async {
        guard top == nil else { return }
        do { top = try await LichessAPI.shared.topBroadcasts() } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func open(_ entry: BroadcastEntry) async {
        error = nil
        loading = true
        defer { loading = false }
        do {
            let t = try await LichessAPI.shared.broadcastTour(entry.tour.id)
            tour = t
            let pick = t.rounds.first(where: { $0.ongoing == true })
                ?? t.rounds.last(where: { $0.finished == true })
                ?? t.rounds.first
            if let pick { await openRound(pick) }
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func openRound(_ r: BroadcastRoundInfo) async {
        round = r
        games = []
        selectedGame = 0
        ply = 0
        await refresh(jumpToEnd: true)
    }

    /// Reloads the round's PGN; live rounds call this every few seconds.
    func refresh(jumpToEnd: Bool = false) async {
        guard let r = round else { return }
        do {
            let pgn = try await LichessAPI.shared.broadcastRoundPGN(r.id)
            guard round?.id == r.id else { return }
            let parsed = await Task.detached(priority: .userInitiated) { PGN.parse(pgn) }.value
            games = parsed
            if selectedGame >= parsed.count { selectedGame = 0 }
            if jumpToEnd, let g = parsed[safe: selectedGame] { ply = g.line.count }
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func close() {
        tour = nil
        round = nil
        games = []
    }
}

struct BroadcastsView: View {
    @Environment(AppModel.self) private var app
    private var model: BroadcastsModel { app.broadcasts }

    var body: some View {
        Group {
            if model.tour != nil {
                eventView
            } else {
                listView
            }
        }
        .navigationTitle(model.tour?.tour.name ?? "Broadcasts")
        .task { await model.loadTop() }
    }

    // MARK: List

    private var listView: some View {
        List {
            if let e = model.error { ErrorBanner(message: e) }
            if let top = model.top {
                section("Live now", top.active)
                section("Upcoming", top.upcoming ?? [])
                section("Recent", top.past?.currentPageResults ?? [])
            } else if model.error == nil {
                ProgressView("Loading events…").frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ entries: [BroadcastEntry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { e in
                    Button {
                        Task { await model.open(e) }
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: e.round?.ongoing == true ? "dot.radiowaves.left.and.right" : "trophy")
                                .foregroundStyle(e.round?.ongoing == true ? .red : .secondary)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.tour.name).font(.headline)
                                Text([e.round?.name, e.tour.info?.tc, e.tour.info?.location].compactMap { $0 }.joined(separator: " · "))
                                    .font(.callout).foregroundStyle(.secondary)
                                if let players = e.tour.info?.players {
                                    Text(players).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Event

    private var eventView: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { model.close() } label: { Label("Events", systemImage: "chevron.backward") }
                if let rounds = model.tour?.rounds, !rounds.isEmpty {
                    Picker("Round", selection: Binding(get: { model.round?.id ?? "" }, set: { id in
                        if let r = rounds.first(where: { $0.id == id }) { Task { await model.openRound(r) } }
                    })) {
                        ForEach(rounds) { r in
                            Text(r.name + (r.ongoing == true ? " (live)" : "")).tag(r.id)
                        }
                    }
                    .frame(width: 220)
                }
                if !model.games.isEmpty {
                    Picker("Game", selection: Binding(get: { model.selectedGame }, set: { i in
                        model.selectedGame = i
                        model.ply = model.games[safe: i]?.line.count ?? 0
                    })) {
                        ForEach(Array(model.games.enumerated()), id: \.offset) { i, g in
                            Text(gameLabel(g)).tag(i)
                        }
                    }
                    .frame(maxWidth: 420)
                }
                Spacer()
                if model.round?.ongoing == true {
                    Label("Live", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(.red)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            if let e = model.error { ErrorBanner(message: e).padding(.horizontal, 20) }
            if let game = model.games[safe: model.selectedGame] {
                PGNViewer(game: game, ply: $model.ply, followLive: model.round?.ongoing == true)
            } else {
                ProgressView(model.loading ? "Loading round…" : "No games yet")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.round?.id) {
            // Live rounds: refresh the moves every 10 seconds.
            guard model.round?.ongoing == true else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled { break }
                await model.refresh()
            }
        }
    }

    private func gameLabel(_ g: PGNGame) -> String {
        let w = g.tag("White") ?? "?", b = g.tag("Black") ?? "?"
        let result = g.tag("Result").flatMap { $0 == "*" ? nil : $0 }
        return "\(w) – \(b)" + (result.map { "  \($0)" } ?? "")
    }
}
