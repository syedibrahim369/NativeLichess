import AppKit
import Foundation

/// Looks for a newer release on GitHub. Nothing is downloaded automatically: when there is
/// one, it offers to open the release page so you can get the new DMG.
@MainActor
enum UpdateChecker {
    static let repo = "syedibrahim369/NativeLichess"
    static let autoKey = "checkForUpdates"
    private static let lastKey = "lastUpdateCheck"

    struct Release: Decodable {
        let tag_name: String
        let name: String?
        let html_url: String
        let body: String?
        let draft: Bool?
        let prerelease: Bool?
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// At launch, at most once a day, if the setting is on. Says nothing unless there's an update.
    static func checkInBackground() {
        let d = UserDefaults.standard
        if d.object(forKey: autoKey) != nil && !d.bool(forKey: autoKey) { return }
        if let last = d.object(forKey: lastKey) as? Date, Date().timeIntervalSince(last) < 86_400 { return }
        Task { await check(userInitiated: false) }
    }

    static func check(userInitiated: Bool) async {
        UserDefaults.standard.set(Date(), forKey: lastKey)
        do {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("NativeLichess/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 {
                if userInitiated { alert("You're up to date.", "No releases have been published yet.") }
                return
            }
            guard status == 200 else { throw URLError(.badServerResponse) }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if isNewer(latest, than: currentVersion) {
                let a = NSAlert()
                a.messageText = "NativeLichess \(latest) is available"
                a.informativeText = "You have \(currentVersion). " + (release.body.map { String($0.prefix(600)) } ?? "")
                a.addButton(withTitle: "Download")
                a.addButton(withTitle: "Later")
                if a.runModal() == .alertFirstButtonReturn, let url = URL(string: release.html_url) {
                    NSWorkspace.shared.open(url)
                }
            } else if userInitiated {
                alert("You're up to date.", "NativeLichess \(currentVersion) is the newest version.")
            }
        } catch {
            if userInitiated { alert("Couldn't check for updates.", error.localizedDescription) }
        }
    }

    /// Compares dotted version numbers: "0.10.0" is newer than "0.9.1".
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private static func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
