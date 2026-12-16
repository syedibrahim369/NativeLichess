import ChessCore
import Observation
import SwiftUI

/// Browse a player's Lichess studies and step through their chapters with comments.
@MainActor
@Observable
final class StudiesModel {
    var username = ""
    var list: [StudyInfo] = []
    var listOwner: String?
    var study: StudyInfo?
    var chapters: [PGNGame] = []
    var chapter = 0
    var ply = 0
    var error: String?
    var loading = false

    func loadList(for user: String) async {
        let name = user.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            list = try await LichessAPI.shared.studies(by: name)
            listOwner = name
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    /// Opens a study from the list, or from a pasted link or ID.
    func open(id raw: String, name: String? = nil) async {
        var id = raw.trimmingCharacters(in: .whitespaces)
        if let r = id.range(of: "study/") { id = String(id[r.upperBound...]).split(separator: "/").first.map(String.init) ?? id }
        guard id.count == 8 else { error = "That doesn't look like a study link or ID."; return }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let pgn = try await LichessAPI.shared.studyPGN(id)
            let parsed = await Task.detached(priority: .userInitiated) { PGN.parse(pgn) }.value
            guard !parsed.isEmpty else { error = "This study has no chapters."; return }
            chapters = parsed
            study = StudyInfo(id: id, name: name ?? parsed.first?.tag("StudyName") ?? "Study", createdAt: nil, updatedAt: nil)
            chapter = 0
            ply = 0
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func close() {
        study = nil
        chapters = []
    }
}

struct StudiesView: View {
    @Environment(AppModel.self) private var app
    @Environment(AccountStore.self) private var account
    @State private var linkText = ""

    private var model: StudiesModel { app.studies }

    var body: some View {
        Group {
            if model.study != nil { studyView } else { listView }
        }
        .navigationTitle(model.study?.name ?? "Studies")
        .task(id: account.account?.username) {
            if model.listOwner == nil, let me = account.account?.username {
                model.username = me
                await model.loadList(for: me)
            }
        }
    }

    private var listView: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Lichess username", text: $model.username)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .onSubmit { Task { await model.loadList(for: model.username) } }
                Button("Show Studies") { Task { await model.loadList(for: model.username) } }
                Spacer()
                TextField("Study link or ID", text: $linkText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
                    .onSubmit { Task { await model.open(id: linkText) } }
                Button("Open") { Task { await model.open(id: linkText) } }
                    .disabled(linkText.isEmpty)
            }
            if let e = model.error {
                PermissionNotice(feature: "private studies", error: e)
            }
            if model.loading { ProgressView().frame(maxWidth: .infinity) }
            List(model.list) { s in
                Button {
                    Task { await model.open(id: s.id, name: s.name) }
                } label: {
                    HStack {
                        Image(systemName: "book.closed").foregroundStyle(.secondary)
                        Text(s.name).font(.headline)
                        Spacer()
                        if let u = s.updatedAt {
                            Text(Date(timeIntervalSince1970: u / 1000), format: .dateTime.day().month().year())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if model.list.isEmpty && !model.loading {
                    Text(model.listOwner == nil ? "Enter a username to see their public studies." : "No public studies.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(20)
    }

    private var studyView: some View {
        @Bindable var model = model
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { model.close() } label: { Label("Studies", systemImage: "chevron.backward") }
                Picker("Chapter", selection: Binding(get: { model.chapter }, set: { model.chapter = $0; model.ply = 0 })) {
                    ForEach(Array(model.chapters.enumerated()), id: \.offset) { i, c in
                        Text("\(i + 1). " + (c.tag("ChapterName") ?? c.tag("Event") ?? "Chapter")).tag(i)
                    }
                }
                .frame(maxWidth: 420)
                Spacer()
                Button {
                    if let url = URL(string: "https://lichess.org/study/\(model.study?.id ?? "")") { NSWorkspace.shared.open(url) }
                } label: { Label("Open on lichess.org", systemImage: "safari") }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            if let c = model.chapters[safe: model.chapter] {
                PGNViewer(game: c, ply: $model.ply,
                          orientation: c.tag("Orientation") == "black" ? .black : .white)
            }
        }
    }
}
