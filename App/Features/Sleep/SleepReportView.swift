import SwiftUI
import SwiftData
import Charts
import H10Analysis

struct SleepReportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var allSessions: [SleepSessionRecord]

    let record: SleepSessionRecord

    @State private var decodedResult: SleepAnalysisResult?
    @State private var decodedEpochs: [EpochSummary] = []
    @State private var subjectiveRecovery: Int?
    @State private var selectedTags: Set<SleepContextTag> = []
    @State private var didLoad = false
    @State private var showDeleteConfirmation = false
    @State private var saveErrorMessage: String?
    @State private var isDeleting = false
    @State private var cachedTitle: String = "Schlafbericht"
    @State private var cachedInsights: SleepNightInsights?
    @State private var cachedHammock: SleepHammockAnalysis?
    @State private var selectedSleepDate: Date?
    @State private var selectedCurveMetric: OvernightCurveMetric = .heartRate
    @State private var animatedScore: Int = 0
    @State private var checkInHapticTrigger: Int = 0
    @State private var tagHapticTrigger: Int = 0
    @State private var isReanalyzing = false

    private static let svesAmber = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.78, blue: 0.20, alpha: 1.0)
            : UIColor(red: 0.72, green: 0.45, blue: 0.0, alpha: 1.0)
    })

    private enum OvernightCurveMetric: String, CaseIterable, Identifiable {
        case heartRate = "HF"
        case hrv = "HRV"
        case respiration = "Atmung"
        case movement = "Bewegung"
        var id: String { rawValue }
    }

    private struct HypnoPoint: Identifiable {
        let id: Int
        let date: Date
        let level: Int
        let stage: SleepStage
    }

    private struct HypnoSegment: Identifiable {
        let id: Int
        let startDate: Date
        let endDate: Date
        let level: Int
        let stage: SleepStage
    }

    private struct EpochMetricPoint: Identifiable {
        let id: Int
        let date: Date
        let value: Double
    }

    private struct StageRow: Identifiable {
        var id: SleepStage { stage }
        let stage: SleepStage
        let minutes: Double
    }

    var body: some View {
        Group {
            if isDeleting || record.isDeleted || record.modelContext == nil {
                AppTheme.screenBackground
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let result = decodedResult {
                            let insights = cachedInsights ?? buildInsights(for: result)
                            let hammock = cachedHammock

                            // Schicht 1: Überblick (Score & Kernkennzahlen)
                            scoreCard(result: result, insights: insights)
                            overviewStatsCard(result: result, insights: insights)

                            // Schicht 2: Struktur & Verlauf (Phasen, Hypnogramm, Kurven)
                            stagesCard(result: result, insights: insights)
                            hypnogramCard(result: result)
                            overnightCurvesCard

                            // Schicht 3: Bewertung & Details
                            nightInsightsCard(insights: insights)
                            if let hammock {
                                hammockRecoveryCard(hammock)
                            }
                            sleepPositionsCard
                            rhythmSummaryCard(result: result)
                            morningCheckInCard
                        } else if didLoad {
                            ContentUnavailableView(
                                "Keine Auswertung",
                                systemImage: "moon.zzz",
                                description: Text("Für diese Nacht liegen keine ausreichenden Schlafdaten vor.")
                            )
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity, minHeight: 120)
                        }

                        NightEventsSection(sessionID: record.id)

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
                Button {
                    guard !isReanalyzing, !isDeleting else { return }
                    isReanalyzing = true
                    Task {
                        await AppEngine.shared.reanalyzeSessionAsync(record)
                        guard !isDeleting, !record.isDeleted, record.modelContext != nil else {
                            isReanalyzing = false
                            return
                        }
                        decodedResult = record.result
                        decodedEpochs = record.epochs
                        if let res = decodedResult {
                            cachedInsights = buildInsights(for: res)
                            cachedHammock = SleepHammockAnalyzer.analyze(result: res, epochs: decodedEpochs)
                        }
                        isReanalyzing = false
                    }
                } label: {
                    if isReanalyzing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Neu analysieren", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(decodedEpochs.isEmpty || isDeleting || isReanalyzing)
            }
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Löschen", systemImage: "trash")
                }
                .disabled(isDeleting || isReanalyzing)
            }
        }
        .alert("Nacht löschen?", isPresented: $showDeleteConfirmation) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                let sid: UUID? = record.id
                let deletedSleepID = record.id
                var linkedIDs: [UUID] = []
                let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == sid })
                if let linked = try? modelContext.fetch(evDesc) {
                    linkedIDs = linked.map(\.id)
                    for ev in linked { modelContext.delete(ev) }
                }
                modelContext.delete(record)
                do {
                    try modelContext.save()
                    isDeleting = true
                    AppEngine.shared.refreshMeasuredRestingHR()
                    AppSyncManager.shared.recordDeletedSleep(deletedSleepID, linkedEventIDs: linkedIDs, context: modelContext)
                    dismiss()
                } catch {
                    modelContext.rollback()
                    saveErrorMessage = "Die Nacht konnte nicht gelöscht werden: \(error.localizedDescription)"
                }
            }
        } message: {
            Text("Dieser Schlafbericht wird dauerhaft gelöscht.")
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
            guard !isDeleting, !record.isDeleted, record.modelContext != nil else { return }
            cachedTitle = AppFormatters.nightRowDate(record.startDate)
            if !didLoad {
                decodedResult = record.result
                decodedEpochs = record.epochs
                subjectiveRecovery = record.subjectiveRecovery
                selectedTags = record.contextTags
                if let res = decodedResult {
                    cachedInsights = buildInsights(for: res)
                    cachedHammock = SleepHammockAnalyzer.analyze(result: res, epochs: decodedEpochs)
                }
                didLoad = true
            }
            if let score = decodedResult?.score {
                let clamped = max(0, min(100, score))
                animatedScore = 0
                withAnimation(.spring(duration: 0.8, bounce: 0.15)) {
                    animatedScore = clamped
                }
            }
        }
    }

    private func buildInsights(for result: SleepAnalysisResult) -> SleepNightInsights {
        let priorHistory: [HistoricalNightMetrics] = allSessions
            .filter { $0.id != record.id && $0.startDate < record.startDate && $0.endDate != nil && $0.totalSleepMinutes >= 240.0 }
            .prefix(30)
            .compactMap { rec in
                let res = rec.result
                return HistoricalNightMetrics(
                    date: rec.startDate.timeIntervalSince1970,
                    totalSleepMinutes: rec.totalSleepMinutes,
                    restingHR: res?.restingHR,
                    avgRMSSD: res?.avgRMSSD
                )
            }
        return SleepInsightsGenerator.generate(
            recordingStart: record.startDate.timeIntervalSince1970,
            result: result,
            epochs: decodedEpochs,
            history: priorHistory,
            subjectiveRecovery: subjectiveRecovery,
            contextTags: selectedTags
        )
    }

    // MARK: - Score Ring & Components

    private func scoreCard(result: SleepAnalysisResult, insights: SleepNightInsights) -> some View {
        let score = max(0, min(100, result.score))
        let displayScore = animatedScore
        let color = UIStyle.scoreColor(for: score)

        return VStack(spacing: 16) {
            HStack(spacing: 20) {
                ZStack {
                    Circle()
                        .stroke(color.opacity(0.2), lineWidth: 14)
                    Circle()
                        .trim(from: 0, to: CGFloat(displayScore) / 100.0)
                        .stroke(color, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 2) {
                        Text("\(displayScore)")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("Schlaf-Score")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 116, height: 116)
                .onChange(of: score) { _, newVal in
                    withAnimation(.spring(duration: 0.8, bounce: 0.15)) {
                        animatedScore = newVal
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(AppFormatters.duration(minutes: Double(insights.displayTotalSleepMinutes)))
                        .font(.title2.bold())
                    Text("Effizienz: \(AppFormatters.percent(result.sleepEfficiency))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if record.usedBackupRR {
                        Label("Backup-RR ergänzt", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                            .foregroundStyle(.indigo)
                    }

                    if let wakeAt = record.smartAlarmTriggeredAt {
                        let timeStr = AppFormatters.time(wakeAt)
                        let reasonText = record.smartAlarmReason?.displayName ?? "Sanfter Wecker"
                        let earlyMin: Int = {
                            guard let target = record.smartAlarmTargetTime else { return 0 }
                            return max(0, Int(round(target.timeIntervalSince(wakeAt) / 60.0)))
                        }()
                        let earlySuffix = earlyMin > 0 ? " · \(earlyMin) Min. vor Ziel" : ""
                        Label("Geweckt \(timeStr) (\(reasonText)\(earlySuffix))", systemImage: "sun.horizon.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Spacer()
            }

            if !result.scoreComponents.isEmpty {
                Divider()
                VStack(spacing: 10) {
                    ForEach(result.scoreComponents) { component in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(component.name)
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Text("\(component.points) / \(component.maxPoints)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(
                                value: Double(max(0, component.points)),
                                total: Double(max(1, component.maxPoints))
                            )
                            .tint(color)
                        }
                    }
                }
            }
        }
        .appHeroCard(gradient: AppTheme.sleepGradient, accent: color)
    }

    private func overviewStatsCard(result: SleepAnalysisResult, insights: SleepNightInsights) -> some View {
        let actVals = decodedEpochs.compactMap(\.activity).filter { $0.isFinite && $0 >= 0 }
        let avgActivity: Double? = actVals.isEmpty ? nil : (actVals.reduce(0.0, +) / Double(actVals.count))
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
            statTile(title: "Im Bett ab", value: AppFormatters.time(record.startDate), icon: "bed.double.fill", color: .purple)
            statTile(title: "Aufgewacht", value: AppFormatters.time(timestamp: result.wakeTime), icon: "sun.max.fill", color: .orange)
            statTile(title: "Ruhepuls", value: AppFormatters.value(result.restingHR, decimals: 0, unit: "bpm"), icon: "heart.fill", color: .red)
            statTile(title: "Ø RMSSD", value: AppFormatters.value(result.avgRMSSD, decimals: 0, unit: "ms"), icon: "waveform.path.ecg", color: .green)
            statTile(title: "Ø Atmung", value: AppFormatters.value(result.avgRespirationRate, decimals: 1, unit: "/min"), icon: "lungs.fill", color: .teal)
            statTile(title: "Ø Bewegung", value: AppFormatters.value(avgActivity, decimals: 1, unit: "mg"), icon: "figure.walk.motion", color: .orange)
        }
    }

    // MARK: - Nocturnal Hammock Recovery Timing Card

    private func hammockRecoveryCard(_ hammock: SleepHammockAnalysis) -> some View {
        let color: Color = {
            switch hammock.classification {
            case .optimalHammock, .earlyRecovery: return .green
            case .lateDrop: return .orange
            case .flatCurve: return .red
            }
        }()
        let minClock = AppFormatters.time(Date(timeIntervalSince1970: hammock.minHRTimestamp))
        let hoursStr = String(format: "%.1f Std.", hammock.hoursAfterOnset).replacingOccurrences(of: ".", with: ",")
        let dropStr = String(format: "-%.1f bpm", max(0, hammock.initialDropBPM)).replacingOccurrences(of: ".", with: ",")

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "Hängematten-Erholungszeitpunkt",
                    icon: "bed.double.circle.fill",
                    color: color
                )
                AppBadgePill(text: hammock.classification.displayName, color: color)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                AppMetricTile(title: "Puls-Tiefpunkt", value: "\(minClock) Uhr", icon: "clock.fill", color: color)
                AppMetricTile(title: "Nach Einschlafen", value: hoursStr, icon: "hourglass", color: .indigo)
                AppMetricTile(title: "Nacht-Abfall", value: dropStr, icon: "arrow.down.heart.fill", color: .teal)
            }

            // Visual night timeline showing when the HR minimum occurred (0% = sleep onset, 100% = wake)
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geo in
                    let w = geo.size.width
                    let xPos = min(max(8, CGFloat(hammock.percentOfNight) * w), max(8, w - 8))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(AppTheme.tileBackground)
                            .frame(height: 10)
                        // Optimal hammock window (25%–62% of night)
                        Capsule()
                            .fill(Color.green.opacity(0.22))
                            .frame(width: max(8, w * 0.37), height: 10)
                            .offset(x: w * 0.25)
                        Circle()
                            .fill(color)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2))
                            .offset(x: xPos - 8)
                    }
                }
                .frame(height: 18)

                HStack {
                    Text("Einschlafen")
                    Spacer()
                    Text("Zielzone (Hängematte)")
                        .foregroundStyle(.green)
                    Spacer()
                    Text("Aufwachen")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Text(hammock.classification.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .appCard(accent: color)
    }

    // MARK: - Offline Night Evaluation (Gut / Verbesserbar)

    private func nightInsightsCard(insights: SleepNightInsights) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Bewertung deiner Nacht", systemImage: "text.badge.checkmark")
                .font(.headline)

            if !insights.strengths.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Was gut war")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)

                    ForEach(insights.strengths) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.subheadline)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if !insights.improvements.isEmpty {
                if !insights.strengths.isEmpty { Divider() }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Was auffällig / verbesserbar war")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.orange)

                    ForEach(insights.improvements) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.subheadline)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                Text(item.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func statTile(title: String, value: String, icon: String, color: Color) -> some View {
        AppMetricTile(title: title, value: value, icon: icon, color: color)
    }

    // MARK: - Morning Validation Check-In

    private var morningCheckInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Morgen-Check-in", systemImage: "checklist")
                    .font(.headline)
                Spacer()
                if let rating = subjectiveRecovery {
                    Text("\(rating) / 5 · \(recoveryLabel(for: rating))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.indigo)
                }
            }

            Text("Subjektive Erholung & Kontext (Realitätscheck für deine Validierungsnächte):")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                ForEach(1...5, id: \.self) { value in
                    let isSelected = subjectiveRecovery == value
                    Button {
                        subjectiveRecovery = (isSelected ? nil : value)
                        record.subjectiveRecovery = subjectiveRecovery
                        checkInHapticTrigger += 1
                        try? modelContext.save()
                        AppSyncManager.shared.syncIfConfigured(context: modelContext, silent: true)
                    } label: {
                        Text("\(value)")
                            .font(.headline.monospacedDigit())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                isSelected ? Color.indigo : AppTheme.tileBackground,
                                in: RoundedRectangle(cornerRadius: AppTheme.tileRadius)
                            )
                            .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sensoryFeedback(.selection, trigger: checkInHapticTrigger)

            Text(
                subjectiveRecovery.map { "Ausgewählt: \($0) – \(recoveryLabel(for: $0))" }
                    ?? "1 Erschöpft · 3 Okay · 5 Top"
            )
            .font(.caption)
            .foregroundStyle(subjectiveRecovery != nil ? .indigo : .secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(SleepContextTag.allCases) { tag in
                    let isSelected = selectedTags.contains(tag)
                    Button {
                        if isSelected {
                            selectedTags.remove(tag)
                        } else {
                            selectedTags.insert(tag)
                        }
                        record.contextTags = selectedTags
                        tagHapticTrigger += 1
                        try? modelContext.save()
                        AppSyncManager.shared.syncIfConfigured(context: modelContext, silent: true)
                    } label: {
                        Label(tag.displayName, systemImage: tag.iconName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? Color.indigo.opacity(0.22) : AppTheme.tileBackground,
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(isSelected ? Color.indigo : Color.clear, lineWidth: 1.2)
                            )
                            .foregroundStyle(isSelected ? .indigo : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sensoryFeedback(.selection, trigger: tagHapticTrigger)
        }
        .appCard()
    }

    private func recoveryLabel(for value: Int) -> String {
        switch value {
        case 1: return "Erschöpft"
        case 2: return "Müde"
        case 3: return "Okay"
        case 4: return "Gut"
        default: return "Top"
        }
    }

    // MARK: - Stages Breakdown

    private func stagesCard(result: SleepAnalysisResult, insights: SleepNightInsights) -> some View {
        let totalTracked = max(1.0, Double(insights.displayDeepMinutes + insights.displayRemMinutes + insights.displayLightMinutes + insights.displayWasoMinutes))
        let rows: [StageRow] = [
            StageRow(stage: .deep, minutes: Double(insights.displayDeepMinutes)),
            StageRow(stage: .rem, minutes: Double(insights.displayRemMinutes)),
            StageRow(stage: .light, minutes: Double(insights.displayLightMinutes)),
            StageRow(stage: .awake, minutes: Double(insights.displayWasoMinutes))
        ]
        let sumSleepStr = AppFormatters.duration(minutes: Double(insights.displayTotalSleepMinutes))

        return VStack(alignment: .leading, spacing: 12) {
            Text("Schlafphasen")
                .font(.headline)

            GeometryReader { geo in
                let nonZero = rows.filter { $0.minutes > 0 }
                let spacing: CGFloat = 2
                let usableWidth = max(0, geo.size.width - CGFloat(max(0, nonZero.count - 1)) * spacing)
                HStack(spacing: spacing) {
                    ForEach(nonZero) { item in
                        let fraction = max(0, item.minutes / totalTracked)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(item.stage.color)
                            .frame(width: max(2, usableWidth * fraction))
                    }
                }
            }
            .frame(height: 14)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(rows) { item in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.stage.color)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.stage == .awake ? "Wach (im Schlaf)" : item.stage.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(AppFormatters.duration(minutes: item.minutes))
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 8))
                }
            }

            Text("Tief + REM + Leicht = \(sumSleepStr) Gesamtschlaf")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .appCard()
    }

    // MARK: - Sleep Positions (from H10 3-Axis ACC)

    @ViewBuilder
    private var sleepPositionsCard: some View {
        let matrix = SleepDeepMetrics.computePositionPhysiologyMatrix(
            epochs: decodedEpochs,
            stages: decodedResult?.stages
        )
        let turns = SleepDeepMetrics.computeTurnsPerHour(
            epochs: decodedEpochs,
            stages: decodedResult?.stages
        )
        let microArousals = SleepDeepMetrics.computeMicroArousalIndex(
            epochs: decodedEpochs,
            stages: decodedResult?.stages
        )

        if !matrix.isEmpty || microArousals != nil {
            // Largest-remainder rounding so displayed integer percentages always sum to exactly 100 %
            let roundedPcts: [Int] = {
                let floors = matrix.map { Int($0.percent.rounded(.down)) }
                var remainder = max(0, 100 - floors.reduce(0, +))
                var result = floors
                let indicesByFrac = matrix.indices.sorted {
                    (matrix[$0].percent - matrix[$0].percent.rounded(.down)) > (matrix[$1].percent - matrix[$1].percent.rounded(.down))
                }
                for idx in indicesByFrac {
                    guard remainder > 0 else { break }
                    result[idx] += 1
                    remainder -= 1
                }
                return result
            }()

            VStack(alignment: .leading, spacing: 14) {
                AppSectionHeader(
                    title: "Schlafposition, Ruhe & Mikro-Arousals",
                    icon: "bed.double.fill",
                    color: .cyan,
                    subtitle: "Physiologie-Matrix aus dem Polar H10 3D-ACC"
                )

                // Top summary tiles: Turns/h & Micro-Arousal-Index
                if turns != nil || microArousals != nil {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        if let t = turns {
                            AppMetricTile(
                                title: "Drehungen / Std.",
                                value: String(format: "%.1f /h", t.turnsPerHour).replacingOccurrences(of: ".", with: ","),
                                icon: "arrow.triangle.2.circlepath",
                                color: t.turnsPerHour < 3.5 ? .teal : .orange,
                                subtitle: "\(t.totalTurns) Wechsel · \(t.label)"
                            )
                        }
                        if let ma = microArousals {
                            AppMetricTile(
                                title: "Mikro-Arousals",
                                value: String(format: "%.1f /h", ma.arousalsPerHour).replacingOccurrences(of: ".", with: ","),
                                icon: "waveform.path.ecg",
                                color: ma.arousalsPerHour < 10 ? .green : .orange,
                                subtitle: "Max ruhig \(Int(ma.longestUndisturbedMinutes.rounded())) min"
                            )
                        }
                    }
                }

                if !matrix.isEmpty {
                    GeometryReader { geo in
                        let spacing: CGFloat = 2
                        let usableWidth = max(0, geo.size.width - CGFloat(max(0, matrix.count - 1)) * spacing)
                        HStack(spacing: spacing) {
                            ForEach(matrix) { row in
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(positionColor(row.position))
                                    .frame(width: max(3, usableWidth * CGFloat(row.percent / 100.0)))
                            }
                        }
                    }
                    .frame(height: 12)

                    // Physiology matrix per posture
                    VStack(spacing: 8) {
                        ForEach(Array(matrix.enumerated()), id: \.element.id) { idx, row in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Circle()
                                        .fill(positionColor(row.position))
                                        .frame(width: 9, height: 9)
                                    Text("\(row.position.displayName) · \(roundedPcts[idx]) %")
                                        .font(.caption.weight(.semibold))
                                    Spacer()
                                    Text(AppFormatters.duration(minutes: row.minutes))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                HStack(spacing: 12) {
                                    if let hr = row.avgHR {
                                        Label("\(Int(hr.rounded())) bpm", systemImage: "heart.fill")
                                            .foregroundStyle(.red)
                                    }
                                    if let r = row.avgRMSSD {
                                        Label("\(Int(r.rounded())) ms", systemImage: "waveform.path.ecg")
                                            .foregroundStyle(.green)
                                    }
                                    if let resp = row.avgRespiration {
                                        Label(String(format: "%.0f /min", resp), systemImage: "lungs.fill")
                                            .foregroundStyle(.teal)
                                    }
                                    if row.movementSpikes > 0 {
                                        Label("\(row.movementSpikes) Spitzen", systemImage: "figure.walk.motion")
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .font(.caption2.monospacedDigit())
                            }
                            .padding(10)
                            .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.75, style: .continuous))
                        }
                    }
                }

                Text("Hinweis: Erfordert das Tragen des Polar H10 mittig auf der Brust mit dem Polar-Logo aufrecht.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .appCard(accent: .cyan)
        }
    }

    private func positionColor(_ pos: SleepPosition) -> Color {
        switch pos {
        case .back: return .indigo
        case .leftSide: return .teal
        case .rightSide: return .cyan
        case .stomach: return .orange
        case .upright: return .gray
        }
    }

    // MARK: - Hypnogram

    private func hypnogramCard(result: SleepAnalysisResult) -> some View {
        let count = min(decodedEpochs.count, result.stages.count)
        let points: [HypnoPoint] = (0..<count).map { idx in
            let stage = result.stages[idx]
            return HypnoPoint(
                id: idx,
                date: Date(timeIntervalSince1970: decodedEpochs[idx].start),
                level: stage.chartLevel,
                stage: stage
            )
        }
        let segments: [HypnoSegment] = {
            guard !points.isEmpty else { return [] }
            var out: [HypnoSegment] = []
            var segStart = points[0].date
            var segStage = points[0].stage
            var segLevel = points[0].level
            var segID = 0
            for idx in 1..<points.count {
                let pt = points[idx]
                if pt.stage != segStage {
                    out.append(HypnoSegment(id: segID, startDate: segStart, endDate: pt.date, level: segLevel, stage: segStage))
                    segID += 1
                    segStart = pt.date
                    segStage = pt.stage
                    segLevel = pt.level
                }
            }
            let lastEnd = Date(timeIntervalSince1970: decodedEpochs[count - 1].start + max(30, decodedEpochs[count - 1].duration))
            out.append(HypnoSegment(id: segID, startDate: segStart, endDate: lastEnd, level: segLevel, stage: segStage))
            return out
        }()
        let selectedPt: HypnoPoint? = selectedSleepDate.flatMap { target in
            points.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }
        let alarmTriggerInRange: Date? = {
            guard let wakeAt = record.smartAlarmTriggeredAt,
                  let first = points.first?.date,
                  let last = points.last?.date,
                  wakeAt >= first.addingTimeInterval(-300) && wakeAt <= last.addingTimeInterval(300) else {
                return nil
            }
            return wakeAt
        }()

        let selectedScrubBucket: Int? = selectedSleepDate.map { Int($0.timeIntervalSince1970 / 300.0) }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Hypnogramm")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let conf = result.overallConfidence, conf.isFinite {
                    let pct = Int((conf * 100.0).rounded())
                    AppBadgePill(
                        text: "\(pct) %",
                        color: pct >= 70 ? .green : (pct >= 45 ? .orange : .red)
                    )
                }
                Spacer(minLength: 4)
                if let pt = selectedPt {
                    Button {
                        selectedSleepDate = nil
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(AppFormatters.time(pt.date)) · \(pt.stage.displayName)")
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(pt.stage.color.opacity(0.18), in: Capsule())
                        .foregroundStyle(pt.stage.color)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Auswahl zurücksetzen")
                } else {
                    Text("Tippen & ziehen")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .sensoryFeedback(.selection, trigger: selectedScrubBucket)

            if points.count < 2 {
                Text("Nicht genügend Epochen für ein Hypnogramm.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let plotHypnoPoints = AppFormatters.downsampleChartPoints(points, maxCount: 240)
                Chart {
                    ForEach(plotHypnoPoints) { pt in
                        LineMark(
                            x: .value("Zeit", pt.date),
                            y: .value("Phase", pt.level)
                        )
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color.secondary.opacity(0.28))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                    ForEach(segments) { seg in
                        RuleMark(
                            xStart: .value("Start", seg.startDate),
                            xEnd: .value("Ende", seg.endDate),
                            y: .value("Phase", seg.level)
                        )
                        .foregroundStyle(seg.stage.color)
                        .lineStyle(StrokeStyle(lineWidth: 5, lineCap: .round))
                    }
                    if let alarmDate = alarmTriggerInRange {
                        RuleMark(x: .value("Wecker", alarmDate))
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 1.8, dash: [4, 3]))
                            .annotation(position: .top, alignment: .trailing) {
                                Label("Wecker \(AppFormatters.time(alarmDate))", systemImage: "sun.horizon.fill")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.22), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                    }
                    if let sel = selectedPt {
                        RuleMark(x: .value("Auswahl", sel.date))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("Auswahl", sel.date), y: .value("Phase", sel.level))
                            .foregroundStyle(sel.stage.color)
                            .symbolSize(55)
                    }
                }
                .chartXSelection(value: $selectedSleepDate)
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
                .chartYScale(domain: 0...3)
                .chartYAxis {
                    AxisMarks(values: [0, 1, 2, 3]) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let intVal = value.as(Int.self) {
                                Text(SleepStage.fromChartLevel(intVal).displayName)
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 175)
            }

            if let wakeAt = record.smartAlarmTriggeredAt {
                let reason = record.smartAlarmReason
                let timeStr = AppFormatters.time(wakeAt)
                let targetSuffix: String = {
                    guard let target = record.smartAlarmTargetTime else { return "" }
                    let diffMin = Int(round(target.timeIntervalSince(wakeAt) / 60.0))
                    if diffMin > 0 {
                        return " (\(diffMin) Min. vor Zielzeit \(AppFormatters.time(target)) Uhr)"
                    }
                    return " (Zielzeit \(AppFormatters.time(target)) Uhr)"
                }()

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "sun.horizon.fill")
                            .foregroundStyle(.orange)
                        Text("Sanfter Wecker gestartet: \(timeStr) Uhr\(targetSuffix)")
                            .font(.caption.weight(.semibold))
                    }
                    Text("Grund: \(reason?.displayName ?? "Sanfter Wecker")")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                    Text(record.smartAlarmDetailText ?? reason?.explanation ?? "")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            }
        }
        .appCard()
    }

    // MARK: - Overnight Curves

    private var overnightCurvesCard: some View {
        let movementPoints: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
            guard let v = ep.activity, v.isFinite, v >= 0 else { return nil }
            return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
        }
        let activeConfig: (title: String, unit: String, color: Color, points: [EpochMetricPoint]) = {
            switch selectedCurveMetric {
            case .heartRate:
                let pts: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
                    guard let v = ep.meanHR, v.isFinite else { return nil }
                    return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
                }
                return ("Herzfrequenz (bpm)", "bpm", .red, pts)
            case .hrv:
                let pts: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
                    guard let v = ep.rmssd, v.isFinite, v > 0, v <= 180.0 else { return nil }
                    return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
                }
                return ("HRV / RMSSD (ms)", "ms", .green, pts)
            case .respiration:
                let pts: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
                    guard let v = ep.respirationRate, v.isFinite else { return nil }
                    return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
                }
                return ("Atemfrequenz (/min)", "/min", .teal, pts)
            case .movement:
                return ("Bewegung / Unruhe (mg)", "mg", .orange, movementPoints)
            }
        }()

        return VStack(alignment: .leading, spacing: 12) {
            Text("Verlauf über die Nacht")
                .font(.headline)

            Picker("Messwert", selection: $selectedCurveMetric) {
                ForEach(OvernightCurveMetric.allCases) { metric in
                    Text(metric.rawValue).tag(metric)
                }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: selectedCurveMetric)

            metricChart(
                title: activeConfig.title,
                unit: activeConfig.unit,
                color: activeConfig.color,
                points: activeConfig.points,
                height: 220
            )
            .id(selectedCurveMetric)
            .transaction { $0.animation = nil }

            if selectedCurveMetric == .movement,
               movementPoints.count >= 2,
               let maxV = movementPoints.map(\.value).max() {
                let avg = movementPoints.reduce(0.0) { $0 + $1.value } / Double(movementPoints.count)
                let spikes = movementPoints.filter { $0.value > 25.0 }.count
                Text(String(format: "Ø %.1f mg · Max %.0f mg · %d Bewegungs-Spitzen (> 25 mg)", avg, maxV, spikes).replacingOccurrences(of: ".", with: ","))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .appCard()
    }

    private func metricChart(title: String, unit: String, color: Color, points: [EpochMetricPoint], height: CGFloat = 220) -> some View {
        let vals = points.map(\.value).filter(\.isFinite)
        let rawMin = vals.min() ?? 0
        let rawMax = vals.max() ?? 100
        let pad = max(unit == "/min" ? 1.5 : 3.0, (rawMax - rawMin) * 0.12)
        let minDomain = max(0, (rawMin - pad).rounded(.down))
        let maxDomain = max(minDomain + 4.0, (rawMax + pad).rounded(.up))
        let selectedPt: EpochMetricPoint? = selectedSleepDate.flatMap { target in
            points.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }
        let alarmTriggerInRange: Date? = {
            guard let wakeAt = record.smartAlarmTriggeredAt,
                  let first = points.first?.date,
                  let last = points.last?.date,
                  wakeAt >= first.addingTimeInterval(-300) && wakeAt <= last.addingTimeInterval(300) else {
                return nil
            }
            return wakeAt
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if let pt = selectedPt {
                    let valStr = unit == "/min"
                        ? String(format: "%.1f", pt.value).replacingOccurrences(of: ".", with: ",")
                        : "\(Int(pt.value.rounded()))"
                    Button {
                        selectedSleepDate = nil
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(AppFormatters.time(pt.date)) · \(valStr) \(unit)")
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Image(systemName: "xmark.circle.fill")
                        }
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.16), in: Capsule())
                        .foregroundStyle(color)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Auswahl zurücksetzen")
                }
            }

            if points.count < 2 {
                Text("Keine Verlaufsdaten verfügbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius))
            } else {
                let plotMetricPoints = AppFormatters.downsampleChartPoints(points, maxCount: 240)
                Chart {
                    ForEach(plotMetricPoints) { pt in
                        LineMark(
                            x: .value("Zeit", pt.date),
                            y: .value(unit, pt.value)
                        )
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                    if let alarmDate = alarmTriggerInRange {
                        RuleMark(x: .value("Wecker", alarmDate))
                            .foregroundStyle(.orange.opacity(0.85))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                    if let sel = selectedPt {
                        RuleMark(x: .value("Auswahl", sel.date))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        PointMark(x: .value("Auswahl", sel.date), y: .value(unit, sel.value))
                            .foregroundStyle(color)
                            .symbolSize(55)
                    }
                }
                .chartYScale(domain: minDomain...maxDomain)
                .chartXSelection(value: $selectedSleepDate)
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
                .frame(height: height)
                .clipped()
            }
        }
    }

    // MARK: - Rhythm Summary

    private func rhythmSummaryCard(result: SleepAnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Herzrhythmus in dieser Nacht")
                .font(.headline)

            HStack(spacing: 12) {
                rhythmCountPill(title: "VES", count: result.vesCount, color: .orange)
                rhythmCountPill(title: "SVES", count: result.svesCount, color: Self.svesAmber)
                if record.afibSuspectedMinutes > 0 {
                    rhythmCountPill(
                        title: "AF-Verdacht",
                        valueText: AppFormatters.duration(minutes: record.afibSuspectedMinutes),
                        color: .red
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }

    private func rhythmCountPill(title: String, count: Int, color: Color) -> some View {
        rhythmCountPill(title: title, valueText: "\(count)", color: color)
    }

    private func rhythmCountPill(title: String, valueText: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(valueText)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
    }
}

// MARK: - Night's Events Subview

private struct NightEventsSection: View {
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
                Text("Ereignisse dieser Nacht")
                    .font(.headline)
                Spacer()
                Text("\(events.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if events.isEmpty {
                Text("Keine Rhythmus-Ereignisse während dieser Nacht aufgezeichnet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(events) { event in
                        NavigationLink {
                            EventDetailView(record: event)
                        } label: {
                            EventRowView(record: event)
                                .padding(10)
                                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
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
