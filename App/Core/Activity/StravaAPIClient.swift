import Foundation
import Security
import AuthenticationServices
import UIKit
import H10Analysis

enum StravaError: LocalizedError {
    case notConfigured
    case notConnected
    case cancelled
    case oauthFailed(String)
    case uploadFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Bitte zuerst deine Strava Client ID und dein Client Secret in den Einstellungen hinterlegen."
        case .notConnected:
            return "Nicht mit Strava verbunden. Bitte in den Einstellungen anmelden."
        case .cancelled:
            return "Strava-Anmeldung abgebrochen."
        case let .oauthFailed(msg):
            return "Strava-Anmeldung fehlgeschlagen: \(msg)"
        case let .uploadFailed(msg):
            return "Strava-Upload fehlgeschlagen: \(msg)"
        }
    }
}

/// Free, GitHub-safe Strava API v3 client using iOS Keychain for credentials & OAuth2 tokens
/// and `ASWebAuthenticationSession` (`h10sleep://strava-callback`).
@MainActor
final class StravaAPIClient: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = StravaAPIClient()

    private static let service = "de.jebel.h10sleep.strava"
    private static let callbackScheme = "h10sleep"
    private static let redirectURI = "h10sleep://strava-callback"
    private static let autoUploadKey = "h10.stravaAutoUpload"

    private var authSession: ASWebAuthenticationSession?
    private var activeRefreshTask: Task<String, Error>?

    var autoUploadEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.autoUploadKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.autoUploadKey) }
    }

    var clientID: String? { loadSecret("client_id") }
    var clientSecret: String? { loadSecret("client_secret") }
    var athleteName: String? { loadSecret("athlete_name") }

    var isConfigured: Bool {
        !(clientID ?? "").isEmpty && !(clientSecret ?? "").isEmpty
    }

    var isConnected: Bool {
        !(loadSecret("refresh_token") ?? "").isEmpty
    }

    func saveCredentials(clientID: String, clientSecret: String) {
        saveSecret(clientID.trimmingCharacters(in: .whitespacesAndNewlines), account: "client_id")
        saveSecret(clientSecret.trimmingCharacters(in: .whitespacesAndNewlines), account: "client_secret")
    }

    func disconnect() {
        deleteSecret("access_token")
        deleteSecret("refresh_token")
        deleteSecret("expires_at")
        deleteSecret("athlete_name")
    }

    func clearAll() {
        disconnect()
        deleteSecret("client_id")
        deleteSecret("client_secret")
    }

    // MARK: - OAuth2 Connect

    func connect() async throws {
        guard let cid = clientID, !cid.isEmpty, let secret = clientSecret, !secret.isEmpty else {
            throw StravaError.notConfigured
        }

        guard var comps = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize") else {
            throw StravaError.oauthFailed("Ungültige OAuth-Basis-URL")
        }
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: cid),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write,read")
        ]
        guard let authURL = comps.url else {
            throw StravaError.oauthFailed("Ungültige OAuth-URL")
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            self.authSession?.cancel()
            self.authSession = nil

            var resumed = false
            func resumeOnce(_ result: Result<URL, Error>) {
                guard !resumed else { return }
                resumed = true
                continuation.resume(with: result)
            }

            var createdSession: ASWebAuthenticationSession?
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: Self.callbackScheme
            ) { [weak self] url, error in
                let finishedSession = createdSession
                Task { @MainActor [weak self] in
                    if let self = self, self.authSession === finishedSession {
                        self.authSession = nil
                    }
                }
                if let err = error as? ASWebAuthenticationSessionError, err.code == .canceledLogin {
                    resumeOnce(.failure(StravaError.cancelled))
                } else if let err = error {
                    resumeOnce(.failure(StravaError.oauthFailed(err.localizedDescription)))
                } else if let url = url {
                    resumeOnce(.success(url))
                } else {
                    resumeOnce(.failure(StravaError.oauthFailed("Kein Callback erhalten")))
                }
            }
            createdSession = session
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.authSession = session
            if !session.start() {
                if self.authSession === session {
                    self.authSession = nil
                }
                resumeOnce(.failure(StravaError.oauthFailed("Anmeldefenster konnte nicht geöffnet werden")))
            }
        }

        let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let oauthErr = queryItems.first(where: { $0.name == "error" })?.value, !oauthErr.isEmpty {
            throw StravaError.oauthFailed(oauthErr == "access_denied" ? "Zugriff auf Strava abgelehnt." : oauthErr)
        }
        if let grantedScope = queryItems.first(where: { $0.name == "scope" })?.value,
           !grantedScope.contains("activity:write") {
            throw StravaError.oauthFailed("Bitte bei Strava die Berechtigung „Aktivitäten hochladen“ (activity:write) zulassen.")
        }

        let code = queryItems.first(where: { $0.name == "code" })?.value

        guard let authCode = code, !authCode.isEmpty else {
            throw StravaError.oauthFailed("Kein Autorisierungscode von Strava erhalten")
        }

        try await exchangeToken(body: [
            "client_id": cid,
            "client_secret": secret,
            "code": authCode,
            "grant_type": "authorization_code"
        ])
    }

    // MARK: - Upload GPX to Strava

    func uploadGPX(
        gpxString: String,
        name: String,
        description: String,
        activityType: ActivityType
    ) async throws -> String {
        let token = try await validAccessToken()
        guard let gpxData = gpxString.data(using: .utf8) else {
            throw StravaError.uploadFailed("GPX-Daten ungültig")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        guard let uploadURL = URL(string: "https://www.strava.com/api/v3/uploads") else {
            throw StravaError.uploadFailed("Ungültige Upload-URL")
        }
        var request = URLRequest(url: uploadURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let sportType: String
        switch activityType {
        case .running: sportType = "Run"
        case .cycling: sportType = "Ride"
        case .indoorCycling: sportType = "VirtualRide"
        case .walking: sportType = "Walk"
        case .strength: sportType = "WeightTraining"
        case .other: sportType = "Workout"
        }

        var body = Data()
        func appendField(_ fieldName: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(fieldName)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }

        appendField("data_type", "gpx")
        appendField("name", name)
        appendField("description", description)
        appendField("sport_type", sportType)

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"workout.gpx\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/gpx+xml\r\n\r\n".data(using: .utf8)!)
        body.append(gpxData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        request.httpBody = body

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1

        struct UploadResp: Decodable {
            let id: Int64?
            let id_str: String?
            let activity_id: Int64?
            let error: String?
            let message: String?
            let status: String?
        }
        let decoded = try? JSONDecoder().decode(UploadResp.self, from: data)

        guard (200...299).contains(status) else {
            let msg = decoded?.error ?? decoded?.message ?? String(data: data, encoding: .utf8) ?? "HTTP \(status)"
            throw StravaError.uploadFailed(String(msg.prefix(180)))
        }
        if let err = decoded?.error, !err.isEmpty {
            throw StravaError.uploadFailed(err)
        }
        if let actId = decoded?.activity_id {
            return String(actId)
        }

        let uploadIDStr = decoded?.id_str ?? decoded?.id.map(String.init)
        guard let pollID = uploadIDStr, !pollID.isEmpty else {
            return "uploaded"
        }

        // Poll Strava's async upload status so asynchronous rejections (duplicate, invalid GPX) are surfaced
        for _ in 0..<10 {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            guard let pollURL = URL(string: "https://www.strava.com/api/v3/uploads/\(pollID)") else { break }
            var pollReq = URLRequest(url: pollURL)
            pollReq.httpMethod = "GET"
            pollReq.timeoutInterval = 15
            pollReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let pollData: Data
            let pollResp: URLResponse
            do {
                (pollData, pollResp) = try await URLSession.shared.data(for: pollReq)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }

            let httpStatus = (pollResp as? HTTPURLResponse)?.statusCode ?? -1
            if httpStatus == 401 || httpStatus == 403 {
                throw StravaError.uploadFailed("Strava-Autorisierung abgelaufen (HTTP \(httpStatus)). Bitte erneut verbinden.")
            }
            if httpStatus == 429 {
                throw StravaError.uploadFailed("Strava-Rate-Limit erreicht (HTTP 429). Bitte später erneut versuchen.")
            }
            guard (200...299).contains(httpStatus),
                  let pollDecoded = try? JSONDecoder().decode(UploadResp.self, from: pollData) else {
                continue
            }
            if let err = pollDecoded.error, !err.isEmpty {
                throw StravaError.uploadFailed(err)
            }
            if let actId = pollDecoded.activity_id {
                return String(actId)
            }
        }
        throw StravaError.uploadFailed("Upload wird von Strava noch verarbeitet (ID: \(pollID)). Bitte kurz warten und in Strava prüfen.")
    }

    // MARK: - Token Management

    private func validAccessToken() async throws -> String {
        guard isConnected else { throw StravaError.notConnected }
        let expiresAt = Double(loadSecret("expires_at") ?? "0") ?? 0
        if let token = loadSecret("access_token"), !token.isEmpty, Date().timeIntervalSince1970 < (expiresAt - 120.0) {
            return token
        }

        // Coalesce concurrent token refreshes so single-use Strava refresh tokens are never raced
        if let inFlight = activeRefreshTask {
            return try await inFlight.value
        }

        guard let cid = clientID, let secret = clientSecret, let refresh = loadSecret("refresh_token") else {
            throw StravaError.notConnected
        }
        let task = Task<String, Error> {
            try await self.exchangeToken(body: [
                "client_id": cid,
                "client_secret": secret,
                "refresh_token": refresh,
                "grant_type": "refresh_token"
            ])
            guard let newToken = self.loadSecret("access_token"), !newToken.isEmpty else {
                throw StravaError.notConnected
            }
            return newToken
        }
        activeRefreshTask = task
        defer { activeRefreshTask = nil }
        return try await task.value
    }

    private func exchangeToken(body: [String: String]) async throws {
        guard let tokenURL = URL(string: "https://www.strava.com/oauth/token") else {
            throw StravaError.oauthFailed("Ungültige Token-URL")
        }
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1

        struct TokenResponse: Decodable {
            struct Athlete: Decodable {
                let firstname: String?
                let lastname: String?
            }
            let access_token: String?
            let refresh_token: String?
            let expires_at: Double?
            let athlete: Athlete?
            let message: String?
        }

        let decoded = try? JSONDecoder().decode(TokenResponse.self, from: data)
        guard (200...299).contains(status),
              let access = decoded?.access_token,
              let refresh = decoded?.refresh_token else {
            let msg = decoded?.message ?? "HTTP \(status)"
            throw StravaError.oauthFailed(msg)
        }

        guard saveSecret(access, account: "access_token"),
              saveSecret(refresh, account: "refresh_token") else {
            throw StravaError.oauthFailed("Strava-Tokens konnten nicht im Schlüsselbund gespeichert werden.")
        }
        _ = saveSecret(String(decoded?.expires_at ?? (Date().timeIntervalSince1970 + 18_000)), account: "expires_at")
        if let a = decoded?.athlete {
            let full = [a.firstname, a.lastname].compactMap { $0 }.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !full.isEmpty {
                _ = saveSecret(full, account: "athlete_name")
            }
        }
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
            return activeScene?.windows.first(where: \.isKeyWindow)
                ?? activeScene?.windows.first
                ?? ASPresentationAnchor()
        }
    }

    // MARK: - Keychain

    @discardableResult
    private func saveSecret(_ value: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            deleteSecret(account)
            return true
        }
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account
        ]
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            return false
        }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    private func loadSecret(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else { return nil }
        return str
    }

    private func deleteSecret(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
