import SwiftUI
import H10Analysis

struct SensorPowerSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let engine = AppEngine.shared
    private let batteryStore = BatteryHistoryStore.shared
    @State private var swapNoteInput: String = ""
    @State private var showSwapAlert: Bool = false
    @State private var pendingDeleteRecordID: UUID?
    @State private var orphanCheckMessage: String?
    @State private var isCheckingOrphan: Bool = false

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
                    if let pct = effectiveBatteryPercent,
                       pct <= 20.0 || (engine.estimatedRemainingHours ?? 999) <= 15.0 {
                        HStack(spacing: 10) {
                            Image(systemName: "battery.25percent")
                                .font(.title3)
                                .foregroundStyle(.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("CR2025 bald leer – Wechsel einplanen")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.red)
                                Text("Besorge dir rechtzeitig eine frische CR2025-Knopfzelle, damit die 130-Hz-EKG-Qualität nicht abfällt.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }

                    if batteryStore.autoSwapPromptVisible {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Neuer Akku erkannt (+35 % Sprung)")
                                    .font(.subheadline.weight(.semibold))
                                Text("Möchtest du den Batteriewechsel in deiner Historie speichern?")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Loggen") {
                                showSwapAlert = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(.green)
                        }
                        .padding(12)
                        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }

                    batteryCard
                    currentDrawCard
                    runtimeCard
                    batteryHistoryCard
                    methodologyNoteCard
                }
                .ipadReadableContainer(maxWidth: 680)
                .padding()
            }
            .background(AppThemeManager.shared.screenBackground)
            .navigationTitle("Sensor-Energie & Akku")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        dismiss()
                    }
                }
            }
            .alert("Batteriewechsel eintragen", isPresented: $showSwapAlert) {
                TextField("Marke / Notiz (z. B. Panasonic CR2025)", text: $swapNoteInput)
                Button("Speichern") {
                    batteryStore.logBatterySwap(note: swapNoteInput)
                    swapNoteInput = ""
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Speichert die Laufzeit der bisherigen CR2025-Zelle in deiner Historie und startet den Zähler neu.")
            }
            .confirmationDialog(
                "Eintrag löschen?",
                isPresented: Binding(
                    get: { pendingDeleteRecordID != nil },
                    set: { if !$0 { pendingDeleteRecordID = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Eintrag löschen", role: .destructive) {
                    if let id = pendingDeleteRecordID {
                        batteryStore.deleteRecord(id: id)
                    }
                    pendingDeleteRecordID = nil
                }
                Button("Abbrechen", role: .cancel) {
                    pendingDeleteRecordID = nil
                }
            } message: {
                Text("Dieser Batteriewechsel-Eintrag wird dauerhaft aus deiner Historie entfernt.")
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
            .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    // MARK: - Current Draw Card

    private var currentDrawCard: some View {
        let isConnected = engine.connection == .connected
        let ecgOn = isConnected && engine.isECGStreamActuallyActive
        let accOn = isConnected && engine.isACCStreamActuallyActive
        let ecgStarting = isConnected && engine.isECGStreamEnabled && !engine.isECGStreamActuallyActive
        let accExpected = engine.isECGStreamEnabled || (engine.activeSession != nil && engine.sleepMovementTrackingEnabled)
        let accStarting = isConnected && accExpected && !engine.isACCStreamActuallyActive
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
                    title: "Bewegung / Schlafpos. (25 Hz ACC)",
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

            if isConnected {
                Divider()
                Button {
                    isCheckingOrphan = true
                    orphanCheckMessage = nil
                    Task {
                        let stopped = await engine.stopStuckH10RecordingNow()
                        isCheckingOrphan = false
                        orphanCheckMessage = stopped
                            ? "Verwaiste interne H10-Aufnahme gefunden & gestoppt!"
                            : "Keine hängende interne H10-Aufnahme aktiv – alles sauber."
                    }
                } label: {
                    HStack {
                        Label("Interne H10-Aufnahme prüfen & stoppen", systemImage: "stop.circle.fill")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        if isCheckingOrphan { ProgressView() }
                    }
                }
                .disabled(isCheckingOrphan)

                if let msg = orphanCheckMessage {
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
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
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: - Dual Battery History Card

    private var batteryHistoryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "CR2025 Batterie-Historie",
                    icon: "clock.arrow.circlepath",
                    color: .indigo,
                    subtitle: "Aktiv seit \(AppFormatters.shortDate(batteryStore.currentCellInstalledAt)) (\(batteryStore.currentCellDaysActive) Tage)"
                )
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                AppMetricTile(
                    title: "Gesamt",
                    value: String(format: "%.1f h", batteryStore.currentCellTotalHours).replacingOccurrences(of: ".", with: ","),
                    icon: "clock.fill",
                    color: .indigo
                )
                AppMetricTile(
                    title: "130 Hz EKG",
                    value: String(format: "%.1f h", batteryStore.currentCellECG130Hours).replacingOccurrences(of: ".", with: ","),
                    icon: "waveform.path.ecg",
                    color: .orange
                )
                AppMetricTile(
                    title: "1 Hz Spar",
                    value: String(format: "%.1f h", batteryStore.currentCellLowPower1HzHours).replacingOccurrences(of: ".", with: ","),
                    icon: "leaf.fill",
                    color: .green
                )
            }

            if let avgDays = batteryStore.averageDaysPerCell, let avgHrs = batteryStore.averageHoursPerCell {
                Text(String(format: "Ø Lebensdauer bisheriger Zellen: %.0f Tage · %.0f Betriebsstunden", avgDays, avgHrs))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                showSwapAlert = true
            } label: {
                Label("Batteriewechsel jetzt eintragen", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)

            if !batteryStore.history.isEmpty {
                Divider()
                VStack(spacing: 8) {
                    ForEach(batteryStore.history.prefix(6)) { rec in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(AppFormatters.shortDate(rec.date)) · \(rec.note)")
                                    .font(.caption.weight(.semibold))
                                Text(String(format: "%d Tage · %.1f h gesamt (%.1f h 130 Hz / %.1f h 1 Hz)", rec.daysUsed, rec.totalHoursUsed, rec.ecg130HzHours, rec.lowPower1HzHours).replacingOccurrences(of: ".", with: ","))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                pendingDeleteRecordID = rec.id
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Eintrag löschen")
                        }
                    }
                }
            }
        }
        .appCard(accent: .indigo)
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
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
    }
}
