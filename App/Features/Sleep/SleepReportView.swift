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
    @State private var isDeleting = false
    @State private var cachedTitle: String = "Schlafbericht"
    @State private var selectedSleepDate: Date?
    @State private var isReanalyzing = false

    private struct HypnoPoint: Identifiable {
        let id: Int
        let date: Date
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
                            let insights = buildInsights(for: result)
                            let hammock = SleepHammockAnalyzer.analyze(result: result, epochs: decodedEpochs)
                            scoreCard(result: result, insights: insights)
                            overviewStatsCard(result: result, insights: insights)
                            if let hammock {
                                hammockRecoveryCard(hammock)
                            }
                            nightInsightsCard(insights: insights)
                            morningCheckInCard
                            stagesCard(result: result, insights: insights)
                            sleepPositionsCard
                            hypnogramCard(result: result)
                            overnightCurvesCard
                            rhythmSummaryCard(result: result)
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
                    guard !isReanalyzing else { return }
                    isReanalyzing = true
                    Task {
                        await AppEngine.shared.reanalyzeSessionAsync(record)
                        decodedResult = record.result
                        decodedEpochs = record.epochs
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
                .disabled(isDeleting)
            }
        }
        .alert("Nacht löschen?", isPresented: $showDeleteConfirmation) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                let sid: UUID? = record.id
                let deletedSleepID = record.id
                var linkedIDs: [UUID] = []
                isDeleting = true
                let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == sid })
                if let linked = try? modelContext.fetch(evDesc) {
                    linkedIDs = linked.map(\.id)
                    for ev in linked { modelContext.delete(ev) }
                }
                modelContext.delete(record)
                try? modelContext.save()
                AppEngine.shared.refreshMeasuredRestingHR()
                AppSyncManager.shared.recordDeletedSleep(deletedSleepID, linkedEventIDs: linkedIDs, context: modelContext)
                dismiss()
            }
        } message: {
            Text("Dieser Schlafbericht wird dauerhaft gelöscht.")
        }
        .onAppear {
            guard !isDeleting, !record.isDeleted, record.modelContext != nil else { return }
            cachedTitle = AppFormatters.nightRowDate(record.startDate)
            if !didLoad {
                decodedResult = record.result
                decodedEpochs = record.epochs
                subjectiveRecovery = record.subjectiveRecovery
                selectedTags = record.contextTags
                didLoad = true
            }
        }
    }

    private func buildInsights(for result: SleepAnalysisResult) -> SleepNightInsights {
        let priorHistory: [HistoricalNightMetrics] = allSessions
            .filter { $0.id != record.id && $0.startDate < record.startDate && $0.endDate != nil && $0.totalSleepMinutes >= 240.0 }
            .prefix(30)
            .map { rec in
                HistoricalNightMetrics(
                    date: rec.startDate.timeIntervalSince1970,
                    totalSleepMinutes: rec.totalSleepMinutes,
                    restingHR: rec.result?.restingHR,
                    avgRMSSD: rec.result?.avgRMSSD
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
        let color = UIStyle.scoreColor(for: score)

        return VStack(spacing: 16) {
            HStack(spacing: 20) {
                ZStack {
                    Circle()
                        .stroke(color.opacity(0.2), lineWidth: 14)
                    Circle()
                        .trim(from: 0, to: CGFloat(score) / 100.0)
                        .stroke(color, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 2) {
                        Text("\(score)")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("Schlaf-Score")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 116, height: 116)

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
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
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
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Morning Validation Check-In

    private var morningCheckInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Morgen-Check-in", systemImage: "checklist")
                    .font(.headline)
                Spacer()
                if let rating = subjectiveRecovery {
                    Text("\(rating) / 5")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.indigo)
                }
            }

            Text("Subjektive Erholung & Kontext (Realitätscheck für deine Validierungsnächte):")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                ForEach(1...5, id: \.self) { value in
                    let isSelected = subjectiveRecovery == value
                    Button {
                        subjectiveRecovery = (isSelected ? nil : value)
                        record.subjectiveRecovery = subjectiveRecovery
                        try? modelContext.save()
                        AppSyncManager.shared.syncIfConfigured(context: modelContext, silent: true)
                    } label: {
                        VStack(spacing: 3) {
                            Text("\(value)")
                                .font(.headline.monospacedDigit())
                            Text(recoveryLabel(for: value))
                                .font(.caption2)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            isSelected ? Color.indigo : AppTheme.tileBackground,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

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
        let posEpochs = decodedEpochs.filter { $0.sleepPosition != nil }
        if !posEpochs.isEmpty {
            let totalSec = max(1.0, posEpochs.reduce(0.0) { $0 + max(0.0, $1.duration) })
            let rows: [(pos: SleepPosition, minutes: Double, pct: Double, avgHR: Double?)] = SleepPosition.allCases.compactMap { pos in
                let matching = posEpochs.filter { $0.sleepPosition == pos }
                guard !matching.isEmpty else { return nil }
                let sec = matching.reduce(0.0) { $0 + max(0.0, $1.duration) }
                let hrs = matching.compactMap(\.meanHR).filter { $0.isFinite && $0 > 25 }
                let avgHR = hrs.isEmpty ? nil : (hrs.reduce(0.0, +) / Double(hrs.count))
                return (pos: pos, minutes: sec / 60.0, pct: (sec / totalSec) * 100.0, avgHR: avgHR)
            }.sorted { $0.minutes > $1.minutes }

            VStack(alignment: .leading, spacing: 12) {
                AppSectionHeader(
                    title: "Schlafpositionen (H10-Sensor)",
                    icon: "bed.double.fill",
                    color: .cyan,
                    subtitle: "Erkannt aus der 3-Achsen-Lage auf der Brust"
                )

                GeometryReader { geo in
                    let spacing: CGFloat = 2
                    let usableWidth = max(0, geo.size.width - CGFloat(max(0, rows.count - 1)) * spacing)
                    HStack(spacing: spacing) {
                        ForEach(rows, id: \.pos) { row in
                            RoundedRectangle(cornerRadius: 4)
                                .fill(positionColor(row.pos))
                                .frame(width: max(3, usableWidth * CGFloat(row.pct / 100.0)))
                        }
                    }
                }
                .frame(height: 12)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(rows, id: \.pos) { row in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(positionColor(row.pos))
                                .frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(row.pos.displayName) · \(Int(row.pct.rounded())) %")
                                    .font(.caption.weight(.semibold))
                                let hrPart = row.avgHR.map { " · Ø \(Int($0.rounded())) bpm" } ?? ""
                                Text("\(AppFormatters.duration(minutes: row.minutes))\(hrPart)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(8)
                        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 8))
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

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hypnogramm")
                    .font(.headline)
                Spacer()
                if let pt = selectedPt {
                    Text("\(AppFormatters.time(pt.date)) Uhr · \(pt.stage.displayName)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(pt.stage.color.opacity(0.18), in: Capsule())
                        .foregroundStyle(pt.stage.color)
                } else {
                    Text("Tippen & ziehen für Details")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if points.count < 2 {
                Text("Nicht genügend Epochen für ein Hypnogramm.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(points) { pt in
                        LineMark(
                            x: .value("Zeit", pt.date),
                            y: .value("Phase", pt.level)
                        )
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(.indigo)
                        .lineStyle(StrokeStyle(lineWidth: 2))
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
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .appCard()
    }

    // MARK: - Overnight Curves

    private var overnightCurvesCard: some View {
        let hrPoints: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
            guard let v = ep.meanHR, v.isFinite else { return nil }
            return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
        }
        let rmssdPoints: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
            guard let v = ep.rmssd, v.isFinite, v > 0, v <= 180.0 else { return nil }
            return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
        }
        let respPoints: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
            guard let v = ep.respirationRate, v.isFinite else { return nil }
            return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
        }
        let movementPoints: [EpochMetricPoint] = decodedEpochs.enumerated().compactMap { idx, ep in
            guard let v = ep.activity, v.isFinite, v >= 0 else { return nil }
            return EpochMetricPoint(id: idx, date: Date(timeIntervalSince1970: ep.start), value: v)
        }
        let movementAvg: Double? = movementPoints.isEmpty ? nil : (movementPoints.reduce(0.0) { $0 + $1.value } / Double(movementPoints.count))
        let movementMax: Double? = movementPoints.map(\.value).max()
        let movementSpikes: Int = movementPoints.filter { $0.value > 25.0 }.count

        return VStack(alignment: .leading, spacing: 18) {
            Text("Verlauf über die Nacht")
                .font(.headline)

            metricChart(title: "Herzfrequenz (bpm)", unit: "bpm", color: .red, points: hrPoints)
            metricChart(title: "HRV / RMSSD (ms)", unit: "ms", color: .green, points: rmssdPoints)
            metricChart(title: "Atemfrequenz (/min)", unit: "/min", color: .teal, points: respPoints)
            VStack(alignment: .leading, spacing: 4) {
                metricChart(title: "Bewegung / Unruhe (mg)", unit: "mg", color: .orange, points: movementPoints)
                if movementPoints.count >= 2, let avg = movementAvg, let maxV = movementMax {
                    Text(String(format: "Ø %.1f mg · Max %.0f mg · %d Bewegungs-Spitzen (> 25 mg)", avg, maxV, movementSpikes).replacingOccurrences(of: ".", with: ","))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .appCard()
    }

    private func metricChart(title: String, unit: String, color: Color, points: [EpochMetricPoint]) -> some View {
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
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let pt = selectedPt {
                    let valStr = unit == "/min"
                        ? String(format: "%.1f", pt.value).replacingOccurrences(of: ".", with: ",")
                        : "\(Int(pt.value.rounded()))"
                    Text("\(AppFormatters.time(pt.date)) Uhr · \(valStr) \(unit)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.16), in: Capsule())
                        .foregroundStyle(color)
                }
            }

            if points.count < 2 {
                Text("Keine Verlaufsdaten verfügbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Chart {
                    ForEach(points) { pt in
                        LineMark(
                            x: .value("Zeit", pt.date),
                            y: .value(unit, pt.value)
                        )
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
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
                            .symbolSize(50)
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
                .frame(height: 135)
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
                rhythmCountPill(title: "SVES", count: result.svesCount, color: .yellow)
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
        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))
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
                                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))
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
