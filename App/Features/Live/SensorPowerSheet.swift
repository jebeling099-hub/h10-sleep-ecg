import SwiftUI
import H10Analysis

struct SensorPowerSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let engine = AppEngine.shared

    private var effectiveBatteryPercent: Double? {
        engine.preciseBatteryPercent ?? engine.batteryLevel.map { Double($0) }
    }

    private var batteryColor: Color {
        guard let pct = effectiveBatteryPercent else { return .secondary }
        if pct >= 50 { return .green }
        if pct >= 25 { return .orange }
        return .red
    }

    private var powerSavingRemainingHours: Double? {
        guard let pct = effectiveBatteryPercent, pct > 0 else { return nil }
        return ((pct / 100.0) * 165.0) / 0.42
    }

    private func formatGermanDecimal(_ value: Double, decimals: Int) -> String {
        String(format: "%.\(decimals)f", value).replacingOccurrences(of: ".", with: ",")
    }

    private func formatHours(_ hours: Double?) -> String {
        guard let hours, hours.isFinite, hours > 0 else { return "–" }
        if hours < 1.0 {
            return "< 1 Std."
        }
        return "ca. \(Int(hours.rounded())) Std."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    batteryCard
                    currentDrawCard
                    runtimeCard
                    methodologyNoteCard
                }
                .ipadReadableContainer(maxWidth: 680)
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Sensor-Energie & Akku")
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

    // MARK: - Battery Card

    private var batteryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Akku (genauere Schätzung)", systemImage: "battery.100")
                    .font(.headline)
                Spacer()
                if let raw = engine.batteryLevel {
                    Text("Rohwert: \(raw) %")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if let pct = effectiveBatteryPercent {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(formatGermanDecimal(pct, decimals: 1)) %")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(batteryColor)
                        .monospacedDigit()
                    Spacer()
                    if let raw = engine.batteryLevel {
                        Text("H10-Sensor-Rohwert: \(raw) %")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ProgressView(value: min(100.0, max(0.0, pct)), total: 100.0)
                    .tint(batteryColor)
            } else {
                Text("Noch kein Akkustand vom Polar H10 empfangen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                Text("CR2025 (165 mAh): Unterhalb von ca. 40 % kann ein Spannungsabfall die 130-Hz-EKG-Signalqualität beeinträchtigen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Current Draw Card

    private var currentDrawCard: some View {
        let isConnected = engine.connection == .connected
        let ecgOn = isConnected && engine.isECGStreamActuallyActive
        let accOn = isConnected && engine.isACCStreamActuallyActive
        let ecgStarting = isConnected && engine.isECGStreamEnabled && !engine.isECGStreamActuallyActive
        let accStarting = isConnected && engine.isECGStreamEnabled && !engine.isACCStreamActuallyActive
        let backupOn = isConnected && engine.isOfflineBackupActive

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Aktueller Stromverbrauch", systemImage: "bolt.fill")
                    .font(.headline)
                Spacer()
                Text("\(formatGermanDecimal(engine.sensorCurrentDrawMA, decimals: 2)) mA")
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(engine.sensorCurrentDrawMA >= 1.0 ? .orange : (engine.sensorCurrentDrawMA > 0 ? .green : .secondary))
            }

            Divider()

            VStack(spacing: 10) {
                componentRow(
                    title: "Bluetooth + HR/RR (1 Hz)",
                    drawText: "0,42 mA",
                    isActive: isConnected,
                    activeLabel: "Aktiv",
                    inactiveLabel: "Getrennt"
                )
                componentRow(
                    title: "Live-EKG (130 Hz)",
                    drawText: "1,25 mA",
                    isActive: ecgOn,
                    activeLabel: "Aktiv",
                    inactiveLabel: ecgStarting ? "Startet…" : "Gestoppt"
                )
                componentRow(
                    title: "Beschleunigung (25 Hz ACC)",
                    drawText: "0,35 mA",
                    isActive: accOn,
                    activeLabel: "Aktiv",
                    inactiveLabel: accStarting ? "Startet…" : "Gestoppt"
                )
                componentRow(
                    title: "Internes H10-RR-Backup",
                    drawText: "0,18 mA",
                    isActive: backupOn,
                    activeLabel: "Aktiv",
                    inactiveLabel: "Aus"
                )
            }
        }
        .appCard()
    }

    private func componentRow(
        title: String,
        drawText: String,
        isActive: Bool,
        activeLabel: String,
        inactiveLabel: String
    ) -> some View {
        HStack {
            Circle()
                .fill(isActive ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 8, height: 8)
            Text(title)
                .font(.subheadline)
            Spacer()
            Text(isActive ? drawText : "0,00 mA")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(isActive ? .primary : .secondary)
            Text(isActive ? activeLabel : inactiveLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isActive ? .green : .secondary)
                .frame(width: 58, alignment: .trailing)
        }
    }

    // MARK: - Runtime Card

    private var runtimeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Geschätzte Restlaufzeit", systemImage: "clock.fill")
                .font(.headline)

            HStack {
                Text("Im aktuellen Modus")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatHours(engine.estimatedRemainingHours))
                    .font(.headline.monospacedDigit())
            }

            Divider()

            HStack {
                Text("Vergleich: 1-Hz-Stromsparmodus")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(formatHours(powerSavingRemainingHours))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.green)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Methodology Note

    private var methodologyNoteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Hinweis zur Berechnung")
                .font(.subheadline.weight(.semibold))
            Text("Der Polar H10 besitzt keinen eigenen Stromsensor und meldet den Akkustand über Bluetooth meist in gröberen Stufen. Stromverbrauch (mA) und Nachkommastelle werden aus dem aktiven Messmodus und der CR2025-Kapazität (165 mAh) fortlaufend geschätzt und bei jedem echten H10-Akku-Update neu kalibriert.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
