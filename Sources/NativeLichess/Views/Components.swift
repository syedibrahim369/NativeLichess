import ChessCore
import SwiftUI

/// Two-column move list (1. e4 e5 / 2. Nf3 ...) with click-to-jump.
struct MoveListView: View {
    let line: GameLine
    let currentPly: Int
    var judgements: [MoveJudgement?]? = nil
    var onSelect: (Int) -> Void

    private struct Row: Identifiable {
        let number: Int
        let white: Int?
        let black: Int?
        var id: Int { number }
    }

    private var rows: [Row] {
        let offset = line.initial.turn == .black ? 1 : 0
        let total = line.count + offset
        let startNumber = line.initial.fullmoveNumber
        return stride(from: 0, to: total, by: 2).map { k in
            let w = k - offset
            let b = k + 1 - offset
            return Row(number: startNumber + k / 2,
                       white: w >= 0 && w < line.count ? w : nil,
                       black: b < line.count ? b : nil)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 0) {
                            Text("\(row.number)")
                                .foregroundStyle(.secondary)
                                .frame(width: 36, alignment: .center)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.05))
                            cell(row.white, placeholder: row.white == nil)
                            cell(row.black, placeholder: false)
                        }
                        .id(row.number)
                    }
                    if line.count == 0 {
                        Text("No moves yet")
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                }
                .font(.system(.body, design: .default).monospacedDigit())
            }
            .onChange(of: currentPly) { scroll(proxy) }
            .onAppear { scroll(proxy) }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        let offset = line.initial.turn == .black ? 1 : 0
        let idx = max(0, currentPly - 1 + offset)
        proxy.scrollTo(line.initial.fullmoveNumber + idx / 2, anchor: .center)
    }

    @ViewBuilder
    private func cell(_ index: Int?, placeholder: Bool) -> some View {
        if let index {
            let active = currentPly == index + 1
            Button { onSelect(index + 1) } label: {
                HStack(spacing: 3) {
                    Text(line.sans[index])
                        .fontWeight(active ? .semibold : .regular)
                    if let j = judgements?[safe: index] ?? nil, j.isError {
                        Text(j.symbol).font(.caption.weight(.heavy)).foregroundStyle(j.color)
                    }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(active ? Color.accentColor.opacity(0.3) : Color.clear)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text(placeholder ? "…" : "")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
        }
    }
}

/// ⏮ ◀ ▶ ⏭ controls with arrow-key shortcuts.
struct NavigationControls: View {
    let ply: Int
    let count: Int
    var onGo: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            navButton("First move", "backward.end.fill", to: 0, key: .upArrow, disabled: ply == 0)
            navButton("Previous move", "chevron.backward", to: ply - 1, key: .leftArrow, disabled: ply == 0)
            navButton("Next move", "chevron.forward", to: ply + 1, key: .rightArrow, disabled: ply >= count)
            navButton("Last move", "forward.end.fill", to: count, key: .downArrow, disabled: ply >= count)
        }
        .controlSize(.large)
    }

    private func navButton(_ label: String, _ icon: String, to target: Int, key: KeyEquivalent, disabled: Bool) -> some View {
        Button { onGo(target) } label: {
            Image(systemName: icon).frame(maxWidth: .infinity)
        }
        .accessibilityLabel(label)
        .help(label)
        .keyboardShortcut(key, modifiers: [])
        .disabled(disabled)
    }
}

struct EvalBar: View {
    let share: Double  // 0...1 for White
    var orientation: PieceColor = .white

    var body: some View {
        GeometryReader { geo in
            let whiteHeight = geo.size.height * min(max(share, 0), 1)
            ZStack(alignment: orientation == .white ? .bottom : .top) {
                Rectangle().fill(Color(white: 0.25))
                Rectangle().fill(Color(white: 0.95)).frame(height: whiteHeight)
                Rectangle().fill(Color.red.opacity(0.6)).frame(height: 1)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .animation(.easeInOut(duration: 0.3), value: share)
        }
        .frame(width: 14)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}

struct TitleBadge: View {
    let title: String?
    var body: some View {
        if let title, !title.isEmpty {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(title == "BOT" ? Color.purple : Color.orange)
        }
    }
}

/// A player's name, rating and clock, shown above/below the board.
/// Pieces one side is up compared with the other, and its lead in points.
struct MaterialEdge: Hashable {
    var pieces: [PieceKind] = []
    var points = 0

    private static let order: [PieceKind] = [.queen, .rook, .bishop, .knight, .pawn]
    private static let value: [PieceKind: Int] = [.queen: 9, .rook: 5, .bishop: 3, .knight: 3, .pawn: 1]

    /// The edge for `color` in `position`: the opponent's pieces it has taken on balance.
    static func of(_ color: PieceColor, in position: Position) -> MaterialEdge {
        var mine: [PieceKind: Int] = [:], theirs: [PieceKind: Int] = [:]
        for case let piece? in position.board where piece.kind != .king {
            if piece.color == color { mine[piece.kind, default: 0] += 1 } else { theirs[piece.kind, default: 0] += 1 }
        }
        var edge = MaterialEdge()
        var total = 0
        for kind in order {
            let diff = (mine[kind] ?? 0) - (theirs[kind] ?? 0)
            if diff > 0 { edge.pieces += Array(repeating: kind, count: diff) }
            total += diff * (value[kind] ?? 0)
        }
        edge.points = max(0, total)
        return edge
    }
}

struct MaterialView: View {
    let edge: MaterialEdge
    let color: PieceColor

    var body: some View {
        HStack(spacing: 4) {
            // Grey silhouettes read on light and dark bars alike.
            HStack(spacing: -5) {
                ForEach(Array(edge.pieces.enumerated()), id: \.offset) { _, kind in
                    Text(PieceView.filled[kind]! + "\u{FE0E}")
                        .font(.custom("Apple Symbols", size: 20))
                        .foregroundStyle(.secondary)
                }
            }
            if edge.points > 0 {
                Text("+\(edge.points)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(edge.points > 0 ? "Up \(edge.points) points" : "")
    }
}

struct PlayerBar: View {
    let name: String
    var title: String? = nil
    var rating: Int? = nil
    var ratingDiff: Int? = nil
    var color: PieceColor = .white
    var secondsLeft: ((Date) -> Double?)? = nil
    var clockActive = false
    var onTapName: (() -> Void)? = nil
    /// The position to count material in; nil hides the material count.
    var position: Position? = nil
    @AppStorage(Prefs.materialDiff) private var showMaterial = true

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color == .white ? Color.white : Color.black)
                .overlay(Circle().stroke(Color.secondary.opacity(0.6), lineWidth: 1))
                .frame(width: 12, height: 12)
            TitleBadge(title: title)
            Group {
                if let onTapName {
                    Button(name, action: onTapName).buttonStyle(.link)
                } else {
                    Text(name)
                }
            }
            .font(.headline)
            .lineLimit(1)
            if let rating {
                Text("\(rating)").foregroundStyle(.secondary).monospacedDigit()
            }
            if let ratingDiff {
                Text(ratingDiff >= 0 ? "+\(ratingDiff)" : "\(ratingDiff)")
                    .foregroundStyle(ratingDiff >= 0 ? .green : .red)
                    .font(.callout.monospacedDigit())
            }
            if showMaterial, let position {
                MaterialView(edge: .of(color, in: position), color: color)
            }
            Spacer(minLength: 8)
            if let secondsLeft {
                ClockView(secondsLeft: secondsLeft, active: clockActive)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ClockView: View {
    let secondsLeft: (Date) -> Double?
    let active: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: active ? 0.1 : 60)) { ctx in
            if let secs = secondsLeft(ctx.date) {
                Text(Self.format(secs))
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .foregroundStyle(active ? (secs < 10 ? Color.white : Color.primary) : Color.secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(active ? (secs < 10 ? Color.red.opacity(0.8) : Color.accentColor.opacity(0.25)) : Color.primary.opacity(0.06))
                    )
            }
        }
    }

    static func format(_ secs: Double) -> String {
        if secs > 60 * 60 * 24 { return "∞" }
        if secs >= 3600 {
            let s = Int(secs)
            return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
        }
        if secs < 10 {
            return String(format: "0:%04.1f", secs)
        }
        let s = Int(secs.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Lays out a board with a side panel, keeping the board as large as possible.
struct BoardLayout<Board: View, Side: View>: View {
    @ViewBuilder var board: Board
    @ViewBuilder var side: Side

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            board
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            side
                .frame(width: 320)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(20)
    }
}

struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let retry { Button("Retry", action: retry) }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
    }
}

struct SignInPrompt: View {
    @Environment(AccountStore.self) private var account
    var message = "Sign in with your Lichess account to play games."

    var body: some View {
        ContentUnavailableView {
            Label("Sign in to Lichess", systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(message)
        } actions: {
            Button {
                account.login()
            } label: {
                Text(account.isWorking ? "Signing in…" : "Sign in with Lichess")
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(account.isWorking)
            if let e = account.error {
                Text(e).foregroundStyle(.red).font(.callout)
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Type a move instead of dragging: SAN ("Nf3", "exd5", "O-O"), lower-case ("nf3", "oo")
/// or UCI ("g1f3"). Press Return to play it.
struct MoveInputField: View {
    let position: Position
    var enabled = true
    let onMove: (Move) -> Void
    @State private var text = ""
    @State private var invalid = false

    var body: some View {
        TextField("Type a move: e4, Nf3, O-O…", text: $text)
            .textFieldStyle(.roundedBorder)
            .font(.body.monospaced())
            .disabled(!enabled)
            .onSubmit(submit)
            .onChange(of: text) { invalid = false }
            .overlay(alignment: .trailing) {
                if invalid {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.red).padding(.trailing, 6)
                        .accessibilityLabel("Not a legal move")
                }
            }
            .help("Type a move and press Return. Lower-case and UCI (g1f3) work too.")
            .accessibilityLabel("Move input")
    }

    private func submit() {
        guard let move = Self.parse(text, in: position) else {
            invalid = !text.isEmpty
            if invalid { NSSound.beep() }
            return
        }
        text = ""
        onMove(move)
    }

    static func parse(_ raw: String, in position: Position) -> Move? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let castle = t.lowercased().filter { $0 != "-" }
        if castle == "oo" || castle == "00" { return position.move(san: "O-O") }
        if castle == "ooo" || castle == "000" { return position.move(san: "O-O-O") }
        if let m = position.move(san: t) { return m }
        if let m = position.move(uci: t.lowercased()) { return m }
        // "nf3" → "Nf3". A lone "b" file move ("b4", "bxc3") was already tried as a pawn move.
        if let f = t.first, f.isLowercase, "nbrqk".contains(f) {
            return position.move(san: f.uppercased() + t.dropFirst())
        }
        return nil
    }
}
