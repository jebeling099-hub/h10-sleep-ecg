import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import H10Analysis

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShoeRecord.name) private var shoes: [ShoeRecord]
    @Query private var allActivities: [ActivitySessionRecord]

    var isPresentedInSheet: Bool = false

    @Bindable private var engine = AppEngine.shared
    @State private var showForgetAlert = false
    @State private var showPowerSheet = false
    @State private var backupExportURL: URL?
    @State private var showBackupImporter = false
    @State private var showSyncFolderPicker = false
    @State private var backupStatusMessage: String?
    @State private var backupStatusIsError = false
    private let syncManager = AppSyncManager.shared
    private let smartLight = SmartLightController.shared
    @State private var webhookTokenInput: String = ""

    // Strava API Settings (Keychain-backed)
    @State private var stravaClientIDInput: String = StravaAPIClient.shared.clientID ?? ""
    @State private var stravaSecretInput: String = ""
    @State private var isStravaConfigured: Bool = StravaAPIClient.shared.isConfigured
    @State private var isStravaConnected: Bool = StravaAPIClient.shared.isConnected
    @State private var stravaAthlete: String? = StravaAPIClient.shared.athleteName
    @State private var stravaAutoUpload: Bool = StravaAPIClient.shared.autoUploadEnabled
    @State private var isConnectingStrava: Bool = false
    @State private var stravaStatusMsg: String?
    @State private var stravaStatusIsError: Bool = false

    // Running Shoe Manager
    @State private var newShoeName: String = ""
    @State private var newShoeMaxKm: Int = 700
    @State private var shoeStatusMessage: String?
    @State private var showStravaDisconnectAlert: Bool = false
    @State private var maxHRRecalcMessage: String?

    // Gemini API Settings (Keychain-backed)
    @State private var geminiKeyInput: String = ""
    @State private var hasGeminiKey: Bool = KeychainHelper.hasGeminiAPIKey
    @State private var availableGeminiModels: [GeminiModelOption] = GeminiModelStore.availableModels
    @State private var selectedGeminiModelID: String = GeminiModelStore.selectedModelID
    @State private var customModelInput: String = ""
    @State private var isLoadingModels: Bool = false
    @State private var isTestingGemini: Bool = false
    @State private var geminiStatusMessage: String?
    @State private var geminiStatusIsError: Bool = false

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var strictnessLabel: String {
        let s = engine.config.detectionStrictness
        if s < 0.35 {
            return "Ausgewogen"
        } else if s < 0.75 {
            return "Konservativ (Empfohlen)"
        } else if s < 0.95 {
            return "Sehr streng"
        } else {
            return "Maximal streng"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                appearanceSection
                deviceSection
                backupSection
                profileSection
                aiSection
                stravaSection
                shoesSection
                strictnessSection
                thresholdsSection
                smartLightSection
                notificationsSection
                sideStoreSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.screenBackground)
            .onAppear {
                hasGeminiKey = KeychainHelper.hasGeminiAPIKey
                availableGeminiModels = GeminiModelStore.availableModels
                selectedGeminiModelID = GeminiModelStore.selectedModelID
                isStravaConfigured = StravaAPIClient.shared.isConfigured
                isStravaConnected = StravaAPIClient.shared.isConnected
                stravaAthlete = StravaAPIClient.shared.athleteName
                stravaAutoUpload = StravaAPIClient.shared.autoUploadEnabled
                engine.refreshMeasuredRestingHR()
            }
            .navigationTitle("Einstellungen")
            .toolbar {
                if isPresentedInSheet {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                            .fontWeight(.semibold)
                    }
                }
            }
            .sheet(isPresented: $showPowerSheet) {
                SensorPowerSheet()
            }
            .fileImporter(
                isPresented: $showBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleBackupImport(result)
            }
            .fileImporter(
                isPresented: $showSyncFolderPicker,
                allowedContentTypes: [.folder],
                allowsMultipleSelection: false
            ) { result in
                handleSyncFolderSelection(result)
            }
            .alert("Gerät vergessen?", isPresented: $showForgetAlert) {
                Button("Abbrechen", role: .cancel) {}
                Button("Vergessen", role: .destructive) {
                    engine.forgetDevice()
                }
            } message: {
                Text("Der gespeicherte Polar H10 wird getrennt und nicht mehr automatisch verbunden.")
            }
        }
    }

    // MARK: - Appearance / Design Theme Section

    private var appearanceSection: some View {
        let tm = AppThemeManager.shared
        return Section {
            ForEach(AppDesignTheme.allCases) { option in
                let isSelected = tm.theme == option
                Button {
                    tm.theme = option
                } label: {
                    HStack(spacing: 12) {
                        HStack(spacing: 3) {
                            ForEach(Array(option.previewColors.enumerated()), id: \.offset) { _, c in
                                Circle()
                                    .fill(c)
                                    .frame(width: 12, height: 12)
                                    .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.displayName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(option.shortDescription)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(tm.accentTint)
                        }
                    }
                    .padding(.vertical, AppSpacing.xs)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Erscheinungsbild & Design")
        } footer: {
            Text("Wechselt sofort zwischen dem klassischen Design, dem kontrastreichen OLED-Studio-Look für EKG/Daten und dem ruhigen Nordic-Calm-Design für Schlaf & Erholung.")
        }
        .sensoryFeedback(.selection, trigger: tm.theme)
    }

    // MARK: - Device Section

    private var deviceSection: some View {
        Section("Polar H10") {
            HStack {
                Text("Status")
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 9, height: 9)
                    Text(engine.connection.displayName)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Gerät")
                Spacer()
                Text(engine.deviceName ?? "Kein Gerät verbunden")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Akku")
                Spacer()
                if let pct = engine.preciseBatteryPercent {
                    let pctStr = String(format: "%.1f %%", pct).replacingOccurrences(of: ".", with: ",")
                    let rawPart = engine.batteryLevel.map { " (\($0) %)" } ?? ""
                    Label("\(pctStr)\(rawPart)", systemImage: UIStyle.batteryIconName(for: Int(pct.rounded())))
                        .foregroundStyle(pct < 25 ? .red : (pct < 45 ? .orange : .secondary))
                        .monospacedDigit()
                } else if let battery = engine.batteryLevel {
                    Label("\(battery) %", systemImage: UIStyle.batteryIconName(for: battery))
                        .foregroundStyle(battery <= 15 ? .red : .secondary)
                        .monospacedDigit()
                } else {
                    Text("–")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Stromverbrauch")
                Spacer()
                if engine.sensorCurrentDrawMA > 0 {
                    let drawStr = String(format: "%.2f mA", engine.sensorCurrentDrawMA).replacingOccurrences(of: ".", with: ",")
                    Text(drawStr)
                        .foregroundStyle(engine.sensorCurrentDrawMA >= 1.0 ? .orange : .green)
                        .monospacedDigit()
                } else {
                    Text("0,00 mA")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if let hours = engine.estimatedRemainingHours, hours.isFinite, hours > 0 {
                HStack {
                    Text("Geschätzte Restlaufzeit")
                    Spacer()
                    Text("ca. \(Int(hours.rounded())) Std.")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Button {
                showPowerSheet = true
            } label: {
                Label("Energie- & Akku-Details", systemImage: "bolt.batteryblock")
            }

            if engine.connection.isActiveOrBusy {
                Button("Trennen") {
                    engine.disconnect()
                }
            } else {
                Button("Verbinden") {
                    engine.connect()
                }
            }

            if engine.deviceName != nil || engine.connection.isActiveOrBusy {
                Button("Gerät vergessen", role: .destructive) {
                    showForgetAlert = true
                }
            }

            Toggle("Automatisch trennen, wenn vom Gurt gelöst (20 s)", isOn: $engine.autoDisconnectOffStrap)
                .tint(.orange)

            Toggle("Beim App-Start automatisch verbinden", isOn: $engine.autoConnectOnLaunch)
                .tint(.orange)

            Toggle("Bewegung & Schlafposition im Schlaf (25 Hz ACC)", isOn: $engine.sleepMovementTrackingEnabled)
                .tint(.orange)

            Toggle("H10-Internes RR-Backup im Schlaf (kostet extra Akku)", isOn: $engine.h10OfflineBackupEnabled)
                .tint(.orange)

            if let notice = engine.autoDisconnectNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - Backup & Restore Section (Datensicherheit & Alltag)

    private var backupSection: some View {
        Section {
            if syncManager.isConfigured {
                HStack {
                    Label(syncManager.folderName ?? "Sync-Ordner", systemImage: "icloud.fill")
                        .foregroundStyle(.blue)
                    Spacer()
                    if let last = syncManager.lastSyncDate {
                        Text(AppFormatters.shortDateTime(last))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Verbunden")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                Toggle("Automatisch synchronisieren", isOn: Bindable(syncManager).autoSyncEnabled)
                    .tint(.blue)

                Button {
                    Task {
                        await syncManager.performSync(context: modelContext, silent: false)
                    }
                } label: {
                    HStack {
                        Label("Jetzt mit iPhone / iPad synchronisieren", systemImage: "arrow.triangle.2.circlepath.icloud")
                        Spacer()
                        if syncManager.isSyncing {
                            ProgressView()
                        }
                    }
                }
                .disabled(syncManager.isSyncing)

                Button("Sync-Ordner wechseln") {
                    showSyncFolderPicker = true
                }

                Button("Sync trennen", role: .destructive) {
                    syncManager.disconnectFolder()
                }
            } else {
                Button {
                    showSyncFolderPicker = true
                } label: {
                    Label("iCloud-Drive-Ordner für Sync wählen", systemImage: "icloud.and.arrow.up")
                }
            }

            if let sMsg = syncManager.lastStatusMessage {
                Text(sMsg)
                    .font(.caption)
                    .foregroundStyle(syncManager.lastStatusIsError ? .red : .green)
            }

            Divider()

            if let url = backupExportURL {
                ShareLink(item: url) {
                    Label("Backup-Datei jetzt speichern / teilen", systemImage: "square.and.arrow.up.fill")
                        .fontWeight(.semibold)
                        .foregroundStyle(.indigo)
                }
            }

            Button {
                do {
                    let url = try AppBackupManager.exportBackupFile(context: modelContext)
                    backupExportURL = url
                    backupStatusIsError = false
                    backupStatusMessage = "Backup erstellt (\(url.lastPathComponent)). Tippe oben auf „Backup-Datei jetzt speichern / teilen“, um es z. B. in iCloud Drive abzulegen."
                } catch {
                    backupStatusIsError = true
                    backupStatusMessage = "Backup-Fehler: \(error.localizedDescription)"
                }
            } label: {
                Label("Vollständiges Backup erstellen (JSON)", systemImage: "externaldrive.badge.plus")
            }

            Button {
                showBackupImporter = true
            } label: {
                Label("Backup wiederherstellen (Import)", systemImage: "arrow.down.doc")
            }

            if let msg = backupStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(backupStatusIsError ? .red : .green)
            }
        } header: {
            Text("iPhone ↔ iPad Sync & Backup")
        } footer: {
            Text("Für Synchronisation zwischen iPhone & iPad (auch mit Sideloadly / kostenloser Apple-ID): Wähle auf beiden Geräten denselben Ordner in iCloud Drive (z. B. „H10Sync“). Änderungen werden automatisch per Datei-Merge abgeglichen. API-Keys bleiben aus Sicherheitsgründen lokal in der Keychain.")
        }
    }

    private func handleSyncFolderSelection(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            do {
                try syncManager.setSyncFolder(url)
                Task {
                    await syncManager.performSync(context: modelContext, silent: false)
                }
            } catch {
                backupStatusIsError = true
                backupStatusMessage = "Ordner konnte nicht gespeichert werden: \(error.localizedDescription)"
            }
        case let .failure(err):
            backupStatusIsError = true
            backupStatusMessage = "Ordnerauswahl fehlgeschlagen: \(err.localizedDescription)"
        }
    }

    private func handleBackupImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let report = try AppBackupManager.importBackup(from: data, context: modelContext)
                backupStatusIsError = false
                backupStatusMessage = report.summaryText
            } catch {
                backupStatusIsError = true
                backupStatusMessage = "Wiederherstellung fehlgeschlagen: \(error.localizedDescription)"
            }
        case let .failure(error):
            backupStatusIsError = true
            backupStatusMessage = "Dateiauswahl fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    // MARK: - Gemini AI Section

    private var aiSection: some View {
        Section {
            HStack {
                Text("API-Key Status")
                Spacer()
                if hasGeminiKey {
                    Label("Gespeichert (Keychain)", systemImage: "lock.shield.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                } else {
                    Text("Nicht eingerichtet")
                        .foregroundStyle(.secondary)
                }
            }

            Picker("Modell", selection: $selectedGeminiModelID) {
                ForEach(pickerGeminiModels) { model in
                    Text(model.displayName).tag(model.id)
                }
            }
            .onChange(of: selectedGeminiModelID) { _, newValue in
                GeminiModelStore.selectedModelID = newValue
            }

            HStack {
                TextField("Eigene Modell-ID (z. B. gemini-3.8-flash)", text: $customModelInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)

                Button("Setzen") {
                    let clean = GeminiModelStore.normalizeModelID(customModelInput)
                    guard !clean.isEmpty else { return }
                    selectedGeminiModelID = clean
                    GeminiModelStore.selectedModelID = clean
                    customModelInput = ""
                    geminiStatusIsError = false
                    geminiStatusMessage = "Modell auf \(clean) gesetzt."
                }
                .disabled(customModelInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                SecureField(hasGeminiKey ? "Neuen API-Key eingeben…" : "Gemini API-Key (AIza…)", text: $geminiKeyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button("Speichern") {
                    let trimmed = geminiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if KeychainHelper.saveGeminiAPIKey(trimmed) {
                        hasGeminiKey = true
                        geminiKeyInput = ""
                        geminiStatusIsError = false
                        geminiStatusMessage = "API-Key sicher in der iOS Keychain gespeichert."
                        loadAvailableGeminiModels()
                    } else {
                        geminiStatusIsError = true
                        geminiStatusMessage = "Fehler beim Speichern in der Keychain."
                    }
                }
                .disabled(geminiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if hasGeminiKey {
                Button {
                    loadAvailableGeminiModels()
                } label: {
                    HStack {
                        Label("Verfügbare Modelle laden", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if isLoadingModels {
                            ProgressView()
                        }
                    }
                }
                .disabled(isLoadingModels || isTestingGemini)

                Button {
                    testGeminiConnection()
                } label: {
                    HStack {
                        Label("Verbindung testen", systemImage: "sparkles")
                        Spacer()
                        if isTestingGemini {
                            ProgressView()
                        }
                    }
                }
                .disabled(isTestingGemini || isLoadingModels)

                Button("API-Key löschen", role: .destructive) {
                    KeychainHelper.deleteGeminiAPIKey()
                    hasGeminiKey = false
                    geminiStatusMessage = "API-Key aus der Keychain entfernt."
                    geminiStatusIsError = false
                }
            }

            if let msg = geminiStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(geminiStatusIsError ? .red : .green)
            }

            if let geminiURL = AppExternalLinks.geminiAPIKeyURL {
                Link(destination: geminiURL) {
                    Label("Kostenlosen Key in Google AI Studio erstellen", systemImage: "arrow.up.right.square")
                }
            }
        } header: {
            Text("KI-Analyse (Google Gemini API)")
        } footer: {
            Text("Dein API-Key bleibt ausschließlich lokal verschlüsselt in der iOS Keychain (niemals in GitHub). Messdaten werden erst gesendet, wenn du im Bericht auf „Mit KI analysieren“ tippst.")
        }
    }

    private var pickerGeminiModels: [GeminiModelOption] {
        if availableGeminiModels.contains(where: { $0.id == selectedGeminiModelID }) {
            return availableGeminiModels
        }
        return [GeminiModelOption(id: selectedGeminiModelID, displayName: selectedGeminiModelID)] + availableGeminiModels
    }

    private func loadAvailableGeminiModels() {
        guard let key = KeychainHelper.loadGeminiAPIKey() else { return }
        isLoadingModels = true
        geminiStatusMessage = nil
        Task {
            do {
                let loaded = try await GeminiAPIClient.fetchAvailableModels(apiKey: key)
                if loaded.isEmpty {
                    geminiStatusIsError = true
                    geminiStatusMessage = "Keine generateContent-fähigen Gemini-Modelle gefunden."
                } else {
                    availableGeminiModels = loaded
                    if !loaded.contains(where: { $0.id == selectedGeminiModelID }), let first = loaded.first {
                        selectedGeminiModelID = first.id
                        GeminiModelStore.selectedModelID = first.id
                    }
                    geminiStatusIsError = false
                    geminiStatusMessage = "\(loaded.count) verfügbare Modelle für deinen Key geladen."
                }
            } catch {
                geminiStatusIsError = true
                geminiStatusMessage = error.localizedDescription
            }
            isLoadingModels = false
        }
    }

    private func testGeminiConnection() {
        guard let key = KeychainHelper.loadGeminiAPIKey() else { return }
        isTestingGemini = true
        geminiStatusMessage = nil
        Task {
            do {
                _ = try await GeminiAPIClient.testConnection(apiKey: key, modelID: selectedGeminiModelID)
                geminiStatusIsError = false
                geminiStatusMessage = "Verbindung zu \(GeminiModelStore.displayName(for: selectedGeminiModelID)) erfolgreich."
            } catch {
                geminiStatusIsError = true
                geminiStatusMessage = error.localizedDescription
            }
            isTestingGemini = false
        }
    }

    // MARK: - Strava Integration Section

    private var stravaSection: some View {
        Section {
            HStack {
                Text("Status")
                Spacer()
                if isStravaConnected {
                    Label(stravaAthlete ?? "Verbunden", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                } else {
                    Text("Nicht verbunden")
                        .foregroundStyle(.secondary)
                }
            }

            TextField("Strava Client ID", text: $stravaClientIDInput)
                .keyboardType(.numberPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            SecureField(isStravaConfigured ? "Neues Client Secret eingeben…" : "Strava Client Secret", text: $stravaSecretInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            Button("Zugangsdaten in Keychain speichern") {
                let cleanID = stravaClientIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanSecret = stravaSecretInput.trimmingCharacters(in: .whitespacesAndNewlines)
                let effectiveSecret = cleanSecret.isEmpty ? (StravaAPIClient.shared.clientSecret ?? "") : cleanSecret
                guard !cleanID.isEmpty && !effectiveSecret.isEmpty else {
                    stravaStatusIsError = true
                    stravaStatusMsg = "Bitte sowohl Strava Client ID als auch Client Secret eingeben."
                    return
                }
                StravaAPIClient.shared.saveCredentials(clientID: cleanID, clientSecret: effectiveSecret)
                stravaSecretInput = ""
                isStravaConfigured = StravaAPIClient.shared.isConfigured
                stravaStatusIsError = false
                stravaStatusMsg = "Strava-Zugangsdaten sicher in der Keychain gespeichert."
            }
            .disabled(stravaClientIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if isStravaConfigured {
                if !isStravaConnected {
                    Button {
                        connectStrava()
                    } label: {
                        HStack {
                            Label("Mit Strava verbinden", systemImage: "arrow.up.right.circle.fill")
                            Spacer()
                            if isConnectingStrava { ProgressView() }
                        }
                    }
                    .disabled(isConnectingStrava)
                } else {
                    Toggle("Outdoor-Läufe automatisch hochladen", isOn: $stravaAutoUpload)
                        .onChange(of: stravaAutoUpload) { _, val in
                            StravaAPIClient.shared.autoUploadEnabled = val
                        }

                    Button("Strava trennen", role: .destructive) {
                        showStravaDisconnectAlert = true
                    }
                    .alert("Strava trennen?", isPresented: $showStravaDisconnectAlert) {
                        Button("Abbrechen", role: .cancel) {}
                        Button("Trennen", role: .destructive) {
                            StravaAPIClient.shared.disconnect()
                            isStravaConnected = false
                            stravaAthlete = nil
                            stravaStatusIsError = false
                            stravaStatusMsg = "Strava-Verbindung getrennt."
                        }
                    } message: {
                        Text("Die gespeicherte Strava-Verbindung auf diesem Gerät wird getrennt.")
                    }
                }
            }

            if let msg = stravaStatusMsg {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(stravaStatusIsError ? .red : .green)
            }

            if let stravaURL = AppExternalLinks.stravaAPISettingsURL {
                Link(destination: stravaURL) {
                    Label("Kostenlose Strava API-App einrichten", systemImage: "arrow.up.right.square")
                }
            }
        } header: {
            Text("Strava-Upload (API v3)")
        } footer: {
            Text("Trage in Strava als „Authorization Callback Domain“ einfach „strava-callback“ ein. Alle Schlüssel bleiben ausschließlich lokal in der iOS Keychain.")
        }
    }

    private func connectStrava() {
        isConnectingStrava = true
        stravaStatusMsg = nil
        Task {
            do {
                try await StravaAPIClient.shared.connect()
                isStravaConfigured = StravaAPIClient.shared.isConfigured
                isStravaConnected = StravaAPIClient.shared.isConnected
                stravaAthlete = StravaAPIClient.shared.athleteName
                stravaStatusIsError = false
                stravaStatusMsg = "Erfolgreich mit Strava verbunden."
            } catch {
                stravaStatusIsError = true
                stravaStatusMsg = error.localizedDescription
            }
            isConnectingStrava = false
        }
    }

    // MARK: - Running Shoes Section

    private var shoesSection: some View {
        Section {
            ForEach(shoes) { shoe in
                let loggedKm = allActivities
                    .filter { $0.shoeName == shoe.name }
                    .reduce(0.0) { $0 + ($1.distanceMeters / 1000.0) } + shoe.initialKm
                let pct = min(1.0, loggedKm / max(1.0, shoe.maxKm))
                VStack(alignment: .leading, spacing: AppSpacing.sm) {
                    HStack {
                        Text(shoe.name)
                            .font(.subheadline.weight(.semibold))
                        if shoe.isDefault {
                            Text("Standard")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.16), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        Text(String(format: "%.0f / %.0f km", loggedKm, shoe.maxKm))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(pct >= 0.9 ? .red : .secondary)
                    }
                    ProgressView(value: pct, total: 1.0)
                        .tint(pct >= 0.9 ? .red : .orange)
                }
                .padding(.vertical, AppSpacing.xs)
                .contentShape(Rectangle())
                .onTapGesture {
                    for s in shoes { s.isDefault = (s.id == shoe.id) }
                    do {
                        try modelContext.save()
                        shoeStatusMessage = nil
                    } catch {
                        shoeStatusMessage = "Speichern fehlgeschlagen: \(error.localizedDescription)"
                    }
                }
            }
            .onDelete { offsets in
                let deletedIDs = offsets.map { shoes[$0].id }
                let deletedIDSet = Set(deletedIDs)
                let deletedWasDefault = offsets.contains { shoes[$0].isDefault }
                for idx in offsets { modelContext.delete(shoes[idx]) }
                if deletedWasDefault,
                   let nextDefault = shoes.first(where: { !deletedIDSet.contains($0.id) }) {
                    nextDefault.isDefault = true
                }
                do {
                    try modelContext.save()
                    for id in deletedIDs {
                        AppSyncManager.shared.recordDeletedShoe(id, context: modelContext)
                    }
                    shoeStatusMessage = nil
                } catch {
                    shoeStatusMessage = "Löschen fehlgeschlagen: \(error.localizedDescription)"
                }
            }

            Stepper("Ziel-Laufleistung: \(newShoeMaxKm) km", value: $newShoeMaxKm, in: 300...1500, step: 50)
                .font(.subheadline)

            HStack {
                TextField("Neuer Laufschuh (z. B. Pegasus 41)", text: $newShoeName)
                Button("Hinzufügen") {
                    let trimmed = newShoeName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    guard !shoes.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
                        shoeStatusMessage = "Ein Schuh mit diesem Namen existiert bereits."
                        return
                    }
                    let shoe = ShoeRecord(name: trimmed, maxKm: Double(newShoeMaxKm), isDefault: shoes.isEmpty)
                    modelContext.insert(shoe)
                    do {
                        try modelContext.save()
                        AppSyncManager.shared.syncIfConfigured(context: modelContext, silent: true)
                        newShoeName = ""
                        shoeStatusMessage = nil
                    } catch {
                        shoeStatusMessage = "Schuh konnte nicht gespeichert werden: \(error.localizedDescription)"
                    }
                }
                .disabled(newShoeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let shoeMsg = shoeStatusMessage {
                Text(shoeMsg)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Laufschuhe (Kilometer-Tracker)")
        } footer: {
            Text("Tippe auf einen Schuh, um ihn als Standard für neue Läufe zu setzen.")
        }
    }

    // MARK: - Profile, Max HR & Karvonen Zones Section

    private var profileSection: some View {
        Section {
            Stepper("Alter: \(engine.userAge) Jahre", value: $engine.userAge, in: 15...90)

            Toggle("Eigene Max-HF verwenden", isOn: $engine.useCustomMaxHR)
                .tint(.red)

            if engine.useCustomMaxHR {
                Stepper(value: $engine.customMaxHR, in: 120...230, step: 1) {
                    HStack {
                        Text("Persönliche Max-HF")
                        Spacer()
                        Text("\(engine.customMaxHR) bpm")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.red)
                    }
                }
            }

            HStack {
                Text("Aktive Max-HF")
                Spacer()
                Text("\(Int(engine.estimatedMaxHR.rounded())) bpm (\(engine.maxHRSourceLabel))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let proposal = engine.pendingThresholdProposal {
                ThresholdZoneProposalCard(
                    proposal: proposal,
                    currentConfig: engine.activeZoneConfiguration,
                    onAccept: {
                        _ = engine.acceptPendingThresholdProposal(recalculateExistingActivities: false)
                        maxHRRecalcMessage = "Physiologische Zonen (LT1 \(proposal.anchors.lt1BPM) / LT2 \(proposal.anchors.lt2BPM) bpm) aktiv."
                    },
                    onDecline: {
                        engine.declinePendingThresholdProposal()
                        maxHRRecalcMessage = "Zonen-Vorschlag abgelehnt – bestehende Zonen bleiben aktiv."
                    }
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            }

            Picker("Zonen-Modell", selection: $engine.hrZoneModelMode) {
                ForEach(HRZoneModelMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .sensoryFeedback(.selection, trigger: engine.hrZoneModelMode)

            if engine.hrZoneModelMode == .percentageMaxHR {
                Toggle("Karvonen-Zonen (mit Ruhepuls)", isOn: $engine.useKarvonenZones)
                    .tint(.orange)
            }

            if (engine.hrZoneModelMode == .percentageMaxHR && engine.useKarvonenZones)
                || engine.hrZoneModelMode == .physiologicalLT
                || engine.hrZoneModelMode == .manualLT {
                HStack {
                    Text("Aktiver Ruhepuls")
                    Spacer()
                    let src = engine.measuredNocturnalRestingHR != nil ? "14-T-Nacht-Median" : "Manuell"
                    Text("\(Int(engine.effectiveRestingHR.rounded())) bpm (\(src))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if engine.measuredNocturnalRestingHR == nil {
                    Stepper("Manueller Ruhepuls: \(engine.manualRestingHR) bpm", value: $engine.manualRestingHR, in: 35...100)
                }
            }

            if engine.hrZoneModelMode == .physiologicalLT {
                if let anchors = engine.activeThresholdAnchors {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Aktive Schwellen (LT1 / LT2)")
                                .font(.subheadline)
                            Spacer()
                            Text("\(anchors.lt1BPM) / \(anchors.lt2BPM) bpm")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.green)
                        }
                        Text("Quelle: \(anchors.sourceLabel) vom \(AppFormatters.shortDate(anchors.testDate))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !engine.activeZoneConfiguration.isUsingPhysiologicalZones {
                        Text("Schwellen sind für aktuelle Max-HF/Ruhepuls nicht plausibel – es greift automatisch der %HRmax-Fallback.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else {
                    Text("Noch keine LT1/LT2-Schwellen übernommen. Starte im Aktivität-Tab den DFA-α1-Schwellentest – bis dahin greift automatisch %HRmax.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if engine.hrZoneModelMode == .manualLT {
                Stepper(value: $engine.manualLT1BPM, in: 70...220, step: 1) {
                    HStack {
                        Text("Manuelle LT1 (Aerob)")
                        Spacer()
                        Text("\(engine.manualLT1BPM) bpm")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
                Stepper(value: $engine.manualLT2BPM, in: 85...230, step: 1) {
                    HStack {
                        Text("Manuelle LT2 (Schwelle)")
                        Spacer()
                        Text("\(engine.manualLT2BPM) bpm")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
                if !HeartRateZone.isPlausibleThresholdPair(
                    lt1: engine.manualLT1BPM,
                    lt2: engine.manualLT2BPM,
                    restingHR: engine.effectiveRestingHR,
                    maxHR: engine.estimatedMaxHR
                ) {
                    Text("Unplausible Eingabe (erfordert Ruhepuls < LT1 < LT2 < Max-HF und LT2 − LT1 ≥ 10 bpm) – es greift automatisch %HRmax.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Resultierende Herzfrequenzzonen (\(engine.zoneMethodLabel))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                let zoneCfg = engine.activeZoneConfiguration
                ForEach(HeartRateZone.allCases) { zone in
                    let range = zone.bpmRange(configuration: zoneCfg)
                    HStack {
                        Text(zone.displayName)
                            .font(.caption)
                            .foregroundStyle(zone.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer()
                        Text("\(range.lowerBound)–\(range.upperBound) bpm")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)

            if !engine.thresholdHistory.isEmpty {
                DisclosureGroup("Schwellen-Historie (\(engine.thresholdHistory.count))") {
                    ForEach(engine.thresholdHistory.prefix(6)) { item in
                        HStack {
                            Text(AppFormatters.shortDate(item.testDate))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("LT1 \(item.lt1BPM) · LT2 \(item.lt2BPM) bpm")
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                    }
                }
                .font(.caption.weight(.medium))
            }

            Button {
                let count = engine.recalculateAllActivitiesForCurrentMaxHR()
                maxHRRecalcMessage = count > 0
                    ? "\(count) Aktivität(en): Zonen & TRIMP neu berechnet."
                    : "Keine abgeschlossenen Aktivitäten mit HF-Verlauf gefunden."
            } label: {
                Label("Bestehende Aktivitäten (Zonen & TRIMP) neu berechnen", systemImage: "arrow.triangle.2.circlepath")
            }

            if let msg = maxHRRecalcMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        } header: {
            Text("Profil, Max-HF & Trainingszonen")
        } footer: {
            Text("Im Modus „Physiologisch (LT1/LT2)“ werden alle 5 Zonen aus deinen DFA-α1-Schwellen berechnet (Z1 < 88 % LT1, Z2 bis LT1, Z3 bis LT1 + 60 % Abstand, Z4 bis LT2, Z5 bis Max-HF). Du kannst jederzeit verlustfrei auf %HRmax/Karvonen zurückschalten.")
        }
    }

    // MARK: - Detection Strictness Section

    private var strictnessSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Erkennungs-Strenge")
                    Spacer()
                    Text(strictnessLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Slider(
                    value: $engine.config.detectionStrictness,
                    in: 0.0...1.0,
                    step: 0.05
                )

                HStack {
                    Text("Ausgewogen")
                    Spacer()
                    Text("\(Int((engine.config.detectionStrictness * 100).rounded())) %")
                        .monospacedDigit()
                    Spacer()
                    Text("Maximal streng")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Arrhythmie-Filter")
        } footer: {
            Text("Höhere Strenge reduziert Fehlalarme durch Atem-Sinusarrhythmie oder Muskelrauschen. Standard ist Konservativ (65 %).")
        }
    }

    // MARK: - Thresholds Section

    private var thresholdsSection: some View {
        Section {
            Stepper(
                value: $engine.config.bradycardiaBPM,
                in: 30...70,
                step: 1
            ) {
                HStack {
                    Text("Bradykardie")
                    Spacer()
                    Text("< \(Int(engine.config.bradycardiaBPM.rounded())) bpm")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Stepper(
                value: $engine.config.tachycardiaBPM,
                in: 80...200,
                step: 5
            ) {
                HStack {
                    Text("Tachykardie")
                    Spacer()
                    Text("> \(Int(engine.config.tachycardiaBPM.rounded())) bpm")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Stepper(
                value: $engine.config.pauseSeconds,
                in: 1.5...5.0,
                step: 0.1
            ) {
                HStack {
                    Text("Pause")
                    Spacer()
                    Text(String(format: "> %.1f s", engine.config.pauseSeconds))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } header: {
            Text("Grenzwerte")
        } footer: {
            Text("Änderungen wirken sofort auf die laufende Analyse. Im Aktivitätsmodus werden Tachykardie-Hinweise automatisch unterdrückt.")
        }
    }

    // MARK: - Smart Wake-Up Light (Philips Hue / Webhook)

    private var smartLightSection: some View {
        Section {
            Picker("Aufwach-Lampe", selection: Bindable(smartLight).config.provider) {
                ForEach(SmartLightProvider.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }

            if smartLight.config.provider == .philipsHue {
                HStack {
                    TextField("Hue Bridge IP (z. B. 192.168.178.42)", text: Bindable(smartLight).config.hueBridgeIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Finden") {
                        Task { await smartLight.discoverHueBridgeIP() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(smartLight.isWorking)
                }

                HStack {
                    Text("Kopplung")
                    Spacer()
                    Text(smartLight.hasHueAPIKey ? "Gekoppelt" : "Nicht gekoppelt")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(smartLight.hasHueAPIKey ? .green : .orange)
                }

                Button {
                    Task { await smartLight.pairHueBridge() }
                } label: {
                    HStack {
                        Label(
                            smartLight.hasHueAPIKey ? "Neu mit Hue Bridge koppeln" : "Link-Button drücken & koppeln",
                            systemImage: "lightbulb.2.fill"
                        )
                        Spacer()
                        if smartLight.isWorking { ProgressView() }
                    }
                }
                .disabled(smartLight.isWorking || smartLight.config.hueBridgeIP.trimmingCharacters(in: .whitespaces).isEmpty)

                if smartLight.hasHueAPIKey {
                    Button {
                        Task { await smartLight.fetchHueLights() }
                    } label: {
                        Label("Lampen von Bridge laden", systemImage: "arrow.clockwise")
                    }
                    .disabled(smartLight.isWorking)

                    if !smartLight.availableHueLights.isEmpty {
                        Picker("Schlafzimmer-Lampe", selection: Binding(
                            get: { smartLight.config.hueLightID },
                            set: { smartLight.selectHueLight(id: $0) }
                        )) {
                            ForEach(smartLight.availableHueLights) { light in
                                Text("\(light.name) (ID \(light.id))").tag(light.id)
                            }
                        }
                    } else {
                        TextField("Lampen-ID (z. B. 1)", text: Bindable(smartLight).config.hueLightID)
                            .keyboardType(.numberPad)
                    }

                    Button("Hue-Kopplung entfernen", role: .destructive) {
                        smartLight.clearHuePairing()
                    }
                }
            } else if smartLight.config.provider == .webhook {
                TextField("Webhook URL (http://… / https://…)", text: Bindable(smartLight).config.webhookURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                SecureField(
                    smartLight.hasWebhookToken ? "Bearer-Token gespeichert (neu eingeben zum Ändern)" : "Optionaler Bearer-Token",
                    text: $webhookTokenInput
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Button("Token speichern") {
                    smartLight.saveWebhookToken(webhookTokenInput)
                    webhookTokenInput = ""
                }
                .disabled(webhookTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if smartLight.isEnabled {
                Toggle("Bildschirm-Sonnenaufgang zusätzlich nutzen", isOn: Bindable(smartLight).config.alsoUseScreenSunrise)
                    .tint(.orange)
                Toggle("Beim Schlummern sanft dimmen", isOn: Bindable(smartLight).config.dimOnSnooze)
                    .tint(.orange)
                Toggle("Beim Ausschalten Lampe mit ausschalten", isOn: Bindable(smartLight).config.turnOffOnDismiss)
                    .tint(.orange)
                if !smartLight.config.turnOffOnDismiss {
                    Toggle("Nach Wecker-Abschalten auf 30 % wärmstes Weiß dimmen", isOn: Bindable(smartLight).config.warmDimOnDismiss)
                        .tint(.orange)
                }

                Button {
                    smartLight.testSunriseFlash()
                } label: {
                    Label("Lampe jetzt testen (65 % warmweiß)", systemImage: "sun.max.fill")
                }
                .disabled(smartLight.isWorking || smartLight.isTestingRamp)

                if smartLight.isTestingRamp {
                    Button(role: .destructive) {
                        smartLight.stopTestRamp(turnOffLamp: true)
                    } label: {
                        Label("Sonnenaufgang-Test stoppen", systemImage: "stop.circle.fill")
                    }
                } else {
                    Button {
                        smartLight.testSunriseRamp()
                    } label: {
                        Label("Sonnenaufgang testen (12 s, 1 % → 100 %)", systemImage: "sun.horizon.fill")
                    }
                    .disabled(smartLight.isWorking)
                }

                Button("Lampe ausschalten") {
                    smartLight.turnOff()
                }
            }

            if let msg = smartLight.statusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(smartLight.statusIsError ? .red : .green)
            }
        } header: {
            Text("Aufwach-Lampe (Smart Light)")
        } footer: {
            Text("Vorbereitet für lokale WLAN-Steuerung ohne HomeKit-Pflicht (funktioniert mit Sideloadly): Philips Hue Bridge (drücke zum Koppeln einmal kurz den runden Knopf auf der Bridge) oder Webhook für Home Assistant, Shelly, WLED & ESPHome. Webhook sendet JSON mit state, progress (0–1), brightness_pct (0–100) und color_temp_kelvin (2000–4500 K).")
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        Section {
            Toggle("Hinweise bei AF-Verdacht & Pausen", isOn: $engine.alertsEnabled)
        } header: {
            Text("Mitteilungen")
        } footer: {
            Text("Sendet eine lokale Mitteilung bei Vorhofflimmern-Verdacht oder längeren Pausen.")
        }
    }

    // MARK: - SideStore Note

    private var sideStoreSection: some View {
        Section("SideStore & Aktualisierung") {
            VStack(alignment: .leading, spacing: 6) {
                Label("Automatisches Refresh alle 7 Tage", systemImage: "arrow.triangle.2.circlepath.circle")
                    .font(.subheadline.weight(.semibold))
                Text("Bei Installation über SideStore läuft die Signatur nach 7 Tagen ab. Halte LocalDevVPN aktiv oder aktualisiere die App rechtzeitig in SideStore, damit sie weiterhin startet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - About & Disclaimer

    private var aboutSection: some View {
        Section("Über & Haftungsausschluss") {
            HStack {
                Text("Version")
                Spacer()
                Text(appVersion)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Kein Medizinprodukt")
                    .font(.subheadline.bold())
                Text(DisclaimerCopy.fullText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
}
