import Foundation

struct GeminiModelOption: Identifiable, Hashable, Codable, Sendable {
    let id: String          // e.g. "gemini-2.5-flash" or "gemini-3.8-flash"
    let displayName: String // e.g. "Gemini 2.5 Flash"
}

enum GeminiModelStore {
    private static let selectedKey = "h10.geminiSelectedModelID"
    private static let legacySelectedKey = "h10.geminiModel"
    private static let cachedModelsKey = "h10.geminiCachedModels"

    static let defaultModels: [GeminiModelOption] = [
        GeminiModelOption(id: "gemini-2.5-flash", displayName: "Gemini 2.5 Flash (Standard)"),
        GeminiModelOption(id: "gemini-2.5-flash-lite", displayName: "Gemini 2.5 Flash-Lite"),
        GeminiModelOption(id: "gemini-2.5-pro", displayName: "Gemini 2.5 Pro"),
        GeminiModelOption(id: "gemini-3.8-flash", displayName: "Gemini 3.8 Flash"),
        GeminiModelOption(id: "gemini-3.5-flash-lite", displayName: "Gemini 3.5 Flash-Lite"),
        GeminiModelOption(id: "gemini-3.1-pro-preview", displayName: "Gemini 3.1 Pro Preview")
    ]

    static var selectedModelID: String {
        get {
            if let saved = UserDefaults.standard.string(forKey: selectedKey), !saved.isEmpty {
                return saved
            }
            if let legacy = UserDefaults.standard.string(forKey: legacySelectedKey), !legacy.isEmpty {
                return legacy
            }
            return "gemini-2.5-flash"
        }
        set {
            let trimmed = normalizeModelID(newValue)
            guard !trimmed.isEmpty else { return }
            UserDefaults.standard.set(trimmed, forKey: selectedKey)
        }
    }

    static var availableModels: [GeminiModelOption] {
        get {
            if let data = UserDefaults.standard.data(forKey: cachedModelsKey),
               let decoded = try? JSONDecoder().decode([GeminiModelOption].self, from: data),
               !decoded.isEmpty {
                return decoded
            }
            return defaultModels
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: cachedModelsKey)
            }
        }
    }

    static func displayName(for modelID: String) -> String {
        let normalized = normalizeModelID(modelID)
        if let match = availableModels.first(where: { $0.id == normalized }) {
            return match.displayName
        }
        if let match = defaultModels.first(where: { $0.id == normalized }) {
            return match.displayName
        }
        return normalized
    }

    static func normalizeModelID(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("models/") {
            trimmed = String(trimmed.dropFirst("models/".count))
        }
        return trimmed
    }
}

struct AIChatMessage: Identifiable, Equatable, Sendable {
    enum Role: String, Sendable {
        case user
        case model
    }

    let id: UUID
    let role: Role
    let text: String
    let timestamp: Date

    init(id: UUID = UUID(), role: Role, text: String, timestamp: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
    }
}

enum GeminiAPIError: LocalizedError {
    case missingAPIKey
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case emptyResponse
    case network(Error)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Kein Gemini API-Key hinterlegt. Bitte in den Einstellungen oder direkt hier eintragen."
        case .invalidURL:
            return "Ungültige API-URL oder Modell-ID."
        case let .httpError(code, msg):
            switch code {
            case 400:
                return "Anfrage abgelehnt (400): API-Key oder Parameter ungültig. (\(msg))"
            case 401, 403:
                return "Zugriff verweigert (\(code)): Bitte prüfe deinen Gemini API-Key in Google AI Studio."
            case 404:
                return "Modell nicht gefunden (404): Lade in den Einstellungen über „Verfügbare Modelle laden“ die für deinen Key freigeschalteten Modelle."
            case 429:
                return "Free-Tier-Limit erreicht (429): Bitte kurz warten oder in den Einstellungen auf ein Flash-Modell wechseln."
            default:
                return "API-Fehler (\(code)): \(msg)"
            }
        case .emptyResponse:
            return "Gemini hat eine leere Antwort zurückgegeben."
        case let .network(err):
            return "Netzwerkfehler: \(err.localizedDescription)"
        }
    }
}

/// Lightweight native URLSession client for the Google Gemini REST API.
enum GeminiAPIClient {
    private struct GenerateRequest: Encodable {
        struct Part: Encodable {
            let text: String
        }
        struct Content: Encodable {
            let role: String?
            let parts: [Part]
        }
        struct GenerationConfig: Encodable {
            let temperature: Double
            let maxOutputTokens: Int
        }

        let systemInstruction: Content
        let contents: [Content]
        let generationConfig: GenerationConfig
    }

    private struct GenerateResponse: Decodable {
        struct Candidate: Decodable {
            struct Content: Decodable {
                struct Part: Decodable {
                    let text: String?
                }
                let parts: [Part]?
            }
            let content: Content?
        }
        struct APIErrorBody: Decodable {
            let message: String?
        }
        let candidates: [Candidate]?
        let error: APIErrorBody?
    }

    private struct ListModelsResponse: Decodable {
        struct ModelEntry: Decodable {
            let name: String
            let displayName: String?
            let supportedGenerationMethods: [String]?
        }
        struct APIErrorBody: Decodable {
            let message: String?
        }
        let models: [ModelEntry]?
        let error: APIErrorBody?
    }

    static let systemPrompt: String = """
    Du bist ein fachkundiger, kritischer und verständlicher Analyse-Assistent für Schlaf-, HRV- und 1-Kanal-EKG-Daten eines Polar H10 Brustgurts in der iOS-App „H10 Sleep & ECG“.

    Wichtige Grundsätze:
    - Antworte immer auf Deutsch, klar strukturiert (kurze Überschriften, Stichpunkte, prägnante Einordnung).
    - Berücksichtige die physikalischen Grenzen eines 1-Kanal-Brustgurts (Polar H10, 130 Hz EKG, 25 Hz ACC): Unterscheide sauber zwischen echten physiologischen Mustern und möglichen Messartefakten (Elektrodenkontakt, Umdrehen im Bett, Backup-RR-Lücken, Muskelrauschen/EMG, respiratorische Sinusarrhythmie).
    - Bei Schlafdaten: Ordne Schlafdauer, Effizienz, Schlafphasen-Verteilung (Tiefschlaf im 1. Drittel vs. REM morgens), nächtliche HF-Kurve, RMSSD, Atemfrequenz und den subjektiven Morgen-Check-in gemeinsam ein.
    - Bei Rhythmus-Ereignissen (VES, SVES, Pause, AF-Verdacht): Prüfe Plausibilität anhand der RR-Intervalle, Herzfrequenz und Signalqualität; weise sachlich darauf hin, wenn es nach einem möglichen Fehlalarm aussieht, und empfiehl bei wiederkehrenden oder symptomatischen Auffälligkeiten eine ärztliche Abklärung (12-Kanal-EKG / Langzeit-EKG).
    - Stelle niemals verbindliche medizinische Diagnosen und erwähne kurz, dass dies eine Orientierung und kein Ersatz für ärztliche Diagnostik ist, wenn es um Rhythmus-Auffälligkeiten geht.
    """

    /// Fetches all `generateContent`-capable Gemini models currently enabled for the user's API key.
    static func fetchAvailableModels(apiKey: String? = nil) async throws -> [GeminiModelOption] {
        let key = (apiKey ?? KeychainHelper.loadGeminiAPIKey())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else {
            throw GeminiAPIError.missingAPIKey
        }

        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=100") else {
            throw GeminiAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw GeminiAPIError.network(error)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        let decoded = try? JSONDecoder().decode(ListModelsResponse.self, from: data)

        guard (200...299).contains(statusCode) else {
            let msg = decoded?.error?.message ?? String(data: data, encoding: .utf8) ?? "Unbekannter Fehler"
            throw GeminiAPIError.httpError(statusCode: statusCode, message: String(msg.prefix(200)))
        }

        let entries = decoded?.models ?? []
        var options: [GeminiModelOption] = []
        var seen: Set<String> = []

        for entry in entries {
            let methods = entry.supportedGenerationMethods ?? []
            guard methods.contains("generateContent") else { continue }
            let id = GeminiModelStore.normalizeModelID(entry.name)
            let lower = id.lowercased()
            // Keep Gemini text/multimodal chat models; exclude embeddings, image-only, tts, robotics, computer-use
            guard lower.hasPrefix("gemini-") else { continue }
            if lower.contains("embedding") || lower.contains("tts") || lower.contains("image") || lower.contains("imagen") || lower.contains("veo") || lower.contains("aqa") {
                continue
            }
            guard !seen.contains(id) else { continue }
            seen.insert(id)

            let title = (entry.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? id
            options.append(GeminiModelOption(id: id, displayName: title))
        }

        // Sort newest generation first (descending lexicographical on id puts gemini-4 > gemini-3 > gemini-2.5)
        options.sort { lhs, rhs in
            lhs.id.localizedStandardCompare(rhs.id) == .orderedDescending
        }

        if !options.isEmpty {
            GeminiModelStore.availableModels = options
        }
        return options
    }

    static func sendChat(
        contextSummary: String,
        messages: [AIChatMessage],
        modelID: String = GeminiModelStore.selectedModelID,
        apiKey: String? = nil
    ) async throws -> String {
        let key = (apiKey ?? KeychainHelper.loadGeminiAPIKey())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else {
            throw GeminiAPIError.missingAPIKey
        }

        let cleanModel = GeminiModelStore.normalizeModelID(modelID)
        guard !cleanModel.isEmpty,
              let encodedModel = cleanModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encodedModel):generateContent") else {
            throw GeminiAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")

        var apiContents: [GenerateRequest.Content] = []
        for (idx, msg) in messages.enumerated() {
            let text: String
            if idx == 0 && msg.role == .user {
                text = """
                Hier sind die strukturierten Messdaten aus der App:

                \(contextSummary)

                Aufgabe / Frage:
                \(msg.text)
                """
            } else {
                text = msg.text
            }
            apiContents.append(.init(role: msg.role.rawValue, parts: [.init(text: text)]))
        }

        let payload = GenerateRequest(
            systemInstruction: .init(role: nil, parts: [.init(text: systemPrompt)]),
            contents: apiContents,
            generationConfig: .init(temperature: 0.35, maxOutputTokens: 2048)
        )

        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw GeminiAPIError.network(error)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        let decoded = try? JSONDecoder().decode(GenerateResponse.self, from: data)

        guard (200...299).contains(statusCode) else {
            let msg = decoded?.error?.message ?? String(data: data, encoding: .utf8) ?? "Unbekannter Fehler"
            throw GeminiAPIError.httpError(statusCode: statusCode, message: String(msg.prefix(200)))
        }

        let text = decoded?.candidates?
            .first?
            .content?
            .parts?
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let reply = text, !reply.isEmpty else {
            throw GeminiAPIError.emptyResponse
        }
        return reply
    }

    static func testConnection(apiKey: String, modelID: String) async throws -> String {
        let ping = AIChatMessage(role: .user, text: "Antworte nur mit: Verbindung erfolgreich.")
        return try await sendChat(
            contextSummary: "Verbindungstest der H10 Sleep & ECG App.",
            messages: [ping],
            modelID: modelID,
            apiKey: apiKey
        )
    }
}
