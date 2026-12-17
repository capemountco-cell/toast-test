import Foundation
import Security

/// Stores the Supabase session in the Keychain (never UserDefaults).
enum Keychain {
    static let service = "com.toasttest.trainer"

    static func set(_ data: Data?, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard let data else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
}

struct SupabaseSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var email: String
}

enum BackendError: LocalizedError {
    case notConfigured, notSignedIn, http(Int, String), decoding, offline

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Cloud sync is not configured for this build."
        case .notSignedIn: return "Sign in to a manager account to sync."
        case let .http(code, msg): return "Server error \(code): \(msg)"
        case .decoding: return "Unexpected response from server."
        case .offline: return "You're offline. Changes are saved on this device and will sync later."
        }
    }
}

/// Minimal Supabase REST client: GoTrue password auth + PostgREST RPC + Edge Functions.
/// Uses only the public publishable key; all privileged work happens in SECURITY DEFINER functions guarded by RLS membership checks.
actor SupabaseClient {
    static let shared = SupabaseClient()

    let baseURL: URL?
    let apiKey: String
    private(set) var session: SupabaseSession?
    private let urlSession: URLSession

    init(bundle: Bundle = .main) {
        let urlString = (bundle.object(forInfoDictionaryKey: "SupabaseURL") as? String) ?? ""
        baseURL = URL(string: urlString).flatMap { $0.scheme == "https" ? $0 : nil }
        apiKey = (bundle.object(forInfoDictionaryKey: "SupabasePublishableKey") as? String) ?? ""
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.waitsForConnectivity = false
        urlSession = URLSession(configuration: cfg)
        if let data = Keychain.get("session") { session = try? JSONDecoder().decode(SupabaseSession.self, from: data) }
    }

    var isConfigured: Bool { baseURL != nil && !apiKey.isEmpty }
    var currentSession: SupabaseSession? { session }

    private func store(_ s: SupabaseSession?) {
        session = s
        Keychain.set(s.flatMap { try? JSONEncoder().encode($0) }, for: "session")
    }

    private struct AuthResponse: Decodable {
        struct User: Decodable { var id: String; var email: String? }
        var access_token: String?
        var refresh_token: String?
        var expires_in: Int?
        var user: User?
    }

    private func request(_ path: String, method: String = "POST", body: Any?, auth: Bool) async throws -> Data {
        guard let baseURL, !apiKey.isEmpty else { throw BackendError.notConfigured }
        guard let url = URL(string: path, relativeTo: baseURL) else { throw BackendError.notConfigured }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(apiKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if auth {
            let token = try await validAccessToken()
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await urlSession.data(for: req) } catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .timedOut, .cannotConnectToHost].contains(e.code) {
            throw BackendError.offline
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let msg = (obj?["msg"] ?? obj?["message"] ?? obj?["error_description"] ?? obj?["error"]) as? String ?? String(data: data, encoding: .utf8) ?? ""
            throw BackendError.http(code, msg)
        }
        return data
    }

    private func handleAuth(_ data: Data, fallbackEmail: String) throws -> SupabaseSession {
        guard let r = try? JSONDecoder().decode(AuthResponse.self, from: data), let at = r.access_token, let rt = r.refresh_token, let user = r.user else {
            throw BackendError.decoding
        }
        let s = SupabaseSession(accessToken: at, refreshToken: rt, expiresAt: Date().addingTimeInterval(TimeInterval(r.expires_in ?? 3600)),
                                userId: user.id, email: user.email ?? fallbackEmail)
        store(s)
        return s
    }

    func signIn(email: String, password: String) async throws -> SupabaseSession {
        let data = try await request("/auth/v1/token?grant_type=password", body: ["email": email, "password": password], auth: false)
        return try handleAuth(data, fallbackEmail: email)
    }

    /// Returns a session, or nil when the project requires email confirmation first.
    func signUp(email: String, password: String) async throws -> SupabaseSession? {
        let data = try await request("/auth/v1/signup", body: ["email": email, "password": password], auth: false)
        return try? handleAuth(data, fallbackEmail: email)
    }

    func signOut() async {
        if session != nil { _ = try? await request("/auth/v1/logout", body: [String: String](), auth: true) }
        store(nil)
    }

    func validAccessToken() async throws -> String {
        guard let s = session else { throw BackendError.notSignedIn }
        if s.expiresAt.timeIntervalSinceNow > 60 { return s.accessToken }
        let data = try await request("/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": s.refreshToken], auth: false)
        return try handleAuth(data, fallbackEmail: s.email).accessToken
    }

    func rpc(_ fn: String, _ params: [String: Any]) async throws -> Any {
        let data = try await request("/rest/v1/rpc/\(fn)", body: params, auth: true)
        if data.isEmpty { return NSNull() }
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    func function(_ name: String, _ body: [String: Any]) async throws -> Data {
        try await request("/functions/v1/\(name)", body: body, auth: true)
    }
}
