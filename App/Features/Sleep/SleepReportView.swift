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
    @State private var aiContext: AIAnalysisContext?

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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let result = decodedResult {
                    let insights = buildInsights(for: result)
                    scoreCard(result: result, insights: insights)
                    aiAnalyzeButton(result: result)
                    overviewStatsCard(result: result, insights: insights)
                    nightInsightsCard(insights: insights)
                    morningCheckInCard
                    stagesCard(result: result, insights: insights)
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
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(AppFormatters.nightRowDate(record.startDate))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let result = decodedResult {
                    Button {
                        aiContext = AIContextBuilder.forSleep(
                            record: record,
                            result: result,
                            epochs: decodedEpochs,
                            recentSessions: allSessions,
                            userAge: AppEngine.shared.userAge
                        )
                    } label: {
                        Label("KI-Analyse", systemImage: "sparkles")
                    }
                }
                Button {
                    AppEngine.shared.reanalyzeSession(record)
                    decodedResult = record.result
                    decodedEpochs = record.epochs
                } label: {
                    Label("Neu analysieren", systemImage: "arrow.clockwise")
                }
                .disabled(decodedEpochs.isEmpty)
            }
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Löschen", systemImage: "trash")
                }
            }
        }
        .alert("Nacht löschen?", isPresented: $showDeleteConfirmation) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                modelContext.delete(record)
                dismiss()
            }
        } message: {
            Text("Dieser Schlafbericht wird dauerhaft gelöscht.")
        }
        .sheet(item: $aiContext) { ctx in
            AIAnalysisSheet(context: ctx) { savedText in
                record.savedAIAnalysis = savedText
                record.savedAIAnalysisDate = Date()
                try? modelContext.save()
            }
        }
        .onAppear {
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
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - AI Analysis CTA

    private func aiAnalyzeButton(result: SleepAnalysisResult) -> some View {
        Button {
            aiContext = AIContextBuilder.forSleep(
                record: record,
                result: result,
                epochs: decodedEpochs,
                recentSessions: allSessions,
                userAge: AppEngine.shared.userAge
            )
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.headline)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Mit Gemini KI analysieren")
                            .font(.subheadline.weight(.semibold))
                        if record.savedAIAnalysis != nil {
                            Text("Gespeichert")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.22), in: Capsule())
                        }
                    }
                    Text("Einordnung von Phasen, HRV, Artefakten & Rückfragen-Chat")
                        .font(.caption2)
                        .opacity(0.85)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .opacity(0.8)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Color.indigo, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Overview Stats

    private func overviewStatsCard(result: SleepAnalysisResult, insights: SleepNightInsights) -> some View {
        let latencyText = insights.onsetLatencyMinutes.map { "\(Int($0.rounded())) min" } ?? "–"
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
            statTile(title: "Im Bett ab", value: AppFormatters.time(record.startDate), icon: "bed.double.fill", color: .purple)
            statTile(title: "Eingeschlafen", value: AppFormatters.time(timestamp: result.sleepOnset), icon: "moon.fill", color: .indigo)
            statTile(title: "Einschlaflatenz", value: latencyText, icon: "hourglass", color: .cyan)
            statTile(title: "Aufgewacht", value: AppFormatters.time(timestamp: result.wakeTime), icon: "sun.max.fill", color: .orange)
            statTile(title: "Ruhepuls", value: AppFormatters.value(result.restingHR, decimals: 0, unit: "bpm"), icon: "heart.fill", color: .red)
            statTile(title: "Ø RMSSD", value: AppFormatters.value(result.avgRMSSD, decimals: 0, unit: "ms"), icon: "waveform.path.ecg", color: .green)
            statTile(title: "Ø Atmung", value: AppFormatters.value(result.avgRespirationRate, decimals: 1, unit: "/min"), icon: "lungs.fill", color: .teal)
        }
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
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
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

            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { value in
                    let isSelected = subjectiveRecovery == value
                    Button {
                        subjectiveRecovery = (isSelected ? nil : value)
                        record.subjectiveRecovery = subjectiveRecovery
                        try? modelContext.save()
                    } label: {
                        VStack(spacing: 2) {
                            Text("\(value)")
                                .font(.headline.monospacedDigit())
                            Text(recoveryLabel(for: value))
                                .font(.system(size: 9))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            isSelected ? Color.indigo : Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 8)], spacing: 8) {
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
                    } label: {
                        Label(tag.displayName, systemImage: tag.iconName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? Color.indigo.opacity(0.22) : Color(.tertiarySystemGroupedBackground),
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
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
        let latText = insights.onsetLatencyMinutes.map { " · Einschlaflatenz: \(Int($0.rounded())) min (vor Einschlafen)" } ?? ""

        return VStack(alignment: .leading, spacing: 12) {
            Text("Schlafphasen")
                .font(.headline)

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(rows) { item in
                        let fraction = max(0, item.minutes / totalTracked)
                        if fraction > 0 {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(item.stage.color)
                                .frame(width: max(4, geo.size.width * fraction))
                        }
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
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            Text("Tief + REM + Leicht = \(sumSleepStr) Gesamtschlaf\(latText)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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

        return VStack(alignment: .leading, spacing: 10) {
            Text("Hypnogramm")
                .font(.headline)

            if points.count < 2 {
                Text("Nicht genügend Epochen für ein Hypnogramm.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Chart(points) { pt in
                    LineMark(
                        x: .value("Zeit", pt.date),
                        y: .value("Phase", pt.level)
                    )
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(.indigo)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYScale(domain: 0...3)
                .chartYAxis {
                    AxisMarks(values: [0, 1, 2, 3]) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let intVal = value.as(Int.self) {
                                Text(SleepStage.fromChartLevel(intVal).displayName)
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 170)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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

        return VStack(alignment: .leading, spacing: 18) {
            Text("Verlauf über die Nacht")
                .font(.headline)

            metricChart(title: "Herzfrequenz (bpm)", unit: "bpm", color: .red, points: hrPoints)
            metricChart(title: "HRV / RMSSD (ms)", unit: "ms", color: .green, points: rmssdPoints)
            metricChart(title: "Atemfrequenz (/min)", unit: "/min", color: .teal, points: respPoints)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func metricChart(title: String, unit: String, color: Color, points: [EpochMetricPoint]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.semibold))

            if points.count < 2 {
                Text("Keine Verlaufsdaten verfügbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            } else {
                Chart(points) { pt in
                    LineMark(
                        x: .value("Zeit", pt.date),
                        y: .value(unit, pt.value)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
                }
                .chartYAxisLabel(unit)
                .frame(height: 120)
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
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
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
                                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
