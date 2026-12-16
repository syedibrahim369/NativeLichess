import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security

/// Handles Lichess OAuth (PKCE, no client secret needed) and the signed-in account.
@MainActor
@Observable
final class AccountStore {
    static let clientId = "native-lichess-macos"
    static let callbackScheme = "dev.nativelichess.app"
    static let redirectURI = "dev.nativelichess.app://oauth-callback"
    static let scopes = "preference:read challenge:read challenge:write board:play puzzle:read puzzle:write follow:read follow:write msg:write tournament:write study:read"

    var account: User?
    var isWorking = false
    var error: String?

    var isLoggedIn: Bool { account != nil }

    @ObservationIgnored private var authSession: ASWebAuthenticationSession?
    @ObservationIgnored private let contextProvider = AuthContextProvider()
    private var api: LichessAPI { .shared }

    init() {
        Task { await restoreSession() }
    }

    /// Reads the saved token off the main thread: macOS may show a Keychain
    /// permission prompt, which must not block the window from appearing.
    private func restoreSession() async {
        isWorking = true
        defer { isWorking = false }
        guard let saved = await Task.detached(operation: { Keychain.load() }).value else { return }
        api.token = saved
        await refresh()
    }

    func refresh() async {
        guard api.token != nil else { return }
        do {
            account = try await api.account()
        } catch let e as LichessError where e.statusCode == 401 {
            clearLocal()
            error = "Your Lichess session expired. Please sign in again."
        } catch {
            if !LichessAPI.isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    func login() {
        error = nil
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        let state = Self.randomString(24)

        var comps = URLComponents(string: "https://lichess.org/oauth")!
        comps.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: Self.clientId),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: Self.scopes),
            URLQueryItem(name: "state", value: state),
        ]

        let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: Self.callbackScheme) { [weak self] url, error in
            Task { @MainActor in
                await self?.completeLogin(url: url, error: error, verifier: verifier, state: state)
            }
        }
        session.presentationContextProvider = contextProvider
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        isWorking = true
        if !session.start() {
            isWorking = false
            error = "Could not open the Lichess sign-in window."
        }
    }

    private func completeLogin(url: URL?, error: Error?, verifier: String, state: String) async {
        authSession = nil
        defer { isWorking = false }
        if let error {
            if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { return }
            self.error = error.localizedDescription
            return
        }
        guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            self.error = "Lichess returned an invalid response."
            return
        }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let e = value("error") {
            self.error = value("error_description") ?? e
            return
        }
        guard value("state") == state, let code = value("code") else {
            self.error = "Sign-in failed: state mismatch."
            return
        }
        do {
            let req = api.makeRequest("/api/token", method: "POST", form: [
                "grant_type": "authorization_code",
                "code": code,
                "code_verifier": verifier,
                "redirect_uri": Self.redirectURI,
                "client_id": Self.clientId,
            ], authorized: false)
            let token = try api.decode(TokenResponse.self, from: try await api.data(req)).access_token
            await useToken(token)
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Signs in with a token (from OAuth or a personal API token pasted in Settings).
    func useToken(_ token: String) async {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        let previous = api.token
        api.token = token
        do {
            account = try await api.account()
            await Task.detached(operation: { Keychain.save(token) }).value
            error = nil
        } catch {
            api.token = previous
            self.error = "That token didn't work: \(error.localizedDescription)"
        }
    }

    func logout() async {
        if api.token != nil {
            _ = try? await api.data(api.makeRequest("/api/token", method: "DELETE"))
        }
        clearLocal()
    }

    private func clearLocal() {
        api.token = nil
        account = nil
        Task.detached { Keychain.delete() }
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var rng = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars[Int(rng.next() % UInt64(chars.count))] })
    }
}

final class AuthContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
        }
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Stores the OAuth token in the login keychain.
enum Keychain {
    private static let service = "dev.nativelichess.app.token"
    private static let accountKey = "lichess"

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: accountKey]
    }

    /// Updates the existing item in place (keeping its access list), or adds one.
    /// Call off the main thread: macOS may ask the user for permission.
    static func save(_ token: String) {
        let data = Data(token.utf8)
        let status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status != errSecSuccess else { return }
        if status != errSecItemNotFound {
            // An item this build may not modify (e.g. access was denied): replace it.
            SecItemDelete(baseQuery as CFDictionary)
        }
        var q = baseQuery
        q[kSecValueData as String] = data
        SecItemAdd(q as CFDictionary, nil)
    }

    static func load() -> String? {
        var q = baseQuery
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
