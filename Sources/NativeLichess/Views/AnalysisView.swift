import AppKit
import Charts
import ChessCore
import SwiftUI

struct AnalysisView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.cloudEval) private var evalEnabled = true
    @State private var showImport = false
    @State private var importText = ""
    @State private var importError = false

    private var model: AnalysisModel { app.analysis }
    /// Engine help is off while you have a live game in progress (fair play).
    private var engineLocked: Bool { app.liveGameInProgress }
    private var showEval: Bool { evalEnabled && !engineLocked }

    var body: some View {
        BoardLayout {
            HStack(spacing: 10) {
                if showEval || model.review != nil {
                    EvalBar(share: evalShare, orientation: model.orientation)
                }
                BoardView(position: model.position,
                          orientation: model.orientation,
                          lastMove: model.lastMove,
                          movable: model.position.turn,
                          arrows: (showEval || model.review != nil) && !engineLocked ? bestArrows : [],
                          badge: badge,
                          onMove: { model.play($0) })
            }
        } side: {
            VStack(alignment: .leading, spacing: 12) {
                if let title = model.title {
                    Text(title).font(.headline).lineLimit(2)
                }
                if engineLocked {
                    Label("Engine analysis is off while you have a game in progress.", systemImage: "lock.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let outcome = model.position.outcome {
                    Label(outcome.description, systemImage: "flag.checkered")
                        .font(.callout.weight(.semibold))
                }
                if model.review != nil || model.reviewError != nil {
                    ReviewPanel(model: model)
                } else if showEval {
                    evalPanel
                }
                MoveListView(line: model.line, currentPly: model.ply,
                             judgements: model.review?.judgements) { model.go(to: $0) }
                    .frame(maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                NavigationControls(ply: model.ply, count: model.line.count) { model.go(to: $0) }
            }
        }
        .navigationTitle("Analysis Board")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    if model.review != nil { model.cancelReview() } else { model.startReview() }
                } label: {
                    Label(model.review != nil ? "Close Review" : "Review Game",
                          systemImage: model.review != nil ? "xmark.circle" : "chart.xyaxis.line")
                }
                .disabled(model.review == nil && (model.line.count == 0 || engineLocked || !StockfishEngine.isAvailable))
                .help(StockfishEngine.isAvailable ? "Review every move with Stockfish" : "Stockfish isn't available")
                Toggle(isOn: $evalEnabled) {
                    Label("Cloud Eval", systemImage: "cpu")
                }
                .disabled(engineLocked)
                .help("Show Lichess cloud evaluation")
                Button { model.orientation = model.orientation.opposite } label: {
                    Label("Flip Board", systemImage: "arrow.up.arrow.down")
                }
                .keyboardShortcut("f", modifiers: [])
                .help("Flip board (F)")
                Menu {
                    Button("Copy FEN") { copy(model.position.fen) }
                    Button("Copy PGN") { copy(model.line.pgn()) }
                    Divider()
                    Button("Import FEN or PGN…") { importText = ""; showImport = true }
                    Button("New Board") { model.reset() }
                    Divider()
                    Button("Open on lichess.org") {
                        let fen = model.position.fen.replacingOccurrences(of: " ", with: "_")
                        if let url = URL(string: "https://lichess.org/analysis/\(fen)") { NSWorkspace.shared.open(url) }
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .task(id: showEval && model.review == nil ? model.position.fen : "") {
            if showEval && model.review == nil { await model.fetchEval() }
        }
        .onChange(of: engineLocked) { if engineLocked { model.cancelReview() } }
        .sheet(isPresented: $showImport) { importSheet }
    }

    private var currentEval: CloudEval? {
        model.evalFEN == model.position.fen ? model.eval : nil
    }

    private var evalShare: Double {
        if let review = model.review, model.ply < review.evals.count, let e = review.evals[model.ply] {
            return 0.5 + 0.5 * e.winningChances
        }
        guard showEval, let pv = currentEval?.pvs.first else { return 0.5 }
        return EvalMath.whiteShare(cp: pv.cp, mate: pv.mate)
    }

    private var bestArrows: [Move] {
        if let review = model.review {
            guard model.ply < review.bestMoves.count, let best = review.bestMoves[model.ply],
                  let m = model.position.move(uci: best) else { return [] }
            return [m]
        }
        guard let e = currentEval else { return [] }
        return e.pvs.prefix(2).compactMap { pv in
            pv.moves.split(separator: " ").first.flatMap { model.position.move(uci: String($0)) }
        }
    }

    private var badge: SquareBadge? {
        guard let review = model.review, model.ply > 0, model.ply - 1 < review.judgements.count,
              let j = review.judgements[model.ply - 1], let m = model.lastMove else { return nil }
        return SquareBadge(square: m.to, symbol: j.symbol, color: j.color)
    }

    @ViewBuilder
    private var evalPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let e = currentEval {
                HStack {
                    Text("Cloud analysis").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if let d = e.depth { Text("depth \(d)").font(.caption).foregroundStyle(.secondary) }
                }
                ForEach(Array(e.pvs.enumerated()), id: \.offset) { _, pv in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(EvalMath.label(cp: pv.cp, mate: pv.mate))
                            .font(.callout.monospacedDigit().weight(.bold))
                            .frame(width: 52, alignment: .leading)
                        Text(pvSAN(pv.moves, from: model.position))
                            .font(.callout)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(.secondary)
                    }
                    .onTapGesture {
                        if let first = pv.moves.split(separator: " ").first, let m = model.position.move(uci: String(first)) {
                            model.play(m)
                        }
                    }
                }
            } else if let status = model.evalStatus {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import FEN or PGN").font(.title3.bold())
            TextEditor(text: $importText)
                .font(.system(.body, design: .monospaced))
                .frame(width: 480, height: 200)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            if importError {
                Text("Couldn't read that as a FEN or PGN.").foregroundStyle(.red).font(.callout)
            }
            HStack {
                Spacer()
                Button("Cancel") { showImport = false }.keyboardShortcut(.cancelAction)
                Button("Import") {
                    if model.importText(importText) { showImport = false; importError = false }
                    else { importError = true }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

/// Formats engine moves (UCI) as numbered SAN from a position.
func pvSAN(_ moves: String, from position: Position, limit: Int = 8) -> String {
    var line = GameLine(initial: position)
    for u in moves.split(separator: " ").prefix(limit) {
        if !line.play(uci: String(u)) { break }
    }
    var out: [String] = []
    var num = position.fullmoveNumber
    var white = position.turn == .white
    for (i, san) in line.sans.enumerated() {
        if white { out.append("\(num). \(san)") }
        else { out.append(i == 0 ? "\(num)… \(san)" : san); num += 1 }
        white.toggle()
    }
    return out.joined(separator: " ")
}

/// Accuracy, mistake counts, eval graph and the verdict on the current move.
struct ReviewPanel: View {
    let model: AnalysisModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let review = model.review {
                if !review.isComplete && model.isReviewing {
                    ProgressView(value: review.progress) {
                        Text("Reviewing with Stockfish… \(Int(review.progress * 100))%").font(.caption)
                    }
                }
                HStack(alignment: .top, spacing: 0) {
                    sideSummary(.white, review)
                    Divider().frame(height: 90)
                    sideSummary(.black, review)
                }
                EvalGraph(review: review, ply: model.ply) { model.go(to: $0) }
                    .frame(height: 70)
                verdict(review)
            }
            if let e = model.reviewError {
                Text(e).foregroundStyle(.red).font(.callout)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
    }

    private func sideSummary(_ color: PieceColor, _ review: GameReview) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(color == .white ? Color.white : Color.black)
                    .overlay(Circle().stroke(Color.secondary))
                    .frame(width: 9, height: 9)
                Text(color == .white ? "White" : "Black").font(.caption.weight(.semibold))
            }
            if let acc = review.accuracy(for: color, line: model.line) {
                Text(String(format: "%.1f%%", acc)).font(.title3.bold().monospacedDigit())
                Text("accuracy").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach([MoveJudgement.inaccuracy, .mistake, .blunder], id: \.self) { j in
                let n = review.count(j, for: color, line: model.line)
                HStack(spacing: 4) {
                    Text(j.symbol).font(.caption.bold()).foregroundStyle(j.color).frame(width: 18, alignment: .leading)
                    Text("\(n) \(n == 1 ? j.rawValue : j.plural)").font(.caption)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    @ViewBuilder
    private func verdict(_ review: GameReview) -> some View {
        let ply = model.ply
        if ply > 0, ply - 1 < review.judgements.count, let j = review.judgements[ply - 1] {
            let san = model.line.sans[ply - 1]
            let before = model.line.positions[ply - 1]
            HStack(alignment: .top, spacing: 8) {
                Text(j.symbol)
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(j.color))
                VStack(alignment: .leading, spacing: 2) {
                    Text(j == .best ? "\(san) is the best move" : "\(san) is \(j == .inaccuracy ? "an" : "a") \(j.rawValue)")
                        .font(.callout.weight(.semibold))
                    if j.isError, let best = review.bestMoves[ply - 1], let m = before.move(uci: best) {
                        Text("Best was \(before.san(m))").font(.callout).foregroundStyle(.secondary)
                    }
                    if let e = review.evals[ply] {
                        Text("Evaluation \(e.label)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// White's winning chances across the game; click to jump to a move.
struct EvalGraph: View {
    let review: GameReview
    let ply: Int
    var onSelect: (Int) -> Void

    private struct Point: Identifiable {
        let ply: Int
        let value: Double
        var id: Int { ply }
    }

    var body: some View {
        let points = review.evals.enumerated().compactMap { i, e in e.map { Point(ply: i, value: $0.winningChances) } }
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("Ply", p.ply), yStart: .value("Base", -1), yEnd: .value("Eval", p.value))
                    .foregroundStyle(Color(white: 0.92))
                    .interpolationMethod(.monotone)
            }
            RuleMark(y: .value("Equal", 0)).foregroundStyle(Color.gray.opacity(0.5))
            RuleMark(x: .value("Current", ply)).foregroundStyle(Color.accentColor)
            ForEach(Array(review.judgements.enumerated()), id: \.offset) { i, j in
                if let j, j == .mistake || j == .blunder, let e = review.evals[i + 1] {
                    PointMark(x: .value("Ply", i + 1), y: .value("Eval", e.winningChances))
                        .foregroundStyle(j.color)
                        .symbolSize(28)
                }
            }
        }
        .chartXScale(domain: 0...max(1, review.totalPlies - 1))
        .chartYScale(domain: -1...1)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .background(Color(white: 0.2))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        if let plotFrame = proxy.plotFrame {
                            let x = location.x - geo[plotFrame].origin.x
                            if let value: Double = proxy.value(atX: x) {
                                onSelect(Int(value.rounded()))
                            }
                        }
                    }
            }
        }
    }
}
