import SwiftUI
import SwiftData
import H10Analysis

/// Daily Oura/Whoop-style Readiness Score card computed from the most recent completed night,
/// causal 30-night personal baseline, and prior-24h high-intensity activity strain.
struct ReadinessCardView: View {
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sleepSessions: [SleepSessionRecord]
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activities: [ActivitySessionRecord]

    @State private var expanded = false
    @State private var readiness: ReadinessResult?
    private let engine = AppEngine.shared

    private var cacheKey: String {
        let latestSleep = sleepSessions.first(where: { $0.endDate != nil && $0.resultData != nil })
        let sleepPart = "\(sleepSessions.count)-\(latestSleep?.id.uuidString ?? "none")-\(latestSleep?.endDate?.timeIntervalSince1970 ?? 0)-\(latestSleep?.score ?? -1)-\(latestSleep?.subjectiveRecovery ?? -1)-\(latestSleep?.totalSleepMinutes ?? 0)"
        let cutoff24h = latestSleep?.startDate.addingTimeInterval(-86_400.0) ?? .distantPast
        let highZoneSec = latestSleep.map { latest in
            activities
                .filter { $0.startDate >= cutoff24h && $0.startDate <= latest.startDate }
                .reduce(0.0) { $0 + $1.zone4Seconds + $1.zone5Seconds }
        } ?? 0.0
        let activityPart = "\(activities.count)-\(activities.first?.id.uuidString ?? "none")-\(Int(highZoneSec.rounded()))"
        return "\(sleepPart)|\(activityPart)|\(engine.userAge)"
    }

    private func computeReadiness() -> ReadinessResult? {
        let completed = sleepSessions.filter { $0.endDate != nil && $0.resultData != nil }
        guard let latest = completed.first, let latestResult = latest.result else { return nil }

        let history: [HistoricalNightMetrics] = completed
            .dropFirst()
            .filter { $0.startDate < latest.startDate && $0.totalSleepMinutes >= 240.0 }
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

        let cutoff24h = latest.startDate.addingTimeInterval(-86_400.0)
        let priorHighZoneSec = activities
            .filter { $0.startDate >= cutoff24h && $0.startDate <= latest.startDate }
            .reduce(0.0) { $0 + $1.zone4Seconds + $1.zone5Seconds }

        return ReadinessCalculator.calculate(
            latestNightDate: latest.startDate.timeIntervalSince1970,
            sleepResult: latestResult,
            history: history,
            userAge: engine.userAge,
            priorDayHighZoneMinutes: priorHighZoneSec / 60.0,
            subjectiveRecovery: latest.subjectiveRecovery
        )
    }

    var body: some View {
        Group {
            if let result = readiness {
                let color = levelColor(result.level)

                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .stroke(color.opacity(0.2), lineWidth: 8)
                                Circle()
                                    .trim(from: 0, to: CGFloat(result.score) / 100.0)
                                    .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                Text("\(result.score)")
                                    .font(.system(size: 20, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .frame(width: 60, height: 60)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("Tages-Bereitschaft")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(result.level.displayName)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(color.opacity(0.16), in: Capsule())
                                        .foregroundStyle(color)
                                }
                                Text(result.recommendation)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(expanded ? nil : 2)
                            }

                            Spacer(minLength: 4)

                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    if expanded {
                        Divider()
                        VStack(spacing: 8) {
                            ForEach(result.factors) { factor in
                                let score = min(1.0, max(0.0, factor.normalizedScore))
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(factor.name)
                                            .font(.caption.weight(.medium))
                                        Spacer()
                                        Text(factor.valueText)
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    ProgressView(value: score, total: 1.0)
                                        .tint(factorColor(score))
                                }
                            }
                        }
                    }
                }
                .appCard(accent: color)
            }
        }
        .task(id: cacheKey) {
            readiness = computeReadiness()
        }
    }

    private func factorColor(_ normalizedScore: Double) -> Color {
        if normalizedScore >= 0.7 { return .green }
        if normalizedScore >= 0.4 { return .orange }
        return .red
    }

    private func levelColor(_ level: ReadinessLevel) -> Color {
        switch level {
        case .optimal: return .green
        case .good: return .teal
        case .moderate: return .orange
        case .low: return .red
        }
    }
}
