import SwiftUI
import SwiftData
import UIKit
import H10Analysis

enum AICoachTarget: Equatable, Codable {
    case holisticOverview
    case multiNightTrend
    case sleep(UUID)
    case activity(UUID)
    case rhythmEvent(UUID)
    case compareActivities(UUID, UUID)
    case compareSleeps(UUID, UUID)
}

private struct PersistedAICoachChat: Codable {
    let target: AICoachTarget
    let messages: [AIChatMessage]
    let savedFactsByMessageID: [String: [String]]
}

private enum AICoachChatStore {
    private static let key = "h10.aiCoachPersistedChat.v1"

    static func save(target: AICoachTarget, messages: [AIChatMessage], savedFacts: [UUID: [String]]) {
        let stringMap = Dictionary(uniqueKeysWithValues: savedFacts.map { ($0.key.uuidString, $0.value) })
        let payload = PersistedAICoachChat(target: target, messages: messages, savedFactsByMessageID: stringMap)
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func load() -> (target: AICoachTarget, messages: [AIChatMessage], savedFacts: [UUID: [String]])? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(PersistedAICoachChat.self, from: data) else {
            return nil
        }
        var uuidMap: [UUID: [String]] = [:]
        for (k, v) in decoded.savedFactsByMessageID {
            if let id = UUID(uuidString: k) {
                uuidMap[id] = v
            }
        }
        return (decoded.target, decoded.messages, uuidMap)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct AICoachHubView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sleepSessions: [SleepSessionRecord]
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activities: [ActivitySessionRecord]
    @Query(sort: \RhythmEventRecord.start, order: .reverse) private var rhythmEvents: [RhythmEventRecord]
    @Query(sort: \ShoeRecord.name) private var shoes: [ShoeRecord]

    private let engine = AppEngine.shared
    private let memoryStore = AIMemoryStore.shared

    @State private var hasAPIKey: Bool = KeychainHelper.hasGeminiAPIKey
    @State private var inlineAPIKey: String = ""
    @State private var selectedTarget: AICoachTarget = .holisticOverview
    @State private var activeContext: AIAnalysisContext?

    @State private var messages: [AIChatMessage] = []
    @State private var newlySavedFactsByMessage: [UUID: [String]] = [:]
    @State private var inputText: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var usedModelID: String = GeminiModelStore.selectedModelID
    @State private var usedFallback: Bool = false
    @State private var copiedMessageID: UUID?
    @State private var didRestorePersistedChat: Bool = false
    @State private var activeSendTask: Task<Void, Never>?
    @State private var activeRequestID: UUID = UUID()

    @State private var showDataPicker: Bool = false
    @State private var showMemorySheet: Bool = false
    @FocusState private var isComposerFocused: Bool

    private var completedSleeps: [SleepSessionRecord] {
        sleepSessions.filter { $0.endDate != nil && $0.resultData != nil }
    }

    private var completedActivities: [ActivitySessionRecord] {
        activities.filter { $0.endDate != nil }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !hasAPIKey {
                    apiKeyOnboardingView
                } else {
                    coachWorkspaceView
                }
            }
            .background(AppTheme.screenBackground)
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                hasAPIKey = KeychainHelper.hasGeminiAPIKey
                usedModelID = GeminiModelStore.selectedModelID
                if !didRestorePersistedChat {
                    didRestorePersistedChat = true
                    if let restored = AICoachChatStore.load(), !restored.messages.isEmpty {
                        selectedTarget = restored.target
                        rebuildContextForCurrentTarget(loadSaved: false)
                        // Only restore saved messages if the target session still exists (was not deleted)
                        if selectedTarget == restored.target {
                            messages = restored.messages
                            newlySavedFactsByMessage = restored.savedFacts
                        } else {
                            AICoachChatStore.clear()
                        }
                    } else {
                        rebuildContextForCurrentTarget(loadSaved: true)
                    }
                }
            }
            .onChange(of: AppRouter.shared.showSettings) { _, isShowing in
                if !isShowing {
                    hasAPIKey = KeychainHelper.hasGeminiAPIKey
                    usedModelID = GeminiModelStore.selectedModelID
                }
            }
            .sheet(isPresented: $showDataPicker) {
                AIDataPickerSheet(
                    selectedTarget: selectedTarget,
                    sleeps: completedSleeps,
                    activities: completedActivities,
                    events: Array(rhythmEvents.prefix(40))
                ) { newTarget in
                    activeSendTask?.cancel()
                    activeSendTask = nil
                    activeRequestID = UUID()
                    isLoading = false
                    selectedTarget = newTarget
                    showDataPicker = false
                    rebuildContextForCurrentTarget(loadSaved: true)
                    persistChatState()
                }
            }
            .sheet(isPresented: $showMemorySheet) {
                AIMemoryManagerSheet()
            }
            .onDisappear {
                activeSendTask?.cancel()
                activeSendTask = nil
                activeRequestID = UUID()
                isLoading = false
            }
        }
    }

    // MARK: - Main Workspace

    private var coachWorkspaceView: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        AppInlinePageHeader(
                            title: "KI-Coach",
                            onNewChat: hasAPIKey ? { resetConversation(startAnalysis: false) } : nil,
                            newChatDisabled: isLoading
                        )
                        heroContextCard

                        if visibleMessages.isEmpty && !isLoading {
                            emptyStartCard
                        }

                        ForEach(visibleMessages) { msg in
                            VStack(alignment: .leading, spacing: 6) {
                                messageCard(msg)
                                if let savedFacts = newlySavedFactsByMessage[msg.id], !savedFacts.isEmpty {
                                    savedMemoryBanner(facts: savedFacts)
                                }
                            }
                            .id(msg.id)
                        }

                        if isLoading {
                            loadingCard
                                .id("loading-indicator")
                        }

                        if let err = errorMessage {
                            errorCard(err)
                        }

                        if !isLoading, let ctx = activeContext, !ctx.quickQuestions.isEmpty {
                            quickPromptsSection(ctx.quickQuestions)
                        }

                        Text("Ganzheitliche KI-Einordnung (Fitness, Schlaf, Trends & Gedächtnis) — Chat wird lokal gespeichert · kein Medizinprodukt.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                            .id("bottom-anchor")
                    }
                    .ipadReadableContainer(maxWidth: 780)
                    .padding()
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
                .onChange(of: isLoading) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("bottom-anchor", anchor: .bottom)
                    }
                }
            }

            Divider()
            composerBar
        }
    }

    // MARK: - Hero Context Card

    @ViewBuilder
    private var heroContextCard: some View {
        let info = targetDisplayInfo(for: selectedTarget)

        if !messages.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: info.icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(
                        LinearGradient(colors: [Color.indigo, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )

                Text(info.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    showDataPicker = true
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                        .padding(7)
                        .background(Color.indigo.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(isLoading)
                .accessibilityLabel("Daten oder Vergleich wählen")

                Button {
                    showMemorySheet = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "brain")
                        Text("\(memoryStore.items.count)")
                    }
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.teal)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.teal.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("KI-Gedächtnis öffnen")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
        } else {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.indigo, Color.purple],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 46, height: 46)
                        Image(systemName: info.icon)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(info.title)
                            .font(.headline)
                        Text(info.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 8)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        AppBadgePill(text: "\(completedActivities.count) Aktivitäten", icon: "figure.run", color: .orange)
                        AppBadgePill(text: "\(completedSleeps.count) Nächte", icon: "moon.zzz.fill", color: .indigo)
                        AppBadgePill(text: "\(memoryStore.items.count) gemerkt", icon: "brain.head.profile", color: .teal)
                        Menu {
                            ForEach(GeminiModelStore.availableModels) { option in
                                Button {
                                    GeminiModelStore.selectedModelID = option.id
                                    usedModelID = option.id
                                    usedFallback = false
                                } label: {
                                    if GeminiModelStore.normalizeModelID(usedModelID) == option.id {
                                        Label(option.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(option.displayName)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "cpu")
                                    .font(.caption2.weight(.semibold))
                                Text(GeminiModelStore.displayName(for: usedModelID) + (usedFallback ? " (Fallback)" : ""))
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .foregroundStyle(.indigo)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.indigo.opacity(0.14), in: Capsule())
                        }
                        .accessibilityLabel("KI-Modell wechseln")
                    }
                }

                if let png = activeContext?.imagePNGData, let uiImg = UIImage(data: png) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                }

                HStack(spacing: 12) {
                    Button {
                        showDataPicker = true
                    } label: {
                        Label("Daten / Vergleich wählen", systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .disabled(isLoading)

                    Button {
                        showMemorySheet = true
                    } label: {
                        Label("Gedächtnis (\(memoryStore.items.count))", systemImage: "brain")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                }
            }
            .appHeroCard(gradient: AppTheme.coachGradient, accent: .indigo)
        }
    }

    // MARK: - Empty Start Card

    private var emptyStartCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            AppSectionHeader(title: "Bereit zur Analyse", icon: "sparkles", color: .indigo)

            Text("Gemini berücksichtigt automatisch deine letzten 14 Tage Schlaf & Training (inkl. CTL/ATL/ACWR), deine aktive Max-HF (\(Int(engine.estimatedMaxHR.rounded())) bpm, \(engine.zoneMethodLabel)) sowie dein KI-Gedächtnis. Du kannst auch zwei Sessions direkt vergleichen.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button {
                guard !isLoading else { return }
                isLoading = true
                activeSendTask?.cancel()
                activeSendTask = Task { await runInitialAnalysis() }
            } label: {
                Label("Analyse jetzt starten", systemImage: "sparkles")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
            .disabled(isLoading)
        }
        .appCard()
    }

    // MARK: - Messages

    private var visibleMessages: [AIChatMessage] {
        guard let first = messages.first,
              first.role == .user,
              first.text == activeContext?.initialPrompt else {
            return messages
        }
        return Array(messages.dropFirst())
    }

    private func messageCard(_ msg: AIChatMessage) -> some View {
        let isUser = msg.role == .user
        return HStack(alignment: .top) {
            if isUser { Spacer(minLength: 44) }

            VStack(alignment: .leading, spacing: 8) {
                if !isUser {
                    HStack {
                        Label("KI-Coach", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.indigo)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = msg.text
                            copiedMessageID = msg.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                if copiedMessageID == msg.id { copiedMessageID = nil }
                            }
                        } label: {
                            Label(copiedMessageID == msg.id ? "Kopiert" : "Kopieren",
                                  systemImage: copiedMessageID == msg.id ? "checkmark" : "doc.on.doc")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                markdownText(msg.text)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
            .padding(16)
            .background(
                isUser
                    ? AnyShapeStyle(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                    : AnyShapeStyle(AppTheme.cardBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isUser ? Color.clear : Color.primary.opacity(0.06), lineWidth: 1)
            )
            .foregroundStyle(isUser ? .white : .primary)

            if !isUser { Spacer(minLength: 20) }
        }
    }

    private func savedMemoryBanner(facts: [String]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "brain.head.profile")
                .font(.caption)
                .foregroundStyle(.teal)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text("Neu im KI-Gedächtnis gespeichert:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.teal)
                ForEach(facts, id: \.self) { fact in
                    Text("• \(fact)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var loadingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
                .tint(.indigo)
            VStack(alignment: .leading, spacing: 2) {
                Text("KI-Coach denkt nach…")
                    .font(.subheadline.weight(.semibold))
                Text("Wertet Daten inkl. Fitness- & Schlafkontext aus")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .appCard(padding: 14)
    }

    private func errorCard(_ err: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Analyse fehlgeschlagen", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text(err)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Erneut versuchen") {
                retryLastTurn()
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(.orange)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func quickPromptsSection(_ prompts: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Schnellfragen")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(prompts, id: \.self) { q in
                        Button {
                            sendFollowUp(q)
                        } label: {
                            Text(q)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(Color.indigo.opacity(0.12), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Composer Bar

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField("Frage stellen oder Info zum Merken teilen…", text: $inputText, axis: .vertical)
                .lineLimit(1...4)
                .focused($isComposerFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .disabled(isLoading)

            Button {
                let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                isComposerFocused = false
                inputText = ""
                sendFollowUp(text)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(canSend ? Color.indigo : Color.secondary.opacity(0.4))
            }
            .disabled(!canSend)
        }
        .ipadReadableContainer(maxWidth: 780)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
    }

    private var canSend: Bool {
        !isLoading && !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - API Key Onboarding

    private var apiKeyOnboardingView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 54, height: 54)
                        Image(systemName: "sparkles")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Zentraler KI-Coach")
                            .font(.title3.bold())
                        Text("Google Gemini API · Sicher in der iOS Keychain")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Analysiere Schlafberichte, Aktivitäten, 2-Session-Vergleiche und EKG-Ereignisse zentral an einem Ort – immer im Kontext deiner gesamten Fitness, deines Schlafs und deines persönlichen KI-Gedächtnisses.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let geminiURL = AppExternalLinks.geminiAPIKeyURL {
                    Link(destination: geminiURL) {
                        Label("Kostenlosen API-Key in Google AI Studio erstellen", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Gemini API-Key")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    SecureField("AIza…", text: $inlineAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Button {
                    let trimmed = inlineAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if KeychainHelper.saveGeminiAPIKey(trimmed) {
                        inlineAPIKey = ""
                        hasAPIKey = true
                        rebuildContextForCurrentTarget(loadSaved: true)
                    }
                } label: {
                    Label("Sicher speichern & KI-Coach öffnen", systemImage: "lock.shield.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(inlineAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .ipadReadableContainer(maxWidth: 640)
            .padding(20)
        }
    }

    // MARK: - Context Building & Persistence

    private func buildCurrentHolisticBlock() -> String {
        let batt = BatteryHistoryStore.shared
        let battParts = [
            String(format: "Aktuelle Zelle: %d Tage, %.1f Std. (130 Hz: %.1f h | 1 Hz: %.1f h)", batt.currentCellDaysActive, batt.currentCellTotalHours, batt.currentCellECG130Hours, batt.currentCellLowPower1HzHours),
            engine.preciseBatteryPercent.map { String(format: "Rest: %.0f%%", $0) },
            engine.estimatedRemainingHours.map { String(format: "ca. %.0f h übrig", $0) },
            batt.averageDaysPerCell.map { String(format: "Ø %.0f Tage/Zelle (%d Wechsel)", $0, batt.history.count) }
        ].compactMap { $0 }.joined(separator: " | ")

        let alarm = engine.smartAlarmConfig
        let alarmSummary = alarm.isEnabled
            ? String(format: "Aktiv (%02d:%02d Uhr, Fenster %d Min., Ton: %@, Licht: %@)", alarm.targetHour, alarm.targetMinute, alarm.windowMinutes, alarm.sound.displayName, alarm.sunriseEnabled ? "Ja" : "Nein")
            : "Aus"

        let savedDFATest: WorkoutAnalytics.DFAThresholdTestResult? = UserDefaults.standard
            .data(forKey: "h10.latestDFAThresholdTest")
            .flatMap { try? JSONDecoder().decode(WorkoutAnalytics.DFAThresholdTestResult.self, from: $0) }

        return AIContextBuilder.buildHolisticSnapshot(
            sleepSessions: completedSleeps,
            activities: completedActivities,
            rhythmEvents: rhythmEvents,
            shoes: shoes,
            userAge: engine.userAge,
            maxHR: engine.estimatedMaxHR,
            maxHRSourceLabel: "\(engine.maxHRSourceLabel), \(engine.zoneMethodLabel)",
            zoneConfiguration: engine.activeZoneConfiguration,
            thresholdHistory: engine.thresholdHistory,
            latestDFATest: savedDFATest,
            batterySummary: battParts,
            smartAlarmSummary: alarmSummary,
            memoryPromptBlock: memoryStore.formattedForPrompt()
        )
    }

    private func rebuildContextForCurrentTarget(loadSaved: Bool) {
        let holistic = buildCurrentHolisticBlock()
        let ctx: AIAnalysisContext

        switch selectedTarget {
        case .holisticOverview:
            ctx = AIContextBuilder.forGeneralCoaching(
                sleepSessions: completedSleeps,
                activities: completedActivities,
                rhythmEvents: rhythmEvents,
                shoes: shoes,
                userAge: engine.userAge,
                maxHR: engine.estimatedMaxHR,
                maxHRSourceLabel: "\(engine.maxHRSourceLabel), \(engine.zoneMethodLabel)",
                zoneConfiguration: engine.activeZoneConfiguration,
                thresholdHistory: engine.thresholdHistory,
                latestDFATest: UserDefaults.standard
                    .data(forKey: "h10.latestDFAThresholdTest")
                    .flatMap { try? JSONDecoder().decode(WorkoutAnalytics.DFAThresholdTestResult.self, from: $0) },
                batterySummary: String(format: "Aktuelle Zelle: %d Tage, %.1f Std. (130 Hz: %.1f h | 1 Hz: %.1f h)", BatteryHistoryStore.shared.currentCellDaysActive, BatteryHistoryStore.shared.currentCellTotalHours, BatteryHistoryStore.shared.currentCellECG130Hours, BatteryHistoryStore.shared.currentCellLowPower1HzHours),
                smartAlarmSummary: engine.smartAlarmConfig.isEnabled
                    ? String(format: "Aktiv (%02d:%02d Uhr, Fenster %d Min.)", engine.smartAlarmConfig.targetHour, engine.smartAlarmConfig.targetMinute, engine.smartAlarmConfig.windowMinutes)
                    : "Aus",
                memoryPromptBlock: memoryStore.formattedForPrompt()
            )
        case .multiNightTrend:
            ctx = AIContextBuilder.forMultiNightTrend(
                sessions: completedSleeps,
                userAge: engine.userAge,
                holisticContext: holistic
            )
        case let .sleep(id):
            if let rec = completedSleeps.first(where: { $0.id == id }), let res = rec.result {
                ctx = AIContextBuilder.forSleep(
                    record: rec,
                    result: res,
                    epochs: rec.epochs,
                    recentSessions: completedSleeps,
                    userAge: engine.userAge,
                    holisticContext: holistic
                )
            } else {
                selectedTarget = .holisticOverview
                rebuildContextForCurrentTarget(loadSaved: false)
                return
            }
        case let .activity(id):
            if let rec = completedActivities.first(where: { $0.id == id }) {
                ctx = AIContextBuilder.forActivity(
                    record: rec,
                    samples: rec.hrSamples,
                    userAge: engine.userAge,
                    maxHR: engine.estimatedMaxHR,
                    maxHRSourceLabel: engine.maxHRSourceLabel,
                    holisticContext: holistic
                )
            } else {
                selectedTarget = .holisticOverview
                rebuildContextForCurrentTarget(loadSaved: false)
                return
            }
        case let .rhythmEvent(id):
            if let rec = rhythmEvents.first(where: { $0.id == id }) {
                ctx = AIContextBuilder.forRhythmEvent(
                    record: rec,
                    snippet: rec.snippet,
                    userAge: engine.userAge,
                    holisticContext: holistic
                )
            } else {
                selectedTarget = .holisticOverview
                rebuildContextForCurrentTarget(loadSaved: false)
                return
            }
        case let .compareActivities(idA, idB):
            if let a = completedActivities.first(where: { $0.id == idA }),
               let b = completedActivities.first(where: { $0.id == idB }) {
                ctx = AIContextBuilder.forActivityComparison(
                    first: a,
                    second: b,
                    userAge: engine.userAge,
                    maxHR: engine.estimatedMaxHR,
                    maxHRSourceLabel: engine.maxHRSourceLabel,
                    holisticContext: holistic
                )
            } else {
                selectedTarget = .holisticOverview
                rebuildContextForCurrentTarget(loadSaved: false)
                return
            }
        case let .compareSleeps(idA, idB):
            if let a = completedSleeps.first(where: { $0.id == idA }),
               let b = completedSleeps.first(where: { $0.id == idB }) {
                ctx = AIContextBuilder.forSleepComparison(
                    first: a,
                    second: b,
                    allSessions: completedSleeps,
                    userAge: engine.userAge,
                    holisticContext: holistic
                )
            } else {
                selectedTarget = .holisticOverview
                rebuildContextForCurrentTarget(loadSaved: false)
                return
            }
        }

        activeContext = ctx
        errorMessage = nil
        newlySavedFactsByMessage = [:]

        if loadSaved, let saved = ctx.savedAnalysis, !saved.isEmpty {
            messages = [
                AIChatMessage(role: .user, text: ctx.initialPrompt),
                AIChatMessage(role: .model, text: saved, timestamp: ctx.savedAnalysisDate ?? Date())
            ]
        } else {
            messages = []
        }
    }

    private func persistChatState() {
        if messages.isEmpty {
            AICoachChatStore.clear()
        } else {
            AICoachChatStore.save(
                target: selectedTarget,
                messages: messages,
                savedFacts: newlySavedFactsByMessage
            )
        }
    }

    private func resetConversation(startAnalysis: Bool) {
        activeSendTask?.cancel()
        activeSendTask = nil
        activeRequestID = UUID()
        isLoading = false
        AICoachChatStore.clear()
        rebuildContextForCurrentTarget(loadSaved: false)
        if startAnalysis {
            isLoading = true
            activeSendTask = Task { await runInitialAnalysis() }
        }
    }

    private func runInitialAnalysis() async {
        rebuildContextForCurrentTarget(loadSaved: false)
        guard let ctx = activeContext else {
            isLoading = false
            return
        }
        isLoading = true
        messages = [AIChatMessage(role: .user, text: ctx.initialPrompt)]
        await performSend(persistAsRecordAnalysis: true)
    }

    private func sendFollowUp(_ text: String) {
        guard !isLoading else { return }
        isLoading = true
        if activeContext == nil {
            rebuildContextForCurrentTarget(loadSaved: false)
        }
        // Replace trailing unanswered user message after an error so we never send [user, user]
        if errorMessage != nil, messages.last?.role == .user {
            messages.removeLast()
        }
        messages.append(AIChatMessage(role: .user, text: text))
        persistChatState()
        activeSendTask?.cancel()
        activeSendTask = Task { await performSend(persistAsRecordAnalysis: false) }
    }

    private func retryLastTurn() {
        guard !isLoading else { return }
        isLoading = true
        activeSendTask?.cancel()
        if messages.isEmpty {
            activeSendTask = Task { await runInitialAnalysis() }
        } else {
            activeSendTask = Task { await performSend(persistAsRecordAnalysis: messages.count == 1) }
        }
    }

    private func performSend(persistAsRecordAnalysis: Bool) async {
        guard let ctx = activeContext else { return }
        let targetAtSend = selectedTarget
        let requestID = UUID()
        activeRequestID = requestID
        let freshSummary: String = (targetAtSend == .holisticOverview) ? buildCurrentHolisticBlock() : ctx.dataSummary

        isLoading = true
        errorMessage = nil
        usedModelID = GeminiModelStore.selectedModelID
        usedFallback = false

        do {
            let reply = try await GeminiAPIClient.sendChat(
                contextSummary: freshSummary,
                messages: messages,
                modelID: usedModelID,
                imagePNGData: ctx.imagePNGData,
                allowFallback: true
            )
            // Discard stale reply if the user switched targets or started a new chat mid-flight
            guard !Task.isCancelled, activeRequestID == requestID, selectedTarget == targetAtSend else {
                return
            }
            usedModelID = reply.usedModelID
            usedFallback = reply.usedFallback

            let parsed = AIMemoryParser.parse(reply: reply.text)
            let msg = AIChatMessage(role: .model, text: parsed.cleanedText.isEmpty ? reply.text : parsed.cleanedText)
            messages.append(msg)

            var newlyAdded: [String] = []
            for fact in parsed.extractedFacts {
                if memoryStore.add(fact, category: inferredMemoryCategory(for: fact)) {
                    newlyAdded.append(fact)
                }
            }
            if !newlyAdded.isEmpty {
                newlySavedFactsByMessage[msg.id] = newlyAdded
            }

            if persistAsRecordAnalysis {
                saveAnalysisToRecord(msg.text, target: targetAtSend)
            }
            persistChatState()
        } catch is CancellationError {
            return
        } catch {
            guard activeRequestID == requestID, selectedTarget == targetAtSend else { return }
            errorMessage = error.localizedDescription
        }
        if activeRequestID == requestID {
            isLoading = false
        }
    }

    private func saveAnalysisToRecord(_ text: String, target: AICoachTarget) {
        switch target {
        case let .sleep(id):
            if let rec = completedSleeps.first(where: { $0.id == id }) {
                rec.savedAIAnalysis = text
                rec.savedAIAnalysisDate = Date()
                try? modelContext.save()
            }
        case let .activity(id):
            if let rec = completedActivities.first(where: { $0.id == id }) {
                rec.savedAIAnalysis = text
                rec.savedAIAnalysisDate = Date()
                try? modelContext.save()
            }
        case let .rhythmEvent(id):
            if let rec = rhythmEvents.first(where: { $0.id == id }) {
                rec.savedAIAnalysis = text
                rec.savedAIAnalysisDate = Date()
                try? modelContext.save()
            }
        case .holisticOverview, .multiNightTrend, .compareActivities, .compareSleeps:
            break
        }
    }

    private func inferredMemoryCategory(for fact: String) -> AIMemoryCategory {
        let lower = fact.lowercased()
        if lower.contains("schlaf") || lower.contains("bett") || lower.contains("wecker") || lower.contains("müde") {
            return .sleep
        }
        if lower.contains("verletz") || lower.contains("schmerz") || lower.contains("arzt") || lower.contains("medik") || lower.contains("puls") || lower.contains("ekg") {
            return .health
        }
        if lower.contains("kg") || lower.contains("cm") || lower.contains("alter") || lower.contains("max-hf") {
            return .profile
        }
        return .training
    }

    private func targetDisplayInfo(for target: AICoachTarget) -> (icon: String, title: String, subtitle: String) {
        switch target {
        case .holisticOverview:
            return ("sparkles", "Gesamt-Überblick", "Fitness, Schlaf, Trends & KI-Gedächtnis kombiniert")
        case .multiNightTrend:
            return ("chart.line.uptrend.xyaxis", "Mehr-Tage-Schlaftrend", "Letzte \(min(30, completedSleeps.count)) Nächte im Gesamtkontext")
        case let .sleep(id):
            if let s = completedSleeps.first(where: { $0.id == id }) {
                let scoreStr = s.score.map { "Score \($0)" } ?? "Schlaf"
                return ("moon.zzz.fill", "Schlaf · \(AppFormatters.nightRowDate(s.startDate))", "\(scoreStr) · \(AppFormatters.duration(minutes: s.totalSleepMinutes)) · im Fitnesskontext")
            }
            return ("moon.zzz.fill", "Schlafbericht", "")
        case let .activity(id):
            if let a = completedActivities.first(where: { $0.id == id }) {
                let kmPart = a.distanceMeters >= 50
                    ? String(format: "%.2f km · ", a.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                    : ""
                return (a.activityType.iconName, a.activityType.displayName, "\(AppFormatters.shortDateTime(a.startDate)) · \(kmPart)\(AppFormatters.timer(seconds: a.durationSeconds))")
            }
            return ("figure.run", "Aktivität", "")
        case let .rhythmEvent(id):
            if let e = rhythmEvents.first(where: { $0.id == id }) {
                return ("waveform.path.ecg", e.type?.displayName ?? "EKG-Ereignis", "\(AppFormatters.shortDateTime(e.start)) · inkl. EKG-Bild & Gesamtkontext")
            }
            return ("waveform.path.ecg", "EKG-Ereignis", "")
        case let .compareActivities(idA, idB):
            let a = completedActivities.first(where: { $0.id == idA })
            let b = completedActivities.first(where: { $0.id == idB })
            let sub = "\(a?.activityType.displayName ?? "A") vs. \(b?.activityType.displayName ?? "B") · Direktvergleich"
            return ("arrow.left.arrow.right", "2 Aktivitäten vergleichen", sub)
        case let .compareSleeps(idA, idB):
            let a = completedSleeps.first(where: { $0.id == idA })
            let b = completedSleeps.first(where: { $0.id == idB })
            let sub = "\(a.map { AppFormatters.nightRowDate($0.startDate) } ?? "A") vs. \(b.map { AppFormatters.nightRowDate($0.startDate) } ?? "B")"
            return ("arrow.left.arrow.right", "2 Nächte vergleichen", sub)
        }
    }

    @ViewBuilder
    private func markdownText(_ raw: String) -> some View {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
        } else {
            Text(raw)
        }
    }
}

// MARK: - Data & Comparison Picker Sheet

private enum PickerMode: String, CaseIterable, Identifiable {
    case single = "Einzelanalyse"
    case compare = "2 Sessions vergleichen"
    var id: String { rawValue }
}

private enum CompareDomain: String, CaseIterable, Identifiable {
    case activities = "Aktivitäten"
    case sleeps = "Nächte"
    var id: String { rawValue }
}

private struct AIDataPickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    let selectedTarget: AICoachTarget
    let sleeps: [SleepSessionRecord]
    let activities: [ActivitySessionRecord]
    let events: [RhythmEventRecord]
    let onSelect: (AICoachTarget) -> Void

    @State private var mode: PickerMode = .single
    @State private var compareDomain: CompareDomain = .activities
    @State private var compareFirstID: UUID?
    @State private var compareSecondID: UUID?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Modus", selection: $mode) {
                    ForEach(PickerMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 10)

                if mode == .single {
                    singlePickerList
                } else {
                    comparePickerList
                }
            }
            .background(AppTheme.screenBackground)
            .navigationTitle("Daten zur Analyse wählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
    }

    private var singlePickerList: some View {
        List {
            Section("Überblick & Trends") {
                pickerRow(
                    icon: "sparkles",
                    color: .indigo,
                    title: "Gesamt-Überblick (Fitness & Schlaf)",
                    subtitle: "Letzte 14 Tage Training, Schlaf, CTL/ATL & Gedächtnis",
                    isSelected: selectedTarget == .holisticOverview
                ) {
                    onSelect(.holisticOverview)
                }

                if !sleeps.isEmpty {
                    pickerRow(
                        icon: "chart.line.uptrend.xyaxis",
                        color: .purple,
                        title: "Mehr-Tage-Schlaftrend (7–30 Nächte)",
                        subtitle: "Vergleicht \(min(30, sleeps.count)) Nächte inkl. HRV, Ruhepuls & Check-in",
                        isSelected: selectedTarget == .multiNightTrend
                    ) {
                        onSelect(.multiNightTrend)
                    }
                }
            }

            Section("Aktivitäten (\(activities.count))") {
                if activities.isEmpty {
                    Text("Noch keine abgeschlossenen Aktivitäten vorhanden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(activities.prefix(25)) { act in
                        let kmStr = act.distanceMeters >= 50
                            ? String(format: "%.2f km · ", act.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                            : ""
                        let trimpStr = act.trimpScore.map { " · TRIMP \(Int($0.rounded()))" } ?? ""
                        pickerRow(
                            icon: act.activityType.iconName,
                            color: .orange,
                            title: "\(act.activityType.displayName) · \(AppFormatters.shortDateTime(act.startDate))",
                            subtitle: "\(kmStr)\(AppFormatters.timer(seconds: act.durationSeconds))\(trimpStr)",
                            isSelected: selectedTarget == .activity(act.id)
                        ) {
                            onSelect(.activity(act.id))
                        }
                    }
                }
            }

            Section("Schlafberichte (\(sleeps.count))") {
                if sleeps.isEmpty {
                    Text("Noch keine abgeschlossenen Nächte vorhanden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sleeps.prefix(25)) { sleep in
                        let scoreStr = sleep.score.map { "Score \($0)" } ?? "–"
                        let rhrStr = sleep.result?.restingHR.map { " · RHR \(Int($0.rounded())) bpm" } ?? ""
                        pickerRow(
                            icon: "moon.zzz.fill",
                            color: .indigo,
                            title: AppFormatters.nightRowDate(sleep.startDate),
                            subtitle: "\(scoreStr) · \(AppFormatters.duration(minutes: sleep.totalSleepMinutes))\(rhrStr)",
                            isSelected: selectedTarget == .sleep(sleep.id)
                        ) {
                            onSelect(.sleep(sleep.id))
                        }
                    }
                }
            }

            Section("Herzrhythmus-Ereignisse (\(events.count))") {
                if events.isEmpty {
                    Text("Keine Rhythmus-Ereignisse gespeichert.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(events) { ev in
                        let hasImg = ev.snippetData != nil ? " · EKG-Bild" : ""
                        pickerRow(
                            icon: ev.type?.iconName ?? "waveform.path.ecg",
                            color: ev.type?.color ?? .red,
                            title: "\(ev.type?.displayName ?? ev.typeRaw) · \(AppFormatters.shortDateTime(ev.start))",
                            subtitle: "\(ev.sessionKind.displayName)\(hasImg)",
                            isSelected: selectedTarget == .rhythmEvent(ev.id)
                        ) {
                            onSelect(.rhythmEvent(ev.id))
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var comparePickerList: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $compareDomain) {
                ForEach(CompareDomain.allCases) { d in
                    Text(d.rawValue).tag(d)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .onChange(of: compareDomain) { _, _ in
                compareFirstID = nil
                compareSecondID = nil
            }

            List {
                Section("Tippe genau 2 Einträge an (A & B)") {
                    if compareDomain == .activities {
                        if activities.count < 2 {
                            Text("Für einen Vergleich werden mindestens 2 abgeschlossene Aktivitäten benötigt.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(activities.prefix(25)) { act in
                                let badge = compareBadge(for: act.id)
                                let kmStr = act.distanceMeters >= 50
                                    ? String(format: "%.2f km · ", act.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                                    : ""
                                compareRow(
                                    icon: act.activityType.iconName,
                                    color: .orange,
                                    title: "\(act.activityType.displayName) · \(AppFormatters.shortDateTime(act.startDate))",
                                    subtitle: "\(kmStr)\(AppFormatters.timer(seconds: act.durationSeconds))",
                                    badge: badge
                                ) {
                                    toggleCompareSelection(act.id)
                                }
                            }
                        }
                    } else {
                        if sleeps.count < 2 {
                            Text("Für einen Vergleich werden mindestens 2 abgeschlossene Nächte benötigt.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(sleeps.prefix(25)) { sleep in
                                let badge = compareBadge(for: sleep.id)
                                let scoreStr = sleep.score.map { "Score \($0)" } ?? "–"
                                compareRow(
                                    icon: "moon.zzz.fill",
                                    color: .indigo,
                                    title: AppFormatters.nightRowDate(sleep.startDate),
                                    subtitle: "\(scoreStr) · \(AppFormatters.duration(minutes: sleep.totalSleepMinutes))",
                                    badge: badge
                                ) {
                                    toggleCompareSelection(sleep.id)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)

            if let idA = compareFirstID, let idB = compareSecondID {
                Button {
                    if compareDomain == .activities {
                        onSelect(.compareActivities(idA, idB))
                    } else {
                        onSelect(.compareSleeps(idA, idB))
                    }
                } label: {
                    Label("Vergleich (A vs. B) übernehmen", systemImage: "arrow.left.arrow.right")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .padding()
                .background(.ultraThinMaterial)
            }
        }
    }

    private func compareBadge(for id: UUID) -> String? {
        if compareFirstID == id { return "A" }
        if compareSecondID == id { return "B" }
        return nil
    }

    private func toggleCompareSelection(_ id: UUID) {
        if compareFirstID == id {
            compareFirstID = compareSecondID
            compareSecondID = nil
        } else if compareSecondID == id {
            compareSecondID = nil
        } else if compareFirstID == nil {
            compareFirstID = id
        } else if compareSecondID == nil {
            compareSecondID = id
        } else {
            compareFirstID = compareSecondID
            compareSecondID = id
        }
    }

    private func compareRow(icon: String, color: Color, title: String, subtitle: String, badge: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let b = badge {
                    Text(b)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(b == "A" ? Color.indigo : Color.purple, in: Circle())
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    private func pickerRow(icon: String, color: Color, title: String, subtitle: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.indigo)
                }
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - AI Memory Manager Sheet

private struct AIMemoryManagerSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let memoryStore = AIMemoryStore.shared

    @State private var newFactText: String = ""
    @State private var selectedCategory: AIMemoryCategory = .training
    @State private var showClearAlert: Bool = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Kategorie", selection: $selectedCategory) {
                        ForEach(AIMemoryCategory.allCases) { cat in
                            Label(cat.rawValue, systemImage: cat.iconName).tag(cat)
                        }
                    }

                    HStack(spacing: 10) {
                        TextField("z. B. Ziel: Halbmarathon im Herbst", text: $newFactText)
                        Button("Merken") {
                            if memoryStore.add(newFactText, category: selectedCategory) {
                                newFactText = ""
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)
                        .disabled(newFactText.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                    }
                } header: {
                    Text("Neuen Fakt hinzufügen")
                } footer: {
                    Text("Alle gemerkten Infos werden bei jeder KI-Analyse mitgegeben. Wenn du dem KI-Coach im Chat neue Infos erzählst, speichert er sie ebenfalls automatisch hier.")
                }

                Section("Gespeicherte Infos (\(memoryStore.items.count))") {
                    if memoryStore.items.isEmpty {
                        Text("Noch keine persönlichen Infos gespeichert.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(memoryStore.items) { item in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: item.category.iconName)
                                    .foregroundStyle(.teal)
                                    .frame(width: 22)
                                    .padding(.top, 2)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.text)
                                        .font(.subheadline)
                                    Text(item.category.rawValue)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .onDelete { offsets in
                            // Snapshot IDs first so deleting earlier elements never shifts indices
                            let idsToDelete = offsets.compactMap { idx in
                                idx < memoryStore.items.count ? memoryStore.items[idx].id : nil
                            }
                            for id in idsToDelete {
                                memoryStore.remove(id: id)
                            }
                        }
                    }
                }

                if !memoryStore.items.isEmpty {
                    Section {
                        Button("Gesamtes KI-Gedächtnis leeren", role: .destructive) {
                            showClearAlert = true
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("KI-Gedächtnis")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .alert("KI-Gedächtnis leeren?", isPresented: $showClearAlert) {
                Button("Abbrechen", role: .cancel) {}
                Button("Leeren", role: .destructive) {
                    memoryStore.clearAll()
                }
            } message: {
                Text("Alle gespeicherten persönlichen Infos für den KI-Coach werden gelöscht.")
            }
        }
    }
}
