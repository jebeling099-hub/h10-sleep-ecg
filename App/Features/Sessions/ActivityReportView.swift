import SwiftUI
import SwiftData
import Charts
import MapKit
import H10Analysis

struct ActivityReportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShoeRecord.name) private var shoes: [ShoeRecord]

    let record: ActivitySessionRecord
    private let engine = AppEngine.shared

    @State private var decodedSamples: [ActivityHRSample] = []
    @State private var decodedRoute: [RoutePoint] = []
    @State private var decodedLaps: [ActivityLap] = []
    @State private var splits: [KilometerSplit] = []
    @State private var bestEfforts: [BestEffort] = []
    @State private var rhythmPins: [(id: UUID, label: String, color: Color, coord: CLLocationCoordinate2D)] = []
    @State private var cachedMapSegments: [ColoredRouteSegment] = []
    @State private var mapColorMode: RouteColorMode = .hrZone
    @State private var scrubbedDate: Date?
    @State private var rpeRating: Int?
    @State private var selectedShoeName: String = ""
    @State private var gpxExportURL: URL?
    @State private var csvExportURL: URL?
    @State private var indoorKmInput: String = ""
    @State private var indoorKmFeedback: String?
    @State private var indoorKmIsError: Bool = false
    @FocusState private var isIndoorKmFocused: Bool
    @State private var isUploadingStrava: Bool = false
    @State private var stravaStatusMessage: String?
    @State private var stravaStatusIsError: Bool = false
    @State private var didLoad = false
    @State private var showDeleteConfirmation = false
    @State private var saveErrorMessage: String?
    @State private var rpeHapticTrigger: Int = 0
    @State private var shoeHapticTrigger: Int = 0
    @State private var isDeleting = false
    @State private var isRecalculating = false
    @State private var recalculateMessage: String?
    @State private var recalculateIsInfo = false
    @State private var cachedTitle: String = "Aktivität"

    private static let svesAmber = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.78, blue: 0.20, alpha: 1.0)
            : UIColor(red: 0.72, green: 0.45, blue: 0.0, alpha: 1.0)
    })

    private struct HRPoint: Identifiable {
        let id: Int
        let date: Date
        let hr: Int
    }

    private struct MetricPoint: Identifiable {
        let id: Int
        let date: Date
        let value: Double
    }

    private struct RouteChartPoint: Identifiable {
        let id: Int
        let date: Date
        let alt: Double
        let speedKmh: Double
    }

    private var highlightedRoutePoint: RoutePoint? {
        guard let targetDate = scrubbedDate, !decodedRoute.isEmpty else { return nil }
        let targetTs = targetDate.timeIntervalSince1970
        return decodedRoute.min(by: { abs($0.t - targetTs) < abs($1.t - targetTs) })
    }

    var body: some View {
        Group {
            if isDeleting || record.isDeleted || record.modelContext == nil {
                AppTheme.screenBackground
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if engine.hrrTargetActivityID == record.id && (engine.hrrCooldownRemainingSec > 0 || engine.hrrCooldownCompleted) {
                            hrrLiveReportCard
                        }
                        headerCard
                        if !decodedRoute.isEmpty {
                            routeMapCard
                            stravaAndGPXCard
                        } else if record.activityType == .indoorCycling || record.activityType == .cycling {
                            indoorExportAndDistanceCard
                        }
                        statsGrid
                        if hasEnduranceMetrics {
                            enduranceMetricsCard
                        }
                        runningPerformanceCard
                        hrCurveCard
                        hrvAndDFACurvesCard
                        if decodedRoute.count >= 4 {
                            elevationAndSpeedCard
                        }
                        if !splits.isEmpty {
                            splitsCard
                        }
                        if !bestEfforts.isEmpty {
                            bestEffortsCard
                        }
                        if !decodedLaps.isEmpty {
                            lapsCard
                        }
                        zonesCard
                        rpeAndShoeCard
                        rhythmCard
                        ActivityEventsSection(sessionID: record.id)

                        Text(DisclaimerCopy.shortNotice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                    .ipadReadableContainer()
                    .padding()
                }
                .background(AppTheme.screenBackground)
            }
        }
        .navigationTitle(cachedTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if gpxExportURL != nil || csvExportURL != nil {
                    Menu {
                        if let gpxURL = gpxExportURL {
                            ShareLink(item: gpxURL) {
                                Label("GPX-Strecke exportieren", systemImage: "map")
                            }
                        }
                        if let csvURL = csvExportURL {
                            ShareLink(item: csvURL) {
                                Label("CSV-Daten exportieren", systemImage: "tablecells")
                            }
                        }
                    } label: {
                        Label("Exportieren", systemImage: "square.and.arrow.up")
                    }
                }
            }
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Löschen", systemImage: "trash")
                }
                .disabled(isDeleting || isRecalculating)
            }
        }
        .alert("Aktivität löschen?", isPresented: $showDeleteConfirmation) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                let aid: UUID? = record.id
                let deletedActID = record.id
                var linkedIDs: [UUID] = []
                let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == aid })
                if let linked = try? modelContext.fetch(evDesc) {
                    linkedIDs = linked.map(\.id)
                    for ev in linked { modelContext.delete(ev) }
                }
                modelContext.delete(record)
                do {
                    try modelContext.save()
                    isDeleting = true
                    if engine.hrrTargetActivityID == aid {
                        engine.cancelHRRCooldown()
                    }
                    AppSyncManager.shared.recordDeletedActivity(deletedActID, linkedEventIDs: linkedIDs, context: modelContext)
                    dismiss()
                } catch {
                    modelContext.rollback()
                    saveErrorMessage = "Die Aktivität konnte nicht gelöscht werden: \(error.localizedDescription)"
                }
            }
        } message: {
            Text("Dieser Aktivitätsbericht wird dauerhaft gelöscht.")
        }
        .alert("Speicherfehler", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "")
        }
        .onChange(of: mapColorMode) { _, _ in
            recomputeMapSegments()
        }
        .onAppear {
            guard !isDeleting, !record.isDeleted, record.modelContext != nil else { return }
            cachedTitle = record.activityType.displayName
            if !didLoad {
                decodedSamples = record.hrSamples
                decodedRoute = record.routePoints
                decodedLaps = record.laps
                splits = WorkoutAnalytics.computeKilometerSplits(points: decodedRoute)
                bestEfforts = WorkoutAnalytics.computeBestEfforts(points: decodedRoute)
                rpeRating = record.rpeRating
                selectedShoeName = record.shoeName ?? ""
                indoorKmInput = record.distanceMeters > 0
                    ? String(format: "%.1f", record.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
                    : ""
                recomputeMapSegments()
                loadRhythmPins()
                prepareGPXExportFile()
                prepareCSVExportFile()
                didLoad = true
            }
        }
    }

    private var hasEnduranceMetrics: Bool {
        record.cardiacDriftPercent != nil
            || record.hrr1MinDrop != nil
            || record.hrr2MinDrop != nil
            || record.avgDFAAlpha1 != nil
            || record.trimpScore != nil
            || record.avgCadenceSPM != nil
            || record.avgVerticalOscillationCm != nil
    }

    // MARK: - Header & AI CTA

    private var headerCard: some View {
        let km = record.distanceMeters / 1000.0
        let moveSec = record.movingSeconds > 0 ? record.movingSeconds : record.durationSeconds
        let avgPaceSec: Double? = km >= 0.05 ? (moveSec / km) : nil
        let avgSpeedKmh = moveSec > 0 ? (km / (moveSec / 3600.0)) : 0
        let isCycling = record.activityType == .cycling || record.activityType == .indoorCycling

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: record.activityType.iconName)
                    .font(.title)
                    .foregroundStyle(.orange)
                    .frame(width: 52, height: 52)
                    .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(record.activityType.displayName)
                            .font(.title3.bold())
                        Text(record.highFrequencyECG ? "130 Hz EKG" : "1 Hz")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(record.highFrequencyECG ? .red : .green)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background((record.highFrequencyECG ? Color.red : Color.green).opacity(0.14), in: Capsule())
                    }
                    Text(AppFormatters.shortDateTime(record.startDate))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Text("Dauer: \(AppFormatters.timer(seconds: record.durationSeconds))")
                        if record.gpsEnabled && record.movingSeconds > 0 && abs(record.durationSeconds - record.movingSeconds) >= 5 {
                            Text("Bewegung: \(AppFormatters.timer(seconds: record.movingSeconds))")
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Divider()

            HStack(spacing: 12) {
                heroHighlightMetric(
                    title: "Distanz",
                    value: record.distanceMeters >= 50
                        ? String(format: "%.2f km", km).replacingOccurrences(of: ".", with: ",")
                        : "–",
                    color: .orange
                )
                heroHighlightMetric(
                    title: isCycling ? "Ø Speed" : "Ø Pace",
                    value: record.distanceMeters >= 50
                        ? (isCycling ? String(format: "%.1f km/h", avgSpeedKmh).replacingOccurrences(of: ".", with: ",") : formatPace(avgPaceSec))
                        : "–",
                    color: .blue
                )
                heroHighlightMetric(
                    title: "Ø HF",
                    value: record.avgHR.map { "\(Int($0.rounded())) bpm" } ?? "–",
                    color: .red
                )
            }
        }
        .appHeroCard(gradient: AppTheme.activityGradient, accent: .orange)
    }

    private func heroHighlightMetric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.bold().monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Live 2-Minute HRR Cooldown Card

    private var hrrLiveReportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(
                    engine.hrrCooldownCompleted ? "2-Min.-HRR-Messung abgeschlossen" : "2-Min.-HRR-Erholung läuft",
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
                Text("Bleib 2 Minuten locker stehen oder gehen – 1-Min.- und 2-Min.-Pulsabfall werden automatisch gespeichert.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                if let base = engine.hrrBaselineHR, let cur = engine.heartRate, !engine.hrrCooldownCompleted {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Abfall live")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("-\(max(0, base - cur)) bpm")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                }
                if let d1 = engine.hrr1MinDropLive ?? record.hrr1MinDrop {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HRR 1 Min")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("-\(d1) bpm")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
                if let d2 = engine.hrr2MinDropLive ?? record.hrr2MinDrop {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HRR 2 Min")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("-\(d2) bpm")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
                if let rmssd = engine.hrrCooldownRMSSDLive {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("HRV (RMSSD)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("\(Int(rmssd.rounded())) ms")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                }
                Spacer()
                Button(engine.hrrCooldownCompleted ? "Ausblenden" : "Abbrechen") {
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
        .padding(16)
        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.green.opacity(0.3), lineWidth: 1)
        )
    }

    // MARK: - Route Map Card (with Scrubbing Sync)

    private var routeMapCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Strecken-Karte")
                    .font(.headline)
                Spacer()
                Picker("Farbe", selection: $mapColorMode) {
                    ForEach(RouteColorMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 210)
            }

            ActivityReportMapView(
                routePoints: decodedRoute,
                maxHR: AppEngine.shared.estimatedMaxHR,
                colorMode: mapColorMode,
                rhythmPins: rhythmPins,
                highlightedPoint: highlightedRoutePoint,
                precomputedSegments: cachedMapSegments
            )

            if let hl = highlightedRoutePoint {
                let paceStr = hl.speed > 0.35 ? formatPace(1000.0 / hl.speed) : "–"
                let hrStr = hl.hr.map { "\($0) bpm" } ?? "–"
                Text("Ausgewählter Punkt: \(AppFormatters.time(Date(timeIntervalSince1970: hl.t))) · \(paceStr) · \(hrStr) · Höhe \(Int(hl.alt.rounded())) m")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.indigo)
            } else {
                Text("Wische über das Höhen-/HF-Diagramm unten, um einen Punkt synchron auf der Karte zu verfolgen.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .appCard()
    }

    // MARK: - Strava Upload Card

    private var stravaAndGPXCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                uploadToStrava()
            } label: {
                HStack(spacing: 8) {
                    if isUploadingStrava {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: record.stravaUploadID != nil ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                    }
                    Text(record.stravaUploadID != nil ? "Auf Strava hochgeladen" : "Zu Strava hochladen")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(record.stravaUploadID != nil ? .green : .orange)
            .disabled(isUploadingStrava || record.stravaUploadID != nil)

            if let msg = stravaStatusMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundStyle(stravaStatusIsError ? .red : .green)
            }
        }
        .appCard()
    }

    // MARK: - Indoor Distance Editor Card

    private var indoorExportAndDistanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if record.activityType == .indoorCycling || record.activityType == .cycling {
                HStack {
                    Label("Indoor-Kilometer", systemImage: "figure.indoor.cycle")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    TextField("z. B. 24,5", text: $indoorKmInput)
                        .keyboardType(.decimalPad)
                        .focused($isIndoorKmFocused)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                        .textFieldStyle(.roundedBorder)
                    Text("km")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Speichern") {
                        isIndoorKmFocused = false
                        let norm = indoorKmInput
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: ",", with: ".")
                        if let km = Double(norm), km.isFinite, km >= 0 {
                            record.distanceMeters = km * 1000.0
                            do {
                                try modelContext.save()
                                indoorKmIsError = false
                                indoorKmFeedback = String(format: "%.1f km gespeichert.", km).replacingOccurrences(of: ".", with: ",")
                                prepareCSVExportFile()
                            } catch {
                                modelContext.rollback()
                                indoorKmIsError = true
                                indoorKmFeedback = "Speichern fehlgeschlagen: \(error.localizedDescription)"
                            }
                        } else {
                            indoorKmIsError = true
                            indoorKmFeedback = "Bitte eine gültige Zahl ≥ 0 eingeben (z. B. 24,5)."
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .controlSize(.small)
                }

                if let feedback = indoorKmFeedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(indoorKmIsError ? .red : .green)
                }
            }
        }
        .appCard()
    }

    // MARK: - Stats Grid

    private var statsGrid: some View {
        let km = record.distanceMeters / 1000.0
        let moveSec = record.movingSeconds > 0 ? record.movingSeconds : record.durationSeconds
        let avgPaceSec: Double? = km >= 0.05 ? (moveSec / km) : nil
        let avgSpeedKmh = moveSec > 0 ? (km / (moveSec / 3600.0)) : 0

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
            if record.distanceMeters >= 50 {
                statTile(
                    title: "Distanz",
                    value: String(format: "%.2f km", km).replacingOccurrences(of: ".", with: ","),
                    icon: "figure.run",
                    color: .orange
                )
                if record.activityType == .cycling || record.activityType == .indoorCycling {
                    statTile(
                        title: "Ø Tempo",
                        value: String(format: "%.1f km/h", avgSpeedKmh).replacingOccurrences(of: ".", with: ","),
                        icon: "speedometer",
                        color: .blue
                    )
                } else {
                    statTile(title: "Ø Pace", value: formatPace(avgPaceSec), icon: "speedometer", color: .blue)
                }
                statTile(
                    title: "Höhenmeter",
                    value: "+\(Int(record.elevationGainMeters.rounded())) / -\(Int(record.elevationLossMeters.rounded())) m",
                    icon: "mountain.2.fill",
                    color: .teal
                )
            }
            statTile(title: "Ø HF", value: AppFormatters.value(record.avgHR, decimals: 0, unit: "bpm"), icon: "heart.fill", color: .red)
            statTile(title: "Max HF", value: record.maxHR.map { "\($0) bpm" } ?? "–", icon: "arrow.up.heart.fill", color: .pink)
            statTile(title: "Ø RMSSD", value: AppFormatters.value(record.avgRMSSD, decimals: 0, unit: "ms"), icon: "waveform.path.ecg", color: .green)
        }
    }

    // MARK: - Polar H10 Endurance Metrics

    private var enduranceMetricsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Polar H10 Ausdauer-Kennzahlen")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                if let drift = record.cardiacDriftPercent {
                    statTile(
                        title: "Cardiac Drift",
                        value: String(format: "%.1f %%", drift).replacingOccurrences(of: ".", with: ","),
                        icon: "chart.line.uptrend.xyaxis",
                        color: drift < 5.0 ? .green : (drift < 9.0 ? .orange : .red)
                    )
                }
                if let dfa = record.avgDFAAlpha1 {
                    statTile(
                        title: "Ø DFA-α1",
                        value: String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ","),
                        icon: "waveform",
                        color: dfa >= 0.75 ? .green : (dfa >= 0.50 ? .orange : .red)
                    )
                }
                if record.hrr1MinDrop != nil || record.hrr2MinDrop != nil {
                    let hrr1Str = record.hrr1MinDrop.map { "-\($0)" } ?? "–"
                    let hrr2Str = record.hrr2MinDrop.map { " / -\($0)" } ?? ""
                    let goodDrop = (record.hrr1MinDrop ?? 0) >= 25 || (record.hrr2MinDrop ?? 0) >= 40
                    statTile(
                        title: "HRR (1m / 2m)",
                        value: "\(hrr1Str)\(hrr2Str) bpm",
                        icon: "arrow.down.heart.fill",
                        color: goodDrop ? .green : .orange
                    )
                }
                let hrTSS = WahooFitnessAnalyzer.computeWorkoutLoad(
                    workout: WahooFitnessAnalyzer.WorkoutInput(
                        date: record.startDate,
                        durationSeconds: record.movingSeconds > 0 ? record.movingSeconds : record.durationSeconds,
                        avgHR: record.avgHR,
                        samples: decodedSamples
                    ),
                    configuration: engine.activeZoneConfiguration
                )
                if hrTSS > 0.5 {
                    statTile(
                        title: "Fitness-Last (hrTSS)",
                        value: "\(Int(hrTSS.rounded()))",
                        icon: "bolt.heart.fill",
                        color: .blue
                    )
                }
                if let trimp = record.trimpScore {
                    statTile(
                        title: "Belastung (TRIMP)",
                        value: "\(Int(trimp.rounded()))",
                        icon: "flame.fill",
                        color: .orange
                    )
                }
                if let cad = record.avgCadenceSPM {
                    statTile(
                        title: "Ø Kadenz (H10)",
                        value: "\(Int(cad.rounded())) spm",
                        icon: "figure.run",
                        color: .indigo
                    )
                }
                if let bounce = record.avgVerticalOscillationCm {
                    statTile(
                        title: "Ø Bounce (Vert.)",
                        value: String(format: "%.1f cm", bounce).replacingOccurrences(of: ".", with: ","),
                        icon: "arrow.up.and.down",
                        color: .purple
                    )
                }
            }
        }
        .appCard()
    }

    private func statTile(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(color)
            Text(value)
                .font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Interactive HR Curve (with Map Scrubbing)

    private var hrCurveCard: some View {
        let points: [HRPoint] = decodedSamples.enumerated().map { idx, s in
            HRPoint(id: idx, date: Date(timeIntervalSince1970: s.t), hr: s.hr)
        }
        let minHR = min(220, max(30, (points.map(\.hr).min() ?? 60) - 6))
        let maxHR = min(235, max(minHR + 15, (points.map(\.hr).max() ?? 160) + 6))
        let selHR: HRPoint? = scrubbedDate.flatMap { target in
            points.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }

        let scrubBucket: Int? = scrubbedDate.map { Int($0.timeIntervalSince1970 / 60.0) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Herzfrequenz-Verlauf")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if let pt = selHR {
                    let relMin = max(0, Int((pt.date.timeIntervalSince(record.startDate) / 60.0).rounded()))
                    Text("\(AppFormatters.time(pt.date)) (\(relMin)m) · \(pt.hr) bpm")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.red.opacity(0.16), in: Capsule())
                        .foregroundStyle(.red)
                } else {
                    Text("Tippen & ziehen")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .sensoryFeedback(.selection, trigger: scrubBucket)

            if points.count < 2 {
                Text("Keine Verlaufsdaten verfügbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            } else {
                let plotPoints = AppFormatters.downsampleChartPoints(points, maxCount: 240)
                Chart {
                    ForEach(plotPoints) { pt in
                        LineMark(x: .value("Zeit", pt.date), y: .value("HF (bpm)", pt.hr))
                            .foregroundStyle(.red)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    if let sel = selHR {
                        RuleMark(x: .value("Auswahl", sel.date))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("Auswahl", sel.date), y: .value("HF (bpm)", sel.hr))
                            .foregroundStyle(.red)
                            .symbolSize(55)
                    }
                }
                .chartYScale(domain: minHR...maxHR)
                .chartXSelection(value: $scrubbedDate)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(AppFormatters.time(d))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text("\(v)")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 170)
                .clipped()
            }
        }
        .appCard()
    }

    // MARK: - HRV (RMSSD) & DFA-alpha1 Curves

    private var hrvAndDFACurvesCard: some View {
        let rmssdPoints: [MetricPoint] = decodedSamples.enumerated().compactMap { idx, s in
            guard let r = s.rmssd, r.isFinite, r > 0, r <= 180.0 else { return nil }
            return MetricPoint(id: idx, date: Date(timeIntervalSince1970: s.t), value: r)
        }
        let dfaPoints: [MetricPoint] = decodedSamples.enumerated().compactMap { idx, s in
            guard let d = s.dfaAlpha1, d.isFinite, d > 0.1, d <= 2.5 else { return nil }
            return MetricPoint(id: idx, date: Date(timeIntervalSince1970: s.t), value: d)
        }
        let cadencePoints: [MetricPoint] = decodedSamples.enumerated().compactMap { idx, s in
            guard let c = s.cadenceSPM, c.isFinite, c >= 85.0, c <= 230.0 else { return nil }
            return MetricPoint(id: idx, date: Date(timeIntervalSince1970: s.t), value: c)
        }

        let selRMSSD: MetricPoint? = scrubbedDate.flatMap { target in
            rmssdPoints.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }
        let selDFA: MetricPoint? = scrubbedDate.flatMap { target in
            dfaPoints.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }
        let selCadence: MetricPoint? = scrubbedDate.flatMap { target in
            cadencePoints.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("HRV / RMSSD-Verlauf (ms)")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if let pt = selRMSSD {
                        Text("\(AppFormatters.time(pt.date)) · \(Int(pt.value.rounded())) ms")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.16), in: Capsule())
                            .foregroundStyle(.green)
                    }
                }

                if rmssdPoints.count < 2 {
                    Text("Keine HRV-Verlaufsdaten verfügbar.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 70)
                        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                } else {
                    let rVals = rmssdPoints.map(\.value).filter(\.isFinite)
                    let rMin = max(0, ((rVals.min() ?? 0) - 5).rounded(.down))
                    let rMax = max(rMin + 10, ((rVals.max() ?? 60) + 5).rounded(.up))
                    let plotRMSSD = AppFormatters.downsampleChartPoints(rmssdPoints, maxCount: 240)
                    Chart {
                        ForEach(plotRMSSD) { pt in
                            LineMark(x: .value("Zeit", pt.date), y: .value("RMSSD (ms)", pt.value))
                                .foregroundStyle(.green)
                                .lineStyle(StrokeStyle(lineWidth: 1.8))
                        }
                        if let sel = selRMSSD {
                            RuleMark(x: .value("Auswahl", sel.date))
                                .foregroundStyle(.secondary.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            PointMark(x: .value("Auswahl", sel.date), y: .value("RMSSD (ms)", sel.value))
                                .foregroundStyle(.green)
                                .symbolSize(50)
                        }
                    }
                    .chartYScale(domain: rMin...rMax)
                    .chartXSelection(value: $scrubbedDate)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let d = value.as(Date.self) {
                                    Text(AppFormatters.time(d))
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let v = value.as(Double.self) {
                                    Text("\(Int(v.rounded()))")
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .frame(height: 140)
                    .clipped()
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("DFA-α1-Verlauf (Schwelle)")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if let pt = selDFA {
                        Text("\(AppFormatters.time(pt.date)) · \(String(format: "%.2f", pt.value).replacingOccurrences(of: ".", with: ","))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.indigo.opacity(0.16), in: Capsule())
                            .foregroundStyle(.indigo)
                    } else {
                        Text("0,75 = LT1 · 0,50 = LT2")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }

                if dfaPoints.count < 2 {
                    Text("Keine DFA-α1-Verlaufsdaten verfügbar (benötigt mind. ~2 Min. saubere RR-Intervalle).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 70)
                        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                } else {
                    let plotDFA = AppFormatters.downsampleChartPoints(dfaPoints, maxCount: 240)
                    Chart {
                        RuleMark(y: .value("LT1", 0.75))
                            .foregroundStyle(.green.opacity(0.65))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        RuleMark(y: .value("LT2", 0.50))
                            .foregroundStyle(.orange.opacity(0.65))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        ForEach(plotDFA) { pt in
                            LineMark(x: .value("Zeit", pt.date), y: .value("DFA-α1", pt.value))
                                .foregroundStyle(.indigo)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                        if let sel = selDFA {
                            RuleMark(x: .value("Auswahl", sel.date))
                                .foregroundStyle(.secondary.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            PointMark(x: .value("Auswahl", sel.date), y: .value("DFA-α1", sel.value))
                                .foregroundStyle(.indigo)
                                .symbolSize(50)
                        }
                    }
                    .chartYScale(domain: 0.2...1.5)
                    .chartXSelection(value: $scrubbedDate)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let d = value.as(Date.self) {
                                    Text(AppFormatters.time(d))
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: [0.25, 0.50, 0.75, 1.00, 1.25, 1.50]) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let v = value.as(Double.self) {
                                    Text(String(format: "%.2f", v).replacingOccurrences(of: ".", with: ","))
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .frame(height: 150)
                    .clipped()
                }
            }

            if cadencePoints.count >= 2 {
                let cadVals = cadencePoints.map(\.value).filter(\.isFinite)
                let minCad = min(220.0, max(70.0, ((cadVals.min() ?? 120) - 10.0).rounded(.down)))
                let maxCad = min(240.0, max(minCad + 20.0, ((cadVals.max() ?? 190) + 10.0).rounded(.up)))
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Laufdynamik: Kadenz-Verlauf (spm)")
                            .font(.headline)
                        Spacer()
                        if let pt = selCadence {
                            Text("\(AppFormatters.time(pt.date)) · \(Int(pt.value.rounded())) spm")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.16), in: Capsule())
                                .foregroundStyle(.orange)
                        } else {
                            Text("H10 25-Hz-ACC")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    let plotCadence = AppFormatters.downsampleChartPoints(cadencePoints, maxCount: 240)
                    Chart {
                        ForEach(plotCadence) { pt in
                            LineMark(x: .value("Zeit", pt.date), y: .value("Kadenz", pt.value))
                                .foregroundStyle(.orange)
                                .lineStyle(StrokeStyle(lineWidth: 1.8))
                        }
                        if let sel = selCadence {
                            RuleMark(x: .value("Auswahl", sel.date))
                                .foregroundStyle(.secondary.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            PointMark(x: .value("Auswahl", sel.date), y: .value("Kadenz", sel.value))
                                .foregroundStyle(.orange)
                                .symbolSize(50)
                        }
                    }
                    .chartYScale(domain: minCad...max(maxCad, minCad + 20.0))
                    .chartXSelection(value: $scrubbedDate)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 6)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let d = value.as(Date.self) {
                                    Text(AppFormatters.time(d))
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let v = value.as(Double.self) {
                                    Text("\(Int(v.rounded()))")
                                        .font(.caption2.monospacedDigit())
                                }
                            }
                        }
                    }
                    .frame(height: 130)
                    .clipped()
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Button {
                        guard !isRecalculating else { return }
                        isRecalculating = true
                        recalculateMessage = nil
                        Task {
                            let res = await engine.recalculateActivityMetrics(for: record)
                            decodedSamples = record.hrSamples
                            recalculateMessage = res.message
                            recalculateIsInfo = !res.hasRawRR
                            isRecalculating = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isRecalculating {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text(isRecalculating ? "Berechne neu…" : "Werte neu berechnen")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRecalculating)

                    Spacer()

                    Text(record.rawRRData != nil ? "RR-Daten gespeichert" : "Nur Zonen/TRIMP")
                        .font(.caption2)
                        .foregroundStyle(record.rawRRData != nil ? Color.green : Color.secondary)
                }

                if let msg = recalculateMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(recalculateIsInfo ? Color.secondary : Color.green)
                }
            }
        }
        .appCard()
    }

    // MARK: - Elevation & Speed Curve (with Map Scrubbing)

    private var elevationAndSpeedCard: some View {
        let step = max(1, decodedRoute.count / 180)
        let chartPts: [RouteChartPoint] = stride(from: 0, to: decodedRoute.count, by: step).enumerated().compactMap { idx, rIdx in
            let pt = decodedRoute[rIdx]
            guard pt.t.isFinite, pt.alt.isFinite, pt.speed.isFinite else { return nil }
            let speedKmh = max(0.0, pt.speed * 3.6)
            return RouteChartPoint(id: idx, date: Date(timeIntervalSince1970: pt.t), alt: pt.alt, speedKmh: speedKmh)
        }

        return VStack(alignment: .leading, spacing: 14) {
            Text("Höhenprofil & Tempo")
                .font(.headline)

            let validAlts = chartPts.map(\.alt).filter(\.isFinite)
            let rawMinAlt = validAlts.min() ?? 0
            let rawMaxAlt = validAlts.max() ?? 100
            let altPad = max(5.0, (rawMaxAlt - rawMinAlt) * 0.12)
            let minAltDomain = (rawMinAlt - altPad).rounded(.down)
            let maxAltDomain = max(minAltDomain + 10.0, (rawMaxAlt + altPad).rounded(.up))

            let validSpds = chartPts.map(\.speedKmh).filter(\.isFinite)
            let maxSpdDomain = max(5.0, ((validSpds.max() ?? 12.0) * 1.15).rounded(.up))
            let selRoutePt: RouteChartPoint? = scrubbedDate.flatMap { target in
                chartPts.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Höhe (m)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.teal)
                    Spacer()
                    if let pt = selRoutePt {
                        Text("\(AppFormatters.time(pt.date)) · \(Int(pt.alt.rounded())) m")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.teal)
                    }
                }
                Chart {
                    ForEach(chartPts) { pt in
                        AreaMark(
                            x: .value("Zeit", pt.date),
                            yStart: .value("Min", minAltDomain),
                            yEnd: .value("Höhe", pt.alt)
                        )
                        .foregroundStyle(.teal.opacity(0.22))
                        LineMark(x: .value("Zeit", pt.date), y: .value("Höhe", pt.alt))
                            .foregroundStyle(.teal)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    if let sel = selRoutePt {
                        RuleMark(x: .value("Auswahl", sel.date))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("Auswahl", sel.date), y: .value("Höhe", sel.alt))
                            .foregroundStyle(.teal)
                            .symbolSize(50)
                    }
                }
                .chartYScale(domain: minAltDomain...maxAltDomain)
                .chartXSelection(value: $scrubbedDate)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(AppFormatters.time(d))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text("\(Int(v.rounded()))")
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 120)
                .clipped()
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Geschwindigkeit (km/h)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.blue)
                    Spacer()
                    if let pt = selRoutePt {
                        let spdStr = String(format: "%.1f km/h", pt.speedKmh).replacingOccurrences(of: ".", with: ",")
                        Text("\(AppFormatters.time(pt.date)) · \(spdStr)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.blue)
                    }
                }
                Chart {
                    ForEach(chartPts) { pt in
                        LineMark(x: .value("Zeit", pt.date), y: .value("km/h", pt.speedKmh))
                            .foregroundStyle(.blue)
                            .lineStyle(StrokeStyle(lineWidth: 1.8))
                    }
                    if let sel = selRoutePt {
                        RuleMark(x: .value("Auswahl", sel.date))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("Auswahl", sel.date), y: .value("km/h", sel.speedKmh))
                            .foregroundStyle(.blue)
                            .symbolSize(50)
                    }
                }
                .chartYScale(domain: 0...maxSpdDomain)
                .chartXSelection(value: $scrubbedDate)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let d = value.as(Date.self) {
                                Text(AppFormatters.time(d))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text(String(format: "%.0f", v))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 115)
                .clipped()
            }
        }
        .appCard()
    }

    // MARK: - Splits, Best Efforts & Laps

    private var splitsCard: some View {
        let validPaces = splits.compactMap(\.paceSecondsPerKm).filter { $0.isFinite && $0 > 60 && $0 < 2400 }
        let fastestPace = validPaces.min() ?? 300.0
        let slowestPace = validPaces.max() ?? (fastestPace + 60.0)
        let paceSpan = max(1.0, slowestPace - fastestPace)

        let economyItems: [SplitEconomyItem] = {
            let avgCad = decodedSamples.compactMap(\.cadenceSPM).filter { $0.isFinite && $0 > 100 }
            let meanCad = avgCad.isEmpty ? nil : (avgCad.reduce(0, +) / Double(avgCad.count))
            let avgB = decodedSamples.compactMap(\.verticalOscillationCm).filter { $0.isFinite && $0 > 1 }
            let meanB = avgB.isEmpty ? nil : (avgB.reduce(0, +) / Double(avgB.count))
            let ecoInputs = splits.map { sp in
                RunningPerformanceMetrics.SplitEconomyInput(
                    kmIndex: sp.kmIndex,
                    paceSecondsPerKm: sp.paceSecondsPerKm,
                    avgHR: sp.avgHR,
                    avgCadenceSPM: meanCad,
                    avgBounceCm: meanB
                )
            }
            return RunningPerformanceMetrics.computeEconomyPerKm(inputs: ecoInputs)
        }()
        let economyByKm = Dictionary(uniqueKeysWithValues: economyItems.map { ($0.kmIndex, $0.economyScore) })

        return VStack(alignment: .leading, spacing: 8) {
            Text("Kilometer-Splits & Ökonomie")
                .font(.headline)

            HStack {
                Text("km").frame(width: 24, alignment: .leading)
                Text("Pace").frame(maxWidth: .infinity, alignment: .leading)
                Text("GAP").frame(width: 62, alignment: .leading)
                Text("Ø HF").frame(width: 42, alignment: .trailing)
                Text("Öko").frame(width: 34, alignment: .trailing)
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)

            Divider()

            VStack(spacing: 2) {
                ForEach(Array(splits.enumerated()), id: \.element.id) { idx, sp in
                    let eco = economyByKm[sp.kmIndex]
                    let barFraction: CGFloat = {
                        let pace = sp.paceSecondsPerKm
                        guard pace.isFinite, pace > 60 && pace < 2400 else { return 0 }
                        if slowestPace - fastestPace < 2.0 { return 0.85 }
                        let normalized = (slowestPace - pace) / paceSpan
                        return max(0.20, min(1.0, CGFloat(normalized)))
                    }()

                    VStack(spacing: 4) {
                        HStack {
                            Text("\(sp.kmIndex)").frame(width: 24, alignment: .leading)
                            Text(formatPace(sp.paceSecondsPerKm)).frame(maxWidth: .infinity, alignment: .leading)
                            Text(formatPace(sp.gapSecondsPerKm)).foregroundStyle(.secondary).frame(width: 62, alignment: .leading)
                            Text(sp.avgHR.map { "\(Int($0.rounded()))" } ?? "–").foregroundStyle(.red).frame(width: 42, alignment: .trailing)
                            Text(eco.map { "\($0)" } ?? "–")
                                .foregroundStyle((eco ?? 0) >= 80 ? .green : ((eco ?? 0) >= 65 ? .orange : .red))
                                .fontWeight(.semibold)
                                .frame(width: 34, alignment: .trailing)
                        }
                        .font(.caption.monospacedDigit())

                        if barFraction > 0 {
                            GeometryReader { geo in
                                Capsule()
                                    .fill(Color.orange.opacity(0.32))
                                    .frame(width: geo.size.width * barFraction, height: 4)
                            }
                            .frame(height: 4)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                    .background(
                        idx % 2 == 1 ? AppTheme.tileBackground.opacity(0.55) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                }
            }
        }
        .appCard()
    }

    @ViewBuilder
    private var runningPerformanceCard: some View {
        let dynSamples: [RunningPerformanceMetrics.DynamicsSample] = decodedSamples.compactMap { s in
            guard let c = s.cadenceSPM, let b = s.verticalOscillationCm else { return nil }
            return RunningPerformanceMetrics.DynamicsSample(cadenceSPM: c, bounceCm: b, hr: Double(s.hr))
        }
        let optimalCadence = RunningPerformanceMetrics.findOptimalCadence(samples: dynSamples)

        let balSamples = decodedSamples.compactMap(\.balanceLeftPercent).filter { $0.isFinite && $0 >= 30 && $0 <= 70 }
        let avgBalLeft: Double? = balSamples.isEmpty ? nil : (balSamples.reduce(0, +) / Double(balSamples.count))

        let cadVals = decodedSamples.compactMap(\.cadenceSPM).filter { $0.isFinite && $0 >= 130 }
        let respVals = decodedSamples.compactMap(\.respirationBPM).filter { $0.isFinite && $0 >= 8 }
        let lrc = RunningPerformanceMetrics.computeLRC(cadenceSamplesSPM: cadVals, respSamplesBPM: respVals)

        if optimalCadence != nil || avgBalLeft != nil || lrc != nil {
            VStack(alignment: .leading, spacing: 12) {
                AppSectionHeader(
                    title: "Lauf-Biomechanik & Effizienz",
                    icon: "figure.run",
                    color: .teal,
                    subtitle: "Symmetrie, optimale Kadenz & Atem-Schritt-Kopplung"
                )

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                    if let balL = avgBalLeft {
                        let balR = 100.0 - balL
                        let diff = abs(balL - 50.0)
                        AppMetricTile(
                            title: "Symmetrie L/R",
                            value: String(format: "%.1f / %.1f %%", balL, balR).replacingOccurrences(of: ".", with: ","),
                            icon: "arrow.left.and.right",
                            color: diff <= 3.0 ? .green : .orange,
                            subtitle: diff <= 3.0 ? "Ausgeglichen" : "Leicht asymmetrisch"
                        )
                    }
                    if let opt = optimalCadence {
                        AppMetricTile(
                            title: "Optimale Kadenz",
                            value: "\(opt.recommendedSPM) spm",
                            icon: "metronome.fill",
                            color: .teal,
                            subtitle: "Ø aktuell \(opt.currentAvgSPM) spm"
                        )
                    }
                    if let l = lrc {
                        AppMetricTile(
                            title: "Atem-Kopplung (LRC)",
                            value: l.ratioLabel,
                            icon: "lungs.fill",
                            color: .indigo,
                            subtitle: String(format: "%.0f %% Takt-Stabilität", l.couplingPercent)
                        )
                    }
                }

                if let opt = optimalCadence {
                    Text(opt.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let l = lrc {
                    Text(l.assessment)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .appCard(accent: .teal)
        }
    }

    private var bestEffortsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Schnellste Abschnitte (Best Efforts)", systemImage: "trophy.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                ForEach(bestEfforts) { eff in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(eff.label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(AppFormatters.timer(seconds: eff.durationSeconds))
                            .font(.headline.monospacedDigit())
                        Text(formatPace(eff.paceSecondsPerKm))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius))
                }
            }
        }
        .appCard()
    }

    private var lapsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Manuelle Runden (Laps)")
                .font(.headline)
            ForEach(decodedLaps) { lap in
                HStack {
                    Text("Runde \(lap.index)")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(String(format: "%.2f km", lap.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ","))
                    Text(AppFormatters.timer(seconds: max(0, lap.end - lap.start)))
                    if let hr = lap.avgHR {
                        Text("\(Int(hr.rounded())) bpm").foregroundStyle(.red)
                    }
                }
                .font(.caption.monospacedDigit())
                .padding(.vertical, 4)
            }
        }
        .appCard()
    }

    // MARK: - Zones, RPE & Shoe, Rhythm

    private var zonesCard: some View {
        let total = max(1.0, HeartRateZone.allCases.reduce(0.0) { $0 + record.seconds(in: $1) })

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Herzfrequenzzonen")
                    .font(.headline)
                Spacer()
                AppBadgePill(
                    text: "\(Int(engine.estimatedMaxHR.rounded())) bpm · \(engine.useKarvonenZones ? "Karvonen" : "%Max")",
                    color: .orange
                )
            }

            VStack(spacing: 10) {
                ForEach(HeartRateZone.allCases) { zone in
                    let secs = record.seconds(in: zone)
                    let pct = secs / total
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(zone.displayName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(zone.color)
                            Spacer()
                            Text("\(AppFormatters.duration(minutes: secs / 60.0)) (\(AppFormatters.percent(pct)))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: min(total, max(0, secs)), total: total)
                            .tint(zone.color)
                    }
                }
            }
        }
        .appCard()
    }

    private func rpeLabel(for value: Int) -> String {
        switch value {
        case 1: return "Sehr leicht"
        case 2: return "Leicht"
        case 3: return "Locker"
        case 4: return "Etwas anstrengend"
        case 5: return "Moderat"
        case 6: return "Zügig"
        case 7: return "Anstrengend"
        case 8: return "Sehr anstrengend"
        case 9: return "Hart"
        default: return "Maximal"
        }
    }

    private var rpeAndShoeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Belastungsgefühl (RPE) & Schuh")
                    .font(.headline)
                Spacer()
                if let val = rpeRating {
                    Text("\(val) / 10 · \(rpeLabel(for: val))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
                ForEach(1...10, id: \.self) { val in
                    let sel = rpeRating == val
                    Button {
                        rpeRating = sel ? nil : val
                        record.rpeRating = rpeRating
                        rpeHapticTrigger += 1
                        try? modelContext.save()
                    } label: {
                        Text("\(val)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(sel ? Color.orange : AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 9))
                            .foregroundStyle(sel ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sensoryFeedback(.selection, trigger: rpeHapticTrigger)

            Text("1 Sehr leicht · 5 Moderat · 10 Maximal")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if !shoes.isEmpty || !selectedShoeName.isEmpty {
                HStack {
                    Text("Laufschuh")
                        .font(.subheadline)
                    Spacer()
                    Picker("Laufschuh", selection: $selectedShoeName) {
                        Text("Keiner").tag("")
                        if !selectedShoeName.isEmpty && !shoes.contains(where: { $0.name == selectedShoeName }) {
                            Text("\(selectedShoeName) (archiviert)").tag(selectedShoeName)
                        }
                        ForEach(shoes) { shoe in
                            Text(shoe.name).tag(shoe.name)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: selectedShoeName) { _, newVal in
                        shoeHapticTrigger += 1
                        record.shoeName = newVal.isEmpty ? nil : newVal
                        try? modelContext.save()
                    }
                    .sensoryFeedback(.selection, trigger: shoeHapticTrigger)
                }
            }
        }
        .appCard()
    }

    private var rhythmCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Herzrhythmus")
                .font(.headline)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VES")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(record.vesCount)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.orange)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 4) {
                    Text("SVES")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(record.svesCount)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(Self.svesAmber)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    // MARK: - Helpers

    private func recomputeMapSegments() {
        cachedMapSegments = RouteSegmentBuilder.build(
            routePoints: decodedRoute,
            maxHR: engine.estimatedMaxHR,
            restingHR: engine.zoneRestingHR ?? 58.0,
            zoneConfiguration: engine.activeZoneConfiguration,
            colorMode: mapColorMode
        )
    }

    private func formatPace(_ secPerKm: Double?) -> String {
        guard let s = secPerKm, s.isFinite, s > 60 && s < 2400 else { return "–" }
        let total = Int(s.rounded())
        let m = total / 60
        let sec = total % 60
        return String(format: "%d:%02d /km", m, sec)
    }

    private func loadRhythmPins() {
        guard !decodedRoute.isEmpty else { return }
        let sid: UUID? = record.id
        let desc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == sid })
        let events = (try? modelContext.fetch(desc)) ?? []
        var pins: [(id: UUID, label: String, color: Color, coord: CLLocationCoordinate2D)] = []
        for ev in events {
            let ts = ev.start.timeIntervalSince1970
            if let closest = decodedRoute.min(by: { abs($0.t - ts) < abs($1.t - ts) }), abs(closest.t - ts) <= 30.0 {
                pins.append((
                    id: ev.id,
                    label: ev.type?.displayName ?? "Event",
                    color: ev.type?.color ?? .orange,
                    coord: CLLocationCoordinate2D(latitude: closest.lat, longitude: closest.lon)
                ))
            }
        }
        rhythmPins = pins
    }

    private func prepareGPXExportFile() {
        guard !decodedRoute.isEmpty else { return }
        let gpx = WorkoutAnalytics.generateGPX(
            name: "\(record.activityType.displayName) \(AppFormatters.nightRowDate(record.startDate))",
            activityType: record.activityType,
            startDate: record.startDate,
            points: decodedRoute
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("H10_\(record.id.uuidString.prefix(8)).gpx")
        if (try? gpx.write(to: url, atomically: true, encoding: .utf8)) != nil {
            gpxExportURL = url
        }
    }

    private func prepareCSVExportFile() {
        let csv = WorkoutAnalytics.generateActivityCSV(
            activityType: record.activityType,
            startDate: record.startDate,
            durationSeconds: record.durationSeconds,
            distanceMeters: record.distanceMeters,
            avgHR: record.avgHR,
            maxHR: record.maxHR,
            avgRMSSD: record.avgRMSSD,
            avgDFAAlpha1: record.avgDFAAlpha1,
            samples: decodedSamples,
            routePoints: decodedRoute
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("H10_\(record.activityType.rawValue)_\(record.id.uuidString.prefix(8)).csv")
        if (try? csv.write(to: url, atomically: true, encoding: .utf8)) != nil {
            csvExportURL = url
        }
    }

    private func uploadToStrava() {
        isUploadingStrava = true
        stravaStatusMessage = nil
        Task {
            do {
                _ = try await AppEngine.shared.uploadActivityToStrava(record)
                stravaStatusIsError = false
                stravaStatusMessage = "Erfolgreich zu Strava hochgeladen!"
            } catch {
                stravaStatusIsError = true
                stravaStatusMessage = error.localizedDescription
            }
            isUploadingStrava = false
        }
    }
}

private struct ActivityEventsSection: View {
    @Query private var events: [RhythmEventRecord]

    init(sessionID: UUID) {
        let id: UUID? = sessionID
        _events = Query(
            filter: #Predicate<RhythmEventRecord> { $0.sessionID == id },
            sort: \RhythmEventRecord.start,
            order: .forward
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ereignisse dieser Aktivität")
                    .font(.headline)
                Spacer()
                Text("\(events.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if events.isEmpty {
                Text("Keine Rhythmus-Ereignisse während dieser Aktivität aufgezeichnet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(events) { event in
                        NavigationLink {
                            EventDetailView(record: event)
                        } label: {
                            EventRowView(record: event)
                                .padding(10)
                                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }
}
