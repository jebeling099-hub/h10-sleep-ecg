import SwiftUI
import Charts
import H10Analysis

enum FitnessChartWindow: Int, CaseIterable, Identifiable {
    case days30 = 30
    case days90 = 90

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .days30: return "30 Tage"
        case .days90: return "90 Tage"
        }
    }
}

/// Wahoo / Banister CTL Fitnessscore card with 7-day trend arrow, status badge,
/// optional Fatigue (ATL) & Form (TSB), subtle ramp-rate warning, and interactive 30/90-day chart.
struct WahooFitnessScoreCard: View {
    let summary: WahooFitnessSummary

    @State private var selectedWindow: FitnessChartWindow = .days30
    @State private var showFatigueOverlay: Bool = true
    @State private var scrubbedDate: Date?

    private var statusColor: Color {
        switch summary.status {
        case .calibrating: return .secondary
        case .building: return .green
        case .maintaining: return .blue
        case .detraining: return .orange
        }
    }

    private var formInterpretation: (label: String, color: Color) {
        let f = summary.currentForm
        if f > 20 { return ("Pause / Tapering", .blue) }
        if f >= 5 { return ("Frisch / Peak", .green) }
        if f >= -10 { return ("Ausgeglichen", .teal) }
        if f >= -25 { return ("Produktiver Reiz", .indigo) }
        return ("Hohe Ermüdung", .orange)
    }

    var body: some View {
        let windowPoints = summary.recentPoints(days: selectedWindow.rawValue)
        let plotPoints = AppFormatters.downsampleChartPoints(windowPoints, maxCount: 180)
        let selectedPoint: DailyFitnessPoint? = scrubbedDate.flatMap { target in
            windowPoints.min(by: { abs($0.date.timeIntervalSince(target)) < abs($1.date.timeIntervalSince(target)) })
        }
        let scrubDayBucket: Int? = selectedPoint?.id

        let deltaStr = String(format: "%+.1f", summary.delta7Days).replacingOccurrences(of: ".", with: ",")
        let rampStr = String(format: "%+.1f", summary.weeklyRampRate).replacingOccurrences(of: ".", with: ",")

        VStack(alignment: .leading, spacing: 14) {
            // 1. Header & Status Badge
            HStack(alignment: .top, spacing: 8) {
                AppSectionHeader(
                    title: "Fitnessscore (CTL)",
                    icon: "bolt.heart.fill",
                    color: .blue,
                    subtitle: "Wahoo-/Banister-Modell · Anker: \(summary.lt2SourceLabel)"
                )
                AppBadgePill(
                    text: summary.status.displayName,
                    icon: summary.status.systemImage,
                    color: statusColor
                )
            }

            // 2. Hero Fitness Number + 7-Day Trend Arrow
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("\(Int(summary.currentFitness.rounded()))")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        Image(systemName: summary.status.systemImage)
                            .font(.caption.weight(.bold))
                        Text("\(deltaStr) Pkt. (7 T)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(statusColor)

                    Text("Steigt durch Trainingsreize · sinkt bei Pause (τ = 42 T)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Spacer(minLength: 0)
            }

            // 3. Secondary Tiles: Fatigue (ATL), Form (TSB), 7d Load (hrTSS)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                AppMetricTile(
                    title: "Ermüdung (ATL)",
                    value: "\(Int(summary.currentFatigue.rounded()))",
                    icon: "flame.fill",
                    color: .orange,
                    subtitle: "Kurzfristig (7 T)"
                )
                let formInfo = formInterpretation
                AppMetricTile(
                    title: "Form (TSB)",
                    value: String(format: "%+.0f", summary.currentForm),
                    icon: "sparkles",
                    color: formInfo.color,
                    subtitle: formInfo.label
                )
                AppMetricTile(
                    title: "7 T Belastung",
                    value: "\(Int(summary.load7Days.rounded()))",
                    icon: "figure.run",
                    color: .indigo,
                    subtitle: "hrTSS (100 = 1h LT2)"
                )
            }

            // 4. Subtle Ramp-Rate Warning (> +7 pts/week)
            if summary.isHighRampRate {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                    Text("Schneller Fitness-Aufbau (\(rampStr) Pkt./Woche): Bei mehr als +7 Punkten pro Woche steigt das Überlastungsrisiko – plane zeitnah einen ruhigen Erholungstag ein.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            }

            // 5. Timeline Chart (30 / 90 Days) or Calm Empty State
            if summary.totalWorkoutCount < 2 || windowPoints.count < 2 {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Fitnessverlauf baut sich auf", systemImage: "chart.xyaxis.line")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.blue)
                    Text("Ab 2 aufgezeichneten Aktivitäten zeigt dir dieser Graph deinen täglichen Fitnessscore (CTL) über 30 und 90 Tage – inklusive realistischem Abbau an trainingsfreien Tagen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Picker("Zeitraum", selection: $selectedWindow) {
                            ForEach(FitnessChartWindow.allCases) { win in
                                Text(win.label).tag(win)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 175)
                        .sensoryFeedback(.selection, trigger: selectedWindow)

                        Spacer(minLength: 4)

                        Button {
                            showFatigueOverlay.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(showFatigueOverlay ? Color.orange : Color.secondary.opacity(0.4))
                                    .frame(width: 6, height: 6)
                                Text("Ermüdung")
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                showFatigueOverlay ? Color.orange.opacity(0.15) : AppTheme.tileBackground,
                                in: Capsule()
                            )
                            .foregroundStyle(showFatigueOverlay ? Color.orange : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .sensoryFeedback(.selection, trigger: showFatigueOverlay)
                    }

                    // Scrub readout bar
                    if let sel = selectedPoint {
                        let fitVal = String(format: "%.1f", sel.fitness).replacingOccurrences(of: ".", with: ",")
                        let formVal = String(format: "%+.0f", sel.form)
                        let loadVal = sel.dailyLoad > 0.5 ? " · Last \(Int(sel.dailyLoad.rounded()))" : " · Ruhetag"
                        Button {
                            scrubbedDate = nil
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(AppFormatters.shortDate(sel.date)) · Fitness \(fitVal) · Form \(formVal)\(loadVal)")
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Image(systemName: "xmark.circle.fill")
                            }
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.blue.opacity(0.15), in: Capsule())
                            .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                    }

                    let allY: [Double] = plotPoints.flatMap { pt in
                        showFatigueOverlay ? [pt.fitness, pt.fatigue] : [pt.fitness]
                    }.filter(\.isFinite)
                    let minVal = max(0.0, ((allY.min() ?? 0.0) - 4.0).rounded(.down))
                    let maxVal = ((allY.max() ?? 40.0) + 6.0).rounded(.up)
                    let yDomain = AppFormatters.safeChartDomain(lower: minVal, upper: maxVal, minSpan: 10.0, fallback: 0.0...50.0)

                    Chart {
                        ForEach(plotPoints) { pt in
                            AreaMark(
                                x: .value("Tag", pt.date),
                                yStart: .value("Basis", yDomain.lowerBound),
                                yEnd: .value("Fitness", pt.fitness)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color.blue.opacity(0.24), Color.blue.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )

                            LineMark(
                                x: .value("Tag", pt.date),
                                y: .value("Fitness", pt.fitness),
                                series: .value("Reihe", "Fitness")
                            )
                            .foregroundStyle(.blue)
                            .lineStyle(StrokeStyle(lineWidth: 2.3))

                            if showFatigueOverlay {
                                LineMark(
                                    x: .value("Tag", pt.date),
                                    y: .value("Ermüdung", pt.fatigue),
                                    series: .value("Reihe", "Ermüdung")
                                )
                                .foregroundStyle(.orange.opacity(0.85))
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            }
                        }

                        if let sel = selectedPoint {
                            RuleMark(x: .value("Auswahl", sel.date))
                                .foregroundStyle(.secondary.opacity(0.55))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            PointMark(x: .value("Auswahl", sel.date), y: .value("Fitness", sel.fitness))
                                .foregroundStyle(.blue)
                                .symbolSize(55)
                        }
                    }
                    .chartYScale(domain: yDomain)
                    .chartXSelection(value: $scrubbedDate)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    }
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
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
                    .frame(height: 185)
                    .clipped()
                    .animation(.snappy(duration: 0.22), value: selectedWindow)
                    .sensoryFeedback(.selection, trigger: scrubDayBucket)

                    HStack(spacing: 14) {
                        Label("Fitnessscore (42 T)", systemImage: "line.diagonal")
                            .foregroundStyle(.blue)
                        if showFatigueOverlay {
                            Label("Ermüdung (7 T)", systemImage: "line.diagonal")
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        Text("Tippen & ziehen")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption2.weight(.medium))
                }
            }
        }
        .appCard(accent: .blue)
    }
}
