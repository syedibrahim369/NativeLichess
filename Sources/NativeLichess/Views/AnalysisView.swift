import AppKit
import ChessCore
import SwiftUI

struct AnalysisView: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.cloudEval) private var evalEnabled = true
    @State private var showImport = false
    @State private var importText = ""
    @State private var importError = false

    private var model: AnalysisModel { app.analysis }

    var body: some View {
        BoardLayout {
            HStack(spacing: 10) {
                if evalEnabled {
                    EvalBar(share: evalShare, orientation: model.orientation)
                }
                BoardView(position: model.position,
                          orientation: model.orientation,
                          lastMove: model.lastMove,
                          movable: model.position.turn,
                          arrows: evalEnabled ? bestArrows : [],
                          onMove: { model.play($0) })
            }
        } side: {
            VStack(alignment: .leading, spacing: 12) {
                if let title = model.title {
                    Text(title).font(.headline).lineLimit(2)
                }
                if let outcome = model.position.outcome {
                    Label(outcome.description, systemImage: "flag.checkered")
                        .font(.callout.weight(.semibold))
                }
                if evalEnabled { evalPanel }
                MoveListView(line: model.line, currentPly: model.ply) { model.go(to: $0) }
                    .frame(maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                NavigationControls(ply: model.ply, count: model.line.count) { model.go(to: $0) }
            }
        }
        .navigationTitle("Analysis Board")
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $evalEnabled) {
                    Label("Cloud Eval", systemImage: "cpu")
                }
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
        .task(id: evalEnabled ? model.position.fen : "") {
            if evalEnabled { await model.fetchEval() }
        }
        .sheet(isPresented: $showImport) { importSheet }
    }

    private var currentEval: CloudEval? {
        model.evalFEN == model.position.fen ? model.eval : nil
    }

    private var evalShare: Double {
        guard let pv = currentEval?.pvs.first else { return 0.5 }
        return EvalMath.whiteShare(cp: pv.cp, mate: pv.mate)
    }

    private var bestArrows: [Move] {
        guard let e = currentEval else { return [] }
        return e.pvs.prefix(2).compactMap { pv in
            pv.moves.split(separator: " ").first.flatMap { model.position.move(uci: String($0)) }
        }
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
                        Text(pvSAN(pv.moves))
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

    private func pvSAN(_ moves: String) -> String {
        var line = GameLine(initial: model.position)
        for u in moves.split(separator: " ").prefix(8) {
            if !line.play(uci: String(u)) { break }
        }
        var out: [String] = []
        var num = model.position.fullmoveNumber
        var white = model.position.turn == .white
        for (i, san) in line.sans.enumerated() {
            if white { out.append("\(num). \(san)") }
            else { out.append(i == 0 ? "\(num)… \(san)" : san); num += 1 }
            white.toggle()
        }
        return out.joined(separator: " ")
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
