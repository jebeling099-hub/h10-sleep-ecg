import SwiftUI
import SwiftData
import AVFoundation
import H10Analysis

struct SleepView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sessions: [SleepSessionRecord]

    @Bindable private var engine = AppEngine.shared
    @State private var openedSession: SleepSessionRecord?
    @State private var showNightstand = false
    @State private var pendingFinishFromNightstand = false
    @State private var currentOutputVolume: Float = AVAudioSession.sharedInstance().outputVolume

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
                recordedNightsSection
            }
            .ipadReadableContainer()
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Schlaf")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            AppToolbarUtilities()
        }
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
        .onAppear {
            currentOutputVolume = AVAudioSession.sharedInstance().outputVolume
        }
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
                VStack(spacing: 8) {
                    Image(systemName: "moon.stars")
                        .font(.title2)
                        .foregroundStyle(.indigo)
                    Text("Noch keine abgeschlossenen Nächte vorhanden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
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

                hintsBox

                Button {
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
            }
        }
        .appHeroCard(gradient: AppTheme.sleepGradient, accent: .indigo)
    }

    // MARK: - Smart Alarm Setup Card

    private var smartAlarmSetupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $engine.smartAlarmConfig.isEnabled) {
                Label("Sanfter Wecker (Smart Alarm)", systemImage: "sun.horizon.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(.orange)

            if engine.smartAlarmConfig.isEnabled {
                Divider()

                HStack {
                    Text(engine.smartAlarmConfig.weekendScheduleEnabled ? "Mo – Fr (spätestens)" : "Späteste Weckzeit")
                        .font(.subheadline)
                    Spacer()
                    DatePicker(
                        "Weckzeit",
                        selection: alarmTargetDateBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .labelsHidden()
                }

                Toggle("Abweichende Zeit am Wochenende (Sa/So)", isOn: $engine.smartAlarmConfig.weekendScheduleEnabled)
                    .font(.caption)
                    .tint(.orange)

                if engine.smartAlarmConfig.weekendScheduleEnabled {
                    HStack {
                        Text("Sa – So (spätestens)")
                            .font(.subheadline)
                        Spacer()
                        DatePicker(
                            "Wochenend-Weckzeit",
                            selection: weekendTargetDateBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                    }
                }

                if currentOutputVolume < 0.30 {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "speaker.slash.fill")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Medien-Lautstärke sehr niedrig (\(Int((currentOutputVolume * 100).rounded())) %)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text("Stelle die Lautstärke am Gerät höher, damit du den sanften Fade-In-Klang morgens sicher hörst.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            currentOutputVolume = AVAudioSession.sharedInstance().outputVolume
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                }

                HStack {
                    Text("Weckfenster")
                        .font(.subheadline)
                    Spacer()
                    Picker("Weckfenster", selection: $engine.smartAlarmConfig.windowMinutes) {
                        Text("15 Min.").tag(15)
                        Text("20 Min.").tag(20)
                        Text("30 Min.").tag(30)
                        Text("45 Min.").tag(45)
                    }
                    .pickerStyle(.menu)
                }

                HStack {
                    Text("Weckklang")
                        .font(.subheadline)
                    Spacer()
                    Picker("Klang", selection: $engine.smartAlarmConfig.sound) {
                        ForEach(SmartAlarmSound.allCases) { sound in
                            Label(sound.displayName, systemImage: sound.iconName).tag(sound)
                        }
                    }
                    .pickerStyle(.menu)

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

                HStack {
                    Text("Fade-In")
                        .font(.subheadline)
                    Spacer()
                    Picker("Fade-In", selection: $engine.smartAlarmConfig.fadeInSeconds) {
                        Text("30 s").tag(30)
                        Text("60 s").tag(60)
                        Text("90 s").tag(90)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                }

                Toggle("Sonnenaufgang (0 % → 95 % Helligkeit)", isOn: $engine.smartAlarmConfig.sunriseEnabled)
                    .font(.caption)
                    .tint(.orange)

                Toggle("Nachttisch-Modus beim Schlafstart öffnen", isOn: $engine.smartAlarmConfig.autoOpenNightstand)
                    .font(.caption)
                    .tint(.orange)

                Toggle("Smart-Snooze (Puls-Überwachung)", isOn: $engine.smartAlarmConfig.smartSnoozeEnabled)
                    .font(.caption)
                    .tint(.orange)

                HStack {
                    Text("Schlummerdauer")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Schlummern", selection: $engine.smartAlarmConfig.snoozeMinutes) {
                        Text("5 Min.").tag(5)
                        Text("7 Min.").tag(7)
                        Text("9 Min.").tag(9)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 190)
                }

                Button {
                    currentOutputVolume = AVAudioSession.sharedInstance().outputVolume
                    engine.startSmartAlarmDemo()
                    showNightstand = true
                } label: {
                    Label("Wecker & Sonnenaufgang testen (8 s)", systemImage: "sun.max.trianglebadge.exclamationmark")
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
        }
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var hintsBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("iPhone über Nacht ans Ladekabel anschließen.", systemImage: "battery.100.bolt")
            Label("App nicht beenden – Analyse läuft im Hintergrund weiter.", systemImage: "app.badge.checkmark")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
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
        let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == sid })
        if let linked = try? modelContext.fetch(evDesc) {
            for ev in linked { modelContext.delete(ev) }
        }
        modelContext.delete(session)
        try? modelContext.save()
        engine.refreshMeasuredRestingHR()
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
