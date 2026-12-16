import ChessCore
import SwiftUI

struct PuzzleRaceView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    private var model: PuzzleRaceModel { app.race }

    var body: some View {
        Group {
            switch model.phase {
            case .idle, .loading: startScreen
            case .running: runningScreen
            case .finished: finishedScreen
            }
        }
        .navigationTitle(model.mode == .streak ? "Puzzle Streak" : "Timed Puzzles")
    }

    // MARK: Start

    private var startScreen: some View {
        @Bindable var model = model
        return VStack(spacing: 18) {
            Picker("Mode", selection: $model.mode) {
                ForEach(PuzzleRaceModel.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)
            Image(systemName: model.mode == .streak ? "flame" : "timer").font(.system(size: 54)).foregroundStyle(.orange)
            Text(model.mode == .streak ? "Puzzle Streak" : "Timed Puzzles").font(.largeTitle.bold())
            Text(model.mode == .streak
                 ? "No clock. Puzzles start easy and get harder. One wrong move ends your streak, but you can skip one puzzle per run."
                 : "Solve as many puzzles as you can before time runs out. Puzzles get harder as you go. Three wrong moves and your run is over.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
            if model.mode == .timed {
                Picker("Duration", selection: $model.duration) {
                    ForEach(PuzzleRaceModel.durations, id: \.self) { Text("\($0 / 60) minutes").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 260)
                HStack(spacing: 28) {
                    ForEach(PuzzleRaceModel.durations, id: \.self) { d in
                        VStack {
                            Text("\(model.best(for: d))").font(.title.bold().monospacedDigit())
                            Text("Best (\(d / 60) min)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                VStack {
                    Text("\(model.streakBest)").font(.title.bold().monospacedDigit())
                    Text("Best streak").font(.caption).foregroundStyle(.secondary)
                }
            }
            Button {
                Task { await model.start(loggedIn: account.isLoggedIn) }
            } label: {
                Text(model.phase == .loading ? "Loading puzzles…" : "Start").frame(width: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: [])
            .disabled(model.phase == .loading)
            if let e = model.error {
                Text(e).foregroundStyle(.red).font(.callout)
            }
            if !account.isLoggedIn {
                Text("Sign in to get puzzles matched to your rating.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Running

    private var runningScreen: some View {
        BoardLayout {
            BoardView(position: model.position,
                      orientation: model.playerColor,
                      lastMove: model.lastMove,
                      movable: model.canMove ? model.playerColor : nil,
                      onMove: { model.userMove($0) })
                .overlay {
                    if let ok = model.flash {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(ok ? Color.green : Color.red, lineWidth: 6)
                            .aspectRatio(1, contentMode: .fit)
                            .allowsHitTesting(false)
                    }
                }
        } side: {
            VStack(alignment: .leading, spacing: 16) {
                if model.mode == .timed {
                    TimelineView(.periodic(from: .now, by: 0.2)) { ctx in
                        let left = max(0, model.endDate.timeIntervalSince(ctx.date))
                        Text(ClockView.format(left))
                            .font(.system(size: 44, weight: .bold, design: .monospaced))
                            .foregroundStyle(left < 15 ? Color.red : Color.primary)
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    if model.mode == .streak { Image(systemName: "flame.fill").font(.title).foregroundStyle(.orange) }
                    Text("\(model.score)").font(.system(size: 56, weight: .heavy).monospacedDigit())
                    Text(model.mode == .streak ? "in a row" : "solved").foregroundStyle(.secondary)
                }
                if model.mode == .timed {
                    HStack(spacing: 8) {
                        ForEach(0..<PuzzleRaceModel.maxStrikes, id: \.self) { i in
                            Image(systemName: i < model.strikes ? "xmark.circle.fill" : "circle")
                                .font(.title2)
                                .foregroundStyle(i < model.strikes ? Color.red : Color.secondary)
                        }
                    }
                } else {
                    Button { model.skip() } label: {
                        Label(model.skipUsed ? "Skip used" : "Skip this puzzle", systemImage: "forward.fill")
                    }
                    .disabled(model.skipUsed || !model.canMove)
                }
                if let p = model.current {
                    Text("Find the best move for \(model.playerColor == .white ? "White" : "Black").")
                        .font(.headline)
                    Text("Puzzle rating \(p.puzzle.rating)").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                Spacer()
                Button(role: .destructive) { model.stop() } label: {
                    Label("End Run", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
        }
    }

    // MARK: Finished

    private var finishedScreen: some View {
        VStack(spacing: 16) {
            Text(model.isNewBest ? "New personal best!" : (model.mode == .streak ? "Streak over" : "Run complete")).font(.title.bold())
            Text("\(model.score)").font(.system(size: 80, weight: .heavy).monospacedDigit())
            Text(model.mode == .streak ? "puzzles in a row" : "puzzles solved in \(model.duration / 60) minutes").foregroundStyle(.secondary)
            if let top = model.results.filter(\.solved).map(\.puzzle.puzzle.rating).max() {
                Text("Highest solved: \(top)").font(.headline)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                    ForEach(model.results) { r in
                        Button {
                            app.analyze(GameLine.fromSAN(r.puzzle.game.pgn),
                                        orientation: GameLine.fromSAN(r.puzzle.game.pgn).current.turn,
                                        title: "Puzzle #\(r.puzzle.puzzle.id)")
                        } label: {
                            HStack {
                                Image(systemName: r.solved ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(r.solved ? .green : .red)
                                Text("\(r.puzzle.puzzle.rating)").monospacedDigit()
                                Spacer()
                            }
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                        .help("Open in analysis board")
                    }
                }
                .frame(maxWidth: 560)
            }
            .frame(maxHeight: 220)
            Button {
                Task { await model.start(loggedIn: account.isLoggedIn) }
            } label: {
                Text("Play Again").frame(width: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: [])
            Button("Back") { model.phase = .idle }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
