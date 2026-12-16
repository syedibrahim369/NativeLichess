import ChessCore
import SwiftUI

/// Practice that runs entirely on this Mac: naming squares quickly, and converting (or
/// holding) classic endgames against Stockfish.
struct TrainingView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case coordinates, endgames
        var id: String { rawValue }
        var title: String { self == .coordinates ? "Coordinates" : "Endgames" }
    }

    @AppStorage("trainingMode") private var mode = Mode.coordinates

    var body: some View {
        VStack(spacing: 0) {
            Picker("Training", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .padding(.top, 14)
            switch mode {
            case .coordinates: CoordinateTrainer()
            case .endgames: EndgamePractice()
            }
        }
        .navigationTitle("Training")
    }
}

// MARK: Coordinates

struct CoordinateTrainer: View {
    @AppStorage(Prefs.boardTheme) private var themeName = BoardTheme.brown.rawValue
    @AppStorage("coordBest") private var best = 0
    @State private var orientation: PieceColor = .white
    @State private var target: Square = 0
    @State private var score = 0
    @State private var endDate: Date?
    @State private var flash: (Square, Bool)?
    @State private var showPieces = false

    private let duration: TimeInterval = 30
    private var theme: BoardTheme { BoardTheme(rawValue: themeName) ?? .brown }
    private var running: Bool { endDate.map { $0 > .now } ?? false }

    var body: some View {
        BoardLayout {
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                board(side / 8)
                    .frame(width: side, height: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } side: {
            VStack(alignment: .leading, spacing: 16) {
                Text("Click the square that's named, as many as you can in 30 seconds.")
                    .foregroundStyle(.secondary)
                if running {
                    Text(Sq.name(target))
                        .font(.system(size: 72, weight: .heavy, design: .rounded))
                        .frame(maxWidth: .infinity)
                    TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
                        let left = max(0, (endDate ?? .now).timeIntervalSince(ctx.date))
                        ProgressView(value: left, total: duration)
                            .tint(left < 5 ? .red : .accentColor)
                            .onChange(of: left == 0) { if left == 0 { finish() } }
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(score)").font(.system(size: 48, weight: .heavy).monospacedDigit())
                    Text("correct").foregroundStyle(.secondary)
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("\(best)").font(.title2.bold().monospacedDigit())
                        Text("Best").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker("Play as", selection: $orientation) {
                    Text("White side").tag(PieceColor.white)
                    Text("Black side").tag(PieceColor.black)
                }
                .pickerStyle(.segmented)
                .disabled(running)
                Toggle("Show pieces", isOn: $showPieces)
                Button {
                    score = 0
                    next()
                    endDate = Date().addingTimeInterval(duration)
                } label: { Text(running ? "Restart" : "Start").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [])
            }
        }
    }

    private func board(_ s: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<64, id: \.self) { sq in
                let f = Sq.file(sq), r = Sq.rank(sq)
                let x = CGFloat(orientation == .white ? f : 7 - f)
                let y = CGFloat(orientation == .white ? 7 - r : r)
                let tint: Color? = flash.flatMap { $0.0 == sq ? ($0.1 ? .green : .red) : nil }
                Rectangle()
                    .fill(Sq.isLight(sq) ? theme.light : theme.dark)
                    .overlay(tint.map { $0.opacity(0.6) })
                    .frame(width: s, height: s)
                    .overlay {
                        if showPieces, let p = Position.start.board[sq] { PieceView(piece: p, size: s) }
                    }
                    .offset(x: x * s, y: y * s)
                    .onTapGesture { tap(sq) }
            }
        }
        .frame(width: s * 8, height: s * 8, alignment: .topLeading)
    }

    private func tap(_ sq: Square) {
        guard running else { return }
        let ok = sq == target
        flash = (sq, ok)
        if ok { score += 1; next() } else { NSSound.beep() }
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if flash?.0 == sq { flash = nil }
        }
    }

    private func next() {
        var n = Int.random(in: 0..<64)
        while n == target { n = Int.random(in: 0..<64) }
        target = n
    }

    private func finish() {
        guard endDate != nil else { return }
        endDate = nil
        if score > best { best = score }
        Sounds.gameEnd()
    }
}

// MARK: Endgames

struct EndgamePractice: View {
    @Environment(AppModel.self) private var app

    struct Drill: Identifiable {
        let name: String
        let goal: String
        let fen: String
        var id: String { name }
        var position: Position { try! Position(fen: fen) }
    }

    static let drills: [Drill] = [
        Drill(name: "Queen vs king", goal: "Checkmate", fen: "8/8/8/4k3/8/8/8/4K2Q w - - 0 1"),
        Drill(name: "Rook vs king", goal: "Checkmate", fen: "8/8/8/4k3/8/8/8/R3K3 w - - 0 1"),
        Drill(name: "Two bishops", goal: "Checkmate", fen: "8/8/8/4k3/8/8/8/2B1KB2 w - - 0 1"),
        Drill(name: "Bishop and knight", goal: "Checkmate", fen: "8/8/8/4k3/8/8/8/1N2KB2 w - - 0 1"),
        Drill(name: "King and pawn: opposition", goal: "Promote the pawn", fen: "4k3/8/8/8/8/4K3/4P3/8 w - - 0 1"),
        Drill(name: "King and pawn: defend", goal: "Draw", fen: "8/8/8/4k3/8/8/3KP3/8 b - - 0 1"),
        Drill(name: "Lucena position", goal: "Win", fen: "1K1k4/1P6/8/8/8/8/r7/2R5 w - - 0 1"),
        Drill(name: "Philidor position", goal: "Draw", fen: "4k3/R7/8/4PK2/8/8/8/r7 b - - 0 1"),
        Drill(name: "Queen vs rook", goal: "Win", fen: "8/8/3k4/8/2r5/8/8/4K2Q w - - 0 1"),
        Drill(name: "Queen vs pawn on the 7th", goal: "Win", fen: "6Q1/8/8/8/8/8/2pk4/K7 w - - 0 1"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Play each position against full-strength Stockfish on your Mac. Hints and takebacks are there if you get stuck.")
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 14)], spacing: 14) {
                    ForEach(Self.drills) { d in
                        Button {
                            app.playOffline(from: d.position, color: d.position.turn, level: OfflineGameModel.levels.count)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                BoardView(position: d.position, orientation: d.position.turn)
                                    .frame(width: 200, height: 200)
                                    .allowsHitTesting(false)
                                Text(d.name).font(.headline)
                                Text("\(d.position.turn == .white ? "White" : "Black") to play · \(d.goal)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!StockfishEngine.isAvailable)
                    }
                }
            }
            .padding(20)
        }
    }
}
