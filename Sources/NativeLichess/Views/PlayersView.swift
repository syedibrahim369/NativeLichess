import AppKit
import Charts
import ChessCore
import SwiftUI

struct PlayersView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    private var model: PlayersModel { app.players }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                searchBar
                if let e = model.error { ErrorBanner(message: e) }
                if model.isLoading && model.user == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if let user = model.user {
                    ProfileHeader(user: user)
                    if account.isLoggedIn, account.account?.id != user.id, user.disabled != true {
                        ProfileActions(username: user.username)
                    }
                    RatingsGrid(perfs: user.perfs ?? [:])
                    if !model.ratingHistory.isEmpty {
                        RatingHistoryChart(history: model.ratingHistory)
                    }
                    if let c = user.count { statsRow(c, user) }
                    gamesList(user)
                } else {
                    leaderboards
                }
            }
            .padding(24)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(model.user?.username ?? "Players")
        .toolbar {
            if let me = account.account {
                ToolbarItem {
                    Button { model.show(me.username) } label: { Label("My Profile", systemImage: "person.crop.circle") }
                }
            }
            if model.user != nil {
                ToolbarItem {
                    Button { model.user = nil; model.games = []; model.query = "" } label: {
                        Label("Leaderboards", systemImage: "trophy")
                    }
                }
            }
        }
        .task { await model.loadLeaderboards() }
        .task(id: model.query) { await model.updateSuggestions() }
    }

    private var searchBar: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search for a player", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .onSubmit {
                        let q = model.query.trimmingCharacters(in: .whitespaces)
                        if !q.isEmpty { model.show(q) }
                    }
                if model.isLoading { ProgressView().controlSize(.small) }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
            if !model.suggestions.isEmpty && model.user?.username.lowercased() != model.query.lowercased() {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.suggestions.prefix(8)) { s in
                        Button {
                            model.show(s.displayName)
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(s.online == true ? Color.green : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
                                TitleBadge(title: s.title)
                                Text(s.displayName)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)).shadow(radius: 3))
            }
        }
    }

    private func statsRow(_ c: UserCount, _ u: User) -> some View {
        HStack(spacing: 24) {
            ResultsDonut(win: c.win ?? 0, draw: c.draw ?? 0, loss: c.loss ?? 0)
                .frame(width: 84, height: 84)
            stat("Games", c.all)
            stat("Wins", c.win, .green)
            stat("Losses", c.loss, .red)
            stat("Draws", c.draw)
            if let t = u.playTime?.total {
                VStack(alignment: .leading) {
                    Text("\(t / 3600) h").font(.title3.bold())
                    Text("Time played").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    private func stat(_ label: String, _ value: Int?, _ color: Color = .primary) -> some View {
        VStack(alignment: .leading) {
            Text((value ?? 0).formatted()).font(.title3.bold()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func gamesList(_ user: User) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Recent games").font(.title3.bold())
            if model.games.isEmpty {
                Text(model.isLoading ? "Loading…" : "No games found.").foregroundStyle(.secondary)
            }
            ForEach(model.games) { g in
                GameRow(game: g, perspective: user.id) {
                    open(g, perspective: user.id)
                }
                Divider()
            }
        }
    }

    private func open(_ g: GameExport, perspective: String) {
        var initial = Position.start
        if let fen = g.initialFen, let p = try? Position(fen: fen, chess960: g.variant == "chess960") { initial = p }
        let line = GameLine.fromSAN(g.moves ?? "", initial: initial)
        let isBlack = g.players.black.user?.id == perspective
        app.analyze(line, orientation: isBlack ? .black : .white,
                    title: "\(g.players.white.displayName) vs \(g.players.black.displayName)", atEnd: false)
    }

    private var leaderboards: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Leaderboards").font(.title2.bold())
            if model.leaderboards.isEmpty && model.error == nil {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 16)], spacing: 16) {
                ForEach(["bullet", "blitz", "rapid", "classical", "ultraBullet", "chess960"], id: \.self) { key in
                    if let users = model.leaderboards[key] {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(users.prefix(10).enumerated()), id: \.element.id) { i, u in
                                    Button { model.show(u.username) } label: {
                                        HStack(spacing: 6) {
                                            Text("\(i + 1)").foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                                            TitleBadge(title: u.title)
                                            Text(u.username).lineLimit(1)
                                            Spacer()
                                            Text("\(u.perfs?[key]?.rating ?? 0)").monospacedDigit().bold()
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(4)
                        } label: {
                            Label(PerfInfo.name(key), systemImage: PerfInfo.icon(key)).font(.headline)
                        }
                    }
                }
            }
        }
    }
}

struct ProfileHeader: View {
    let user: User

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.2))
                Text(String(user.username.prefix(1)).uppercased()).font(.system(size: 34, weight: .bold))
            }
            .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TitleBadge(title: user.title).font(.title2)
                    Text(user.username).font(.largeTitle.bold())
                    if user.online == true {
                        Label("Online", systemImage: "circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                    if user.patron == true {
                        Image(systemName: "wings").foregroundStyle(.orange).help("Lichess Patron")
                    }
                }
                if let real = user.profile?.realName, !real.isEmpty {
                    Text(real).foregroundStyle(.secondary)
                }
                if let bio = user.profile?.bio, !bio.isEmpty {
                    Text(bio).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 16) {
                    if let created = user.createdAt {
                        Label("Joined \(created.lichessDate.formatted(date: .abbreviated, time: .omitted))", systemImage: "calendar")
                    }
                    if let seen = user.seenAt {
                        Label("Active \(seen.lichessDate.formatted(.relative(presentation: .named)))", systemImage: "eye")
                    }
                    if let fide = user.profile?.fideRating {
                        Label("FIDE \(fide)", systemImage: "globe")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                if user.tosViolation == true {
                    Text("This account violated the Lichess Terms of Service.").foregroundStyle(.red).font(.callout)
                }
            }
            Spacer()
            Button {
                if let url = URL(string: "https://lichess.org/@/\(user.username)") { NSWorkspace.shared.open(url) }
            } label: { Label("lichess.org", systemImage: "arrow.up.right.square") }
        }
    }
}

struct RatingsGrid: View {
    let perfs: [String: Perf]

    var body: some View {
        let keys = PerfInfo.order.filter { (perfs[$0]?.games ?? 0) > 0 }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(keys, id: \.self) { key in
                let p = perfs[key]!
                VStack(alignment: .leading, spacing: 4) {
                    Label(PerfInfo.name(key), systemImage: PerfInfo.icon(key))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(p.rating ?? 0)\(p.prov == true ? "?" : "")").font(.title.bold()).monospacedDigit()
                        if let prog = p.prog, prog != 0 {
                            Text(prog > 0 ? "▲\(prog)" : "▼\(-prog)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(prog > 0 ? .green : .red)
                        }
                    }
                    Text("\((p.games ?? 0).formatted()) games").font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            }
        }
    }
}

struct GameRow: View {
    let game: GameExport
    let perspective: String
    var onOpen: () -> Void

    var body: some View {
        let isWhite = game.players.white.user?.id == perspective
        let result: (String, Color) = {
            guard let w = game.winner else {
                return game.status == "started" ? ("Playing", .blue) : ("Draw", .secondary)
            }
            return (w == "white") == isWhite ? ("Win", .green) : ("Loss", .red)
        }()
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: PerfInfo.icon(game.perf ?? game.speed ?? ""))
                    .frame(width: 24)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        playerText(game.players.white)
                        Text("vs").foregroundStyle(.secondary)
                        playerText(game.players.black)
                    }
                    HStack(spacing: 6) {
                        if let c = game.clock, let i = c.initial, let inc = c.increment {
                            Text("\(i / 60)+\(inc)")
                        }
                        Text(game.rated == true ? "Rated" : "Casual")
                        if let name = game.opening?.name { Text("• \(name)").lineLimit(1) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(result.0).bold().foregroundStyle(result.1)
                    if let d = game.createdAt {
                        Text(d.lichessDate.formatted(.relative(presentation: .named)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open in analysis board")
    }

    private func playerText(_ p: GameExport.Player) -> Text {
        var t = Text(p.displayName).fontWeight(.medium)
        if let title = p.user?.title { t = Text(title + " ").foregroundColor(.orange).bold() + t }
        if let r = p.rating { t = t + Text(" (\(r))").foregroundColor(.secondary) }
        return t
    }
}

/// Rating over time for each time control, like the Lichess profile graph.
struct RatingHistoryChart: View {
    let history: [RatingHistory]
    @State private var selected: String?
    @State private var range: Range = .year

    enum Range: String, CaseIterable, Identifiable {
        case month = "1M", quarter = "3M", year = "1Y", all = "All"
        var id: String { rawValue }
        var start: Date? {
            let cal = Calendar.current
            switch self {
            case .month: return cal.date(byAdding: .month, value: -1, to: .now)
            case .quarter: return cal.date(byAdding: .month, value: -3, to: .now)
            case .year: return cal.date(byAdding: .year, value: -1, to: .now)
            case .all: return nil
            }
        }
    }

    private struct Point: Identifiable {
        let date: Date
        let rating: Int
        var id: Date { date }
    }

    private var available: [RatingHistory] {
        history.filter { $0.points.count >= 2 }
            .sorted { $0.points.count > $1.points.count }
    }

    private var current: RatingHistory? {
        available.first { $0.name == selected } ?? available.first
    }

    var body: some View {
        if let series = current {
            let all = series.entries.map { Point(date: $0.date, rating: $0.rating) }
            let points = range.start.map { start in
                let recent = all.filter { $0.date >= start }
                // Keep the last point before the range so the line starts at the left edge.
                if let before = all.last(where: { $0.date < start }) { return [Point(date: start, rating: before.rating)] + recent }
                return recent
            } ?? all
            let lo = (points.map(\.rating).min() ?? 1500) - 30
            let hi = (points.map(\.rating).max() ?? 1500) + 30
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Picker("Time control", selection: Binding(get: { series.name }, set: { selected = $0 })) {
                            ForEach(available) { Text($0.name.prefix(1).uppercased() + $0.name.dropFirst()).tag($0.name) }
                        }
                        .labelsHidden()
                        .frame(width: 160)
                        Spacer()
                        Picker("Range", selection: $range) {
                            ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 200)
                    }
                    if points.isEmpty {
                        Text("No rated games in this period.").foregroundStyle(.secondary).frame(height: 180)
                    } else {
                        Chart(points) { p in
                            AreaMark(x: .value("Date", p.date), yStart: .value("Base", lo), yEnd: .value("Rating", p.rating))
                                .foregroundStyle(.linearGradient(colors: [Color.accentColor.opacity(0.3), Color.accentColor.opacity(0.02)],
                                                                 startPoint: .top, endPoint: .bottom))
                            LineMark(x: .value("Date", p.date), y: .value("Rating", p.rating))
                                .foregroundStyle(Color.accentColor)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        .chartYScale(domain: lo...hi)
                        .frame(height: 180)
                        if let first = points.first, let last = points.last {
                            let diff = last.rating - first.rating
                            HStack(spacing: 6) {
                                Text("\(last.rating)").font(.headline.monospacedDigit())
                                Text(diff >= 0 ? "+\(diff)" : "\(diff)")
                                    .font(.callout.monospacedDigit().bold())
                                    .foregroundStyle(diff >= 0 ? .green : .red)
                                Text("in this period").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Text("Peak \(points.map(\.rating).max() ?? 0)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(6)
            } label: {
                Label("Rating history", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
            }
        }
    }
}

/// Win / draw / loss share.
struct ResultsDonut: View {
    let win: Int
    let draw: Int
    let loss: Int

    var body: some View {
        let total = max(1, win + draw + loss)
        Chart {
            SectorMark(angle: .value("Wins", win), innerRadius: .ratio(0.62), angularInset: 1).foregroundStyle(.green)
            SectorMark(angle: .value("Draws", draw), innerRadius: .ratio(0.62), angularInset: 1).foregroundStyle(.gray)
            SectorMark(angle: .value("Losses", loss), innerRadius: .ratio(0.62), angularInset: 1).foregroundStyle(.red)
        }
        .chartBackground { _ in
            VStack(spacing: 0) {
                Text("\(Int((Double(win) / Double(total) * 100).rounded()))%").font(.headline)
                Text("wins").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .help("\(win) wins, \(draw) draws, \(loss) losses")
    }
}

/// Challenge, follow and message buttons on another player's profile.
struct ProfileActions: View {
    @Environment(AppModel.self) private var app
    let username: String
    @State private var messaging = false
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { app.challengePlayer(username) } label: {
                    Label("Challenge", systemImage: "bolt.horizontal.circle")
                }
                let following = app.friends.isFollowing(username)
                Button {
                    busy = true
                    Task {
                        do { try await app.friends.setFollowing(username, !following); error = nil }
                        catch { self.error = error.localizedDescription }
                        busy = false
                    }
                } label: {
                    Label(following ? "Unfollow" : "Follow", systemImage: following ? "person.badge.minus" : "person.badge.plus")
                }
                .disabled(busy)
                Button { messaging = true } label: { Label("Message", systemImage: "envelope") }
            }
            .controlSize(.large)
            if let error { PermissionNotice(feature: "following players", error: error) }
        }
        .task { if !app.friends.loaded { await app.friends.load() } }
        .sheet(isPresented: $messaging) { MessageSheet(username: username) }
    }
}
