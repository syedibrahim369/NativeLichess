import AppKit
import ChessCore
import SwiftUI

/// Set up any position by placing pieces, then analyse it or play it against Stockfish.
struct BoardEditorView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.boardTheme) private var themeName = BoardTheme.brown.rawValue

    enum Tool: Hashable {
        case piece(Piece)
        case erase
    }

    @State private var board: [Piece?] = Position.start.board
    @State private var turn: PieceColor = .white
    @State private var rights: CastlingRights = .all
    @State private var tool: Tool = .piece(Piece(.pawn, .white))
    @State private var orientation: PieceColor = .white
    @State private var fenText = Position.startFEN
    @State private var fenError = false
    @State private var dragFrom: Square?
    @State private var dragPoint: CGPoint?

    private var theme: BoardTheme { BoardTheme(rawValue: themeName) ?? .brown }

    /// The FEN for what's on the board now.
    private var fen: String {
        var rows: [String] = []
        for r in stride(from: 7, through: 0, by: -1) {
            var row = "", empty = 0
            for f in 0..<8 {
                if let p = board[r * 8 + f] {
                    if empty > 0 { row += "\(empty)"; empty = 0 }
                    row.append(p.fenChar)
                } else {
                    empty += 1
                }
            }
            if empty > 0 { row += "\(empty)" }
            rows.append(row)
        }
        var c = ""
        if rights.contains(.whiteKing) { c += "K" }
        if rights.contains(.whiteQueen) { c += "Q" }
        if rights.contains(.blackKing) { c += "k" }
        if rights.contains(.blackQueen) { c += "q" }
        return "\(rows.joined(separator: "/")) \(turn == .white ? "w" : "b") \(c.isEmpty ? "-" : c) - 0 1"
    }

    private var position: Position? { try? Position(fen: fen) }

    /// Why the position can't be played, if it can't.
    private var problem: String? {
        let kings = (white: board.filter { $0 == Piece(.king, .white) }.count,
                     black: board.filter { $0 == Piece(.king, .black) }.count)
        if kings.white != 1 || kings.black != 1 { return "Each side needs exactly one king." }
        for f in 0..<8 where board[f]?.kind == .pawn || board[56 + f]?.kind == .pawn {
            return "Pawns can't stand on the first or last rank."
        }
        guard let pos = position else { return "This isn't a valid position." }
        var other = pos
        other.turn = turn.opposite
        if other.isCheck { return "The side not to move is in check." }
        return nil
    }

    var body: some View {
        BoardLayout {
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                editorBoard(side / 8)
                    .frame(width: side, height: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } side: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    palette
                    GroupBox("Position") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("To move", selection: $turn) {
                                Text("White to move").tag(PieceColor.white)
                                Text("Black to move").tag(PieceColor.black)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            Text("Castling").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            HStack {
                                castleToggle("White O-O", .whiteKing)
                                castleToggle("O-O-O", .whiteQueen)
                            }
                            HStack {
                                castleToggle("Black O-O", .blackKing)
                                castleToggle("O-O-O", .blackQueen)
                            }
                        }
                        .padding(4)
                    }
                    HStack {
                        Button("Start") { load(.start) }
                        Button("Clear") { board = Array(repeating: nil, count: 64); rights = [] }
                        Button("Chess960") { load(.chess960(Int.random(in: 0..<960))) }
                            .help("A random Chess960 starting position")
                        Button { orientation = orientation.opposite } label: { Image(systemName: "arrow.up.arrow.down") }
                            .help("Flip board")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("FEN").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        TextField("FEN", text: $fenText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .onSubmit { applyFEN() }
                        HStack {
                            Button("Load FEN") { applyFEN() }
                            Button("Copy FEN") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(fen, forType: .string)
                            }
                            if fenError { Text("Invalid FEN").font(.caption).foregroundStyle(.red) }
                        }
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    VStack(spacing: 8) {
                        Button {
                            if let pos = position {
                                app.analyze(GameLine(initial: pos), orientation: orientation, title: "Custom position")
                            }
                        } label: { Label("Analyze", systemImage: "magnifyingglass").frame(maxWidth: .infinity) }
                        Button {
                            if let pos = position { app.playOffline(from: pos, color: pos.turn, level: app.lobby.aiLevel) }
                        } label: { Label("Play vs Stockfish", systemImage: "desktopcomputer").frame(maxWidth: .infinity) }
                        .disabled(!StockfishEngine.isAvailable)
                    }
                    .controlSize(.large)
                    .disabled(problem != nil)
                    Text("Click a square to place the selected piece; click it again to remove it. Drag pieces to move them, or off the board to remove them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Board Editor")
        .onChange(of: fen) { fenText = fen; fenError = false }
    }

    private func castleToggle(_ title: String, _ right: CastlingRights) -> some View {
        Toggle(title, isOn: Binding(get: { rights.contains(right) },
                                    set: { if $0 { rights.insert(right) } else { rights.remove(right) } }))
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var palette: some View {
        VStack(spacing: 6) {
            ForEach([PieceColor.white, .black], id: \.self) { color in
                HStack(spacing: 4) {
                    ForEach([PieceKind.king, .queen, .rook, .bishop, .knight, .pawn], id: \.self) { kind in
                        toolButton(.piece(Piece(kind, color))) { PieceView(piece: Piece(kind, color), size: 36) }
                    }
                }
            }
            toolButton(.erase) {
                Label("Eraser", systemImage: "eraser").frame(maxWidth: .infinity).frame(height: 30)
            }
        }
    }

    private func toolButton<Content: View>(_ t: Tool, @ViewBuilder content: () -> Content) -> some View {
        Button { tool = t } label: {
            content()
                .padding(3)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 6).fill(tool == t ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.05)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func editorBoard(_ s: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<64, id: \.self) { sq in
                let p = point(for: sq, s)
                Rectangle()
                    .fill(Sq.isLight(sq) ? theme.light : theme.dark)
                    .frame(width: s, height: s)
                    .position(x: p.x, y: p.y)
                if let piece = board[sq], dragFrom != sq || dragPoint == nil {
                    PieceView(piece: piece, size: s)
                        .position(x: p.x, y: p.y)
                }
            }
            if let from = dragFrom, let pt = dragPoint, let piece = board[from] {
                PieceView(piece: piece, size: s * 1.1).position(pt)
            }
        }
        .frame(width: s * 8, height: s * 8)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { v in
                    if dragFrom == nil, hypot(v.translation.width, v.translation.height) > 4,
                       let sq = square(at: v.startLocation, s), board[sq] != nil {
                        dragFrom = sq
                    }
                    if dragFrom != nil { dragPoint = v.location }
                }
                .onEnded { v in
                    defer { dragFrom = nil; dragPoint = nil }
                    if let from = dragFrom {
                        let piece = board[from]
                        board[from] = nil
                        if let to = square(at: v.location, s) { board[to] = piece }
                    } else if let sq = square(at: v.location, s) {
                        place(at: sq)
                    }
                }
        )
        .accessibilityLabel("Board editor")
    }

    private func place(at sq: Square) {
        switch tool {
        case .erase:
            board[sq] = nil
        case .piece(let piece):
            board[sq] = board[sq] == piece ? nil : piece
        }
    }

    private func point(for sq: Square, _ s: CGFloat) -> CGPoint {
        let f = Sq.file(sq), r = Sq.rank(sq)
        let x = orientation == .white ? f : 7 - f
        let y = orientation == .white ? 7 - r : r
        return CGPoint(x: (CGFloat(x) + 0.5) * s, y: (CGFloat(y) + 0.5) * s)
    }

    private func square(at pt: CGPoint, _ s: CGFloat) -> Square? {
        let x = Int(floor(pt.x / s)), y = Int(floor(pt.y / s))
        guard (0..<8).contains(x), (0..<8).contains(y) else { return nil }
        return orientation == .white ? Sq.make(x, 7 - y) : Sq.make(7 - x, y)
    }

    private func load(_ pos: Position) {
        board = pos.board
        turn = pos.turn
        rights = pos.castling
    }

    private func applyFEN() {
        guard let pos = try? Position(fen: fenText) else { fenError = true; return }
        load(pos)
    }
}
