import Foundation
import AuthenticationServices
import CryptoKit
import Security
import UIKit

enum AuthError: LocalizedError {
    case notLoggedIn
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "You're logged out. Log in again from Settings."
        case .server(let message): return "Spotify login error: \(message)"
        }
    }
}

/// Spotify login using Authorization Code + PKCE (no client secret needed).
@MainActor
final class SpotifyAuth: NSObject, ObservableObject {
    static let redirectURI = "litetune://callback"
    static let scopes = [
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-library-read",
    ].joined(separator: " ")

    @Published var clientID: String {
        didSet { UserDefaults.standard.set(clientID, forKey: "clientID") }
    }
    @Published private(set) var isLoggedIn = false
    @Published var errorMessage: String?

    private var accessToken: String?
    private var expiry = Date.distantPast
    private var refreshToken: String?
    private var session: ASWebAuthenticationSession?
    private var refreshTask: Task<String, Error>?

    override init() {
        clientID = UserDefaults.standard.string(forKey: "clientID") ?? ""
        super.init()
        refreshToken = SecureStore.get("refreshToken")
        isLoggedIn = refreshToken != nil
    }

    func login() {
        errorMessage = nil
        let verifier = Self.randomVerifier()
        var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: Self.challenge(for: verifier)),
            URLQueryItem(name: "scope", value: Self.scopes),
        ]
        guard let url = components.url else { return }

        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "litetune") { [weak self] callbackURL, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        self.errorMessage = error.localizedDescription
                    }
                    return
                }
                let items = callbackURL.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
                if let spotifyError = items.first(where: { $0.name == "error" })?.value {
                    self.errorMessage = "Spotify said: \(spotifyError). Check the Client ID and Redirect URI."
                    return
                }
                guard let code = items.first(where: { $0.name == "code" })?.value else {
                    self.errorMessage = "Login failed: Spotify didn't return a code."
                    return
                }
                await self.exchange(code: code, verifier: verifier)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        session.start()
    }

    func logout() {
        accessToken = nil
        expiry = .distantPast
        refreshToken = nil
        SecureStore.set(nil, for: "refreshToken")
        isLoggedIn = false
    }

    /// Returns a usable access token, refreshing it if needed.
    func validAccessToken() async throws -> String {
        if let token = accessToken, Date() < expiry.addingTimeInterval(-60) { return token }
        if let running = refreshTask { return try await running.value }
        guard let refresh = refreshToken else { throw AuthError.notLoggedIn }

        let task = Task { () throws -> String in
            let response = try await self.tokenRequest([
                "grant_type": "refresh_token",
                "refresh_token": refresh,
                "client_id": self.clientID,
            ])
            self.apply(response)
            return response.access_token
        }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            return try await task.value
        } catch AuthError.server(let message) where message.contains("invalid_grant") || message.contains("invalid_client") {
            logout()
            throw AuthError.notLoggedIn
        }
    }

    private func exchange(code: String, verifier: String) async {
        do {
            let response = try await tokenRequest([
                "grant_type": "authorization_code",
                "code": code,
                "redirect_uri": Self.redirectURI,
                "client_id": clientID,
                "code_verifier": verifier,
            ])
            apply(response)
            isLoggedIn = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func apply(_ response: TokenResponse) {
        accessToken = response.access_token
        expiry = Date().addingTimeInterval(TimeInterval(response.expires_in))
        if let newRefresh = response.refresh_token {
            refreshToken = newRefresh
            SecureStore.set(newRefresh, for: "refreshToken")
        }
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
    }

    private func tokenRequest(_ params: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = params
            .map { "\($0.key)=\(Self.formEncode($0.value))" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AuthError.server(String(data: data, encoding: .utf8) ?? "unknown error")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: PKCE helpers

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func randomVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    private static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension SpotifyAuth: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
            return windows.first(where: { $0.isKeyWindow }) ?? windows.first ?? UIWindow()
        }
    }
}

/// Keychain storage, with a UserDefaults fallback in case the sideloaded build can't use the keychain.
enum SecureStore {
    private static func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "LiteTune",
            kSecAttrAccount as String: key,
        ]
    }

    static func set(_ value: String?, for key: String) {
        SecItemDelete(query(key) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "fallback.\(key)")
        guard let value else { return }
        var add = query(key)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "fallback.\(key)")
        }
    }

    static func get(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        if SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        return UserDefaults.standard.string(forKey: "fallback.\(key)")
    }
}
