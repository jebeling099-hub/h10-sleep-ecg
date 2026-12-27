import SwiftUI
import SwiftData
import AVFoundation
import H10Analysis

struct SleepView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sessions: [SleepSessionRecord]

    @Bindable private var engine = AppEngine.shared
    private let smartLight = SmartLightController.shared
    @State private var openedSession: SleepSessionRecord?
    @State private var showNightstand = false
    @State private var showSmartLightSheet = false
    @State private var pendingFinishFromNightstand = false
    @State private var currentOutputVolume: Float = AVAudioSession.sharedInstance().outputVolume
    @State private var volumeObservation: NSKeyValueObservation?
    @State private var isAlarmOptionsExpanded = false
    @State private var saveErrorMessage: String?
    @State private var sleepToggleHapticTrigger = 0

    private static let alarmTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f
    }()

    private var alarmTargetDateBinding: Binding<Date> {
        Binding(
            get: {
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                comps.hour = engine.smartAlarmConfig.targetHour
                comps.minute = engine.smartAlarmConfig.targetMinute
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                engine.smartAlarmConfig.targetHour = comps.hour ?? 7
                engine.smartAlarmConfig.targetMinute = comps.minute ?? 0
            }
        )
    }

    private var weekendTargetDateBinding: Binding<Date> {
        Binding(
            get: {
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                comps.hour = engine.smartAlarmConfig.weekendHour
                comps.minute = engine.smartAlarmConfig.weekendMinute
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                engine.smartAlarmConfig.weekendHour = comps.hour ?? 8
                engine.smartAlarmConfig.weekendMinute = comps.minute ?? 30
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ReadinessCardView()
                nightControlCard
                personalCycleCard
                recordedNightsSection
            }
            .ipadReadableContainer()
            .padding()
        }
        .background(AppThemeManager.shared.screenBackground)
        .navigationTitle("Schlaf")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            AppToolbarUtilities()
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationDestination(item: $openedSession) { record in
            SleepReportView(record: record)
        }
        .fullScreenCover(isPresented: $showNightstand, onDismiss: {
            if pendingFinishFromNightstand {
                pendingFinishFromNightstand = false
                Task {
                    let finishedID = await engine.dismissSmartAlarm(stopNightAndAnalyze: true)
                    if let id = finishedID {
                        openSession(withID: id)
                    }
                }
            }
        }) {
            NightstandModeView {
                pendingFinishFromNightstand = true
            }
        }
        .sheet(isPresented: $showSmartLightSheet) {
            SmartLightSetupSheet()
        }
        .alert("Speicherfehler", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "")
        }
        .onAppear {
            let audioSession = AVAudioSession.sharedInstance()
            currentOutputVolume = audioSession.outputVolume
            if volumeObservation == nil {
                volumeObservation = audioSession.observe(\.outputVolume, options: [.new]) { _, change in
                    guard let newVolume = change.newValue else { return }
                    Task { @MainActor in
                        currentOutputVolume = newVolume
                    }
                }
            }
        }
        .onDisappear {
            volumeObservation?.invalidate()
            volumeObservation = nil
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                currentOutputVolume = AVAudioSession.sharedInstance().outputVolume
            }
        }
    }

    private var personalCycleCard: some View {
        let stageLists: [[SleepStage]] = sessions
            .filter { $0.endDate != nil && $0.result != nil }
            .prefix(20)
            .compactMap { $0.result?.stages }
        let cycle = SleepDeepMetrics.computePersonalCycleLength(nightsStages: stageLists, bedtime: Date())

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                AppSectionHeader(
                    title: "Dein Schlafzyklus-Takt",
                    icon: "clock.arrow.2.circlepath",
                    color: .indigo,
                    subtitle: cycle.isPersonalized
                        ? "Aus \(cycle.measuredCyclesCount) gemessenen Zyklen"
                        : "Richtwert (persönlich ab 3 Zyklen)"
                )
                AppBadgePill(
                    text: "\(Int(cycle.cycleLengthMinutes.rounded())) Min.",
                    color: .indigo
                )
            }

            HStack(spacing: 8) {
                ForEach(Array(cycle.suggestedWakeDates.enumerated()), id: \.offset) { idx, date in
                    let cycles = idx + 4
                    VStack(spacing: 2) {
                        Text("\(cycles) Zyklen")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(Self.alarmTimeFormatter.string(from: date))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.75, style: .continuous))
                }
            }
        }
        .appCard(accent: .indigo)
    }

    private var recordedNightsSection: some View {
        let completedSessions = sessions.filter { $0.id != engine.activeSession?.id }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "Aufgezeichnete Nächte",
                    icon: "moon.zzz.fill",
                    color: .indigo,
                    subtitle: completedSessions.isEmpty ? nil : "\(completedSessions.count) Nächte gespeichert"
                )
                if !completedSessions.isEmpty {
                    Button {
                        AppRouter.shared.selectedTab = .trends
                    } label: {
                        AppBadgePill(text: "Trends", icon: "chart.xyaxis.line", color: .teal)
                    }
                    .buttonStyle(.plain)
                }
            }

            if completedSessions.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "moon.stars.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.indigo)
                    Text("Bereit für deine erste Nacht")
                        .font(.headline)
                    Text("Noch keine abgeschlossenen Nächte vorhanden. Tipp: Befeuchte den Polar H10 vor dem Schlafengehen und lasse das iPhone am Ladekabel.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 26)
                .padding(.horizontal, 12)
                .appCard()
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(completedSessions) { session in
                        NavigationLink {
                            SleepReportView(record: session)
                        } label: {
                            SleepSessionRow(record: session)
                                .appCard(padding: 14)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                deleteSessionAndOrphanedEvents(session)
                            } label: {
                                Label("Nacht löschen", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Night Control Card

    @ViewBuilder
    private var nightControlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if engine.isFinishingSession {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("Nacht wird ausgewertet…")
                        .font(.headline)
                    Text("Backup-RR-Daten werden vom Polar H10 geladen und analysiert.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else if let active = engine.activeSession {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Schlafaufzeichnung läuft", systemImage: "moon.zzz.fill")
                            .font(.headline)
                            .foregroundStyle(.indigo)
                        Text("Gestartet um \(Self.alarmTimeFormatter.string(from: active.startDate)) Uhr")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 10, height: 10)
                }

                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let elapsed = context.date.timeIntervalSince(active.startDate)
                    Text(AppFormatters.timer(seconds: elapsed))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 4)
                }

                HStack {
                    Label(engine.connection.displayName, systemImage: engine.connection.iconName)
                    Spacer()
                    if let hr = engine.heartRate {
                        Label("\(hr) bpm", systemImage: "heart.fill")
                            .foregroundStyle(.red)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                hintsBox

                if engine.isSmartAlarmRinging {
                    VStack(spacing: 10) {
                        HStack {
                            Label("Sanfter Wecker aktiv", systemImage: "alarm.waves.left.and.right.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.orange)
                            Spacer()
                            if let reason = engine.smartAlarmTriggerReason {
                                Text(reason.displayName)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }

                        HStack(spacing: 10) {
                            Button {
                                engine.snoozeSmartAlarm()
                            } label: {
                                Label("Schlummern (\(engine.smartAlarmConfig.snoozeMinutes)m)", systemImage: "zzz")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)

                            Button {
                                Task {
                                    if let finishedID = await engine.dismissSmartAlarm(stopNightAndAnalyze: true) {
                                        openSession(withID: finishedID)
                                    }
                                }
                            } label: {
                                Label("Wach & Auswerten", systemImage: "sun.max.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                        }
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                } else if engine.isSmartAlarmSnoozing, let until = engine.smartAlarmSnoozeUntil {
                    HStack(spacing: 8) {
                        Image(systemName: "zzz")
                            .foregroundStyle(.orange)
                        Text("Schlummert bis \(Self.alarmTimeFormatter.string(from: until))\(engine.smartAlarmConfig.smartSnoozeEnabled ? " · Smart-Snooze" : "")")
                            .font(.caption.weight(.medium))
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                } else if engine.isSmartAlarmArmed, let target = engine.smartAlarmTargetDate {
                    let winStart = target.addingTimeInterval(-Double(engine.smartAlarmConfig.windowMinutes) * 60.0)
                    HStack(spacing: 8) {
                        Image(systemName: "alarm.fill")
                            .foregroundStyle(.indigo)
                        Text("Weckfenster: \(Self.alarmTimeFormatter.string(from: winStart)) – \(Self.alarmTimeFormatter.string(from: target))")
                            .font(.caption.weight(.medium).monospacedDigit())
                        Spacer()
                        Text(engine.smartAlarmConfig.sound.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }

                Button {
                    showNightstand = true
                } label: {
                    Label("Nachttisch-Modus öffnen", systemImage: "moon.haze.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)

                if !engine.isSmartAlarmRinging {
                    Button {
                        sleepToggleHapticTrigger += 1
                        Task {
                            if let finishedID = await engine.stopNight() {
                                openSession(withID: finishedID)
                            }
                        }
                    } label: {
                        Label("Aufwachen", systemImage: "sun.max.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .sensoryFeedback(.impact(weight: .medium), trigger: sleepToggleHapticTrigger)
                }
            } else {
                HStack {
                    Label("Bereit für die Nacht", systemImage: "moon.stars.fill")
                        .font(.headline)
                    Spacer()
                    Text(engine.connection.displayName)
                        .font(.caption)
                        .foregroundStyle(engine.connection.color)
                }

                if engine.activeActivity != nil {
                    HStack(spacing: 8) {
                        Image(systemName: "figure.run")
                            .foregroundStyle(.orange)
                        Text("Bitte zuerst die laufende Aktivität beenden, bevor eine Schlafaufzeichnung gestartet wird.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if engine.connection != .connected {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Polar H10 ist noch nicht verbunden. Bitte Gurt anlegen und befeuchten.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                smartAlarmSetupCard

                Button {
                    sleepToggleHapticTrigger += 1
                    engine.startNight()
                    if engine.activeSession != nil && engine.smartAlarmConfig.isEnabled && engine.smartAlarmConfig.autoOpenNightstand {
                        showNightstand = true
                    }
                } label: {
                    Label("Schlaf starten", systemImage: "moon.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(engine.activeActivity != nil)
                .sensoryFeedback(.impact(weight: .medium), trigger: sleepToggleHapticTrigger)

                hintsBox
            }
        }
        .appHeroCard(gradient: AppTheme.sleepGradient, accent: .indigo)
    }

    // MARK: - Smart Alarm Setup Card

    private var smartAlarmSetupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $engine.smartAlarmConfig.isEnabled) {
                Label("Sanfter Wecker (Smart Alarm)", systemImage: "sun.horizon.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(.orange)
            .sensoryFeedback(.selection, trigger: engine.smartAlarmConfig.isEnabled)

            if engine.smartAlarmConfig.isEnabled {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(engine.smartAlarmConfig.weekendScheduleEnabled ? "Mo – Fr · spätestens" : "Späteste Weckzeit")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        AppBadgePill(
                            text: "Fenster \(engine.smartAlarmConfig.windowMinutes) Min.",
                            icon: "alarm.fill",
                            color: .orange
                        )
                    }
                    Spacer()
                    DatePicker(
                        "Weckzeit",
                        selection: alarmTargetDateBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                    .scaleEffect(1.08, anchor: .trailing)
                }

                if currentOutputVolume < 0.30 {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "speaker.slash.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Medien-Lautstärke niedrig (\(Int((currentOutputVolume * 100).rounded())) %)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text("Erhöhe die Geräte-Lautstärke für den sanften Fade-In-Klang.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius))
                }

                DisclosureGroup("Wecker anpassen", isExpanded: $isAlarmOptionsExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Abweichende Zeit am Wochenende (Sa/So)", isOn: $engine.smartAlarmConfig.weekendScheduleEnabled)
                            .font(.caption)
                            .tint(.orange)

                        if engine.smartAlarmConfig.weekendScheduleEnabled {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Sa – So (spätestens)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                DatePicker(
                                    "Wochenend-Weckzeit",
                                    selection: weekendTargetDateBinding,
                                    displayedComponents: .hourAndMinute
                                )
                                .labelsHidden()
                            }
                        }

                        Divider()

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Weckfenster")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("Weckfenster", selection: $engine.smartAlarmConfig.windowMinutes) {
                                Text("15 Min.").tag(15)
                                Text("20 Min.").tag(20)
                                Text("30 Min.").tag(30)
                                Text("45 Min.").tag(45)
                            }
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Weckklang")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            HStack {
                                Picker("Klang", selection: $engine.smartAlarmConfig.sound) {
                                    ForEach(SmartAlarmSound.allCases) { sound in
                                        Label(sound.displayName, systemImage: sound.iconName).tag(sound)
                                    }
                                }
                                .pickerStyle(.menu)
                                Spacer()
                                Button {
                                    engine.previewSmartAlarmSound(engine.smartAlarmConfig.sound)
                                } label: {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.orange)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Klang testen")
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Fade-In")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("Fade-In", selection: $engine.smartAlarmConfig.fadeInSeconds) {
                                Text("60 s").tag(60)
                                Text("120 s").tag(120)
                                Text("180 s").tag(180)
                                Text("300 s").tag(300)
                            }
                            .pickerStyle(.segmented)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Max. Weck-Lautstärke")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int((engine.smartAlarmConfig.maxAlarmVolume * 100).rounded())) %")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.orange)
                            }
                            Slider(value: $engine.smartAlarmConfig.maxAlarmVolume, in: 0.20...1.00, step: 0.05)
                                .tint(.orange)
                        }

                        Divider()

                        Toggle("Sonnenaufgang (Licht-Rampe)", isOn: $engine.smartAlarmConfig.sunriseEnabled)
                            .font(.caption)
                            .tint(.orange)

                        if engine.smartAlarmConfig.sunriseEnabled {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Licht-Sonnenaufgang")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Picker("Licht-Dauer", selection: $engine.smartAlarmConfig.lightRampMinutes) {
                                    Text("1 Min.").tag(1)
                                    Text("3 Min.").tag(3)
                                    Text("5 Min.").tag(5)
                                    Text("10 Min.").tag(10)
                                    Text("15 Min.").tag(15)
                                }
                                .pickerStyle(.menu)
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ton-Start bei Licht")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Picker("Ton-Start", selection: $engine.smartAlarmConfig.soundDelayPercent) {
                                    Text("Sofort (0 %)").tag(0)
                                    Text("Ab 40 % Licht").tag(40)
                                    Text("Ab 60 % (Empf.)").tag(60)
                                    Text("Ab 80 % Licht").tag(80)
                                    Text("Erst bei 100 %").tag(100)
                                }
                                .pickerStyle(.menu)
                            }
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Aufwach-Lampe")
                                    .font(.subheadline)
                                let lampDesc: String = {
                                    if smartLight.config.provider == .philipsHue {
                                        if smartLight.hasHueAPIKey {
                                            let name = smartLight.config.hueLightName.isEmpty ? "ID \(smartLight.config.hueLightID)" : smartLight.config.hueLightName
                                            return "Hue/Innr: \(name)"
                                        }
                                        return "Philips Hue (noch nicht gekoppelt)"
                                    } else if smartLight.config.provider == .webhook {
                                        return "Webhook aktiv"
                                    }
                                    return "Nur Bildschirm (Innr/Hue einrichten)"
                                }()
                                Text(lampDesc)
                                    .font(.caption2)
                                    .foregroundStyle(smartLight.isEnabled ? .orange : .secondary)
                            }
                            Spacer()
                            Button(smartLight.isEnabled ? "Ändern" : "Einrichten") {
                                showSmartLightSheet = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(.orange)
                        }

                        Toggle("Nachttisch-Modus beim Schlafstart öffnen", isOn: $engine.smartAlarmConfig.autoOpenNightstand)
                            .font(.caption)
                            .tint(.orange)

                        Toggle("Smart-Snooze (Puls-Überwachung)", isOn: $engine.smartAlarmConfig.smartSnoozeEnabled)
                            .font(.caption)
                            .tint(.orange)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Schlummerdauer")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("Schlummern", selection: $engine.smartAlarmConfig.snoozeMinutes) {
                                Text("5 Min.").tag(5)
                                Text("7 Min.").tag(7)
                                Text("9 Min.").tag(9)
                            }
                            .pickerStyle(.segmented)
                        }

                        Button {
                            currentOutputVolume = AVAudioSession.sharedInstance().outputVolume
                            engine.startSmartAlarmDemo()
                            showNightstand = true
                        } label: {
                            Label("Wecker & Sonnenaufgang testen (12 s)", systemImage: "sun.max.trianglebadge.exclamationmark")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)

                        Text("Weckt dich im gewählten Fenster bei Leichtschlaf oder Mikro-Arousal (+4 bpm) mit langsamem Fade-In. iOS-Backup-Wecker sichert die Zielzeit zusätzlich ab.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 8)
                }
                .font(.subheadline.weight(.medium))
                .tint(.orange)
            }
        }
        .padding(.vertical, 4)
    }

    private var hintsBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("iPhone über Nacht ans Ladekabel anschließen.", systemImage: "battery.100.bolt")
            Label("App nicht beenden – Analyse läuft im Hintergrund weiter.", systemImage: "app.badge.checkmark")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    // MARK: - Helpers

    private func openSession(withID id: UUID) {
        if let found = sessions.first(where: { $0.id == id }) {
            openedSession = found
            return
        }
        let descriptor = FetchDescriptor<SleepSessionRecord>(
            predicate: #Predicate<SleepSessionRecord> { $0.id == id }
        )
        if let fetched = try? modelContext.fetch(descriptor).first {
            openedSession = fetched
        }
    }

    private func deleteSessionAndOrphanedEvents(_ session: SleepSessionRecord) {
        let sid: UUID? = session.id
        let deletedSleepID = session.id
        var linkedIDs: [UUID] = []
        let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == sid })
        if let linked = try? modelContext.fetch(evDesc) {
            linkedIDs = linked.map(\.id)
            for ev in linked { modelContext.delete(ev) }
        }
        modelContext.delete(session)
        do {
            try modelContext.save()
            engine.refreshMeasuredRestingHR()
            AppSyncManager.shared.recordDeletedSleep(deletedSleepID, linkedEventIDs: linkedIDs, context: modelContext)
        } catch {
            modelContext.rollback()
            saveErrorMessage = "Die Nacht konnte nicht gelöscht werden: \(error.localizedDescription)"
        }
    }
}

private struct SleepSessionRow: View {
    let record: SleepSessionRecord

    var body: some View {
        HStack(spacing: 14) {
            scoreBadge

            VStack(alignment: .leading, spacing: 4) {
                Text(AppFormatters.nightRowDate(record.startDate))
                    .font(.subheadline.weight(.semibold))

                HStack(spacing: 10) {
                    Label(AppFormatters.duration(minutes: record.totalSleepMinutes), systemImage: "bed.double.fill")
                    if let rhr = record.result?.restingHR {
                        Text("RHR \(Int(rhr.rounded()))")
                            .foregroundStyle(.red)
                    }
                    if let rmssd = record.result?.avgRMSSD {
                        Text("HRV \(Int(rmssd.rounded())) ms")
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    private var scoreBadge: some View {
        let score = record.score
        let color = score.map { UIStyle.scoreColor(for: $0) } ?? .secondary

        return ZStack {
            Circle()
                .stroke(color.opacity(0.25), lineWidth: 4)
            if let score {
                Circle()
                    .trim(from: 0, to: CGFloat(max(0, min(100, score))) / 100.0)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(score)")
                    .font(.subheadline.bold().monospacedDigit())
            } else {
                Text("–")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
    }
}

struct SmartLightSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let smartLight = SmartLightController.shared
    @State private var webhookTokenInput: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Anbieter", selection: Bindable(smartLight).config.provider) {
                        ForEach(SmartLightProvider.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                } footer: {
                    Text("Für deine Innr-Lampe an der Hue Bridge wähle „Philips Hue Bridge (WLAN)“.")
                }

                if smartLight.config.provider == .philipsHue {
                    Section("Philips Hue / Innr (WLAN)") {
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
                    }
                } else if smartLight.config.provider == .webhook {
                    Section("Webhook") {
                        TextField("Webhook URL (http://… / https://…)", text: Bindable(smartLight).config.webhookURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        SecureField(
                            smartLight.hasWebhookToken ? "Bearer-Token gespeichert (neu eingeben)" : "Optionaler Bearer-Token",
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
                }

                if smartLight.isEnabled {
                    Section("Verhalten & Test") {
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
                            Label("Lampe kurz testen (65 % warmweiß)", systemImage: "sun.max.fill")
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
                }

                if let msg = smartLight.statusMessage {
                    Section {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(smartLight.statusIsError ? .red : .green)
                    }
                }
            }
            .navigationTitle("Aufwach-Lampe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}
