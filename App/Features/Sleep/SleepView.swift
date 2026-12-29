import SwiftUI
import SwiftData
import AVFoundation
import H10Analysis

struct SleepView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sessions: [SleepSessionRecord]
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activities: [ActivitySessionRecord]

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
    @State private var plannedBedtimeOffsetMin: Double = 0
    @State private var isEveningSimulatorExpanded = true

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
                AppInlinePageHeader(title: "Schlaf")
                ReadinessCardView()
                nightControlCard
                personalCycleCard
                recordedNightsSection
            }
            .ipadReadableContainer()
            .padding()
        }
        .background(AppThemeManager.shared.screenBackground)
        .toolbar(.hidden, for: .navigationBar)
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
        let completed = sessions.filter { $0.endDate != nil && $0.resultData != nil }
        let decodedPairs: [(record: SleepSessionRecord, result: SleepAnalysisResult)] = completed
            .prefix(30)
            .compactMap { rec in
                guard let res = rec.result else { return nil }
                return (rec, res)
            }
        let cycleInputs: [SleepDeepMetrics.NightCycleInput] = decodedPairs
            .prefix(20)
            .compactMap { pair in
                let stages = pair.result.stages
                guard !stages.isEmpty else { return nil }
                let epochs = pair.record.epochs
                let artifacts = (epochs.count == stages.count) ? epochs.map(\.artifactFraction) : nil
                return SleepDeepMetrics.NightCycleInput(stages: stages, artifactFractions: artifacts, epochMinutes: 0.5)
            }

        let now = Date()
        let plannedBedtime = now.addingTimeInterval(plannedBedtimeOffsetMin * 60.0)
        let cycle = SleepDeepMetrics.computePersonalCycleLength(
            nights: cycleInputs,
            bedtime: plannedBedtime
        )

        // Determine planned wake time (respecting weekend schedule on Fri/Sat nights -> Sat/Sun mornings)
        let wakeDateIsWeekend: Bool = {
            let cal = Calendar.current
            let tomorrow = cal.date(byAdding: .day, value: 1, to: plannedBedtime) ?? plannedBedtime.addingTimeInterval(86_400)
            let targetDay = cal.component(.hour, from: plannedBedtime) >= 16 ? tomorrow : plannedBedtime
            let weekday = cal.component(.weekday, from: targetDay)
            return engine.smartAlarmConfig.weekendScheduleEnabled && (weekday == 1 || weekday == 7)
        }()
        let wakeTime: Date = {
            let cal = Calendar.current
            var comps = cal.dateComponents([.year, .month, .day], from: plannedBedtime)
            comps.hour = wakeDateIsWeekend ? engine.smartAlarmConfig.weekendHour : engine.smartAlarmConfig.targetHour
            comps.minute = wakeDateIsWeekend ? engine.smartAlarmConfig.weekendMinute : engine.smartAlarmConfig.targetMinute
            let candidate = cal.date(from: comps) ?? plannedBedtime.addingTimeInterval(8 * 3600)
            return candidate > plannedBedtime.addingTimeInterval(2 * 3600)
                ? candidate
                : (cal.date(byAdding: .day, value: 1, to: candidate) ?? candidate.addingTimeInterval(86_400))
        }()

        // Today's real workout TRIMP load
        let todayStart = Calendar.current.startOfDay(for: now)
        let todayTRIMP = activities
            .filter { $0.endDate != nil && $0.startDate >= todayStart }
            .reduce(0.0) { $0 + ($1.trimpScore ?? 0) }

        let history: [SleepDeepMetrics.EveningHistoryNight] = decodedPairs.map { pair in
            SleepDeepMetrics.EveningHistoryNight(
                totalSleepMinutes: pair.record.totalSleepMinutes,
                restingHR: pair.result.restingHR,
                rmssd: pair.result.avgRMSSD,
                sleepScore: pair.record.score
            )
        }

        let prediction = SleepDeepMetrics.predictEveningOutcome(
            bedtime: plannedBedtime,
            wakeTime: wakeTime,
            cycleLengthMinutes: cycle.cycleLengthMinutes,
            history: history,
            todayTRIMP: todayTRIMP
        )

        let offsetLabel: String = {
            let rounded = Int(plannedBedtimeOffsetMin.rounded())
            if abs(rounded) < 5 { return "Jetzt" }
            if rounded < 0 { return "\(abs(rounded)) Min. früher" }
            return "+\(rounded) Min. später"
        }()

        let readinessColor: Color = prediction.expectedReadiness >= 80
            ? .green
            : (prediction.expectedReadiness >= 60 ? .orange : .red)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "Schlafzyklus-Takt & Prognose",
                    icon: "clock.arrow.2.circlepath",
                    color: .indigo,
                    subtitle: cycle.isPersonalized
                        ? "Aus \(cycle.measuredCyclesCount) Zyklen · Konfidenz: \(cycle.confidenceLabel)\(cycle.spreadMinutes.map { " (±\(Int(($0 * 0.5).rounded())) m)" } ?? "")"
                        : "Richtwert ~90 Min. (persönlich ab 3 sauberen Zyklen)"
                )
                AppBadgePill(
                    text: "\(Int(cycle.cycleLengthMinutes.rounded())) Min.",
                    color: .indigo
                )
            }

            // Ideal wake-up windows (tap to set Smart Alarm directly)
            HStack(spacing: 8) {
                ForEach(Array(cycle.suggestedWakeDates.enumerated()), id: \.offset) { idx, date in
                    let cycles = idx + 4
                    Button {
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                        if wakeDateIsWeekend {
                            engine.smartAlarmConfig.weekendHour = comps.hour ?? 8
                            engine.smartAlarmConfig.weekendMinute = comps.minute ?? 0
                        } else {
                            engine.smartAlarmConfig.targetHour = comps.hour ?? 7
                            engine.smartAlarmConfig.targetMinute = comps.minute ?? 0
                        }
                        sleepToggleHapticTrigger += 1
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(cycles) Zyklen")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(AppFormatters.time(date))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.75, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Wecker auf \(cycles) Zyklen um \(AppFormatters.time(date)) setzen")
                }
            }

            Divider().opacity(0.4)

            // Interactive Evening Prediction Slider ("Was bringt früher Schlafen heute?")
            DisclosureGroup(isExpanded: $isEveningSimulatorExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Geplante Bettgehzeit")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(AppFormatters.time(plannedBedtime)) Uhr")
                                    .font(.title3.weight(.bold).monospacedDigit())
                                Text("(\(offsetLabel))")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.indigo)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("Wecker")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("\(AppFormatters.time(wakeTime)) Uhr")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                    }

                    Slider(value: $plannedBedtimeOffsetMin, in: -90...180, step: 15)
                        .tint(.indigo)

                    HStack {
                        Text("−90 Min.")
                        Spacer()
                        Button("Jetzt") {
                            withAnimation(.easeOut(duration: 0.2)) {
                                plannedBedtimeOffsetMin = 0
                            }
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.indigo)
                        Spacer()
                        Text("+3 Std.")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                    // Live prediction tiles
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        AppMetricTile(
                            title: "Erw. Schlaf",
                            value: AppFormatters.duration(minutes: prediction.expectedSleepMinutes),
                            icon: "moon.zzz.fill",
                            color: .indigo,
                            subtitle: String(format: "%.1f Zyklen", prediction.completedCycles).replacingOccurrences(of: ".", with: ",")
                        )
                        AppMetricTile(
                            title: "Erw. Readiness",
                            value: "\(prediction.expectedReadiness) / 100",
                            icon: "bolt.heart.fill",
                            color: readinessColor,
                            subtitle: "Schlaf-Score ~\(prediction.expectedSleepScore)"
                        )
                        AppMetricTile(
                            title: "Erw. Ruhepuls",
                            value: prediction.expectedRestingHR.map { String(format: "%.1f bpm", $0).replacingOccurrences(of: ".", with: ",") } ?? "–",
                            icon: "heart.fill",
                            color: .red,
                            subtitle: todayTRIMP >= 20 ? String(format: "inkl. %.0f TRIMP heute", todayTRIMP) : "Ruhetag-Basis"
                        )
                        AppMetricTile(
                            title: "Erw. HRV (RMSSD)",
                            value: prediction.expectedRMSSD.map { "\(Int($0.rounded())) ms" } ?? "–",
                            icon: "waveform.path.ecg",
                            color: .green,
                            subtitle: prediction.usedPersonalHistoryCount > 0 ? "Basis: \(prediction.usedPersonalHistoryCount) Nächte" : "Richtwert"
                        )
                    }

                    // Cycle boundary alignment badge
                    HStack(spacing: 8) {
                        Image(systemName: prediction.isGoodCycleAlignment ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(prediction.isGoodCycleAlignment ? .green : .orange)
                        Text(prediction.alignmentLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(prediction.isGoodCycleAlignment ? .green : .orange)
                        Spacer()
                    }
                    .padding(10)
                    .background((prediction.isGoodCycleAlignment ? Color.green : Color.orange).opacity(0.12), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.75, style: .continuous))

                    // Concrete payoff vs. going to sleep 1 hour later
                    let deltaR = prediction.deltaReadinessVsOneHourLater
                    let deltaRHRText = prediction.deltaRestingHRVsOneHourLater.map {
                        String(format: " · %+.1f bpm Ruhepuls", $0).replacingOccurrences(of: ".", with: ",")
                    } ?? ""
                    let deltaRMSSDText = prediction.deltaRMSSDVsOneHourLater.map {
                        String(format: " · %+.0f ms HRV", $0)
                    } ?? ""

                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.indigo)
                            .padding(.top, 2)
                        Text(
                            deltaR >= 0
                                ? "Vorteil ggü. 1 h später schlafen: +\(deltaR) Readiness\(deltaRHRText)\(deltaRMSSDText)."
                                : "Hinweis: 1 h früher schlafen verbessert deine Prognose deutlich."
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("Abend-Vorhersage („Was bringt früher Schlafen heute?“)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .tint(.indigo)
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
                        Text("Gestartet um \(AppFormatters.time(active.startDate)) Uhr")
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
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 4)
                }

                HStack(spacing: 8) {
                    Label(engine.connection.displayName, systemImage: engine.connection.iconName)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    if let hr = engine.heartRate {
                        Label("\(hr) bpm", systemImage: "heart.fill")
                            .foregroundStyle(.red)
                            .lineLimit(1)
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
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                } else if engine.isSmartAlarmSnoozing, let until = engine.smartAlarmSnoozeUntil {
                    HStack(spacing: 8) {
                        Image(systemName: "zzz")
                            .foregroundStyle(.orange)
                        Text("Schlummert bis \(AppFormatters.time(until))\(engine.smartAlarmConfig.smartSnoozeEnabled ? " · Smart-Snooze" : "")")
                            .font(.caption.weight(.medium))
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                } else if engine.isSmartAlarmArmed, let target = engine.smartAlarmTargetDate {
                    let winStart = target.addingTimeInterval(-Double(engine.smartAlarmConfig.windowMinutes) * 60.0)
                    HStack(spacing: 8) {
                        Image(systemName: "alarm.fill")
                            .foregroundStyle(.indigo)
                        Text("Weckfenster: \(AppFormatters.time(winStart)) – \(AppFormatters.time(target))")
                            .font(.caption.weight(.medium).monospacedDigit())
                        Spacer()
                        Text(engine.smartAlarmConfig.sound.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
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
