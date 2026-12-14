import ChessCore
import SwiftUI

enum BoardTheme: String, CaseIterable, Identifiable {
    case brown, blue, green, gray, purple

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    var light: Color {
        switch self {
        case .brown: return Color(hex: 0xF0D9B5)
        case .blue: return Color(hex: 0xDEE3E6)
        case .green: return Color(hex: 0xFFFFDD)
        case .gray: return Color(hex: 0xDCDCDC)
        case .purple: return Color(hex: 0xE6E0F0)
        }
    }

    var dark: Color {
        switch self {
        case .brown: return Color(hex: 0xB58863)
        case .blue: return Color(hex: 0x8CA2AD)
        case .green: return Color(hex: 0x86A666)
        case .gray: return Color(hex: 0x8F8F8F)
        case .purple: return Color(hex: 0x9F90B0)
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
struct PieceView: View {
    let piece: Piece
    let size: CGFloat

    private static let filled: [PieceKind: String] = [
        .king: "\u{265A}", .queen: "\u{265B}", .rook: "\u{265C}",
        .bishop: "\u{265D}", .knight: "\u{265E}", .pawn: "\u{265F}",
    ]
    private static let outline: [PieceKind: String] = [
        .king: "\u{2654}", .queen: "\u{2655}", .rook: "\u{2656}",
        .bishop: "\u{2657}", .knight: "\u{2658}", .pawn: "\u{2659}",
    ]

    var body: some View {
        let font = Font.custom("Apple Symbols", size: size * 0.98)
        ZStack {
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

struct BoardView: View {
    let position: Position
    var orientation: PieceColor = .white
    var lastMove: Move? = nil
    /// The color the user may move, or nil for a read-only board.
    var movable: PieceColor? = nil
    var hint: Square? = nil
    var arrows: [Move] = []
    var onMove: ((Move) -> Void)? = nil

    @AppStorage(Prefs.boardTheme) private var themeName = BoardTheme.brown.rawValue
    @AppStorage(Prefs.coordinates) private var showCoordinates = true

    @State private var selected: Square?
    @State private var dragFrom: Square?
    @State private var dragPoint: CGPoint?
    @State private var dragWasSelected = false
    @State private var gestureActive = false
    @State private var promotion: PromotionRequest?

    private struct PromotionRequest: Equatable { let from: Square; let to: Square }

    private var theme: BoardTheme { BoardTheme(rawValue: themeName) ?? .brown }

    var body: some View {
        GeometryReader { geo in
            let size = floor(min(geo.size.width, geo.size.height))
            let s = size / 8
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in drawBoard(ctx, s) }

                ForEach(occupiedSquares, id: \.self) { sq in
                    if let piece = position.board[sq], !(sq == dragFrom && dragPoint != nil) {
                        PieceView(piece: piece, size: s)
                            .position(center(sq, s))
                    }
                }

                if !arrows.isEmpty {
                    Canvas { ctx, _ in drawArrows(ctx, s) }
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
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .contentShape(Rectangle())
            .gesture(dragGesture(s), including: promotion == nil ? .all : .subviews)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: position) {
            selected = nil
            promotion = nil
            dragFrom = nil
            dragPoint = nil
        }
        .onChange(of: movable) { selected = nil }
    }

    private var occupiedSquares: [Square] {
        (0..<64).filter { position.board[$0] != nil }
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
        if let sel = selected ?? dragFrom {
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
        if let sel = selected ?? dragFrom {
            let dot = Color(hex: 0x14551E, opacity: 0.5)
            for m in Set(position.legalMoves(from: sel).map(\.to)) {
                let r = rect(m, s)
                if position.board[m] != nil {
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

    private func drawArrows(_ ctx: GraphicsContext, _ s: CGFloat) {
        for (i, m) in arrows.enumerated().reversed() {
            let a = center(m.from, s), b = center(m.to, s)
            let dx = b.x - a.x, dy = b.y - a.y
            let len = hypot(dx, dy)
            guard len > 0 else { continue }
            let ux = dx / len, uy = dy / len
            let head = s * 0.4
            let tip = CGPoint(x: b.x - ux * s * 0.1, y: b.y - uy * s * 0.1)
            let base = CGPoint(x: tip.x - ux * head, y: tip.y - uy * head)
            let color = Color(hex: 0x15781B, opacity: i == 0 ? 0.8 : 0.4)
            var shaft = Path()
            shaft.move(to: a)
            shaft.addLine(to: base)
            ctx.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: s * (i == 0 ? 0.16 : 0.12), lineCap: .round))
            var tri = Path()
            tri.move(to: tip)
            tri.addLine(to: CGPoint(x: base.x - uy * head * 0.55, y: base.y + ux * head * 0.55))
            tri.addLine(to: CGPoint(x: base.x + uy * head * 0.55, y: base.y - ux * head * 0.55))
            tri.closeSubpath()
            ctx.fill(tri, with: .color(color))
        }
    }

    // MARK: Interaction

    private func canMove(from sq: Square) -> Bool {
        guard onMove != nil, let movable, let p = position.board[sq] else { return false }
        return p.color == movable && position.turn == movable
    }

    private func dragGesture(_ s: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if !gestureActive {
                    gestureActive = true
                    if let sq = square(at: v.startLocation, s), canMove(from: sq) {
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
                dragFrom = nil
                dragPoint = nil
                if let from {
                    if let t = target, t != from {
                        tryMove(from, t)
                    } else if dragWasSelected {
                        selected = nil
                    }
                    return
                }
                if let sel = selected, let t = target, position.legalMoves(from: sel).contains(where: { $0.to == t }) {
                    tryMove(sel, t)
                } else {
                    selected = nil
                }
            }
    }

    private func tryMove(_ from: Square, _ to: Square) {
        let candidates = position.legalMoves(from: from).filter { $0.to == to }
        selected = nil
        guard let first = candidates.first else { return }
        if candidates.count > 1 {
            promotion = PromotionRequest(from: from, to: to)
        } else {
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
