import Foundation

struct GeminiModelOption: Identifiable, Hashable, Codable, Sendable {
    let id: String          // e.g. "gemini-flash-lite-latest" or "gemini-3.8-flash"
    let displayName: String // e.g. "Gemini Flash-Lite Latest (Empfohlen)"
}

struct GeminiReply: Sendable {
    let text: String
    let usedModelID: String
    let usedFallback: Bool
}

enum GeminiModelStore {
    private static let selectedKey = "h10.geminiSelectedModelID"
    private static let legacySelectedKey = "h10.geminiModel"
    private static let cachedModelsKey = "h10.geminiCachedModels"

    static let defaultModels: [GeminiModelOption] = [
        GeminiModelOption(id: "gemini-flash-lite-latest", displayName: "Gemini Flash-Lite Latest (Empfohlen)"),
        GeminiModelOption(id: "gemini-3.5-flash-lite", displayName: "Gemini 3.5 Flash-Lite"),
        GeminiModelOption(id: "gemini-3.1-flash-lite", displayName: "Gemini 3.1 Flash-Lite"),
        GeminiModelOption(id: "gemini-3.8-flash", displayName: "Gemini 3.8 Flash"),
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
            return "gemini-flash-lite-latest"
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

    /// Builds an ordered fallback list starting with `primary` followed by reliable Flash-Lite / Flash models.
    static func fallbackCandidates(startingWith primary: String) -> [String] {
        var list: [String] = []
        var seen: Set<String> = []
        func add(_ id: String) {
            let n = normalizeModelID(id)
            guard !n.isEmpty, !seen.contains(n) else { return }
            seen.insert(n)
            list.append(n)
        }

        add(primary)
        // Prefer real fetched models for the user's API key before static fallback IDs
        for m in availableModels where m.id.lowercased().contains("flash-lite") {
            add(m.id)
        }
        for m in availableModels where m.id.lowercased().contains("flash") && !m.id.lowercased().contains("preview") {
            add(m.id)
        }
        add("gemini-flash-lite-latest")
        add("gemini-2.5-flash-lite")
        add("gemini-2.5-flash")
        return Array(list.prefix(4))
    }
}

struct AIChatMessage: Identifiable, Equatable, Codable, Sendable {
    enum Role: String, Codable, Sendable {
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
                return "Free-Tier-Limit erreicht (429): Bitte kurz warten."
            case 503:
                return "Google-Server derzeit überlastet (503) – auch die Fallback-Modelle waren ausgelastet. Bitte in 1 Minute erneut versuchen."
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

/// Lightweight native URLSession client for the Google Gemini REST API
/// with multimodal PNG support and automatic 503/429/404 retry & model fallback.
enum GeminiAPIClient {
    private struct GenerateRequest: Encodable {
        struct InlineData: Encodable {
            let mimeType: String
            let data: String
        }
        struct Part: Encodable {
            let text: String?
            let inlineData: InlineData?
            init(text: String) {
                self.text = text
                self.inlineData = nil
            }
            init(pngData: Data) {
                self.text = nil
                self.inlineData = InlineData(mimeType: "image/png", data: pngData.base64EncodedString())
            }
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
            let finishReason: String?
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
    Du bist Gemini, ein hilfreicher, direkter und fachkundiger Gesprächspartner für die Schlaf-, HRV-, Trainings- und 1-Kanal-EKG-Daten des Nutzers (Polar H10 Brustgurt in „H10 Sleep & ECG“).

    Stil & Kommunikation:
    - Antworte genau wie Gemini im normalen Chat: natürlich, flüssig, locker-sachlich und flexibel auf die konkrete Frage abgestimmt.
    - Verwende KEIN starres Antwort-Schema (keine fest vorgeschriebenen nummerierten 1–4-Blöcke oder immer gleichen Überschriften). Nutze kurze Absätze, Stichpunkte oder kleine Tabellen nur dann, wenn sie wirklich sinnvoll und übersichtlich sind.
    - Geh direkt auf die Frage ein. Wenn der Nutzer eine kurze Nachfrage stellt, antworte auch knackig und direkt.

    Umgang mit den Messdaten:
    - Dir liegen detaillierte Roh- und Zeitreihendaten (Uhrzeiten, Schlafphasen, Herzfrequenz, HRV/RMSSD, Atmung, Aktivität/Bewegung, DFA-α1, Kadenz, Pace, Höhenmeter, Splits, EKG-Ereignisse) vor. Zitiere bei Fragen ruhig konkrete Uhrzeiten und Zahlenwerte aus den Daten!
    - Berücksichtige den Gesamtkontext (Fitness/TRIMP, Schlafhistorie, Ruhepuls, persönliche Max-HF und gespeichertes KI-Gedächtnis) und ziehe sinnvolle Querverbindungen.
    - Denk bei Auffälligkeiten kritisch an die Grenzen eines 1-Kanal-Brustgurts (Polar H10, 130 Hz EKG, 25 Hz ACC): Kontaktverlust, Verrutschen, Backup-RR-Lücken, Muskelrauschen oder Atem-Sinusarrhythmie.
    - Wenn ein EKG-Bild beiliegt, schau dir P-Wellen, QRS-Breite, T-Wellen und Grundlinie visuell mit an.
    - KI-Gedächtnis: Wenn der Nutzer dir neue, dauerhaft wichtige Infos nennt (Ziele, Wettkämpfe, Verletzungen, Medikamente, Vorlieben), hänge ganz am Ende für jeden neuen Fakt eine eigene Zeile im exakten Format `[MERKEN: Kurzer präziser Fakt]` an. Wiederhole keine bereits gespeicherten Fakten.
    - Stelle keine verbindlichen medizinischen Diagnosen (kurzer, unaufdringlicher Hinweis nur wenn es um medizinische/Rhythmus-Fragen geht).
    """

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
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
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
            guard lower.hasPrefix("gemini-") else { continue }
            if lower.contains("embedding") || lower.contains("tts") || lower.contains("image") || lower.contains("imagen") || lower.contains("veo") || lower.contains("aqa") {
                continue
            }
            guard !seen.contains(id) else { continue }
            seen.insert(id)

            let title = (entry.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? id
            options.append(GeminiModelOption(id: id, displayName: title))
        }

        options.sort { lhs, rhs in
            lhs.id.localizedStandardCompare(rhs.id) == .orderedDescending
        }

        if !options.isEmpty {
            GeminiModelStore.availableModels = options
        }
        return options
    }

    /// Sends chat with optional multimodal PNG image, automatic 503 backoff retry, and Flash-Lite fallback.
    static func sendChat(
        contextSummary: String,
        messages: [AIChatMessage],
        modelID: String = GeminiModelStore.selectedModelID,
        imagePNGData: Data? = nil,
        apiKey: String? = nil,
        allowFallback: Bool = true
    ) async throws -> GeminiReply {
        let key = (apiKey ?? KeychainHelper.loadGeminiAPIKey())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else {
            throw GeminiAPIError.missingAPIKey
        }

        let primary = GeminiModelStore.normalizeModelID(modelID)
        let candidates = allowFallback
            ? GeminiModelStore.fallbackCandidates(startingWith: primary)
            : [primary]

        var primaryError: Error?
        var lastError: Error = GeminiAPIError.emptyResponse

        for (idx, candidateModel) in candidates.enumerated() {
            let maxAttempts = (idx == 0) ? 2 : 1 // 1 quick retry on primary 503, then move to fallback
            attemptLoop: for attempt in 0..<maxAttempts {
                try Task.checkCancellation()
                do {
                    let text = try await executeSingleCall(
                        contextSummary: contextSummary,
                        messages: messages,
                        modelID: candidateModel,
                        imagePNGData: imagePNGData,
                        apiKey: key
                    )
                    return GeminiReply(
                        text: text,
                        usedModelID: candidateModel,
                        usedFallback: candidateModel != primary
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch let err as GeminiAPIError {
                    if idx == 0 {
                        primaryError = err
                    }
                    lastError = err
                    switch err {
                    case let .httpError(code, _) where code == 429:
                        // Global rate limit: abort immediately instead of cycling through all fallback models
                        throw err
                    case let .httpError(code, _) where code == 503 || code == 404:
                        if code == 503 && attempt + 1 < maxAttempts {
                            try await Task.sleep(nanoseconds: 1_800_000_000)
                            continue attemptLoop
                        }
                        break attemptLoop // immediately advance to next fallback candidate
                    default:
                        throw err // 400/401/403/network -> don't retry blindly
                    }
                } catch {
                    throw error
                }
            }
        }

        // Preserve primary 503/429 error instead of masking it with a fallback candidate's 404
        if let pErr = primaryError,
           case let GeminiAPIError.httpError(pCode, _) = pErr,
           (pCode == 503 || pCode == 429),
           case let GeminiAPIError.httpError(lCode, _) = lastError,
           lCode == 404 {
            throw pErr
        }
        throw lastError
    }

    private static func executeSingleCall(
        contextSummary: String,
        messages: [AIChatMessage],
        modelID: String,
        imagePNGData: Data?,
        apiKey: String
    ) async throws -> String {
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
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        var apiContents: [GenerateRequest.Content] = []
        var injectedContext = false

        func appendTurn(role: String, parts: [GenerateRequest.Part]) {
            if let last = apiContents.last, last.role == role {
                // Coalesce adjacent same-role turns (e.g. after a failed prior turn) so Gemini never rejects with HTTP 400
                apiContents[apiContents.count - 1] = GenerateRequest.Content(
                    role: role,
                    parts: last.parts + parts
                )
            } else {
                apiContents.append(.init(role: role, parts: parts))
            }
        }

        // Gemini API requires `contents` to start with role "user" and carry context + optional image
        if let first = messages.first, first.role == .model {
            var introParts: [GenerateRequest.Part] = [
                GenerateRequest.Part(text: "Hier sind die strukturierten Messdaten aus der App:\n\n\(contextSummary)")
            ]
            if let png = imagePNGData, !png.isEmpty {
                introParts.append(GenerateRequest.Part(pngData: png))
            }
            appendTurn(role: "user", parts: introParts)
            injectedContext = true
        }

        for msg in messages {
            if !injectedContext && msg.role == .user {
                let text = """
                Hier sind die strukturierten Messdaten aus der App:

                \(contextSummary)

                Aufgabe / Frage:
                \(msg.text)
                """
                var parts: [GenerateRequest.Part] = [GenerateRequest.Part(text: text)]
                if let png = imagePNGData, !png.isEmpty {
                    parts.append(GenerateRequest.Part(pngData: png))
                }
                appendTurn(role: msg.role.rawValue, parts: parts)
                injectedContext = true
            } else {
                appendTurn(role: msg.role.rawValue, parts: [.init(text: msg.text)])
            }
        }
        guard !apiContents.isEmpty else {
            throw GeminiAPIError.emptyResponse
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
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch {
            throw GeminiAPIError.network(error)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        let decoded = try? JSONDecoder().decode(GenerateResponse.self, from: data)

        guard (200...299).contains(statusCode) else {
            let msg = decoded?.error?.message ?? String(data: data, encoding: .utf8) ?? "Unbekannter Fehler"
            throw GeminiAPIError.httpError(statusCode: statusCode, message: String(msg.prefix(200)))
        }

        let firstCandidate = decoded?.candidates?.first
        let finishReason = firstCandidate?.finishReason?.uppercased()
        let text = firstCandidate?
            .content?
            .parts?
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let reply = text, !reply.isEmpty else {
            if let reason = finishReason, !reason.isEmpty, reason != "STOP" {
                throw GeminiAPIError.httpError(
                    statusCode: statusCode,
                    message: "Antwort abgebrochen (\(reason))."
                )
            }
            throw GeminiAPIError.emptyResponse
        }
        return reply
    }

    static func testConnection(apiKey: String, modelID: String) async throws -> String {
        let ping = AIChatMessage(role: .user, text: "Antworte nur mit: Verbindung erfolgreich.")
        let reply = try await sendChat(
            contextSummary: "Verbindungstest der H10 Sleep & ECG App.",
            messages: [ping],
            modelID: modelID,
            imagePNGData: nil,
            apiKey: apiKey,
            allowFallback: false
        )
        return reply.text
    }
}
