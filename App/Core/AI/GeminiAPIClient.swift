import Foundation

enum GeminiModel: String, CaseIterable, Identifiable, Sendable {
    case flash25 = "gemini-2.5-flash"
    case pro25 = "gemini-2.5-pro"
    case flashLite25 = "gemini-2.5-flash-lite"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .flash25: return "Gemini 2.5 Flash (Empfohlen)"
        case .pro25: return "Gemini 2.5 Pro (Tiefere Analyse)"
        case .flashLite25: return "Gemini 2.5 Flash-Lite (Sehr schnell)"
        }
    }

    var shortName: String {
        switch self {
        case .flash25: return "Gemini 2.5 Flash"
        case .pro25: return "Gemini 2.5 Pro"
        case .flashLite25: return "Gemini 2.5 Flash-Lite"
        }
    }

    private static let defaultsKey = "h10.geminiModel"

    static var selected: GeminiModel {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let model = GeminiModel(rawValue: raw) {
                return model
            }
            return .flash25
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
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
            return "Ungültige API-URL."
        case let .httpError(code, msg):
            switch code {
            case 400:
                return "Anfrage abgelehnt (400): API-Key oder Parameter ungültig. (\(msg))"
            case 401, 403:
                return "Zugriff verweigert (\(code)): Bitte prüfe deinen Gemini API-Key in Google AI Studio."
            case 404:
                return "Modell nicht gefunden (404): Bitte wähle in den Einstellungen ein anderes Gemini-Modell."
            case 429:
                return "Free-Tier-Limit erreicht (429): Bitte kurz warten oder in den Einstellungen auf Gemini 2.5 Flash / Flash-Lite wechseln."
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

    static let systemPrompt: String = """
    Du bist ein fachkundiger, kritischer und verständlicher Analyse-Assistent für Schlaf-, HRV- und 1-Kanal-EKG-Daten eines Polar H10 Brustgurts in der iOS-App „H10 Sleep & ECG“.

    Wichtige Grundsätze:
    - Antworte immer auf Deutsch, klar strukturiert (kurze Überschriften, Stichpunkte, prägnante Einordnung).
    - Berücksichtige die physikalischen Grenzen eines 1-Kanal-Brustgurts (Polar H10, 130 Hz EKG, 25 Hz ACC): Unterscheide sauber zwischen echten physiologischen Mustern und möglichen Messartefakten (Elektrodenkontakt, Umdrehen im Bett, Backup-RR-Lücken, Muskelrauschen/EMG, respiratorische Sinusarrhythmie).
    - Bei Schlafdaten: Ordne Schlafdauer, Effizienz, Schlafphasen-Verteilung (Tiefschlaf im 1. Drittel vs. REM morgens), nächtliche HF-Kurve, RMSSD, Atemfrequenz und den subjektiven Morgen-Check-in gemeinsam ein.
    - Bei Rhythmus-Ereignissen (VES, SVES, Pause, AF-Verdacht): Prüfe Plausibilität anhand der RR-Intervalle, Herzfrequenz und Signalqualität; weise sachlich darauf hin, wenn es nach einem möglichen Fehlalarm aussieht, und empfiehl bei wiederkehrenden oder symptomatischen Auffälligkeiten eine ärztliche Abklärung (12-Kanal-EKG / Langzeit-EKG).
    - Stelle niemals verbindliche medizinische Diagnosen und erwähne kurz, dass dies eine Orientierung und kein Ersatz für ärztliche Diagnostik ist, wenn es um Rhythmus-Auffälligkeiten geht.
    """

    static func sendChat(
        contextSummary: String,
        messages: [AIChatMessage],
        model: GeminiModel = GeminiModel.selected,
        apiKey: String? = nil
    ) async throws -> String {
        let key = (apiKey ?? KeychainHelper.loadGeminiAPIKey())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else {
            throw GeminiAPIError.missingAPIKey
        }

        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model.rawValue):generateContent"
        guard let url = URL(string: urlString) else {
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

    static func testConnection(apiKey: String, model: GeminiModel) async throws -> String {
        let ping = AIChatMessage(role: .user, text: "Antworte nur mit: Verbindung erfolgreich.")
        return try await sendChat(
            contextSummary: "Verbindungstest der H10 Sleep & ECG App.",
            messages: [ping],
            model: model,
            apiKey: apiKey
        )
    }
}
