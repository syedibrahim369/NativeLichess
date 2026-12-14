import AppKit
import ChessCore
import SwiftUI

struct PuzzleView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account

    private var model: PuzzleModel { app.puzzles }

    var body: some View {
        @Bindable var model = model
        BoardLayout {
            BoardView(position: model.position,
                      orientation: model.playerColor,
                      lastMove: model.lastMove,
                      movable: model.canMove ? model.playerColor : (model.isFinished ? model.position.turn : nil),
                      hint: model.hint,
                      onMove: { move in
                          if model.isFinished {
                              var line = GameLine(initial: model.position)
                              line.play(move)
                              app.analyze(line, orientation: model.playerColor, title: "Puzzle \(model.puzzle?.puzzle.id ?? "")")
                          } else {
                              model.userMove(move)
                          }
                      })
        } side: {
            VStack(alignment: .leading, spacing: 14) {
                feedbackCard
                if let p = model.puzzle { infoCard(p) }
                Spacer(minLength: 0)
                if model.isFinished {
                    NavigationControls(ply: model.displayPly, count: model.line.count) { model.go(to: $0) }
                }
                actions
            }
        }
        .navigationTitle("Puzzles")
        .toolbar {
            ToolbarItemGroup {
                Picker("Theme", selection: $model.theme) {
                    ForEach(PuzzleModel.themes, id: \.0) { Text($0.1).tag($0.0) }
                }
                .frame(width: 170)
                .help("Puzzle theme")
                Picker("Difficulty", selection: $model.difficulty) {
                    ForEach(PuzzleModel.difficulties, id: \.self) { Text($0.capitalized).tag($0) }
                }
                .frame(width: 120)
                .help("Difficulty")
                Button { Task { await model.load(daily: true) } } label: {
                    Label("Daily Puzzle", systemImage: "calendar")
                }
                .help("Load the puzzle of the day")
            }
        }
        .task {
            model.isLoggedIn = account.isLoggedIn
            if model.puzzle == nil { await model.load() }
        }
        .onChange(of: account.isLoggedIn) { model.isLoggedIn = account.isLoggedIn }
        .onChange(of: model.theme) { Task { await model.load() } }
        .onChange(of: model.difficulty) { Task { await model.load() } }
    }

    @ViewBuilder
    private var feedbackCard: some View {
        let (icon, title, subtitle, tint): (String, String, String, Color) = {
            let side = model.playerColor == .white ? "White" : "Black"
            switch model.feedback {
            case .loading: return ("hourglass", "Loading puzzle…", "", .secondary)
            case .yourTurn: return ("checkerboard.rectangle", "Your turn", "Find the best move for \(side).", .primary)
            case .correct: return ("checkmark.circle.fill", "Best move!", "Keep going…", .green)
            case .wrong: return ("xmark.circle.fill", "That's not the move!", "Try something else.", .red)
            case .solved: return ("star.circle.fill", model.failed ? "Puzzle complete" : "Success!", model.failed ? "Solved with help." : "You solved it.", .green)
            case .solutionShown: return ("eye.circle.fill", "Solution", "Here's how it goes.", .orange)
            case .error(let msg): return ("exclamationmark.triangle.fill", "Couldn't load puzzle", msg, .orange)
            }
        }()
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.bold())
                if !subtitle.isEmpty {
                    Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.1)))
        .animation(.easeInOut(duration: 0.2), value: model.feedback)
    }

    private func infoCard(_ p: PuzzleResponse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Puzzle #\(p.puzzle.id)").font(.headline)
                Spacer()
                Button {
                    if let url = URL(string: "https://lichess.org/training/\(p.puzzle.id)") { NSWorkspace.shared.open(url) }
                } label: { Image(systemName: "arrow.up.right.square") }
                .buttonStyle(.borderless)
                .help("Open on lichess.org")
            }
            Text("Rating: ")
                .foregroundStyle(.secondary)
            + Text(model.isFinished ? "\(p.puzzle.rating)" : "hidden").bold()
            if let plays = p.puzzle.plays {
                Text("Played \(plays.formatted()) times").foregroundStyle(.secondary)
            }
            if let players = p.game.players, players.count == 2 {
                Text(players.map { "\($0.name ?? "?") (\($0.rating ?? 0))" }.joined(separator: " vs "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if model.isFinished {
                FlowTags(tags: p.puzzle.themes)
            }
            if model.streakSolved > 1 {
                Label("\(model.streakSolved) solved in a row", systemImage: "flame.fill")
                    .foregroundStyle(.orange)
                    .font(.callout.weight(.semibold))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 8) {
            if model.isFinished {
                Button {
                    Task { await model.load() }
                } label: {
                    Label("Next Puzzle", systemImage: "arrow.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [])
                Button {
                    app.analyze(model.line, orientation: model.playerColor,
                                title: "Puzzle #\(model.puzzle?.puzzle.id ?? "")", atEnd: true)
                } label: {
                    Label("Analyze", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            } else if case .error = model.feedback {
                Button("Retry") { Task { await model.load() } }
                    .controlSize(.large)
            } else {
                HStack {
                    Button { model.showHint() } label: {
                        Label("Hint", systemImage: "lightbulb").frame(maxWidth: .infinity)
                    }
                    .disabled(!model.canMove)
                    Button { Task { await model.viewSolution() } } label: {
                        Label("Solution", systemImage: "eye").frame(maxWidth: .infinity)
                    }
                    .disabled(model.feedback == .loading)
                }
                .controlSize(.large)
                Button {
                    Task { await model.load() }
                } label: {
                    Label("Skip", systemImage: "forward").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
        }
    }
}

struct FlowTags: View {
    let tags: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text(Self.pretty(tag))
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            }
        }
    }

    static func pretty(_ s: String) -> String {
        var out = ""
        for ch in s {
            if ch.isUppercase || (ch.isNumber && !(out.last?.isNumber ?? true)) { out.append(" ") }
            out.append(ch)
        }
        return out.prefix(1).uppercased() + out.dropFirst().lowercased()
    }
}

/// Minimal wrapping layout for tag chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
