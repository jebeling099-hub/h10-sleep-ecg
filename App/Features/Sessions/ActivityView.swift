import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import H10Analysis

struct ActivityView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activities: [ActivitySessionRecord]

    @Bindable private var engine = AppEngine.shared
    @State private var selectedType: ActivityType = .running
    @State private var highFrequencyECG: Bool = true
    @State private var gpsEnabled: Bool = true
    @State private var autoPauseEnabled: Bool = true
    @State private var showVoiceCoachSheet: Bool = false
    @State private var showThresholdTestSheet: Bool = false
    @State private var useTargetZone: Bool = false
    @State private var targetZone: HeartRateZone = .zone2
    @State private var useIntervalPlan: Bool = false
    @State private var intervalPlan = WorkoutIntervalPlan()
    @State private var useNegativeSplitPacer: Bool = false
    @State private var negativeSplitPlan = NegativeSplitPlan(targetDistanceKm: 10.0, targetDurationMinutes: 55.0)
    @State private var showWeeklyGoalSheet: Bool = false
    @State private var showGPXImporter: Bool = false
    @State private var gpxImportMessage: String?
    @State private var showStopOptions: Bool = false
    @State private var showIndoorDistanceSheet: Bool = false
    @State private var pendingHRRCooldownOnStop: Bool = false
    @State private var indoorKmText: String = ""
    @State private var isWorkoutOptionsExpanded: Bool = false
    @State private var saveErrorMessage: String?
    @State private var sportHapticTrigger: Int = 0
    @State private var lapHapticTrigger: Int = 0
    @State private var startStopHapticTrigger: Int = 0
    @State private var openedActivity: ActivitySessionRecord?

    private static let svesAmber = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.78, blue: 0.20, alpha: 1.0)
            : UIColor(red: 0.72, green: 0.45, blue: 0.0, alpha: 1.0)
    })

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AppInlinePageHeader(title: "Aktivität")
                if engine.hrrCooldownRemainingSec > 0 || engine.hrrCooldownCompleted {
                    hrrCooldownCard
                }
                weeklyGoalCard
                activityControlCard
                recordedActivitiesSection
            }
            .ipadReadableContainer()
            .padding()
        }
        .background(AppThemeManager.shared.screenBackground)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $openedActivity) { record in
            ActivityReportView(record: record)
        }
        .sheet(isPresented: $showVoiceCoachSheet) {
            VoiceCoachSettingsSheet()
        }
        .sheet(isPresented: $showThresholdTestSheet) {
            DFAThresholdTestSheet()
        }
        .sheet(isPresented: $showWeeklyGoalSheet) {
            WeeklyGoalEditorSheet(config: $engine.weeklyGoalConfig)
        }
        .fileImporter(
            isPresented: $showGPXImporter,
            allowedContentTypes: [UTType(filenameExtension: "gpx"), UTType("com.topografix.gpx"), .xml].compactMap { $0 },
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    let count = engine.importGuidanceGPX(from: data)
                    gpxImportMessage = count > 1
                        ? "Route geladen (\(count) Wegpunkte)."
                        : "Keine gültigen GPX-Wegpunkte gefunden."
                }
            }
        }
        .confirmationDialog("Aktivität beenden", isPresented: $showStopOptions, titleVisibility: .visible) {
            Button("Beenden & 2-Min.-HRR-Erholung messen") {
                startStopHapticTrigger += 1
                if !engine.activeActivityGPSEnabled && (engine.activeActivity?.activityType == .indoorCycling || engine.activeActivity?.activityType == .cycling) {
                    pendingHRRCooldownOnStop = true
                    indoorKmText = engine.activeActivityDistanceMeters > 0
                        ? String(format: "%.1f", engine.activeActivityDistanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                        : ""
                    showIndoorDistanceSheet = true
                } else if let finishedID = engine.stopActivity(startHRRCooldown: true) {
                    openActivity(withID: finishedID)
                }
            }
            Button("Direkt beenden & Bericht öffnen", role: .destructive) {
                startStopHapticTrigger += 1
                if !engine.activeActivityGPSEnabled && (engine.activeActivity?.activityType == .indoorCycling || engine.activeActivity?.activityType == .cycling) {
                    pendingHRRCooldownOnStop = false
                    indoorKmText = engine.activeActivityDistanceMeters > 0
                        ? String(format: "%.1f", engine.activeActivityDistanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                        : ""
                    showIndoorDistanceSheet = true
                } else if let finishedID = engine.stopActivity(startHRRCooldown: false) {
                    openActivity(withID: finishedID)
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die 2-Minuten-HRR-Messung erfasst nach dem Stoppen, wie schnell dein Puls in Ruhe abfällt.")
        }
        .sheet(isPresented: $showIndoorDistanceSheet) {
            indoorDistanceSheet
        }
        .alert("Speicherfehler", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "")
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: startStopHapticTrigger)
    }

    private var indoorDistanceSheet: some View {
        NavigationStack {
            Form {
                Section("Gefahrene Kilometer (Indoor)") {
                    HStack {
                        TextField("z. B. 24,5", text: $indoorKmText)
                            .keyboardType(.decimalPad)
                        Text("km")
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button("Speichern & Beenden") {
                        let normalized = indoorKmText
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: ",", with: ".")
                        let kmVal = Double(normalized).flatMap { ($0.isFinite && $0 >= 0) ? $0 : nil }
                        showIndoorDistanceSheet = false
                        if let finishedID = engine.stopActivity(
                            startHRRCooldown: pendingHRRCooldownOnStop,
                            finalManualDistanceKm: kmVal
                        ) {
                            openActivity(withID: finishedID)
                        }
                    }
                    .fontWeight(.semibold)

                    Button("Ohne km beenden", role: .destructive) {
                        showIndoorDistanceSheet = false
                        if let finishedID = engine.stopActivity(startHRRCooldown: pendingHRRCooldownOnStop) {
                            openActivity(withID: finishedID)
                        }
                    }
                } footer: {
                    Text("Gib optional die am Ergometer / Rollentrainer angezeigten Kilometer ein (du kannst sie auch später im Bericht noch ändern).")
                }
            }
            .navigationTitle("Training beenden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zurück") {
                        showIndoorDistanceSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Recorded Activities Section

    private var weeklyGoalCard: some View {
        let inputs: [RunningPerformanceMetrics.WeeklyWorkoutInput] = activities
            .filter { $0.endDate != nil }
            .map { act in
                let z2Sec = act.zone2Seconds
                return RunningPerformanceMetrics.WeeklyWorkoutInput(
                    date: act.startDate,
                    distanceMeters: act.distanceMeters,
                    zone2Seconds: z2Sec
                )
            }
        let progress = RunningPerformanceMetrics.computeWeeklyGoalProgress(
            workouts: inputs,
            config: engine.weeklyGoalConfig
        )
        let pct = Int((progress.progressFraction * 100.0).rounded())
        let currentStr = progress.metric == .distanceKm
            ? String(format: "%.1f km", progress.currentValue).replacingOccurrences(of: ".", with: ",")
            : String(format: "%.1f h", progress.currentValue).replacingOccurrences(of: ".", with: ",")
        let targetStr = progress.metric == .distanceKm
            ? String(format: "%.0f km", progress.targetValue)
            : String(format: "%.1f h", progress.targetValue).replacingOccurrences(of: ".", with: ",")

        return Button {
            showWeeklyGoalSheet = true
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .stroke(Color.orange.opacity(0.18), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: CGFloat(progress.progressFraction))
                        .stroke(
                            progress.progressFraction >= 1.0 ? Color.green : Color.orange,
                            style: StrokeStyle(lineWidth: 8, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(duration: 0.6), value: progress.progressFraction)
                    Text("\(pct)%")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(progress.progressFraction >= 1.0 ? .green : .orange)
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Wochen-Ziel · \(progress.metric.displayName)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("\(currentStr) / \(targetStr)")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                    Text("\(progress.workoutCount) Einheiten diese Woche · Tippen zum Anpassen")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .appCard(accent: progress.progressFraction >= 1.0 ? .green : .orange, padding: 14)
        }
        .buttonStyle(.plain)
    }

    private var recordedActivitiesSection: some View {
        let completed = activities.filter { $0.id != engine.activeActivity?.id }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "Aufgezeichnete Aktivitäten",
                    icon: "figure.run.circle.fill",
                    color: .orange,
                    subtitle: completed.isEmpty ? nil : "\(completed.count) Einheiten gespeichert"
                )
                if !completed.isEmpty {
                    Button {
                        AppRouter.shared.selectedTab = .trends
                    } label: {
                        AppBadgePill(text: "Trends & PBs", icon: "trophy.fill", color: .orange)
                    }
                    .buttonStyle(.plain)
                }
            }

            if completed.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "figure.run.circle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text("Zeit für deine erste Einheit")
                        .font(.headline)
                    Text("Noch keine abgeschlossenen Aktivitäten vorhanden. Wähle oben deine Sportart und starte direkt – mit Polar H10 oder reinem GPS.")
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
                    ForEach(completed) { activity in
                        NavigationLink {
                            ActivityReportView(record: activity)
                        } label: {
                            ActivitySessionRow(record: activity)
                                .appCard(padding: 14)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                if engine.hrrTargetActivityID == activity.id {
                                    engine.cancelHRRCooldown()
                                }
                                let aid: UUID? = activity.id
                                let deletedActID = activity.id
                                var linkedIDs: [UUID] = []
                                let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == aid })
                                if let linked = try? modelContext.fetch(evDesc) {
                                    linkedIDs = linked.map(\.id)
                                    for ev in linked { modelContext.delete(ev) }
                                }
                                modelContext.delete(activity)
                                do {
                                    try modelContext.save()
                                    AppSyncManager.shared.recordDeletedActivity(deletedActID, linkedEventIDs: linkedIDs, context: modelContext)
                                } catch {
                                    modelContext.rollback()
                                    saveErrorMessage = "Die Aktivität konnte nicht gelöscht werden: \(error.localizedDescription)"
                                }
                            } label: {
                                Label("Aktivität löschen", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 2-Min HRR Cooldown Card

    private var hrrCooldownCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    engine.hrrCooldownCompleted ? "HRR-Messung fertig" : "HRR-Cool-Down läuft",
                    systemImage: engine.hrrCooldownCompleted ? "checkmark.circle.fill" : "heart.text.square.fill"
                )
                .font(.headline)
                .foregroundStyle(.green)
                Spacer()
                if !engine.hrrCooldownCompleted {
                    Text(AppFormatters.timer(seconds: Double(engine.hrrCooldownRemainingSec)))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.green)
                }
            }
            if !engine.hrrCooldownCompleted {
                Text("Bleib 2 Minuten locker stehen oder gehen, um deinen 1- & 2-Minuten-Pulsabfall (HRR) zu messen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                if let base = engine.hrrBaselineHR, let cur = engine.heartRate, !engine.hrrCooldownCompleted {
                    miniStat(label: "Abfall live", value: "-\(max(0, base - cur)) bpm")
                }
                if let d1 = engine.hrr1MinDropLive {
                    miniStat(label: "HRR 1 Min", value: "-\(d1) bpm")
                }
                if let d2 = engine.hrr2MinDropLive {
                    miniStat(label: "HRR 2 Min", value: "-\(d2) bpm")
                }
                if let rmssd = engine.hrrCooldownRMSSDLive {
                    miniStat(label: "RMSSD", value: "\(Int(rmssd.rounded())) ms")
                }
                Spacer()
                Button(engine.hrrCooldownCompleted ? "Ausblenden" : "Überspringen") {
                    if engine.hrrCooldownCompleted {
                        engine.dismissCompletedHRRCooldown()
                    } else {
                        engine.cancelHRRCooldown()
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(engine.hrrCooldownCompleted ? .green : .secondary)
            }
        }
        .padding()
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Control / Live Workout Card

    @ViewBuilder
    private var activityControlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let active = engine.activeActivity {
                liveWorkoutContent(active)
            } else {
                setupWorkoutContent
            }
        }
        .appHeroCard(gradient: AppTheme.activityGradient, accent: .orange)
    }

    private func liveWorkoutContent(_ active: ActivitySessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(active.activityType.displayName, systemImage: active.activityType.iconName)
                    .font(.headline)
                    .foregroundStyle(.orange)
                Spacer()
                Button {
                    showVoiceCoachSheet = true
                } label: {
                    Image(systemName: engine.voiceCoachConfig.isEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.subheadline)
                        .foregroundStyle(engine.voiceCoachConfig.isEnabled ? .orange : .secondary)
                        .padding(6)
                        .background(AppTheme.tileBackground, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sprachansager konfigurieren")

                Text(active.highFrequencyECG ? "130 Hz" : "1 Hz")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(active.highFrequencyECG ? .red : .green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background((active.highFrequencyECG ? Color.red : Color.green).opacity(0.14), in: Capsule())
                if let zone = engine.activeActivityZone {
                    Text(zone.shortName)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(zone.color, in: Capsule())
                }
            }

            if engine.activeActivityIsAutoPaused {
                Label("Auto-Pause aktiv (Bewegung gestoppt)", systemImage: "pause.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            }

            if let intervalStatus = engine.activeActivityIntervalStatus {
                Label(intervalStatus, systemImage: "stopwatch.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.indigo)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            if engine.activeActivityIsOffRoute {
                Label("Abseits der geladenen GPX-Route", systemImage: "location.slash.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            if engine.activeActivityGPSEnabled {
                LiveActivityMapView(
                    routePoints: engine.activeActivityRoutePoints,
                    guidanceRoute: engine.activeActivityGuidanceRoute
                )

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    liveMetricTile(
                        title: "Distanz",
                        value: String(format: "%.2f km", engine.activeActivityDistanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                    )
                    if active.activityType == .cycling {
                        liveMetricTile(
                            title: "Tempo",
                            value: String(format: "%.1f km/h", engine.activeActivityCurrentSpeedKmh).replacingOccurrences(of: ".", with: ",")
                        )
                    } else {
                        liveMetricTile(
                            title: "Akt. Pace",
                            value: formatPace(engine.activeActivityCurrentPaceSecPerKm)
                        )
                    }
                    liveMetricTile(
                        title: "Höhe / Steig.",
                        value: "+\(Int(engine.activeActivityElevationGain.rounded()))m · \(Int(engine.activeActivityCurrentGradePercent.rounded()))%"
                    )
                }
            } else if active.activityType == .indoorCycling || active.activityType == .cycling {
                // Live Indoor-Rad Kilometer-Zähler
                let curKm = engine.activeActivityDistanceMeters / 1000.0
                let avgKmh = engine.activeActivityDuration > 10
                    ? (curKm / (engine.activeActivityDuration / 3600.0))
                    : 0.0

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Indoor-Kilometerzähler (km)", systemImage: "figure.indoor.cycle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Spacer()
                        Text(String(format: "%.1f km · Ø %.1f km/h", curKm, avgKmh).replacingOccurrences(of: ".", with: ","))
                            .font(.subheadline.bold().monospacedDigit())
                    }

                    HStack(spacing: 10) {
                        Button("−0,5") { engine.adjustIndoorDistance(deltaKm: -0.5) }
                            .frame(maxWidth: .infinity)
                        Button("+0,5") { engine.adjustIndoorDistance(deltaKm: 0.5) }
                            .frame(maxWidth: .infinity)
                        Button("+1") { engine.adjustIndoorDistance(deltaKm: 1.0) }
                            .frame(maxWidth: .infinity)
                        Button("+5") { engine.adjustIndoorDistance(deltaKm: 5.0) }
                            .frame(maxWidth: .infinity)
                    }
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .controlSize(.regular)
                }
                .padding(10)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 12))
            }

            Text(AppFormatters.timer(seconds: engine.activeActivityGPSEnabled ? engine.activeActivityMovingSeconds : engine.activeActivityDuration))
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .center)

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.red)
                    Text(engine.heartRate.map { "\($0)" } ?? "–")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("bpm")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 10) {
                    miniStat(label: "Ø", value: engine.activeActivityAvgHR.map { "\(Int($0.rounded()))" } ?? "–")
                    miniStat(label: "Max", value: engine.activeActivityMaxHR.map { "\($0)" } ?? "–")
                    if let dfa = engine.activeActivityCurrentDFAAlpha1 {
                        VStack(spacing: 2) {
                            Text(engine.activeActivityDFAIsStale ? "DFA-α1 (hält)" : "DFA-α1")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text(String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ","))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(
                                    engine.activeActivityDFAIsStale
                                        ? Color.secondary
                                        : (dfa >= 0.75 ? Color.green : (dfa >= 0.50 ? Color.orange : Color.red))
                                )
                        }
                    } else {
                        VStack(spacing: 2) {
                            Text("DFA-α1")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("–")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if active.activityType == .running || active.activityType == .walking {
                HStack(spacing: 12) {
                    liveMetricTile(
                        title: "Kadenz (H10-ACC)",
                        value: engine.cadenceSPM.map { "\(Int($0.rounded())) spm" } ?? "–"
                    )
                    liveMetricTile(
                        title: "Bounce (Oszillation)",
                        value: engine.verticalOscillationCm.map { String(format: "%.1f cm", $0).replacingOccurrences(of: ".", with: ",") } ?? "–"
                    )
                }

                if let balL = engine.balanceLeftPercent {
                    let balR = 100.0 - balL
                    let diff = abs(balL - 50.0)
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.left.and.right")
                            .foregroundStyle(diff <= 3.0 ? .green : .orange)
                        Text(String(format: "Symmetrie L/R: %.1f %% / %.1f %%", balL, balR).replacingOccurrences(of: ".", with: ","))
                            .font(.caption.weight(.semibold).monospacedDigit())
                        Spacer()
                        Text(diff <= 3.0 ? "Ausgeglichen" : "Leicht asymmetrisch")
                            .font(.caption2)
                            .foregroundStyle(diff <= 3.0 ? .green : .orange)
                    }
                    .padding(10)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.75, style: .continuous))
                }

                if let nsFeedback = engine.activeNegativeSplitFeedback {
                    let isFast = (engine.activeNegativeSplitDeltaSec ?? 0) < -12
                    HStack(spacing: 8) {
                        Image(systemName: "speedometer")
                            .foregroundStyle(isFast ? .orange : .teal)
                        Text("Negative-Split: \(nsFeedback)")
                            .font(.caption.weight(.semibold))
                        Spacer()
                    }
                    .padding(10)
                    .background((isFast ? Color.orange : Color.teal).opacity(0.14), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.75, style: .continuous))
                }
            }

            liveZoneBars

            HStack(spacing: 12) {
                Text("VES: \(engine.activeActivityVESCount)")
                    .foregroundStyle(.orange)
                Text("SVES: \(engine.activeActivitySVESCount)")
                    .foregroundStyle(Self.svesAmber)
                Spacer()
                if !engine.activeActivityLaps.isEmpty {
                    Text("Runden: \(engine.activeActivityLaps.count)")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption.monospacedDigit())

            HStack(spacing: 14) {
                Button {
                    lapHapticTrigger += 1
                    engine.recordManualLap()
                } label: {
                    Label("Runde", systemImage: "flag.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
                .sensoryFeedback(.impact(weight: .light), trigger: lapHapticTrigger)

                Button {
                    showStopOptions = true
                } label: {
                    Label("Beenden", systemImage: "stop.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
    }

    private var setupSummaryText: String {
        var parts: [String] = [highFrequencyECG ? "130 Hz" : "1 Hz"]
        if gpsEnabled { parts.append("GPS") }
        if engine.voiceCoachConfig.isEnabled { parts.append("Coach") }
        if useTargetZone { parts.append(targetZone.shortName) }
        if useIntervalPlan { parts.append("\(intervalPlan.repeats)×") }
        return parts.joined(separator: " · ")
    }

    private var setupWorkoutContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Aktivität starten", systemImage: "figure.run")
                    .font(.headline)
                Spacer()
                Text("Max-HF \(Int(engine.estimatedMaxHR.rounded())) · \(engine.useKarvonenZones ? "Karvonen" : "%Max")")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if engine.activeSession != nil || engine.isFinishingSession {
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz.fill")
                        .foregroundStyle(.indigo)
                    Text("Bitte zuerst die laufende Schlafaufzeichnung beenden.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if engine.connection != .connected {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Polar H10 ist noch nicht verbunden (GPS-Tracking funktioniert auch alleine).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(ActivityType.allCases) { type in
                        Button {
                            sportHapticTrigger += 1
                            selectedType = type
                            gpsEnabled = (type == .running || type == .cycling || type == .walking)
                        } label: {
                            Label(type.displayName, systemImage: type.iconName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .foregroundStyle(selectedType == type ? .white : .primary)
                                .background(
                                    selectedType == type ? Color.orange : AppTheme.tileBackground,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .sensoryFeedback(.selection, trigger: sportHapticTrigger)

            Button {
                startStopHapticTrigger += 1
                engine.startActivity(
                    type: selectedType,
                    highFrequencyECG: highFrequencyECG,
                    gpsEnabled: gpsEnabled,
                    autoPause: autoPauseEnabled,
                    voiceCoachEnabled: engine.voiceCoachConfig.isEnabled,
                    targetZone: useTargetZone ? targetZone : nil,
                    targetPaceSecPerKm: nil,
                    intervalPlan: useIntervalPlan ? intervalPlan : nil,
                    negativeSplitPlan: (useNegativeSplitPacer && gpsEnabled) ? negativeSplitPlan : nil
                )
            } label: {
                Label("\(selectedType.displayName) starten", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(engine.activeSession != nil || engine.isFinishingSession)

            DisclosureGroup(isExpanded: $isWorkoutOptionsExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("EKG-Messmodus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Picker("Messmodus", selection: $highFrequencyECG) {
                            Text("130 Hz (EKG)").tag(true)
                            Text("1 Hz (Stromsparend)").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }

                    Divider()

                    Toggle("GPS-Karte, km & Barometer-Höhe", isOn: $gpsEnabled)
                        .font(.subheadline)
                        .tint(.orange)

                    if gpsEnabled {
                        Toggle("Auto-Pause an Ampeln", isOn: $autoPauseEnabled)
                            .font(.caption)
                            .tint(.orange)
                    }

                    HStack {
                        Toggle("Sprachansager aktiv", isOn: $engine.voiceCoachConfig.isEnabled)
                            .font(.caption)
                            .tint(.orange)
                        Button("Konfigurieren") {
                            showVoiceCoachSheet = true
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(.orange)
                    }

                    Toggle("Ziel-Herzfrequenzzone (z. B. Zone 2)", isOn: $useTargetZone)
                        .font(.caption)
                        .tint(.orange)

                    if useTargetZone {
                        Picker("Zielzone", selection: $targetZone) {
                            ForEach(HeartRateZone.allCases) { z in
                                Text(z.displayName).tag(z)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    Toggle("Intervall-Assistent (\(intervalPlan.repeats)× \(intervalPlan.workSeconds / 60)m/\(intervalPlan.restSeconds / 60)m)", isOn: $useIntervalPlan)
                        .font(.caption)
                        .tint(.indigo)

                    if useIntervalPlan {
                        Stepper("Wdh.: \(intervalPlan.repeats)", value: $intervalPlan.repeats, in: 2...15)
                            .font(.caption)
                        Stepper("Belastung: \(intervalPlan.workSeconds / 60) min", value: $intervalPlan.workSeconds, in: 60...600, step: 60)
                            .font(.caption)
                        Stepper("Erholung: \(intervalPlan.restSeconds / 60) min \(intervalPlan.restSeconds % 60 > 0 ? "\(intervalPlan.restSeconds % 60) s" : "")", value: $intervalPlan.restSeconds, in: 30...600, step: 30)
                            .font(.caption)
                    }

                    if gpsEnabled && (selectedType == .running || selectedType == .walking) {
                        Toggle("Negative-Split-Pacer (\(Int(negativeSplitPlan.targetDistanceKm)) km in \(Int(negativeSplitPlan.targetDurationMinutes)) min)", isOn: $useNegativeSplitPacer)
                            .font(.caption)
                            .tint(.teal)

                        if useNegativeSplitPacer {
                            Stepper("Ziel-Distanz: \(String(format: "%.0f km", negativeSplitPlan.targetDistanceKm))", value: $negativeSplitPlan.targetDistanceKm, in: 3...42, step: 1)
                                .font(.caption)
                            Stepper("Ziel-Zeit: \(Int(negativeSplitPlan.targetDurationMinutes)) min", value: $negativeSplitPlan.targetDurationMinutes, in: 15...300, step: 1)
                                .font(.caption)
                        }
                    }

                    if gpsEnabled {
                        HStack {
                            Button {
                                showGPXImporter = true
                            } label: {
                                Label(
                                    engine.activeActivityGuidanceRoute.isEmpty ? "GPX-Route zum Nachlaufen laden" : "GPX-Route aktiv (\(engine.activeActivityGuidanceRoute.count) Pkt.)",
                                    systemImage: "map"
                                )
                                .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .tint(.blue)

                            if !engine.activeActivityGuidanceRoute.isEmpty {
                                Button(role: .destructive) {
                                    engine.clearGuidanceRoute()
                                    gpxImportMessage = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if let msg = gpxImportMessage {
                            Text(msg)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider()

                    Button {
                        showThresholdTestSheet = true
                    } label: {
                        Label("DFA-α1 Live-Schwellentest (LT1 / LT2)", systemImage: "gauge.with.dots.needle.67percent")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)
                    .disabled(engine.activeSession != nil || engine.activeActivity != nil || engine.isFinishingSession)
                }
                .padding(.top, 8)
            } label: {
                HStack {
                    Text("Training anpassen")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(setupSummaryText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .tint(.orange)
        }
    }

    private func liveMetricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))
    }

    private func formatPace(_ secPerKm: Double?) -> String {
        guard let s = secPerKm, s.isFinite, s > 60 && s < 2400 else { return "–" }
        let total = Int(s.rounded())
        let m = total / 60
        let sec = total % 60
        return String(format: "%d:%02d /km", m, sec)
    }

    private var liveZoneBars: some View {
        let total = max(1.0, engine.activeActivityZoneSeconds.values.reduce(0, +))
        return VStack(spacing: 6) {
            ForEach(HeartRateZone.allCases) { zone in
                let secs = max(0, engine.activeActivityZoneSeconds[zone, default: 0])
                HStack(spacing: 8) {
                    Text(zone.shortName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(zone.color)
                        .frame(width: 48, alignment: .leading)
                    ProgressView(value: min(total, secs), total: total)
                        .tint(zone.color)
                    Text(AppFormatters.timer(seconds: secs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(minWidth: 58, alignment: .trailing)
                }
            }
        }
    }

    private func miniStat(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
    }

    private func openActivity(withID id: UUID) {
        if let found = activities.first(where: { $0.id == id }) {
            openedActivity = found
            return
        }
        let descriptor = FetchDescriptor<ActivitySessionRecord>(
            predicate: #Predicate<ActivitySessionRecord> { $0.id == id }
        )
        if let fetched = try? modelContext.fetch(descriptor).first {
            openedActivity = fetched
        }
    }
}

private struct ActivitySessionRow: View {
    let record: ActivitySessionRecord

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: record.activityType.iconName)
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 44, height: 44)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 3) {
                Text(record.activityType.displayName)
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    Text(AppFormatters.shortDateTime(record.startDate))
                    if record.distanceMeters >= 50 {
                        Text(String(format: "%.2f km", record.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ","))
                    }
                    Text(AppFormatters.timer(seconds: record.durationSeconds))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            Spacer()

            if let avg = record.avgHR {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(avg.rounded()))")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.red)
                    Text("Ø bpm")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }
}

struct VoiceCoachSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable private var engine = AppEngine.shared
    @State private var voices: [VoiceOption] = []
    @State private var isLoadingPreview: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Allgemein") {
                    Toggle("Sprachansager aktiviert", isOn: $engine.voiceCoachConfig.isEnabled)
                        .tint(.orange)
                }

                Section {
                    Picker("Zeitintervall", selection: $engine.voiceCoachConfig.timeIntervalMinutes) {
                        Text("Aus").tag(0)
                        Text("Jede Minute").tag(1)
                        Text("Alle 2 Min.").tag(2)
                        Text("Alle 3 Min.").tag(3)
                        Text("Alle 5 Min.").tag(5)
                        Text("Alle 10 Min.").tag(10)
                        Text("Alle 15 Min.").tag(15)
                        Text("Alle 20 Min.").tag(20)
                        Text("Alle 30 Min.").tag(30)
                    }

                    Picker("Distanzintervall", selection: $engine.voiceCoachConfig.distanceIntervalMeters) {
                        Text("Aus").tag(0)
                        Text("Alle 500 m").tag(500)
                        Text("Jeden 1 km").tag(1000)
                        Text("Alle 2 km").tag(2000)
                        Text("Alle 5 km").tag(5000)
                    }

                    Toggle("Zielzonen-Warnung", isOn: $engine.voiceCoachConfig.announceZoneAlerts)
                        .tint(.orange)
                    Toggle("DFA-α1 Schwellenwarnung (0,75 / 0,50)", isOn: $engine.voiceCoachConfig.announceDFAThreshold)
                        .tint(.orange)
                    Toggle("Auto-Pause ansagen", isOn: $engine.voiceCoachConfig.announceAutoPause)
                        .tint(.orange)
                    Toggle("Intervall-Wechsel ansagen", isOn: $engine.voiceCoachConfig.announceIntervals)
                        .tint(.orange)
                } header: {
                    Text("Auslöser & Hinweise")
                }

                Section("Was soll angesagt werden?") {
                    Toggle("Aktuelle Herzfrequenz", isOn: $engine.voiceCoachConfig.includeCurrentHR)
                    Toggle("Durchschnitts-Herzfrequenz", isOn: $engine.voiceCoachConfig.includeAvgHR)
                    Toggle("Herzfrequenzzone", isOn: $engine.voiceCoachConfig.includeHRZone)
                    Toggle("DFA-α1 (Aerobic / Schwelle)", isOn: $engine.voiceCoachConfig.includeDFAAlpha1)
                    Toggle("HRV / RMSSD", isOn: $engine.voiceCoachConfig.includeHRV)
                    Toggle("Trainingsdauer", isOn: $engine.voiceCoachConfig.includeDuration)
                    Toggle("Distanz (km)", isOn: $engine.voiceCoachConfig.includeDistance)
                    Toggle("Aktuelle Pace / Tempo", isOn: $engine.voiceCoachConfig.includeCurrentPaceOrSpeed)
                    Toggle("Durchschnitts-Pace / Tempo", isOn: $engine.voiceCoachConfig.includeAvgPaceOrSpeed)
                    Toggle("Kadenz (Schritte/Min.)", isOn: $engine.voiceCoachConfig.includeCadence)
                    Toggle("Höhenmeter", isOn: $engine.voiceCoachConfig.includeElevation)
                }
                .tint(.orange)

                Section {
                    Picker("Stimm-Engine", selection: $engine.voiceCoachConfig.voiceEngine) {
                        ForEach(VoiceCoachEngine.allCases) { eng in
                            Text(eng.displayName).tag(eng)
                        }
                    }
                    .pickerStyle(.segmented)

                    if engine.voiceCoachConfig.voiceEngine == .geminiTTS {
                        Picker("Charakter-Stimme", selection: $engine.voiceCoachConfig.geminiCharacter) {
                            ForEach(GeminiVoiceCharacter.allCases) { ch in
                                Text(ch.displayName).tag(ch)
                            }
                        }

                        Text(engine.voiceCoachConfig.geminiCharacter.shortDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if KeychainHelper.hasGeminiAPIKey {
                            Label("Nutzt deinen Gemini API-Key · automatischer Offline-Fallback", systemImage: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(.green)
                        } else {
                            Label("Kein Gemini API-Key hinterlegt – nutzt bis dahin automatisch die lokale iOS-Stimme.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Picker("Stimme", selection: $engine.voiceCoachConfig.voiceIdentifier) {
                            ForEach(voices) { option in
                                Text(option.label).tag(option.id)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Sprechgeschwindigkeit")
                                Spacer()
                                Text(String(format: "%.2fx", engine.voiceCoachConfig.speechRate / 0.52))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $engine.voiceCoachConfig.speechRate, in: 0.35...0.65, step: 0.01)
                                .tint(.orange)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Lautstärke")
                            Spacer()
                            Text("\(Int((engine.voiceCoachConfig.volume * 100).rounded())) %")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $engine.voiceCoachConfig.volume, in: 0.20...1.00, step: 0.05)
                            .tint(.orange)
                    }

                    Button {
                        isLoadingPreview = true
                        Task {
                            await engine.previewVoiceCoach()
                            isLoadingPreview = false
                        }
                    } label: {
                        HStack {
                            Label("Test-Ansage abspielen", systemImage: "play.circle.fill")
                                .fontWeight(.semibold)
                            Spacer()
                            if isLoadingPreview {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isLoadingPreview)
                    .tint(.orange)
                } header: {
                    Text("Stimme & Klang")
                } footer: {
                    if engine.voiceCoachConfig.voiceEngine == .iosSystem {
                        Text("Tipp für deutlich bessere Offline-Stimmen: iOS-Einstellungen → Bedienungshilfen → Gesprochene Inhalte → Stimmen → Deutsch → dort kostenlose „Erweitert“- oder „Premium“-Stimmen herunterladen.")
                    } else {
                        Text("KI-Studio-Stimmen sind ausdrucksstarke Charakter-Stimmen (keine urheberrechtlich geschützten Promi-Synchronstimmen). Bei Funkloch wechselt die App nahtlos auf die lokale iOS-Stimme.")
                    }
                }
            }
            .navigationTitle("Sprachansager")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .onAppear {
                voices = engine.availableVoiceCoachVoices()
            }
        }
    }
}

private struct WeeklyGoalEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var config: WeeklyGoalConfig

    var body: some View {
        NavigationStack {
            Form {
                Section("Ziel-Art") {
                    Picker("Messgröße", selection: $config.metric) {
                        ForEach(WeeklyGoalMetric.allCases) { m in
                            Text(m.displayName).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: config.metric) { _, newMetric in
                        if newMetric == .distanceKm && config.targetValue < 10 {
                            config.targetValue = 30
                        } else if newMetric == .zone2Hours && config.targetValue > 15 {
                            config.targetValue = 3.0
                        }
                    }
                }

                Section("Wochen-Ziel") {
                    if config.metric == .distanceKm {
                        Stepper(
                            "\(Int(config.targetValue.rounded())) km / Woche",
                            value: $config.targetValue,
                            in: 5...200,
                            step: 5
                        )
                    } else {
                        Stepper(
                            String(format: "%.1f h Zone 2 / Woche", config.targetValue).replacingOccurrences(of: ".", with: ","),
                            value: $config.targetValue,
                            in: 0.5...20.0,
                            step: 0.5
                        )
                    }
                }
            }
            .navigationTitle("Wochen-Zielring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
