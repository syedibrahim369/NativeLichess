import AppKit
import ChessCore
import SwiftUI

enum BoardTheme: String, CaseIterable, Identifiable {
    case brown, wood, blue, ice, green, olive, gray, purple, coral, night

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    var light: Color {
        switch self {
        case .brown: return Color(hex: 0xF0D9B5)
        case .wood: return Color(hex: 0xE9C99A)
        case .blue: return Color(hex: 0xDEE3E6)
        case .ice: return Color(hex: 0xE4EEF5)
        case .green: return Color(hex: 0xFFFFDD)
        case .olive: return Color(hex: 0xE3E2C9)
        case .gray: return Color(hex: 0xDCDCDC)
        case .purple: return Color(hex: 0xE6E0F0)
        case .coral: return Color(hex: 0xF3E6DA)
        case .night: return Color(hex: 0x9AA5B4)
        }
    }

    var dark: Color {
        switch self {
        case .brown: return Color(hex: 0xB58863)
        case .wood: return Color(hex: 0xA5703F)
        case .blue: return Color(hex: 0x8CA2AD)
        case .ice: return Color(hex: 0x8FB2CC)
        case .green: return Color(hex: 0x86A666)
        case .olive: return Color(hex: 0x8B9160)
        case .gray: return Color(hex: 0x8F8F8F)
        case .purple: return Color(hex: 0x9F90B0)
        case .coral: return Color(hex: 0xD28A6F)
        case .night: return Color(hex: 0x4F5B6C)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Renders a single chess piece from scalable vector glyphs.
/// Piece artwork: the system's chess glyphs, or one of the bundled open-licence SVG sets
/// (see Resources/Pieces/README.md for credits).
enum PieceSet: String, CaseIterable, Identifiable {
    case classic, cburnett, merida, chessnut, fantasy, spatial

    var id: String { rawValue }
    var name: String { self == .classic ? "Classic (system font)" : rawValue.capitalized }

    static var current: PieceSet {
        PieceSet(rawValue: UserDefaults.standard.string(forKey: Prefs.pieceSet) ?? "") ?? .cburnett
    }

    /// The folder holding the SVGs: inside the app bundle, or the source tree for `swift run`.
    private static let folder: URL? = {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Pieces"),
           FileManager.default.fileExists(atPath: r.path) { return r }
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Pieces")
        return FileManager.default.fileExists(atPath: source.path) ? source : nil
    }()

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor
    func image(for piece: Piece) -> NSImage? {
        guard self != .classic, let folder = Self.folder else { return nil }
        let name = (piece.color == .white ? "w" : "b") + String(piece.kind.letter).uppercased()
        let key = rawValue + name
        if let img = Self.cache[key] { return img }
        let img = NSImage(contentsOf: folder.appendingPathComponent("\(rawValue)/\(name).svg"))
        Self.cache[key] = img
        return img
    }
}

struct PieceView: View {
    let piece: Piece
    let size: CGFloat
    @AppStorage(Prefs.pieceSet) private var setName = PieceSet.cburnett.rawValue

    static let filled: [PieceKind: String] = [
        .king: "\u{265A}", .queen: "\u{265B}", .rook: "\u{265C}",
        .bishop: "\u{265D}", .knight: "\u{265E}", .pawn: "\u{265F}",
    ]
    private static let outline: [PieceKind: String] = [
        .king: "\u{2654}", .queen: "\u{2655}", .rook: "\u{2656}",
        .bishop: "\u{2657}", .knight: "\u{2658}", .pawn: "\u{2659}",
    ]

    var body: some View {
        if let img = (PieceSet(rawValue: setName) ?? .cburnett).image(for: piece) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .allowsHitTesting(false)
        } else {
            glyph
        }
    }

    private var glyph: some View {
        let font = Font.custom("Apple Symbols", size: size * 0.98)
        return ZStack {
            Text(Self.filled[piece.kind]! + "\u{FE0E}")
                .foregroundStyle(piece.color == .white ? Color.white : Color(white: 0.12))
            Text(Self.outline[piece.kind]! + "\u{FE0E}")
                .foregroundStyle(piece.color == .white ? Color.black : Color(white: 0.12))
        }
        .font(font)
        .offset(y: size * 0.04)
        .shadow(color: .black.opacity(0.35), radius: size * 0.02, y: size * 0.02)
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/// A user-drawn annotation: an arrow, or a circle when `from == to`.
struct BoardShape: Hashable {
    enum Brush: Hashable {
        case green, red, blue, yellow

        var color: Color {
            switch self {
            case .green: return Color(hex: 0x15781B)
            case .red: return Color(hex: 0x882020)
            case .blue: return Color(hex: 0x003088)
            case .yellow: return Color(hex: 0xE68F00)
            }
        }

        init(_ flags: NSEvent.ModifierFlags) {
            let shift = flags.contains(.shift), alt = flags.contains(.option) || flags.contains(.command)
            switch (shift, alt) {
            case (true, true): self = .yellow
            case (true, false): self = .red
            case (false, true): self = .blue
            default: self = .green
            }
        }
    }

    let from: Square
    let to: Square
    let brush: Brush
}

/// A badge drawn in the corner of a square (used by game review: ??, ?, !?, ✓).
struct SquareBadge: Equatable {
    let square: Square
    let symbol: String
    let color: Color
}

struct BoardView: View {
    let position: Position
    var orientation: PieceColor = .white
    var lastMove: Move? = nil
    /// The color the user may move now, or nil for a read-only board.
    var movable: PieceColor? = nil
    /// The color that may queue a premove while it is the opponent's turn.
    var premoveColor: PieceColor? = nil
    var premove: Move? = nil
    var hint: Square? = nil
    var arrows: [Move] = []
    var badge: SquareBadge? = nil
    var onMove: ((Move) -> Void)? = nil
    var onPremove: ((Move?) -> Void)? = nil

    @AppStorage(Prefs.boardTheme) private var themeName = BoardTheme.brown.rawValue
    @AppStorage(Prefs.coordinates) private var showCoordinates = true
    @AppStorage(Prefs.showLegalMoves) private var showLegalMoves = true
    @AppStorage(Prefs.animateMoves) private var animateMoves = true
    @AppStorage(Prefs.autoQueen) private var autoQueen = false

    @State private var sprites: [PieceSprite] = []
    @State private var nextSpriteID = 0
    @State private var skipAnimationTo: Square?

    @State private var selected: Square?
    @State private var dragFrom: Square?
    @State private var dragPoint: CGPoint?
    @State private var dragWasSelected = false
    @State private var gestureActive = false
    @State private var promotion: PromotionRequest?

    @State private var shapes: [BoardShape] = []
    @State private var drawing: BoardShape?

    private struct PromotionRequest: Equatable { let from: Square; let to: Square }

    struct PieceSprite: Identifiable, Equatable {
        let id: Int
        var piece: Piece
        var square: Square
    }

    private var theme: BoardTheme { BoardTheme(rawValue: themeName) ?? .brown }

    var body: some View {
        GeometryReader { geo in
            let size = floor(min(geo.size.width, geo.size.height))
            let s = size / 8
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in drawBoard(ctx, s) }

                ForEach(sprites) { sprite in
                    PieceView(piece: sprite.piece, size: s)
                        .position(center(sprite.square, s))
                        .opacity(sprite.square == dragFrom && dragPoint != nil ? 0 : 1)
                }

                Canvas { ctx, _ in drawShapes(ctx, s) }
                    .allowsHitTesting(false)

                if let badge {
                    let c = center(badge.square, s)
                    Text(badge.symbol)
                        .font(.system(size: s * 0.2, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: s * 0.36, height: s * 0.36)
                        .background(Circle().fill(badge.color).shadow(radius: 1))
                        .position(x: c.x + s * 0.4, y: c.y - s * 0.4)
                        .allowsHitTesting(false)
                }

                if let from = dragFrom, let pt = dragPoint, let piece = position.board[from] {
                    PieceView(piece: piece, size: s * 1.15)
                        .position(pt)
                }

                if let promo = promotion {
                    promotionOverlay(promo, s)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .gesture(dragGesture(s), including: promotion == nil ? .all : .subviews)
            .overlay {
                RightMouseCatcher(
                    onDown: { pt, flags in
                        guard let sq = square(at: pt, s) else { return }
                        drawing = BoardShape(from: sq, to: sq, brush: .init(flags))
                    },
                    onDrag: { pt in
                        guard let d = drawing, let sq = square(at: pt, s) else { return }
                        drawing = BoardShape(from: d.from, to: sq, brush: d.brush)
                    },
                    onUp: { _ in
                        guard let d = drawing else { return }
                        drawing = nil
                        toggleShape(d)
                    })
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { syncSprites(from: nil, to: position, animated: false) }
        .onChange(of: position) { old, new in
            let animate = animateMoves && skipAnimationTo == nil
            skipAnimationTo = nil
            syncSprites(from: old, to: new, animated: animate)
            selected = nil
            promotion = nil
            dragFrom = nil
            dragPoint = nil
            shapes = []
        }
        .onChange(of: movable) { selected = nil }
    }

    // MARK: Sprites (stable piece identities, so moves can animate)

    private func syncSprites(from old: Position?, to new: Position, animated: Bool) {
        var bySquare: [Square: PieceSprite] = [:]
        for sp in sprites { bySquare[sp.square] = sp }
        var nextID = nextSpriteID
        var moved = false

        if let old, let m = lastMove, old.board != new.board, old.applying(m).board == new.board,
           var sprite = bySquare[m.from] {
            bySquare[m.from] = nil
            if let p = old.board[m.from], p.kind == .pawn, Sq.file(m.from) != Sq.file(m.to), old.board[m.to] == nil {
                bySquare[m.to + (p.color == .white ? -8 : 8)] = nil  // en passant
            }
            // Castling (standard or Chess960): the king lands on g/c and the rook beside it.
            var kingTo = m.to
            if let castle = old.castlingSide(of: m) {
                let base = Sq.rank(m.from) * 8
                kingTo = base + (castle.kingSide ? 6 : 2)
                if var rook = bySquare[castle.rook], castle.rook != m.from {
                    bySquare[castle.rook] = nil
                    rook.square = base + (castle.kingSide ? 5 : 3)
                    bySquare[rook.square] = rook
                }
            }
            sprite.square = kingTo
            if let p = new.board[kingTo] { sprite.piece = p }
            bySquare[kingTo] = sprite
            moved = true
        }

        // Reconcile with the target board (handles jumps, takebacks and new games).
        var result: [PieceSprite] = []
        for sq in 0..<64 {
            guard let piece = new.board[sq] else { continue }
            if let sp = bySquare[sq], sp.piece == piece {
                result.append(sp)
            } else {
                nextID += 1
                result.append(PieceSprite(id: nextID, piece: piece, square: sq))
            }
        }
        nextSpriteID = nextID
        if animated && moved {
            withAnimation(.easeOut(duration: 0.17)) { sprites = result }
        } else {
            sprites = result
        }
    }

    // MARK: Geometry

    private func center(_ sq: Square, _ s: CGFloat) -> CGPoint {
        let col = orientation == .white ? Sq.file(sq) : 7 - Sq.file(sq)
        let row = orientation == .white ? 7 - Sq.rank(sq) : Sq.rank(sq)
        return CGPoint(x: (CGFloat(col) + 0.5) * s, y: (CGFloat(row) + 0.5) * s)
    }

    private func rect(_ sq: Square, _ s: CGFloat) -> CGRect {
        let c = center(sq, s)
        return CGRect(x: c.x - s / 2, y: c.y - s / 2, width: s, height: s)
    }

    private func square(at p: CGPoint, _ s: CGFloat) -> Square? {
        let col = Int(floor(p.x / s)), row = Int(floor(p.y / s))
        guard (0..<8).contains(col), (0..<8).contains(row) else { return nil }
        let f = orientation == .white ? col : 7 - col
        let r = orientation == .white ? 7 - row : row
        return r * 8 + f
    }

    // MARK: Drawing

    private func drawBoard(_ ctx: GraphicsContext, _ s: CGFloat) {
        for sq in 0..<64 {
            ctx.fill(Path(rect(sq, s)), with: .color(Sq.isLight(sq) ? theme.light : theme.dark))
        }
        if let m = lastMove {
            for sq in [m.from, m.to] {
                ctx.fill(Path(rect(sq, s)), with: .color(Color(hex: 0x9BC700, opacity: 0.41)))
            }
        }
        if let pm = premove {
            for sq in [pm.from, pm.to] {
                ctx.fill(Path(rect(sq, s)), with: .color(Color(hex: 0x141E55, opacity: 0.45)))
            }
        }
        let active = selected ?? dragFrom
        if let sel = active {
            ctx.fill(Path(rect(sel, s)), with: .color(Color(hex: 0x14551E, opacity: 0.5)))
        }
        if let h = hint {
            ctx.fill(Path(rect(h, s)), with: .color(Color(hex: 0x3692E7, opacity: 0.55)))
        }
        if position.isCheck, let k = position.kingSquare(position.turn) {
            let r = rect(k, s)
            ctx.fill(Path(r), with: .radialGradient(
                Gradient(colors: [Color(hex: 0xFF0000), Color(hex: 0xE70000, opacity: 0.9), Color(hex: 0xA90000, opacity: 0)]),
                center: CGPoint(x: r.midX, y: r.midY), startRadius: 0, endRadius: s * 0.62))
        }
        if let sel = active, showLegalMoves {
            let isPremove = canPremove(from: sel)
            let dot = isPremove ? Color(hex: 0x141E55, opacity: 0.45) : Color(hex: 0x14551E, opacity: 0.5)
            for t in destinations(from: sel) {
                let r = rect(t, s)
                if position.board[t] != nil {
                    ctx.stroke(Path(ellipseIn: r.insetBy(dx: s * 0.05, dy: s * 0.05)), with: .color(dot), lineWidth: s * 0.08)
                } else {
                    ctx.fill(Path(ellipseIn: r.insetBy(dx: s * 0.37, dy: s * 0.37)), with: .color(dot))
                }
            }
        }
        if showCoordinates {
            let files = Array("abcdefgh")
            for i in 0..<8 {
                let fileIdx = orientation == .white ? i : 7 - i
                let bottomSq = (orientation == .white ? 0 : 7) * 8 + fileIdx
                let fileText = Text(String(files[fileIdx]))
                    .font(.system(size: s * 0.17, weight: .bold))
                    .foregroundColor(Sq.isLight(bottomSq) ? theme.dark : theme.light)
                ctx.draw(fileText, at: CGPoint(x: CGFloat(i + 1) * s - s * 0.09, y: 8 * s - s * 0.12), anchor: .center)

                let rankIdx = orientation == .white ? 7 - i : i
                let leftSq = rankIdx * 8 + (orientation == .white ? 0 : 7)
                let rankText = Text("\(rankIdx + 1)")
                    .font(.system(size: s * 0.17, weight: .bold))
                    .foregroundColor(Sq.isLight(leftSq) ? theme.dark : theme.light)
                ctx.draw(rankText, at: CGPoint(x: s * 0.09, y: CGFloat(i) * s + s * 0.13), anchor: .center)
            }
        }
    }

    private func drawShapes(_ ctx: GraphicsContext, _ s: CGFloat) {
        for (i, m) in arrows.enumerated().reversed() {
            drawArrow(ctx, s, from: m.from, to: m.to, color: Color(hex: 0x15781B, opacity: i == 0 ? 0.8 : 0.4),
                      width: s * (i == 0 ? 0.16 : 0.12))
        }
        var all = shapes
        if let d = drawing { all.append(d) }
        for shape in all {
            let color = shape.brush.color.opacity(shape == drawing ? 0.5 : 0.8)
            if shape.from == shape.to {
                let r = rect(shape.from, s).insetBy(dx: s * 0.06, dy: s * 0.06)
                ctx.stroke(Path(ellipseIn: r), with: .color(color), lineWidth: s * 0.07)
            } else {
                drawArrow(ctx, s, from: shape.from, to: shape.to, color: color, width: s * 0.16)
            }
        }
    }

    private func drawArrow(_ ctx: GraphicsContext, _ s: CGFloat, from: Square, to: Square, color: Color, width: CGFloat) {
        let a = center(from, s), b = center(to, s)
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 0 else { return }
        let ux = dx / len, uy = dy / len
        let head = s * 0.4
        let tip = CGPoint(x: b.x - ux * s * 0.1, y: b.y - uy * s * 0.1)
        let base = CGPoint(x: tip.x - ux * head, y: tip.y - uy * head)
        var shaft = Path()
        shaft.move(to: a)
        shaft.addLine(to: base)
        ctx.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        var tri = Path()
        tri.move(to: tip)
        tri.addLine(to: CGPoint(x: base.x - uy * head * 0.55, y: base.y + ux * head * 0.55))
        tri.addLine(to: CGPoint(x: base.x + uy * head * 0.55, y: base.y - ux * head * 0.55))
        tri.closeSubpath()
        ctx.fill(tri, with: .color(color))
    }

    private func toggleShape(_ shape: BoardShape) {
        if let i = shapes.firstIndex(where: { $0.from == shape.from && $0.to == shape.to }) {
            let existing = shapes.remove(at: i)
            if existing.brush != shape.brush { shapes.append(shape) }
        } else {
            shapes.append(shape)
        }
    }

    // MARK: Interaction

    private func canMove(from sq: Square) -> Bool {
        guard onMove != nil, let movable, let p = position.board[sq] else { return false }
        return p.color == movable && position.turn == movable
    }

    private func canPremove(from sq: Square) -> Bool {
        guard onPremove != nil, let premoveColor, let p = position.board[sq] else { return false }
        return p.color == premoveColor && position.turn != premoveColor
    }

    private func destinations(from sq: Square) -> [Square] {
        if canMove(from: sq) {
            var targets = Set<Square>()
            for m in position.legalMoves(from: sq) {
                targets.insert(m.to)
                // Chess960: the king's landing square works as well as clicking the rook.
                if position.chess960, let castle = position.castlingSide(of: m) {
                    targets.insert(Sq.rank(sq) * 8 + (castle.kingSide ? 6 : 2))
                }
            }
            return Array(targets)
        }
        if canPremove(from: sq) { return position.premoveDestinations(from: sq) }
        return []
    }

    private func dragGesture(_ s: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if !gestureActive {
                    gestureActive = true
                    shapes = []
                    if let sq = square(at: v.startLocation, s), canMove(from: sq) || canPremove(from: sq) {
                        dragFrom = sq
                        dragWasSelected = selected == sq
                        selected = sq
                    }
                }
                if dragFrom != nil, hypot(v.translation.width, v.translation.height) > 4 {
                    dragPoint = v.location
                }
            }
            .onEnded { v in
                gestureActive = false
                let target = square(at: v.location, s)
                let from = dragFrom
                let wasDrag = dragPoint != nil
                dragFrom = nil
                dragPoint = nil
                if let from {
                    if let t = target, t != from {
                        tryMove(from, t, dragged: wasDrag)
                    } else if dragWasSelected {
                        selected = nil
                    }
                    return
                }
                if let sel = selected, let t = target, destinations(from: sel).contains(t) {
                    tryMove(sel, t, dragged: false)
                } else {
                    selected = nil
                    if premove != nil { onPremove?(nil) }
                }
            }
    }

    private func tryMove(_ from: Square, _ to: Square, dragged: Bool) {
        selected = nil
        if canPremove(from: from) {
            guard position.premoveDestinations(from: from).contains(to), let p = position.board[from] else { return }
            let lastRank = p.color == .white ? 7 : 0
            let promo: PieceKind? = p.kind == .pawn && Sq.rank(to) == lastRank ? .queen : nil
            onPremove?(Move(from: from, to: to, promotion: promo))
            return
        }
        var candidates = position.legalMoves(from: from).filter { $0.to == to }
        if candidates.isEmpty, let alias = position.move(uci: Sq.name(from) + Sq.name(to)) { candidates = [alias] }
        guard let first = candidates.first else { return }
        if candidates.count > 1 {
            if autoQueen, let q = candidates.first(where: { $0.promotion == .queen }) {
                if dragged { skipAnimationTo = to }
                onMove?(q)
            } else {
                promotion = PromotionRequest(from: from, to: to)
            }
        } else {
            if dragged { skipAnimationTo = to }
            onMove?(first)
        }
    }

    @ViewBuilder
    private func promotionOverlay(_ req: PromotionRequest, _ s: CGFloat) -> some View {
        let color = position.board[req.from]?.color ?? .white
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.4)
                .contentShape(Rectangle())
                .onTapGesture { promotion = nil }
            ForEach(Array(PieceKind.promotionKinds.enumerated()), id: \.offset) { i, kind in
                let r = Sq.rank(req.to) == 7 ? 7 - i : i
                let sq = r * 8 + Sq.file(req.to)
                Button {
                    promotion = nil
                    onMove?(Move(from: req.from, to: req.to, promotion: kind))
                } label: {
                    ZStack {
                        Circle().fill(Color(white: 0.92))
                        PieceView(piece: Piece(kind, color), size: s * 0.9)
                    }
                    .frame(width: s, height: s)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(center(sq, s))
            }
        }
    }
}

/// Catches right-mouse events for drawing arrows while letting left clicks reach SwiftUI.
struct RightMouseCatcher: NSViewRepresentable {
    var onDown: (CGPoint, NSEvent.ModifierFlags) -> Void
    var onDrag: (CGPoint) -> Void
    var onUp: (CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onDown = onDown
        view.onDrag = onDrag
        view.onUp = onUp
    }

    final class CatcherView: NSView {
        var onDown: ((CGPoint, NSEvent.ModifierFlags) -> Void)?
        var onDrag: ((CGPoint) -> Void)?
        var onUp: ((CGPoint) -> Void)?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let type = NSApp.currentEvent?.type,
                  [.rightMouseDown, .rightMouseDragged, .rightMouseUp].contains(type) else { return nil }
            return super.hitTest(point)
        }

        override func rightMouseDown(with event: NSEvent) {
            onDown?(convert(event.locationInWindow, from: nil), event.modifierFlags)
        }

        override func rightMouseDragged(with event: NSEvent) {
            onDrag?(convert(event.locationInWindow, from: nil))
        }

        override func rightMouseUp(with event: NSEvent) {
            onUp?(convert(event.locationInWindow, from: nil))
        }

        override func menu(for event: NSEvent) -> NSMenu? { nil }
    }
}
