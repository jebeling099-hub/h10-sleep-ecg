import SwiftUI

enum HRVMetricKind: String, Identifiable {
    case rmssd60
    case rmssd300
    case sdnn300
    case pnn50
    case meanHR

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .rmssd60: return "RMSSD (60 s)"
        case .rmssd300: return "RMSSD (5 min)"
        case .sdnn300: return "SDNN (5 min)"
        case .pnn50: return "pNN50"
        case .meanHR: return "Ø HF"
        }
    }

    var fullTitle: String {
        switch self {
        case .rmssd60: return "RMSSD (60 Sekunden)"
        case .rmssd300: return "RMSSD (5 Minuten)"
        case .sdnn300: return "SDNN (5 Minuten)"
        case .pnn50: return "pNN50 (5 Minuten)"
        case .meanHR: return "Mittlere Herzfrequenz"
        }
    }

    var unit: String {
        switch self {
        case .rmssd60, .rmssd300, .sdnn300: return "ms"
        case .pnn50: return "%"
        case .meanHR: return "bpm"
        }
    }

    var decimals: Int {
        self == .pnn50 ? 1 : 0
    }
}

private struct ReferenceBand: Identifiable {
    let id: Int
    let label: String
    let lower: Double
    let upper: Double
    let color: Color
}

struct HRVMetricDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let metric: HRVMetricKind
    let currentValue: Double?
    let userAge: Int

    private var ageBracketLabel: String {
        switch userAge {
        case ..<25: return "< 25 Jahre"
        case 25...34: return "25–34 Jahre"
        case 35...44: return "35–44 Jahre"
        case 45...54: return "45–54 Jahre"
        case 55...64: return "55–64 Jahre"
        default: return "65+ Jahre"
        }
    }

    /// Age-stratified 5-min resting reference bands (based on Voss et al. 2015).
    private var bands: [ReferenceBand] {
        switch metric {
        case .rmssd60, .rmssd300:
            let c: [Double]
            switch userAge {
            case ..<25:   c = [0, 22, 35, 55, 80, 120]
            case 25...34: c = [0, 18, 28, 45, 68, 105]
            case 35...44: c = [0, 15, 24, 38, 56, 90]
            case 45...54: c = [0, 12, 19, 31, 46, 75]
            case 55...64: c = [0, 10, 16, 26, 38, 65]
            default:      c = [0, 8,  14, 22, 33, 55]
            }
            return hrvBands(cuts: c)

        case .sdnn300:
            let c: [Double]
            switch userAge {
            case ..<25:   c = [0, 32, 48, 72, 100, 140]
            case 25...34: c = [0, 28, 42, 62, 86, 125]
            case 35...44: c = [0, 24, 36, 54, 75, 110]
            case 45...54: c = [0, 20, 31, 46, 65, 95]
            case 55...64: c = [0, 18, 27, 40, 56, 85]
            default:      c = [0, 15, 23, 35, 50, 75]
            }
            return hrvBands(cuts: c)

        case .pnn50:
            let c: [Double]
            switch userAge {
            case ..<25:   c = [0, 5, 14, 30, 50, 75]
            case 25...34: c = [0, 4, 10, 22, 38, 65]
            case 35...44: c = [0, 2, 7,  16, 30, 55]
            case 45...54: c = [0, 1, 5,  11, 22, 45]
            case 55...64: c = [0, 1, 3,  8,  16, 35]
            default:      c = [0, 0.5, 2, 6, 12, 30]
            }
            return hrvBands(cuts: c)

        case .meanHR:
            return [
                ReferenceBand(id: 0, label: "Bradykardie", lower: 35, upper: 50, color: .blue),
                ReferenceBand(id: 1, label: "Sportlich", lower: 50, upper: 60, color: .teal),
                ReferenceBand(id: 2, label: "Optimal", lower: 60, upper: 75, color: .green),
                ReferenceBand(id: 3, label: "Erhöht", lower: 75, upper: 95, color: .orange),
                ReferenceBand(id: 4, label: "Tachykardie", lower: 95, upper: 120, color: .red)
            ]
        }
    }

    private func hrvBands(cuts: [Double]) -> [ReferenceBand] {
        [
            ReferenceBand(id: 0, label: "Niedrig", lower: cuts[0], upper: cuts[1], color: .red),
            ReferenceBand(id: 1, label: "Unterdurchschnittlich", lower: cuts[1], upper: cuts[2], color: .yellow),
            ReferenceBand(id: 2, label: "Normal", lower: cuts[2], upper: cuts[3], color: Color.green.opacity(0.65)),
            ReferenceBand(id: 3, label: "Gut", lower: cuts[3], upper: cuts[4], color: .green),
            ReferenceBand(id: 4, label: "Sehr gut", lower: cuts[4], upper: cuts[5], color: .teal)
        ]
    }

    private func activeBand(for value: Double) -> ReferenceBand {
        for band in bands {
            if value < band.upper {
                return band
            }
        }
        return bands.last ?? ReferenceBand(id: 0, label: "–", lower: 0, upper: 100, color: .secondary)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    currentValueCard
                    scaleCard
                    explanationCard
                    Text(DisclaimerCopy.shortNotice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                .padding()
            }
            .background(AppTheme.screenBackground)
            .navigationTitle(metric.fullTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        dismiss()
                    }
                }
            }
        }
    }

    private var currentValueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(AppFormatters.value(currentValue, decimals: metric.decimals, unit: metric.unit))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()

                Spacer()

                if let val = currentValue, val.isFinite {
                    let band = activeBand(for: val)
                    Text(metric == .meanHR ? band.label : "\(band.label) (Alter \(userAge))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(band.color == .yellow ? Color.black : Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(band.color, in: Capsule())
                } else {
                    Text("Noch kein Wert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(metric == .meanHR
                 ? "Ruhe-Herzfrequenz-Referenz (Erwachsene)"
                 : "Alters-Referenzskala für \(ageBracketLabel) · 5-Min-Ruhemessung (nach Voss et al. 2015)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    private var scaleCard: some View {
        let minScale = bands.first?.lower ?? 0
        let maxScale = bands.last?.upper ?? 100
        let span = max(1.0, maxScale - minScale)

        return VStack(alignment: .leading, spacing: 12) {
            Text("Einordnung")
                .font(.headline)

            GeometryReader { geo in
                let totalWidth = max(40, geo.size.width)
                let spacing: CGFloat = 2
                let usableWidth = max(20, totalWidth - CGFloat(max(0, bands.count - 1)) * spacing)
                ZStack(alignment: .leading) {
                    HStack(spacing: spacing) {
                        ForEach(bands) { band in
                            let frac = max(0.0, (band.upper - band.lower) / span)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(band.color)
                                .frame(width: max(2, usableWidth * frac), height: 18)
                        }
                    }
                    .padding(.top, 14)

                    if let val = currentValue, val.isFinite {
                        let norm = min(1.0, max(0.0, (val - minScale) / span))
                        let xPos = norm * totalWidth
                        VStack(spacing: 2) {
                            Image(systemName: "arrowtriangle.down.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.primary)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.primary)
                                .frame(width: 3, height: 22)
                        }
                        .position(x: min(totalWidth - 6, max(6, xPos)), y: 18)
                    }
                }
            }
            .frame(height: 38)

            // Position numeric tick labels proportionally to match exact band boundaries (with collision spacing)
            GeometryReader { geo in
                let totalWidth = max(40, geo.size.width)
                let tickValues: [(value: Double, label: String)] = bands.map { ($0.lower, formatTick($0.lower)) } + [(maxScale, "\(formatTick(maxScale))+")]
                let placedTicks: [(x: CGFloat, label: String)] = {
                    var out: [(CGFloat, String)] = []
                    for (idx, item) in tickValues.enumerated() {
                        let norm = min(1.0, max(0.0, (item.value - minScale) / span))
                        let rawX = norm * totalWidth
                        let clampedX = min(totalWidth - 16, max(16, rawX))
                        if idx == 0 || idx == tickValues.count - 1 {
                            if let last = out.last, abs(clampedX - last.0) < 36 {
                                out.removeLast()
                            }
                            out.append((clampedX, item.label))
                        } else if let last = out.last, abs(clampedX - last.0) >= 36 {
                            out.append((clampedX, item.label))
                        }
                    }
                    return out
                }()

                ZStack {
                    ForEach(Array(placedTicks.enumerated()), id: \.offset) { _, tick in
                        Text(tick.label)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 34)
                            .position(x: tick.x, y: 8)
                    }
                }
            }
            .frame(height: 18)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(bands) { band in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(band.color)
                            .frame(width: 10, height: 10)
                        Text(band.label)
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(formatTick(band.lower)) – \(formatTick(band.upper)) \(metric.unit)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 4)
        }
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    private func formatTick(_ val: Double) -> String {
        if val.truncatingRemainder(dividingBy: 1) == 0 {
            return "\(Int(val))"
        }
        return String(format: "%.1f", val)
    }

    private var explanationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Was bedeutet dieser Wert?")
                .font(.headline)

            Text(whatItMeasures)
                .font(.subheadline)
                .foregroundStyle(.primary)

            Divider()

            Text("Hohe vs. niedrige Werte")
                .font(.subheadline.weight(.semibold))
            Text(highVsLow)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Divider()

            Text("Kontext")
                .font(.subheadline.weight(.semibold))
            Text("Die Referenzwerte gelten für ruhiges Liegen oder Sitzen über 5 Minuten. Im Tiefschlaf sind HRV-Werte oft höher, bei Bewegung, Stress, Alkohol oder Infekten deutlich niedriger. Entscheidend ist immer dein persönlicher Trend über Wochen.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    private var whatItMeasures: String {
        switch metric {
        case .rmssd60:
            return "RMSSD (60 s) misst die kurzfristigen Schwankungen von Herzschlag zu Herzschlag über die letzte Minute. Es reagiert schnell auf Atmung und Entspannung und spiegelt vor allem die Aktivität des Parasympathikus (Erholungsnerv) wider."
        case .rmssd300:
            return "RMSSD (5 min) ist der etablierte Kurzzeit-Standard für die parasympathische Erholungsfähigkeit. Es berechnet die Wurzel aus dem Mittelwert der quadrierten Differenzen aufeinanderfolgender normaler NN-Intervalle."
        case .sdnn300:
            return "SDNN ist die Standardabweichung aller normalen NN-Intervalle über 5 Minuten. Es erfasst die gesamte Herzratenvariabilität – also sowohl Parasympathikus als auch Sympathikus."
        case .pnn50:
            return "pNN50 gibt an, wie viel Prozent aufeinanderfolgender normaler Herzschläge sich um mehr als 50 ms unterscheiden. Wie RMSSD ist es ein direktes Maß für die Vagus-Aktivität."
        case .meanHR:
            return "Die mittlere Herzfrequenz zeigt den Durchschnitt deiner Schläge pro Minute im aktuellen 5-Minuten-Fenster (ohne Artefakte)."
        }
    }

    private var highVsLow: String {
        switch metric {
        case .rmssd60, .rmssd300, .sdnn300, .pnn50:
            return "Höhere Werte deuten in Ruhe meist auf gute Erholung, Fitness und geringe Stressbelastung hin. Niedrigere Werte können auf akuten Stress, Schlafmangel, Übertraining oder eine beginnende Infektion hinweisen – nehmen aber auch mit dem Alter natürlich ab."
        case .meanHR:
            return "Eine niedrigere Ruhe-Herzfrequenz (z. B. 50–65 bpm) spricht oft für ein gut trainiertes Herz-Kreislauf-System. Eine dauerhaft erhöhte Ruhe-HF kann auf Stress, Flüssigkeitsmangel, Fieber oder fehlende Erholung hindeuten."
        }
    }
}
