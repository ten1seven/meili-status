import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import Network

/// Browser sign-in for the Management API: OAuth 2.0 authorization code + PKCE with a loopback redirect
/// (RFC 8252), the same flow as `meili auth login`. Meilisearch has only registered its CLI as an OAuth
/// client, so this identifies as `meilisearch-cli`; it asks for the `read` scope only.
/// Access tokens last an hour; the refresh token renews them. Each signed-in account keeps its own session
/// in the Keychain under `oauth-session.<account id>`.
struct OAuthSession: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
}

enum OAuthError: LocalizedError {
    case refused(String)
    case timedOut
    case noCode
    case listener(String)
    case notSignedIn
    case cancelled

    var errorDescription: String? {
        switch self {
        case .refused(let message): return "Meilisearch refused the sign-in: \(message)"
        case .timedOut: return "Sign-in timed out. Try again."
        case .noCode: return "Meilisearch came back without an authorization code."
        case .listener(let message): return "Couldn't listen for the sign-in callback: \(message)"
        case .notSignedIn: return "Signed out. Sign in again in Settings."
        case .cancelled: return "Sign-in was cancelled."
        }
    }
}

actor OAuthClient {
    static let shared = OAuthClient()

    static let clientId = "meilisearch-cli"
    static let scope = "read"
    static let dashboard = URL(string: "https://cloud.meilisearch.com")!
    static let api = URL(string: "https://api.meilisearch.com")!
    /// Where the single session lived before multiple accounts.
    private static let legacyAccount = "oauth-session"

    private var refreshing: [String: Task<OAuthSession, Error>] = [:]

    private static func keychainAccount(_ accountId: String) -> String { "oauth-session.\(accountId)" }

    /// Moves a pre-multi-account session to `accountId`. Returns true when there was one to move.
    nonisolated static func migrateLegacySession(to accountId: String) -> Bool {
        guard let json = Keychain.read(legacyAccount) else { return false }
        Keychain.save(json, account: keychainAccount(accountId))
        Keychain.delete(legacyAccount)
        return true
    }

    nonisolated static func hasLegacySession() -> Bool { Keychain.read(legacyAccount) != nil }

    nonisolated static func storedSession(_ accountId: String) -> OAuthSession? {
        guard let json = Keychain.read(keychainAccount(accountId)), let data = json.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(OAuthSession.self, from: data)
    }

    nonisolated static func store(_ session: OAuthSession?, for accountId: String) {
        let account = keychainAccount(accountId)
        guard let session else { Keychain.delete(account); return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(session), let json = String(data: data, encoding: .utf8) {
            Keychain.save(json, account: account)
        }
    }

    /// A usable access token, refreshing it first when it expires within a minute.
    func accessToken(for accountId: String) async throws -> String {
        guard let session = Self.storedSession(accountId) else { throw OAuthError.notSignedIn }
        if session.expiresAt.timeIntervalSinceNow > 60 { return session.accessToken }
        if let pending = refreshing[accountId] { return try await pending.value.accessToken }
        guard let refreshToken = session.refreshToken else { throw OAuthError.notSignedIn }
        let task = Task { try await Self.postToken(["grant_type": "refresh_token", "refresh_token": refreshToken], previous: session) }
        refreshing[accountId] = task
        defer { refreshing[accountId] = nil }
        do {
            let renewed = try await task.value
            Self.store(renewed, for: accountId)
            return renewed.accessToken
        } catch let error as APIError where error.status == 400 || error.status == 401 {
            Self.store(nil, for: accountId)  // The refresh token was revoked or expired: sign in again.
            throw OAuthError.notSignedIn
        }
    }

    /// Opens the consent page and waits for the redirect back to a loopback port. Returns the new session
    /// without storing it; the caller decides which account it belongs to.
    ///
    /// `privateWindow` uses a private Safari sheet with no saved cookies, so the person can sign in to a
    /// different Meilisearch account than the one their browser remembers. Otherwise it uses the default browser.
    func signIn(privateWindow: Bool, timeout: TimeInterval = 300) async throws -> OAuthSession {
        let verifier = Self.randomURLSafe(32)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = Self.randomURLSafe(16)

        let callback = LoopbackCallback(expectedState: state)
        let port = try await callback.start()
        defer { callback.stop() }
        let redirect = "http://127.0.0.1:\(port)/callback"

        var components = URLComponents(url: Self.dashboard.appendingPathComponent("oauth/authorize"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "client_id", value: Self.clientId),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: Self.scope),
            .init(name: "state", value: state),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
        ]
        let url = components.url!
        let sheet: PrivateBrowserSheet? = privateWindow ? await PrivateBrowserSheet() : nil
        if let sheet {
            let started = await sheet.start(url: url) { callback.cancel() }
            if !started { await MainActor.run { _ = NSWorkspace.shared.open(url) } }
        } else {
            await MainActor.run { _ = NSWorkspace.shared.open(url) }
        }

        let code: String
        do {
            code = try await callback.waitForCode(timeout: timeout)
            await sheet?.close()
        } catch {
            await sheet?.close()
            throw error
        }
        return try await Self.postToken([
            "grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "code_verifier": verifier,
        ], previous: nil)
    }

    /// Revokes the tokens (best effort) and forgets the session either way.
    func signOut(_ accountId: String) async {
        if let session = Self.storedSession(accountId) {
            for (token, hint) in [(session.refreshToken, "refresh_token"), (session.accessToken, "access_token")] {
                guard let token else { continue }
                _ = try? await Self.postForm("oauth/revoke", ["token": token, "token_type_hint": hint])
            }
        }
        Self.store(nil, for: accountId)
    }

    private static func postToken(_ form: [String: String], previous: OAuthSession?) async throws -> OAuthSession {
        let data = try await postForm("oauth/token", form)
        struct Body: Decodable { let access_token: String; let refresh_token: String?; let expires_in: Double? }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw OAuthError.refused("no access token in the response") }
        return OAuthSession(accessToken: body.access_token,
                            refreshToken: body.refresh_token ?? previous?.refreshToken,
                            expiresAt: Date().addingTimeInterval(body.expires_in ?? 3600))
    }

    private static func postForm(_ path: String, _ form: [String: String]) async throws -> Data {
        var request = URLRequest(url: api.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = (form.merging(["client_id": clientId]) { a, _ in a })
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        let (data, response) = try await HTTPClient.uncached.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            struct OAuthErrorBody: Decodable { let error: String?; let error_description: String?; let message: String? }
            let body = try? JSONDecoder().decode(OAuthErrorBody.self, from: data)
            throw APIError.http(status: status, message: body?.error_description ?? body?.message ?? body?.error)
        }
        return data
    }

    private static func randomURLSafe(_ bytes: Int) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return data.base64URL
    }
}

private extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A one-shot HTTP server on 127.0.0.1 that receives `GET /callback?code=…&state=…`.
final class LoopbackCallback: @unchecked Sendable {
    private let expectedState: String
    private let queue = DispatchQueue(label: "MeiliStatus.oauth-callback")
    private var listener: NWListener?
    private var continuation: CheckedContinuation<String, Error>?
    private var result: Result<String, Error>?

    init(expectedState: String) { self.expectedState = expectedState }

    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener: NWListener
        do { listener = try NWListener(using: parameters) } catch { throw OAuthError.listener(error.localizedDescription) }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        return try await withCheckedThrowingContinuation { (ready: CheckedContinuation<UInt16, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    ready.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    resumed = true
                    ready.resume(throwing: OAuthError.listener(error.localizedDescription))
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func waitForCode(timeout: TimeInterval) async throws -> String {
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finish(.failure(OAuthError.timedOut)) }
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let result = self.result { continuation.resume(with: result) } else { self.continuation = continuation }
            }
        }
    }

    func stop() { queue.async { self.listener?.cancel() } }

    /// The person closed the sign-in window before approving.
    func cancel() { queue.async { self.finish(.failure(OAuthError.cancelled)) } }

    private func finish(_ outcome: Result<String, Error>) {
        guard result == nil else { return }
        result = outcome
        continuation?.resume(with: outcome)
        continuation = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let target = request.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let components = URLComponents(string: "http://127.0.0.1\(target)")
            let items = Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { a, _ in a }
            var message = "Unexpected request."
            if components?.path == "/callback", items["state"] == self.expectedState {
                if let error = items["error"] {
                    message = "Sign-in refused. You can close this tab."
                    self.finish(.failure(OAuthError.refused(items["error_description"] ?? error)))
                } else if let code = items["code"] {
                    message = "Signed in to Meili Status. You can close this tab."
                    self.finish(.success(code))
                } else {
                    message = "Something went wrong. You can close this tab."
                    self.finish(.failure(OAuthError.noCode))
                }
            }
            let body = "<!doctype html><meta charset=\"utf-8\"><title>Meili Status</title><body style=\"font: 15px -apple-system; padding: 40px\"><p>\(message)</p>"
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nReferrer-Policy: no-referrer\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

/// A private (ephemeral) Safari sign-in sheet. It never sees the redirect itself: the loopback listener
/// receives the code and the sheet is closed from here. Closing it by hand reports a cancellation.
@MainActor
final class PrivateBrowserSheet: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?
    private var closing = false

    func start(url: URL, onCancel: @escaping @Sendable () -> Void) -> Bool {
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "meilistatus") { [weak self] _, error in
            guard let self, !self.closing else { return }
            if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { onCancel() }
        }
        session.prefersEphemeralWebBrowserSession = true
        session.presentationContextProvider = self
        self.session = session
        NSApp.activate(ignoringOtherApps: true)
        return session.start()
    }

    func close() {
        closing = true
        session?.cancel()
        session = nil
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeKey } ?? NSWindow()
        }
    }
}
