import Foundation
import Security
import Observation

enum SmartLightProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case philipsHue
    case webhook

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "Nur Bildschirm (Aus)"
        case .philipsHue: return "Philips Hue Bridge (WLAN)"
        case .webhook: return "Webhook / Home Assistant / WLED"
        }
    }

    var shortName: String {
        switch self {
        case .none: return "Aus"
        case .philipsHue: return "Philips Hue"
        case .webhook: return "Webhook"
        }
    }
}

struct HueLightInfo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

struct SmartLightConfig: Codable, Equatable, Sendable {
    var provider: SmartLightProvider = .none
    var hueBridgeIP: String = ""
    var hueLightID: String = "1"
    var hueLightName: String = ""
    var webhookURL: String = ""
    /// If true, sends a dim/off command when snoozing the alarm.
    var dimOnSnooze: Bool = true
    /// If true, turns the lamp off when dismissing the alarm (usually off so the room stays lit).
    var turnOffOnDismiss: Bool = false
    /// If true (and `turnOffOnDismiss` is false), dims the lamp to 30% warmest white (2000 K) on alarm dismiss.
    var warmDimOnDismiss: Bool = true
    /// If true, keeps using the iPad/iPhone display sunrise in addition to the lamp.
    var alsoUseScreenSunrise: Bool = false

    static let `default` = SmartLightConfig()

    private enum CodingKeys: String, CodingKey {
        case provider, hueBridgeIP, hueLightID, hueLightName, webhookURL
        case dimOnSnooze, turnOffOnDismiss, warmDimOnDismiss, alsoUseScreenSunrise
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decodeIfPresent(SmartLightProvider.self, forKey: .provider) ?? .none
        hueBridgeIP = try c.decodeIfPresent(String.self, forKey: .hueBridgeIP) ?? ""
        hueLightID = try c.decodeIfPresent(String.self, forKey: .hueLightID) ?? "1"
        hueLightName = try c.decodeIfPresent(String.self, forKey: .hueLightName) ?? ""
        webhookURL = try c.decodeIfPresent(String.self, forKey: .webhookURL) ?? ""
        dimOnSnooze = try c.decodeIfPresent(Bool.self, forKey: .dimOnSnooze) ?? true
        turnOffOnDismiss = try c.decodeIfPresent(Bool.self, forKey: .turnOffOnDismiss) ?? false
        warmDimOnDismiss = try c.decodeIfPresent(Bool.self, forKey: .warmDimOnDismiss) ?? true
        alsoUseScreenSunrise = try c.decodeIfPresent(Bool.self, forKey: .alsoUseScreenSunrise) ?? false
    }
}

/// Entitlement-free local smart-light controller for sunrise wake-up lamps.
/// Works 100% with Sideloadly / free Apple IDs (no HomeKit entitlement required).
///
/// Supports:
/// - **Philips Hue Bridge** (local LAN REST API v1 with 1-tap Link-Button pairing & lamp picker)
/// - **Generic HTTP Webhook** (Home Assistant, Shelly, WLED, ESPHome, Tasmota)
///
/// Secrets (Hue API username & optional Webhook Bearer token) are stored exclusively in Keychain.
@MainActor
@Observable
final class SmartLightController {
    static let shared = SmartLightController()

    private enum Keys {
        static let config = "h10.smartLightConfig"
        static let keychainService = "de.jebel.h10sleep.smartlight"
        static let hueUsernameAccount = "hue_api_username"
        static let webhookTokenAccount = "webhook_bearer_token"
    }

    private let defaults = UserDefaults.standard
    private var lastSentProgress: Double = -1.0
    private var lastSendDate: Date = .distantPast
    private var hasTurnedOnInCurrentRamp: Bool = false
    private var activeTask: Task<Void, Never>?
    private var testRampTask: Task<Void, Never>?

    var config: SmartLightConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig()
        }
    }

    private(set) var availableHueLights: [HueLightInfo] = []
    private(set) var statusMessage: String?
    private(set) var statusIsError: Bool = false
    private(set) var isWorking: Bool = false
    private(set) var isTestingRamp: Bool = false

    var isEnabled: Bool {
        config.provider != .none
    }

    var hasHueAPIKey: Bool {
        loadSecret(Keys.hueUsernameAccount) != nil
    }

    var hasWebhookToken: Bool {
        loadSecret(Keys.webhookTokenAccount) != nil
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.config),
           let decoded = try? JSONDecoder().decode(SmartLightConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = .default
        }
    }

    func saveWebhookToken(_ token: String) {
        saveSecret(token, account: Keys.webhookTokenAccount)
    }

    func clearHuePairing() {
        deleteSecret(Keys.hueUsernameAccount)
        availableHueLights = []
        statusIsError = false
        statusMessage = "Hue-Kopplung entfernt."
    }

    // MARK: - Sunrise Control (Called by AppEngine during Smart Alarm)

    func resetRampTracking() {
        lastSentProgress = -1.0
        lastSendDate = .distantPast
        hasTurnedOnInCurrentRamp = false
    }

    /// Maps `progress` in `0.0...1.0` smoothly to brightness (`1...100%`) and color temp (`2000 K` -> `4500 K`).
    /// Throttled so the local bridge / lamp isn't flooded on every 1-second alarm tick.
    func applySunriseProgress(_ progress: Double, force: Bool = false) {
        guard isEnabled else { return }
        let clamped = min(1.0, max(0.0, progress))
        let now = Date()
        if !force {
            let delta = abs(clamped - lastSentProgress)
            guard delta >= 0.025 || now.timeIntervalSince(lastSendDate) >= 3.0 else { return }
        }
        lastSentProgress = clamped
        lastSendDate = now

        let isFirstOn = !hasTurnedOnInCurrentRamp

        activeTask?.cancel()
        let snapshotConfig = config
        activeTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            if isFirstOn && snapshotConfig.provider == .philipsHue {
                // Pre-initialize Hue/Innr bulb at minimum brightness (1) and warmest 2000 K before ramping up
                // so third-party Zigbee bulbs never pre-flash at their last used bright state.
                let preInitOK = await self.sendLightState(config: snapshotConfig, on: true, progress: 0.0, transitionTime: 10)
                if preInitOK {
                    self.hasTurnedOnInCurrentRamp = true
                }
                if clamped > 0.02 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard !Task.isCancelled else { return }
                    let ok = await self.sendLightState(config: snapshotConfig, on: true, progress: clamped, transitionTime: 30)
                    if ok {
                        self.hasTurnedOnInCurrentRamp = true
                    }
                }
            } else {
                let ok = await self.sendLightState(config: snapshotConfig, on: true, progress: clamped, transitionTime: 30)
                if ok {
                    self.hasTurnedOnInCurrentRamp = true
                }
            }
        }
    }

    func dimForSnooze() {
        guard isEnabled, config.dimOnSnooze else { return }
        lastSentProgress = 0.05
        lastSendDate = Date()
        activeTask?.cancel()
        let snapshotConfig = config
        activeTask = Task { [weak self] in
            await self?.sendLightState(config: snapshotConfig, on: true, progress: 0.05, transitionTime: 20)
        }
    }

    func handleAlarmDismiss() {
        guard isEnabled else { return }
        stopTestRamp(turnOffLamp: false)
        resetRampTracking()
        if config.turnOffOnDismiss {
            turnOff()
        } else if config.warmDimOnDismiss {
            // Smoothly dim to 30% brightness & warmest white (2000 K / 500 mired) after waking up
            activeTask?.cancel()
            let snapshotConfig = config
            activeTask = Task { [weak self] in
                await self?.sendExplicitState(
                    config: snapshotConfig,
                    on: true,
                    brightnessPct: 30,
                    kelvin: 2000,
                    transitionTime: 20
                )
            }
        }
    }

    func turnOff() {
        guard isEnabled else { return }
        stopTestRamp(turnOffLamp: false)
        resetRampTracking()
        activeTask?.cancel()
        let snapshotConfig = config
        activeTask = Task { [weak self] in
            await self?.sendLightState(config: snapshotConfig, on: false, progress: 0.0, transitionTime: 10)
        }
    }

    func testSunriseFlash() {
        guard isEnabled else { return }
        stopTestRamp(turnOffLamp: false)
        activeTask?.cancel()
        isWorking = true
        statusMessage = "Teste Lampe…"
        statusIsError = false
        let snapshotConfig = config
        activeTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let ok = await self.sendLightState(config: snapshotConfig, on: true, progress: 0.65, transitionTime: 10)
            guard !Task.isCancelled else { return }
            self.isWorking = false
            if ok {
                self.statusIsError = false
                self.statusMessage = "Test erfolgreich – Lampe hat reagiert."
            } else if self.statusMessage == "Teste Lampe…" {
                self.statusIsError = true
                self.statusMessage = "Keine Antwort von der Lampe. Prüfe IP/URL, WLAN und Berechtigung „Lokales Netzwerk“."
            }
        }
    }

    /// Runs a live 12-second sunrise test ramp (1 % warm amber -> 100 % morning white) on the actual lamp.
    func testSunriseRamp() {
        guard isEnabled else { return }
        stopTestRamp(turnOffLamp: false)
        resetRampTracking()
        isTestingRamp = true
        statusIsError = false
        statusMessage = "Sonnenaufgang-Test läuft (12 s)…"

        testRampTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            let steps = 12
            for step in 0...steps {
                guard !Task.isCancelled else { return }
                let progress = Double(step) / Double(steps)
                self.applySunriseProgress(progress, force: true)
                if step < steps {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
            guard !Task.isCancelled else { return }
            self.isTestingRamp = false
            self.statusIsError = false
            self.statusMessage = "Sonnenaufgang-Test abgeschlossen (100 %)."
        }
    }

    func stopTestRamp(turnOffLamp: Bool = true) {
        testRampTask?.cancel()
        testRampTask = nil
        if isTestingRamp {
            isTestingRamp = false
            if turnOffLamp {
                turnOff()
            }
        }
    }

    // MARK: - Philips Hue Local Pairing & Light Discovery

    func discoverHueBridgeIP() async {
        guard let url = URL(string: "https://discovery.meethue.com") else { return }
        isWorking = true
        statusIsError = false
        statusMessage = "Suche Hue Bridge im WLAN…"
        defer { isWorking = false }

        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            let (data, _) = try await URLSession.shared.data(for: req)
            if let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               let firstIP = arr.first?["internalipaddress"] as? String,
               !firstIP.isEmpty {
                config.hueBridgeIP = firstIP
                statusIsError = false
                statusMessage = "Hue Bridge gefunden: \(firstIP)"
            } else {
                statusIsError = true
                statusMessage = "Keine Bridge automatisch gefunden. Bitte IP aus der Hue App oder Router ablesen."
            }
        } catch {
            statusIsError = true
            statusMessage = "Bridge-Suche fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func pairHueBridge() async {
        let ip = sanitizeHost(config.hueBridgeIP)
        guard !ip.isEmpty else {
            statusIsError = true
            statusMessage = "Bitte zuerst die IP-Adresse der Hue Bridge eingeben."
            return
        }
        guard let url = URL(string: "http://\(ip)/api") else {
            statusIsError = true
            statusMessage = "Ungültige Bridge-IP."
            return
        }

        isWorking = true
        defer { isWorking = false }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = ["devicetype": "h10_sleep_ecg#ios"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            if let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               let first = arr.first {
                if let success = first["success"] as? [String: Any],
                   let username = success["username"] as? String, !username.isEmpty {
                    saveSecret(username, account: Keys.hueUsernameAccount)
                    statusIsError = false
                    statusMessage = "Hue Bridge erfolgreich gekoppelt!"
                    await fetchHueLights()
                    return
                }
                if let err = first["error"] as? [String: Any],
                   let desc = err["description"] as? String {
                    statusIsError = true
                    statusMessage = desc.lowercased().contains("link button")
                        ? "Bitte drücke zuerst den runden Link-Button oben auf deiner Hue Bridge und tippe erneut."
                        : "Hue-Fehler: \(desc)"
                    return
                }
            }
            statusIsError = true
            statusMessage = "Unerwartete Antwort der Hue Bridge."
        } catch {
            statusIsError = true
            statusMessage = "Verbindung zur Hue Bridge fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    func fetchHueLights() async {
        let ip = sanitizeHost(config.hueBridgeIP)
        guard !ip.isEmpty, let username = loadSecret(Keys.hueUsernameAccount),
              let url = URL(string: "http://\(ip)/api/\(username)/lights") else {
            return
        }
        isWorking = true
        defer { isWorking = false }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
                return
            }
            var found: [HueLightInfo] = []
            for (id, info) in dict {
                if let name = info["name"] as? String {
                    found.append(HueLightInfo(id: id, name: name))
                }
            }
            found.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
            availableHueLights = found
            if let selected = found.first(where: { $0.id == config.hueLightID }) {
                config.hueLightName = selected.name
            } else if let first = found.first {
                config.hueLightID = first.id
                config.hueLightName = first.name
            }
            if !found.isEmpty {
                statusIsError = false
                statusMessage = "\(found.count) Hue-Lampe(n) gefunden."
            }
        } catch {
            statusIsError = true
            statusMessage = "Lampen konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    func selectHueLight(id: String) {
        config.hueLightID = id
        if let found = availableHueLights.first(where: { $0.id == id }) {
            config.hueLightName = found.name
        }
    }

    // MARK: - Transport

    @discardableResult
    private func sendLightState(config: SmartLightConfig, on: Bool, progress: Double, transitionTime: Int = 30) async -> Bool {
        let clamped = min(1.0, max(0.0, progress))
        // Perceptual curve (power 1.6) so low-end steps feel smooth on Zigbee/Innr bulbs
        let perceptual = pow(clamped, 1.6)
        let brightnessPct = on ? max(1, min(100, Int((perceptual * 100.0).rounded()))) : 0
        // Smooth warm sunrise ramp: 2000 K (deep warm amber) -> 4500 K (fresh morning daylight)
        let kelvin = Int((2000.0 + 2500.0 * clamped).rounded())
        return await sendExplicitState(
            config: config,
            on: on,
            brightnessPct: brightnessPct,
            kelvin: kelvin,
            transitionTime: transitionTime,
            rawProgress: clamped
        )
    }

    @discardableResult
    private func sendExplicitState(
        config: SmartLightConfig,
        on: Bool,
        brightnessPct: Int,
        kelvin: Int,
        transitionTime: Int = 20,
        rawProgress: Double? = nil
    ) async -> Bool {
        let pct = on ? max(1, min(100, brightnessPct)) : 0
        let safeKelvin = max(2000, min(6500, kelvin))
        let progressVal = rawProgress ?? (Double(pct) / 100.0)

        switch config.provider {
        case .none:
            return false

        case .philipsHue:
            let ip = sanitizeHost(config.hueBridgeIP)
            let lightID = config.hueLightID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !ip.isEmpty, !lightID.isEmpty,
                  let username = loadSecret(Keys.hueUsernameAccount),
                  let url = URL(string: "http://\(ip)/api/\(username)/lights/\(lightID)/state") else {
                return false
            }
            let bri254 = max(1, min(254, Int((Double(pct) / 100.0 * 254.0).rounded())))
            let mired = max(153, min(500, Int((1_000_000.0 / Double(safeKelvin)).rounded())))
            var payload: [String: Any] = [
                "on": on,
                "transitiontime": max(0, transitionTime)
            ]
            if on {
                payload["bri"] = bri254
                payload["ct"] = mired
            }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.timeoutInterval = 6
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let status = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else {
                    return false
                }
                // Philips Hue Bridge v1 returns HTTP 200 even on errors with JSON body `[{"error": {...}}]`
                if let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                   items.contains(where: { $0["error"] != nil }) {
                    return false
                }
                return true
            } catch {
                return false
            }

        case .webhook:
            let trimmedURL = config.webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmedURL),
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else {
                return false
            }
            let payload: [String: Any] = [
                "source": "h10_sleep_ecg",
                "state": on ? "on" : "off",
                "progress": progressVal,
                "brightness_pct": pct,
                "color_temp_kelvin": safeKelvin
            ]
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 6
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = loadSecret(Keys.webhookTokenAccount), !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            do {
                let (_, resp) = try await URLSession.shared.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? -1
                return (200...299).contains(status)
            } catch {
                return false
            }
        }
    }

    private func sanitizeHost(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = host.lowercased()
        if lower.hasPrefix("https://") {
            host = String(host.dropFirst("https://".count))
        } else if lower.hasPrefix("http://") {
            host = String(host.dropFirst("http://".count))
        }
        return host.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Keys.config)
        }
    }

    // MARK: - Keychain

    @discardableResult
    private func saveSecret(_ value: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            return deleteSecret(account)
        }
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Keys.keychainService,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let upd = SecItemUpdate(matchQuery as CFDictionary, attrs as CFDictionary)
        if upd == errSecSuccess { return true }
        guard upd == errSecItemNotFound else { return false }

        var addQuery = matchQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    private func loadSecret(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Keys.keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let str = String(data: data, encoding: .utf8),
              !str.isEmpty else {
            return nil
        }
        return str
    }

    @discardableResult
    private func deleteSecret(_ account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Keys.keychainService,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
