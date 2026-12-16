import AppKit
import ChessCore
import UniformTypeIdentifiers

/// Opening and saving PGN files for the analysis board.
@MainActor
enum PGNFiles {
    static let type = UTType(filenameExtension: "pgn", conformingTo: .plainText) ?? .plainText

    static func read(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 20_000_000 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Shows an Open panel and loads the chosen file on the analysis board.
    static func choose(for app: AppModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [type, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a PGN file to open on the analysis board."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url, in: app)
    }

    /// Loads the first game of a PGN (or a FEN) file on the analysis board.
    @discardableResult
    static func open(_ url: URL, in app: AppModel) -> Bool {
        guard let text = read(url),
              app.analysis.importText(text, title: url.deletingPathExtension().lastPathComponent) else {
            let alert = NSAlert()
            alert.messageText = "Couldn't open “\(url.lastPathComponent)”"
            alert.informativeText = "It doesn't contain a game in PGN format or a FEN position."
            alert.runModal()
            return false
        }
        app.selection = .analysis
        return true
    }

    /// Shows a Save panel for the analysis board's moves.
    static func save(_ analysis: AnalysisModel) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        let name = (analysis.title ?? "Analysis")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = name + ".pgn"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try (pgn(for: analysis) + "\n").write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static func pgn(for analysis: AnalysisModel) -> String {
        let date = Date.now.formatted(.verbatim("\(year: .defaultDigits).\(month: .twoDigits).\(day: .twoDigits)",
                                                timeZone: .current, calendar: .current))
        var white = "?", black = "?"
        if let title = analysis.title, let r = title.range(of: " vs ") {
            white = String(title[..<r.lowerBound])
            black = String(title[r.upperBound...])
        }
        let headers = [("Event", analysis.title ?? "Analysis"), ("Site", "NativeLichess"), ("Date", date),
                       ("White", white), ("Black", black), ("Result", "*")]
        return analysis.line.pgn(headers: headers)
    }
}
