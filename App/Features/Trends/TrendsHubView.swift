import SwiftUI
import SwiftData
import Charts
import H10Analysis

enum TrendsSegment: String, CaseIterable, Identifiable {
    case synergy = "Synergie"
    case training = "Training"
    case sleep = "Schlaf"
    var id: String { rawValue }
}

enum ActivityBarPeriod: String, CaseIterable, Identifiable {
    case weeks = "Wochen"
    case months = "Monate"
    var id: String { rawValue }
}

enum ActivityBarMetric: String, CaseIterable, Identifiable {
    case km = "km"
    case trimp = "TRIMP"
    case minutes = "Minuten"
    var id: String { rawValue }
}

struct TrendsHubView: View {
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sleepSessions: [SleepSessionRecord]
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activities: [ActivitySessionRecord]

    private let engine = AppEngine.shared

    @State private var selectedSegment: TrendsSegment = .synergy
    @State private var sleepWindowDays: Int = 14
    @State private var barPeriod: ActivityBarPeriod = .weeks
    @State private var barMetric: ActivityBarMetric = .km

    @State private var cachedLoadSummary: TrainingLoadSummary?
    @State private var cachedThresholdVO2: ThresholdAndVO2Summary?
    @State private var cachedSynergy: TrainingSleepSynergySummary?
    @State private var cachedActivitySummaries: [ActivitySummaryAnalyzer.WorkoutSummaryInput] = []

    private var analyticsCacheKey: String {
        let sleepPart = "\(sleepSessions.count)-\(sleepSessions.first?.id.uuidString ?? "none")-\(sleepSessions.first?.score ?? -1)"
        let activityPart = "\(activities.count)-\(activities.first?.id.uuidString ?? "none")-\(activities.first?.endDate?.timeIntervalSince1970 ?? 0)"
        return "\(sleepPart)|\(activityPart)|\(engine.userAge)|\(Int(engine.estimatedMaxHR.rounded()))|\(Int(engine.effectiveRestingHR.rounded()))"
    }

    private var completedSleeps: [SleepSessionRecord] {
        sleepSessions.filter { $0.endDate != nil && $0.result != nil }
    }

    private var completedActivities: [ActivitySessionRecord] {
        activities.filter { $0.endDate != nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AppInlinePageHeader(title: "Trends")
                    Picker("Bereich", selection: $selectedSegment) {
                        ForEach(TrendsSegment.allCases) { seg in
                            Text(seg.rawValue).tag(seg)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch selectedSegment {
                    case .synergy:
                        synergyTabContent
                    case .training:
                        trainingTabContent
                    case .sleep:
                        sleepTabContent
                    }
                }
                .ipadReadableContainer()
                .padding(16)
            }
            .background(AppThemeManager.shared.screenBackground)
            .toolbar(.hidden, for: .navigationBar)
            .sensoryFeedback(.selection, trigger: selectedSegment)
            .task(id: analyticsCacheKey) {
                cachedLoadSummary = computeTrainingLoad()
                cachedThresholdVO2 = computeThresholdAndVO2()
                cachedSynergy = computeSynergy()
                cachedActivitySummaries = buildActivitySummaryInputs()
            }
        }
    }

    // MARK: - 1. SYNERGY TAB (Belastung -> Schlaf, LT1/VO2max, ACWR)

    private var synergyTabContent: some View {
        let loadSummary = cachedLoadSummary ?? computeTrainingLoad()
        let thresholdVO2 = cachedThresholdVO2 ?? computeThresholdAndVO2()
        let synergy = cachedSynergy ?? computeSynergy()

        return VStack(spacing: 16) {
            // Hero Synergy Overview Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    AppSectionHeader(
                        title: "Polar H10 Leistungs- & Erholungsstatus",
                        icon: "waveform.path.ecg.rectangle",
                        color: .teal,
                        subtitle: "Verknüpft Training, Schlaf & DFA-α1"
                    )
                    AppBadgePill(text: loadSummary.status.displayName, color: loadStatusColor(loadSummary.status))
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                    AppMetricTile(
                        title: "Aerobe Schwelle (LT1)",
                        value: thresholdVO2.lt1HeartRateBPM.map { "\($0) bpm" } ?? "–",
                        icon: "gauge.with.dots.needle.33percent",
                        color: .green,
                        subtitle: thresholdVO2.lt1SampleCount > 0 ? "aus \(thresholdVO2.lt1ActivityCount) Einheiten" : "DFA-α1 ≈ 0,75"
                    )
                    AppMetricTile(
                        title: "VO2max (Trend)",
                        value: thresholdVO2.latestVO2max.map { String(format: "%.1f", $0).replacingOccurrences(of: ".", with: ",") } ?? "–",
                        icon: "lungs.fill",
                        color: .teal,
                        subtitle: vo2DeltaText(thresholdVO2.vo2Delta30Days)
                    )
                    AppMetricTile(
                        title: "7 T TRIMP",
                        value: "\(Int(loadSummary.trimp7Days.rounded()))",
                        icon: "flame.fill",
                        color: .orange,
                        subtitle: "Wochen-Belastung"
                    )
                    AppMetricTile(
                        title: "Ruhepuls (14 T)",
                        value: "\(Int(engine.effectiveRestingHR.rounded())) bpm",
                        icon: "heart.fill",
                        color: .red,
                        subtitle: engine.measuredNocturnalRestingHR != nil ? "Nacht-Median" : "Manuell"
                    )
                }
            }
            .appHeroCard(gradient: AppTheme.trendsGradient, accent: .teal)

            // Prominent ACWR Traffic-Light Card (Acute vs. Chronic Load)
            acwrTrafficLightCard(loadSummary)

            // Personal Load Echo Card (Lag 1–3 nights after hard training)
            loadEchoCard

            // Training-to-Sleep Synergy Card
            trainingToSleepSynergyCard(synergy)

            // Automatic LT1 & VO2max Trend Card
            lt1AndVO2Card(thresholdVO2)
        }
    }

    private var loadEchoCard: some View {
        let actInputs = completedActivities.map {
            TrainingLoadAnalyzer.ActivityLoadInput(date: $0.startDate, trimp: $0.trimpScore ?? 0)
        }
        let nightInputs = completedSleeps.map {
            SleepDeepMetrics.EchoNightInput(
                date: $0.endDate ?? $0.startDate,
                sleepScore: $0.score,
                rmssd: $0.result?.avgRMSSD,
                restingHR: $0.result?.restingHR
            )
        }
        let echo = SleepDeepMetrics.computeLoadEcho(activities: actInputs, nights: nightInputs)

        return VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(
                title: "Belastungs-Echo (Lag 1–3 Nächte)",
                icon: "waveform.badge.magnifyingglass",
                color: .purple,
                subtitle: String(format: "Reaktion nach harten Tagen (TRIMP ≥ %.0f)", echo.hardDayThresholdTRIMP)
            )

            Text(echo.headline)
                .font(.caption)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(echo.lags) { lag in
                    let isPeak = (echo.peakImpactLag == lag.lagNights && lag.sampleCount > 0)
                    let rmssdText = lag.avgDeltaRMSSD.map { String(format: "%+.1f ms", $0).replacingOccurrences(of: ".", with: ",") } ?? "–"
                    let rhrText = lag.avgDeltaRestingHR.map { String(format: "%+.1f bpm", $0).replacingOccurrences(of: ".", with: ",") } ?? "–"
                    AppMetricTile(
                        title: "Nacht +\(lag.lagNights)",
                        value: rmssdText,
                        icon: isPeak ? "exclamationmark.triangle.fill" : "moon.fill",
                        color: isPeak ? .orange : .purple,
                        subtitle: lag.sampleCount > 0 ? "RHR \(rhrText) (n=\(lag.sampleCount))" : "noch keine Daten"
                    )
                }
            }
        }
        .appCard(accent: .purple)
    }

    private func acwrTrafficLightCard(_ load: TrainingLoadSummary) -> some View {
        let hasRecovery = load.recentRecoveryScore != nil
        let acwr = max(0.0, hasRecovery ? load.currentRecoveryAdjustedACWR : load.currentACWR)
        let upper = load.dynamicUpperSweetSpot
        let upperStr = String(format: "%.2f", upper).replacingOccurrences(of: ".", with: ",")

        let (zoneTitle, zoneColor, advice): (String, Color, String) = {
            if load.currentCTL < 5.0 && load.currentATL < 5.0 {
                return ("Noch wenig Daten", .secondary, "Zeichne einige Aktivitäten auf, damit deine akute (7 T) vs. chronische (42 T) Belastungsampel kalibriert ist.")
            }
            if load.isCalibrating {
                return (
                    "Kalibrierung läuft (Tag \(load.trackedDays) / 28)",
                    .blue,
                    "Noch unter 28 Tage Trainingshistorie in der App – der Vorlauf-Durchschnitt verhindert künstliche Kaltstart-Spitzen über 2,0."
                )
            }
            switch load.recoveryLoadStatus {
            case .calibrating:
                return ("Kalibrierung läuft", .blue, "Noch wenige Datenpunkte für eine stabile Baseline.")
            case .ready:
                return ("Voll erholt / Einsatzbereit", .blue, "Akute Last liegt unter deiner 42-Tage-Basis – ideal für Tapering, Regeneration oder den nächsten Qualitätsreiz.")
            case .optimal:
                return ("Optimaler Sweet Spot", .green, "Belastung und nächtliche Erholung passen perfekt zusammen (obere Grenze aktuell \(upperStr)).")
            case .productiveBuild:
                return ("Produktiver Aufbau", .teal, "Leicht erhöhte Last bei starker Schlaf- & HRV-Erholung – du verkraftest den Trainingsreiz aktuell gut.")
            case .hiddenFatigue:
                return ("Versteckte Ermüdung – Fokus Schlaf", .orange, "Die Trainingslast wirkt normal, aber Schlaf/HRV sind deutlich gedrückt. Etwas kürzer treten und früh schlafen.")
            case .overloadRisk:
                return ("Überlastungs-Risiko", .red, "Erhöhte schlaf-gewichtete Last bei begrenzter Regeneration. Plane 1–2 ruhige Tage ein.")
            }
        }()

        // Gauge position mapped across 0.0 ... 2.0
        let gaugeFrac = min(1.0, max(0.0, acwr / 2.0))
        let badgeValueText = String(format: "ACWR %.2f", acwr).replacingOccurrences(of: ".", with: ",")

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "Trainingsbelastung (ACWR-Ampel)",
                    icon: "trafficlight.fill",
                    color: zoneColor,
                    subtitle: hasRecovery ? "Akut (7 T) vs. Chronisch (42 T) · Schlaf-gewichtet" : "Akut (7 T) vs. Chronisch (42 T)"
                )
                AppBadgePill(text: badgeValueText, color: zoneColor)
            }

            // 4-zone traffic light bar (0.0...0.80 blue, 0.80...dynamicUpper green, dynamicUpper...1.50 orange, 1.50...2.0 red)
            VStack(spacing: 5) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let xPos = min(max(8, CGFloat(gaugeFrac) * w), max(8, w - 8))
                    let greenFrac = max(0.10, (upper - 0.80) / 2.0)
                    let orangeFrac = max(0.04, (1.50 - upper) / 2.0)
                    ZStack(alignment: .leading) {
                        HStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 4).fill(Color.blue.opacity(0.35)).frame(width: w * 0.40)
                            RoundedRectangle(cornerRadius: 4).fill(Color.green.opacity(0.45)).frame(width: w * CGFloat(greenFrac))
                            RoundedRectangle(cornerRadius: 4).fill(Color.orange.opacity(0.45)).frame(width: w * CGFloat(orangeFrac))
                            RoundedRectangle(cornerRadius: 4).fill(Color.red.opacity(0.45))
                        }
                        .frame(height: 12)

                        Circle()
                            .fill(zoneColor)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().stroke(AppTheme.cardBackground, lineWidth: 2))
                            .offset(x: xPos - 9)
                    }
                }
                .frame(height: 20)

                HStack {
                    Text("< 0,80")
                    Spacer()
                    Text("0,80–\(upperStr) Optimal")
                        .foregroundStyle(.green)
                    Spacer()
                    Text("\(upperStr)–1,50")
                        .foregroundStyle(.orange)
                    Spacer()
                    Text("> 1,50")
                        .foregroundStyle(.red)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                AppMetricTile(
                    title: hasRecovery ? "ATL (gew.)" : "Akut (7 T ATL)",
                    value: String(format: "%.0f", hasRecovery ? load.currentRecoveryAdjustedATL : load.currentATL),
                    icon: "flame.fill",
                    color: .orange,
                    subtitle: hasRecovery ? String(format: "klassisch %.0f", load.currentATL) : nil
                )
                AppMetricTile(
                    title: "Chronisch (42 T)",
                    value: String(format: "%.0f", load.currentCTL),
                    icon: "chart.line.uptrend.xyaxis",
                    color: .teal
                )
                AppMetricTile(
                    title: hasRecovery ? "Erholung (7 N)" : "Form (TSB)",
                    value: load.recentRecoveryScore.map { String(format: "%.0f/100", $0) } ?? String(format: "%+.0f", load.currentTSB),
                    icon: hasRecovery ? "moon.stars.fill" : "bolt.heart.fill",
                    color: hasRecovery
                        ? ((load.recentRecoveryScore ?? 0) >= 70 ? .green : ((load.recentRecoveryScore ?? 0) >= 55 ? .orange : .red))
                        : (load.currentTSB >= -10 ? .green : .orange),
                    subtitle: hasRecovery ? String(format: "Form %+.0f", load.currentTSB) : nil
                )
            }

            if hasRecovery {
                Text(String(format: "Klassischer ACWR: %.2f · Schlaf-gewichteter ACWR: %.2f (aus %d Nächten)", load.currentACWR, load.currentRecoveryAdjustedACWR, load.recentRecoveryNights).replacingOccurrences(of: ".", with: ","))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(zoneColor)
                    .frame(width: 10, height: 10)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(zoneTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(zoneColor)
                    Text(advice)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .appCard(accent: zoneColor)
    }

    private func trainingToSleepSynergyCard(_ synergy: TrainingSleepSynergySummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AppSectionHeader(
                title: "Was macht mein Training mit meinem Schlaf?",
                icon: "arrow.triangle.merge",
                color: .indigo,
                subtitle: "Korrelation der letzten \(synergy.pairedNightCount) Nächte mit vorherigem Training"
            )

            if synergy.buckets.isEmpty {
                Text("Sobald du abgeschlossene Nächte und Aktivitäten aufgezeichnet hast, vergleicht die App automatisch Ruhetage, Tag-Training und Abend-Training.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 10) {
                    ForEach(synergy.buckets) { bucket in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(bucket.title)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                AppBadgePill(text: "\(bucket.nightCount) Nächte", color: .indigo)
                            }
                            HStack(spacing: 12) {
                                miniKV("Score", bucket.avgScore.map { "\(Int($0.rounded()))" } ?? "–")
                                miniKV("RHR", bucket.avgRestingHR.map { "\(Int($0.rounded())) bpm" } ?? "–")
                                miniKV("RMSSD", bucket.avgRMSSD.map { "\(Int($0.rounded())) ms" } ?? "–")
                                miniKV("Tief", bucket.avgDeepPercent.map { "\(Int($0.rounded()))%" } ?? "–")
                                miniKV("Hängem.", bucket.avgHammockHours.map { String(format: "%.1fh", $0).replacingOccurrences(of: ".", with: ",") } ?? "–")
                            }
                        }
                        .padding(12)
                        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                    }
                }

                if !synergy.insights.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(synergy.insights, id: \.self) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "lightbulb.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                                    .padding(.top, 2)
                                Text(line)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
        .appCard(accent: .indigo)
    }

    private func lt1AndVO2Card(_ data: ThresholdAndVO2Summary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AppSectionHeader(
                title: "Aerobe Schwelle (LT1) & VO2max-Trend",
                icon: "chart.line.uptrend.xyaxis",
                color: .teal,
                subtitle: "Automatisch aus DFA-α1 & GPS-Läufen berechnet"
            )

            HStack(spacing: 12) {
                AppMetricTile(
                    title: "LT1 (DFA ≈ 0,75)",
                    value: data.lt1HeartRateBPM.map { "\($0) bpm" } ?? "–",
                    icon: "heart.circle",
                    color: .green,
                    subtitle: data.lt1SampleCount >= 5 ? "\(data.lt1SampleCount) Messpunkte" : "Mind. 5 DFA-Punkte nötig"
                )
                AppMetricTile(
                    title: "LT2 (DFA ≈ 0,50)",
                    value: data.lt2HeartRateBPM.map { "\($0) bpm" } ?? "–",
                    icon: "bolt.heart",
                    color: .orange,
                    subtitle: data.lt2HeartRateBPM != nil ? "Anaerobe Schwelle" : "Bei harten Einheiten"
                )
                AppMetricTile(
                    title: "Laufökonomie",
                    value: data.latestEfficiencyMetersPerBeat.map { String(format: "%.2f m/S", $0).replacingOccurrences(of: ".", with: ",") } ?? "–",
                    icon: "figure.run",
                    color: .blue,
                    subtitle: "Meter pro Herzschlag"
                )
            }

            if data.vo2Trend.count >= 2 {
                let minV = max(20.0, ((data.vo2Trend.map(\.estimatedVO2max).min() ?? 35) - 3.0).rounded(.down))
                let maxV = min(90.0, ((data.vo2Trend.map(\.estimatedVO2max).max() ?? 55) + 3.0).rounded(.up))
                VStack(alignment: .leading, spacing: 6) {
                    Text("VO2max-Entwicklung (mL/kg/min)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Chart(data.vo2Trend) { pt in
                        AreaMark(
                            x: .value("Datum", pt.date),
                            yStart: .value("Min", minV),
                            yEnd: .value("VO2max", pt.estimatedVO2max)
                        )
                        .foregroundStyle(Color.teal.opacity(0.18))
                        LineMark(x: .value("Datum", pt.date), y: .value("VO2max", pt.estimatedVO2max))
                            .foregroundStyle(.teal)
                            .lineStyle(StrokeStyle(lineWidth: 2.2))
                        PointMark(x: .value("Datum", pt.date), y: .value("VO2max", pt.estimatedVO2max))
                            .foregroundStyle(.teal)
                    }
                    .chartYScale(domain: minV...max(maxV, minV + 5.0))
                    .frame(height: 150)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "figure.run")
                        .font(.caption)
                        .foregroundStyle(.teal)
                    Text("\(data.vo2Trend.count)/2 GPS-Läufe (≥ 1,2 km) mit Polar H10 für deine VO2max- und Laufökonomie-Kurve.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            }
        }
        .appCard(accent: .teal)
    }

    // MARK: - 2. TRAINING TAB (CTL/ATL/TSB, Weekly/Monthly Bars, Personal Bests)

    private var trainingTabContent: some View {
        let load = cachedLoadSummary ?? computeTrainingLoad()
        let summaryInputs = cachedActivitySummaries
        let buckets = barPeriod == .weeks
            ? ActivitySummaryAnalyzer.weeklyBuckets(workouts: summaryInputs, weeks: 8)
            : ActivitySummaryAnalyzer.monthlyBuckets(workouts: summaryInputs, months: 6)
        let pbs = ActivitySummaryAnalyzer.personalBests(workouts: summaryInputs)

        return VStack(spacing: 16) {
            // Fitness / Fatigue / Form (CTL / ATL / TSB) Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    AppSectionHeader(
                        title: "Fitness, Ermüdung & Form",
                        icon: "flame.fill",
                        color: .orange,
                        subtitle: "TRIMP-Belastungsbilanz (42 T / 7 T)"
                    )
                    AppBadgePill(text: load.status.displayName, color: loadStatusColor(load.status))
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                    AppMetricTile(title: "Fitness (CTL)", value: "\(Int(load.currentCTL.rounded()))", icon: "chart.line.uptrend.xyaxis", color: .blue)
                    AppMetricTile(title: "Ermüdung (ATL)", value: "\(Int(load.currentATL.rounded()))", icon: "bolt.fill", color: .orange)
                    AppMetricTile(title: "Form (TSB)", value: String(format: "%+.0f", load.currentTSB), icon: "sparkles", color: load.currentTSB >= 0 ? .green : .purple)
                    AppMetricTile(title: "7 T TRIMP", value: "\(Int(load.trimp7Days.rounded()))", icon: "calendar", color: .red)
                }

                if load.timeline.contains(where: { $0.dailyTRIMP > 0 }) {
                    Chart {
                        ForEach(load.timeline) { pt in
                            LineMark(
                                x: .value("Tag", pt.date),
                                y: .value("Wert", pt.ctl),
                                series: .value("Metrik", "Fitness (CTL)")
                            )
                            .foregroundStyle(.blue)
                            .lineStyle(StrokeStyle(lineWidth: 2.2))

                            LineMark(
                                x: .value("Tag", pt.date),
                                y: .value("Wert", pt.atl),
                                series: .value("Metrik", "Ermüdung (ATL)")
                            )
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                        }
                    }
                    .chartLegend(position: .bottom)
                    .frame(height: 170)

                    HStack(spacing: 14) {
                        Label("Fitness (42 T)", systemImage: "line.diagonal")
                            .foregroundStyle(.blue)
                        Label("Ermüdung (7 T)", systemImage: "line.diagonal")
                            .foregroundStyle(.orange)
                        Spacer()
                        Text(String(format: "ACWR: %.2f", load.currentACWR).replacingOccurrences(of: ".", with: ","))
                            .foregroundStyle(loadStatusColor(load.status))
                    }
                    .font(.caption2.weight(.semibold).monospacedDigit())
                } else {
                    Text("Noch keine Trainingsbelastung (TRIMP) in den letzten 42 Tagen vorhanden.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .appCard(accent: .orange)

            // Weekly / Monthly Bar Chart Card
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    AppSectionHeader(title: "Wochen- & Monatsstatistik", icon: "chart.bar.fill", color: .indigo)
                    Picker("Zeitraum", selection: $barPeriod) {
                        ForEach(ActivityBarPeriod.allCases) { p in
                            Text(p.rawValue).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                }

                Picker("Kennzahl", selection: $barMetric) {
                    ForEach(ActivityBarMetric.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                Chart(buckets) { b in
                    let val: Double = {
                        switch barMetric {
                        case .km: return b.distanceKm
                        case .trimp: return b.trimp
                        case .minutes: return b.durationMinutes
                        }
                    }()
                    BarMark(
                        x: .value("Zeitraum", b.label),
                        y: .value(barMetric.rawValue, val)
                    )
                    .foregroundStyle(barMetric == .km ? Color.orange.gradient : (barMetric == .trimp ? Color.red.gradient : Color.indigo.gradient))
                    .cornerRadius(6)
                }
                .frame(height: 170)
            }
            .appCard()

            // Personal Bests Card
            VStack(alignment: .leading, spacing: 14) {
                AppSectionHeader(
                    title: "Bestleistungen (PBs)",
                    icon: "trophy.fill",
                    color: .orange,
                    subtitle: "Automatisch aus allen gespeicherten Aktivitäten"
                )

                if pbs.isEmpty {
                    Text("Zeichne Aktivitäten mit GPS oder HRR auf, um deine persönlichen Rekorde zu sammeln.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 12)], spacing: 12) {
                        ForEach(pbs) { pb in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(pb.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.orange)
                                Text(pb.valueText)
                                    .font(.title3.weight(.bold).monospacedDigit())
                                    .fontDesign(.rounded)
                                Text("\(pb.detailText) · \(AppFormatters.nightRowDate(pb.date))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(13)
                            .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                        }
                    }
                }
            }
            .appCard()
        }
    }

    // MARK: - 3. SLEEP TAB (7/14/30d Trend Dashboard, Hammock Trend & Regularity)

    private var sleepTabContent: some View {
        let cutoff = Date().addingTimeInterval(-Double(sleepWindowDays) * 86_400.0)
        let filtered = completedSleeps
            .filter { $0.startDate >= cutoff }
            .sorted { $0.startDate < $1.startDate }

        let regularity = computeSleepRegularity(from: filtered)

        return VStack(spacing: 16) {
            HStack {
                Text("Zeitraum")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Zeitraum", selection: $sleepWindowDays) {
                    Text("7 Tage").tag(7)
                    Text("14 Tage").tag(14)
                    Text("30 Tage").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 250)
            }

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "moon.zzz")
                        .font(.largeTitle)
                        .foregroundStyle(.indigo)
                    Text("Noch 0/2 abgeschlossene Nächte in diesem Zeitraum.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("Zeichne eine Nacht mit Polar H10 auf, um Schlaf-Durchschnitt und Trends zu sehen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .padding(.horizontal, 16)
                .appCard()
            } else {
                sleepKPIOverviewCard(filtered)
                sleepTrendChartsCard(filtered)
                if let reg = regularity {
                    sleepRegularityCard(reg)
                }
            }
        }
    }

    private func sleepKPIOverviewCard(_ nights: [SleepSessionRecord]) -> some View {
        let scores = nights.compactMap(\.score)
        let rhrs = nights.compactMap { $0.result?.restingHR }
        let rmssds = nights.compactMap { $0.result?.avgRMSSD }
        let durs = nights.map(\.totalSleepMinutes)
        let hammocks = nights.compactMap { rec -> Double? in
            guard let res = rec.result else { return nil }
            return SleepHammockAnalyzer.analyze(result: res, epochs: rec.epochs)?.hoursAfterOnset
        }

        let avgScore = scores.isEmpty ? "–" : "\(Int((Double(scores.reduce(0, +)) / Double(scores.count)).rounded()))"
        let avgRHR = rhrs.isEmpty ? "–" : "\(Int((rhrs.reduce(0, +) / Double(rhrs.count)).rounded())) bpm"
        let avgRMSSD = rmssds.isEmpty ? "–" : "\(Int((rmssds.reduce(0, +) / Double(rmssds.count)).rounded())) ms"
        let avgDur = durs.isEmpty ? "–" : AppFormatters.duration(minutes: durs.reduce(0, +) / Double(durs.count))
        let avgHam = hammocks.isEmpty ? "–" : String(format: "%.1f Std.", hammocks.reduce(0, +) / Double(hammocks.count)).replacingOccurrences(of: ".", with: ",")

        return VStack(alignment: .leading, spacing: 12) {
            AppSectionHeader(
                title: "Schlaf-Durchschnitt (\(nights.count) Nächte)",
                icon: "moon.stars.fill",
                color: .indigo
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                AppMetricTile(title: "Ø Schlaf-Score", value: avgScore, icon: "star.fill", color: .indigo)
                AppMetricTile(title: "Ø Schlafdauer", value: avgDur, icon: "clock.fill", color: .cyan)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                AppMetricTile(title: "Ø Ruhepuls", value: avgRHR, icon: "heart.fill", color: .red)
                AppMetricTile(title: "Ø RMSSD", value: avgRMSSD, icon: "waveform.path.ecg", color: .green)
                AppMetricTile(title: "Ø Hängematte", value: avgHam, icon: "bed.double.fill", color: .purple, subtitle: "Puls-Min.")
            }
        }
        .appHeroCard(gradient: AppTheme.sleepGradient, accent: .indigo)
    }

    private func sleepTrendChartsCard(_ nights: [SleepSessionRecord]) -> some View {
        let scorePts = nights.compactMap { n -> (Date, Int)? in
            guard let s = n.score else { return nil }
            return (n.startDate, s)
        }
        let rhrPts = nights.compactMap { n -> (Date, Double)? in
            guard let r = n.result?.restingHR else { return nil }
            return (n.startDate, r)
        }
        let rmssdPts = nights.compactMap { n -> (Date, Double)? in
            guard let r = n.result?.avgRMSSD else { return nil }
            return (n.startDate, r)
        }

        let hasScore = scorePts.count >= 2
        let hasRHR = rhrPts.count >= 2
        let hasRMSSD = rmssdPts.count >= 2

        return VStack(alignment: .leading, spacing: 18) {
            AppSectionHeader(title: "Langzeit-Verläufe", icon: "chart.xyaxis.line", color: .indigo)

            if !hasScore && !hasRHR && !hasRMSSD {
                Text("\(nights.count)/2 ausgewertete Nächte im gewählten Zeitraum für deine Verläufe (Score, Ruhepuls & RMSSD).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if hasScore {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Schlaf-Score")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.indigo)
                    Chart(Array(scorePts.enumerated()), id: \.offset) { _, pt in
                        AreaMark(x: .value("Nacht", pt.0), y: .value("Score", pt.1))
                            .foregroundStyle(Color.indigo.opacity(0.18))
                        LineMark(x: .value("Nacht", pt.0), y: .value("Score", pt.1))
                            .foregroundStyle(.indigo)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(x: .value("Nacht", pt.0), y: .value("Score", pt.1))
                            .foregroundStyle(.indigo)
                    }
                    .chartYScale(domain: 0...100)
                    .frame(height: 130)
                }
            }

            if hasRHR {
                let minRHR = max(30.0, ((rhrPts.map(\.1).min() ?? 50) - 4.0).rounded(.down))
                let maxRHR = min(120.0, ((rhrPts.map(\.1).max() ?? 70) + 4.0).rounded(.up))
                if hasScore { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nächtlicher Ruhepuls (bpm)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                    Chart(Array(rhrPts.enumerated()), id: \.offset) { _, pt in
                        LineMark(x: .value("Nacht", pt.0), y: .value("RHR", pt.1))
                            .foregroundStyle(.red)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(x: .value("Nacht", pt.0), y: .value("RHR", pt.1))
                            .foregroundStyle(.red)
                    }
                    .chartYScale(domain: minRHR...max(maxRHR, minRHR + 6.0))
                    .frame(height: 120)
                }
            }

            if hasRMSSD {
                if hasScore || hasRHR { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nächtliche HRV / RMSSD (ms)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                    Chart(Array(rmssdPts.enumerated()), id: \.offset) { _, pt in
                        AreaMark(x: .value("Nacht", pt.0), y: .value("RMSSD", pt.1))
                            .foregroundStyle(Color.green.opacity(0.16))
                        LineMark(x: .value("Nacht", pt.0), y: .value("RMSSD", pt.1))
                            .foregroundStyle(.green)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(x: .value("Nacht", pt.0), y: .value("RMSSD", pt.1))
                            .foregroundStyle(.green)
                    }
                    .frame(height: 120)
                }
            }
        }
        .appCard()
    }

    private func sleepRegularityCard(_ reg: SleepRegularitySummary) -> some View {
        let color = UIStyle.scoreColor(for: reg.regularityScore)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(color.opacity(0.2), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: CGFloat(reg.regularityScore) / 100.0)
                        .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(reg.regularityScore)%")
                        .font(.subheadline.bold().monospacedDigit())
                        .fontDesign(.rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .frame(width: 58, height: 58)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Schlaf-Regelmäßigkeit")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("Ø Einschlafen \(formatClock(minutes: reg.avgOnsetMinutesOfDay)) (±\(Int(reg.onsetStdMinutes.rounded())) min) · Ø Aufwachen \(formatClock(minutes: reg.avgWakeMinutesOfDay)) (±\(Int(reg.wakeStdMinutes.rounded())) min)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            if reg.points.isEmpty {
                Text("Noch keine vollständigen Einschlaf-/Aufwachzeiten im gewählten Zeitraum.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            } else {
                // Dynamic even-hour Y-axis domain so bars aren't compressed by empty 18:00-22:00 space
                // and late wake-ups (>10:00) or early bedtimes (<22:00) still have proper ticks & gridlines.
                let minOnset = reg.points.map(\.onsetHoursFrom18).filter(\.isFinite).min() ?? 4.0
                let maxWake = reg.points.map(\.wakeHoursFrom18).filter(\.isFinite).max() ?? 14.0
                let minY = min(20.0, max(0.0, floor((minOnset - 0.5) / 2.0) * 2.0))
                let maxY = min(24.0, max(minY + 4.0, ceil((maxWake + 0.5) / 2.0) * 2.0))
                let yTicks = Array(stride(from: minY, through: maxY, by: 2.0))
                let isLongWindow = sleepWindowDays >= 30

                // Shift sleep-night anchor by -6 h so a 00:30 bedtime and a 23:30 bedtime on the same
                // calendar day map to distinct night buckets instead of colliding on one bar.
                let chart = Chart(reg.points) { pt in
                    let nightAnchor = pt.date.addingTimeInterval(-6.0 * 3600.0)
                    BarMark(
                        x: .value("Nacht", nightAnchor, unit: .day),
                        yStart: .value("Einschlafen", pt.onsetHoursFrom18),
                        yEnd: .value("Aufwachen", pt.wakeHoursFrom18)
                    )
                    .foregroundStyle(Color.indigo.gradient)
                    .cornerRadius(5)
                }
                .chartYScale(domain: minY...maxY)
                .chartYAxis {
                    AxisMarks(values: yTicks) { value in
                        AxisGridLine()
                        if let h = value.as(Double.self) {
                            let clockH = (Int(h) + 18) % 24
                            AxisValueLabel(String(format: "%02d:00", clockH))
                        }
                    }
                }
                .chartXAxis {
                    if isLongWindow {
                        AxisMarks(values: .stride(by: .day, count: 5)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    } else {
                        AxisMarks(values: .automatic) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                }
                .frame(height: 165)

                if isLongWindow && reg.points.count > 14 {
                    chart
                        .chartScrollableAxes(.horizontal)
                        .chartXVisibleDomain(length: 14.0 * 86_400.0)
                } else {
                    chart
                }
            }
        }
        .appCard(accent: .purple)
    }

    // MARK: - Analytics Builders

    private func computeTrainingLoad() -> TrainingLoadSummary {
        let inputs = completedActivities.map {
            TrainingLoadAnalyzer.ActivityLoadInput(date: $0.startDate, trimp: $0.trimpScore ?? 0)
        }
        let nightInputs = completedSleeps.map {
            TrainingLoadAnalyzer.NightRecoveryInput(
                date: $0.endDate ?? $0.startDate,
                sleepScore: $0.score,
                totalSleepMinutes: $0.totalSleepMinutes,
                rmssd: $0.result?.avgRMSSD,
                restingHR: $0.result?.restingHR
            )
        }
        return TrainingLoadAnalyzer.analyze(activities: inputs, nights: nightInputs, days: 42)
    }

    private func computeThresholdAndVO2() -> ThresholdAndVO2Summary {
        let inputs = completedActivities.map { act in
            ThresholdAndVO2Analyzer.WorkoutInput(
                id: act.id,
                date: act.startDate,
                activityType: act.activityType,
                distanceMeters: act.distanceMeters,
                movingSeconds: act.movingSeconds > 0 ? act.movingSeconds : act.durationSeconds,
                avgHR: act.avgHR,
                samples: act.hrSamples
            )
        }
        return ThresholdAndVO2Analyzer.analyze(
            workouts: inputs,
            maxHR: engine.estimatedMaxHR,
            restingHR: engine.effectiveRestingHR
        )
    }

    private func computeSynergy() -> TrainingSleepSynergySummary {
        let nightInputs: [TrainingSleepSynergyAnalyzer.NightInput] = completedSleeps.prefix(60).compactMap { rec in
            guard let res = rec.result else { return nil }
            let deepPct = res.totalSleepMinutes > 0 ? (res.deepMinutes / res.totalSleepMinutes) * 100.0 : nil
            let ham = SleepHammockAnalyzer.analyze(result: res, epochs: rec.epochs)?.hoursAfterOnset
            return TrainingSleepSynergyAnalyzer.NightInput(
                startDate: rec.startDate,
                score: rec.score,
                restingHR: res.restingHR,
                avgRMSSD: res.avgRMSSD,
                deepPercent: deepPct,
                hammockHoursAfterOnset: ham
            )
        }
        let actInputs: [TrainingSleepSynergyAnalyzer.WorkoutInput] = completedActivities.map { act in
            TrainingSleepSynergyAnalyzer.WorkoutInput(
                startDate: act.startDate,
                endDate: act.endDate ?? act.startDate.addingTimeInterval(act.durationSeconds),
                trimp: act.trimpScore ?? 0,
                highZoneMinutes: (act.zone4Seconds + act.zone5Seconds) / 60.0
            )
        }
        return TrainingSleepSynergyAnalyzer.analyze(nights: nightInputs, workouts: actInputs)
    }

    private func computeSleepRegularity(from nights: [SleepSessionRecord]) -> SleepRegularitySummary? {
        let inputs: [SleepRegularityAnalyzer.NightScheduleInput] = nights.compactMap { n in
            guard let res = n.result, let onset = res.sleepOnset, let wake = res.wakeTime else { return nil }
            return SleepRegularityAnalyzer.NightScheduleInput(
                id: n.id,
                date: n.startDate,
                onset: Date(timeIntervalSince1970: onset),
                wake: Date(timeIntervalSince1970: wake)
            )
        }
        return SleepRegularityAnalyzer.analyze(nights: inputs)
    }

    private func buildActivitySummaryInputs() -> [ActivitySummaryAnalyzer.WorkoutSummaryInput] {
        completedActivities.map { act in
            let efforts = WorkoutAnalytics.computeBestEfforts(points: act.routePoints)
            return ActivitySummaryAnalyzer.WorkoutSummaryInput(
                date: act.startDate,
                activityType: act.activityType,
                distanceMeters: act.distanceMeters,
                durationSeconds: act.durationSeconds,
                trimp: act.trimpScore ?? 0,
                hrr1MinDrop: act.hrr1MinDrop,
                bestEfforts: efforts
            )
        }
    }

    // MARK: - Helpers

    private func miniKV(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(v)
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadStatusColor(_ status: TrainingLoadStatus) -> Color {
        switch status {
        case .calibrating: return .blue
        case .recovery: return .blue
        case .optimal: return .green
        case .highLoad: return .orange
        case .overloadRisk: return .red
        }
    }

    private func vo2DeltaText(_ delta: Double?) -> String {
        guard let d = delta, d.isFinite else { return "aus GPS-Läufen" }
        let formatted = String(format: "%+.1f (30 T)", d).replacingOccurrences(of: ".", with: ",")
        return formatted
    }

    private func formatClock(minutes: Int) -> String {
        let clamped = ((minutes % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}
