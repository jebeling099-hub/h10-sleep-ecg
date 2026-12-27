import SwiftUI
import Charts
import H10Analysis

struct HRVPanelView: View {
    let hrv: HRVMetrics?
    let rrHistory: [RRInterval]

    @State private var selectedMetric: HRVMetricKind?

    private struct RRPoint: Identifiable {
        let id: Int
        let date: Date
        let ms: Double
    }

    private struct PoincarePoint: Identifiable {
        let id: Int
        let rrN: Double
        let rrNext: Double
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("HRV (Herzratenvariabilität)")
                    .font(.headline)
                Spacer()
                if let count = hrv?.beatCount, count > 0 {
                    Text("\(count) NN-Intervalle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            metricsGrid
            tachogramSection
            poincareSection
        }
        .appCard()
        .sheet(item: $selectedMetric) { metric in
            HRVMetricDetailView(
                metric: metric,
                currentValue: currentValue(for: metric),
                userAge: AppEngine.shared.userAge
            )
        }
    }

    private func currentValue(for metric: HRVMetricKind) -> Double? {
        switch metric {
        case .rmssd60: return hrv?.rmssd60
        case .rmssd300: return hrv?.rmssd300
        case .sdnn300: return hrv?.sdnn300
        case .pnn50: return hrv?.pnn50
        case .meanHR: return hrv?.meanHR
        }
    }

    private var metricsGrid: some View {
        VStack(spacing: 8) {
            metricTile(
                metric: .rmssd60,
                value: AppFormatters.value(hrv?.rmssd60, decimals: 0, unit: "ms"),
                isHero: true
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                metricTile(metric: .rmssd300, value: AppFormatters.value(hrv?.rmssd300, decimals: 0, unit: "ms"))
                metricTile(metric: .sdnn300, value: AppFormatters.value(hrv?.sdnn300, decimals: 0, unit: "ms"))
                metricTile(metric: .pnn50, value: AppFormatters.value(hrv?.pnn50, decimals: 1, unit: "%"))
                metricTile(metric: .meanHR, value: AppFormatters.value(hrv?.meanHR, decimals: 0, unit: "bpm"))
            }
        }
    }

    private func metricTile(metric: HRVMetricKind, value: String, isHero: Bool = false) -> some View {
        Button {
            selectedMetric = metric
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(metric.shortTitle)
                        .font(isHero ? .caption.weight(.semibold) : .caption)
                        .foregroundStyle(isHero ? .red : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(value)
                    .font(isHero ? .title.bold().monospacedDigit() : .headline.monospacedDigit())
                    .fontDesign(.rounded)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                isHero ? Color.red.opacity(0.08) : AppTheme.tileBackground,
                in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var tachogramSection: some View {
        let points: [RRPoint] = rrHistory.enumerated().compactMap { idx, item in
            guard item.t.isFinite, item.ms.isFinite, item.ms >= 200.0, item.ms <= 2500.0 else { return nil }
            return RRPoint(id: idx, date: Date(timeIntervalSince1970: item.t), ms: item.ms)
        }

        return VStack(alignment: .leading, spacing: 6) {
            Text("RR-Tachogramm (letzte 5 min)")
                .font(.subheadline.weight(.semibold))

            if points.count < 2 {
                chartEmptyPlaceholder("Noch nicht genügend RR-Intervalle")
            } else {
                let minMS = max(200, (points.map(\.ms).min() ?? 500) - 50)
                let maxMS = min(2500, (points.map(\.ms).max() ?? 1100) + 50)
                let safeMax = max(maxMS, minMS + 100)

                Chart(points) { pt in
                    LineMark(
                        x: .value("Zeit", pt.date),
                        y: .value("RR (ms)", pt.ms)
                    )
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                .chartYScale(domain: minMS...safeMax)
                .chartYAxisLabel("ms")
                .frame(height: 150)
                .clipped()
            }
        }
    }

    private var poincareSection: some View {
        let pairs: [PoincarePoint] = {
            guard rrHistory.count >= 2 else { return [] }
            var result: [PoincarePoint] = []
            result.reserveCapacity(rrHistory.count - 1)
            for i in 0..<(rrHistory.count - 1) {
                let a = rrHistory[i]
                let b = rrHistory[i + 1]
                let dt = b.t - a.t
                // Require strictly consecutive beats (no skipped artifact gap between a and b)
                if dt > 0.15, dt <= 3.0,
                   a.ms.isFinite, b.ms.isFinite,
                   a.ms >= 250, a.ms <= 2200, b.ms >= 250, b.ms <= 2200,
                   abs(dt * 1000.0 - b.ms) <= 250.0 {
                    result.append(PoincarePoint(id: i, rrN: a.ms, rrNext: b.ms))
                }
            }
            return result
        }()

        return VStack(alignment: .leading, spacing: 6) {
            Text("Poincaré-Plot (RRₙ vs. RRₙ₊₁)")
                .font(.subheadline.weight(.semibold))

            if pairs.count < 3 {
                chartEmptyPlaceholder("Noch nicht genügend Schlagpaare")
            } else {
                let allVals = pairs.flatMap { [$0.rrN, $0.rrNext] }
                let lo = max(250, ((allVals.min() ?? 500) - 60).rounded(.down))
                let hi = min(2200, ((allVals.max() ?? 1100) + 60).rounded(.up))
                let safeHi = max(hi, lo + 100)

                let identityLine: [PoincarePoint] = [
                    PoincarePoint(id: -1, rrN: lo, rrNext: lo),
                    PoincarePoint(id: -2, rrN: safeHi, rrNext: safeHi)
                ]

                HStack {
                    Spacer()
                    Chart {
                        ForEach(identityLine) { pt in
                            LineMark(
                                x: .value("RRₙ (ms)", pt.rrN),
                                y: .value("RRₙ₊₁ (ms)", pt.rrNext)
                            )
                            .foregroundStyle(Color.secondary.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .interpolationMethod(.linear)
                        }

                        ForEach(pairs) { pt in
                            PointMark(
                                x: .value("RRₙ (ms)", pt.rrN),
                                y: .value("RRₙ₊₁ (ms)", pt.rrNext)
                            )
                            .symbolSize(16)
                            .foregroundStyle(.red.opacity(0.65))
                        }
                    }
                    .chartXScale(domain: lo...safeHi)
                    .chartYScale(domain: lo...safeHi)
                    .chartXAxisLabel("RRₙ (ms)")
                    .chartYAxisLabel("RRₙ₊₁ (ms)")
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 260, maxHeight: 260)
                    Spacer()
                }
            }
        }
    }

    private func chartEmptyPlaceholder(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.title3)
                .foregroundStyle(.secondary.opacity(0.7))
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text("Gurt ruhig anlegen – die Grafik baut sich automatisch auf.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
    }
}
