import SwiftUI
import H10Analysis

struct SettingsView: View {
    @Bindable private var engine = AppEngine.shared
    @State private var showForgetAlert = false
    @State private var showPowerSheet = false

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var strictnessLabel: String {
        let s = engine.config.detectionStrictness
        if s < 0.35 {
            return "Ausgewogen"
        } else if s < 0.75 {
            return "Konservativ (Empfohlen)"
        } else if s < 0.95 {
            return "Sehr streng"
        } else {
            return "Maximal streng"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                deviceSection
                profileSection
                strictnessSection
                thresholdsSection
                notificationsSection
                sideStoreSection
                aboutSection
            }
            .navigationTitle("Einstellungen")
            .sheet(isPresented: $showPowerSheet) {
                SensorPowerSheet()
            }
            .alert("Gerät vergessen?", isPresented: $showForgetAlert) {
                Button("Abbrechen", role: .cancel) {}
                Button("Vergessen", role: .destructive) {
                    engine.forgetDevice()
                }
            } message: {
                Text("Der gespeicherte Polar H10 wird getrennt und nicht mehr automatisch verbunden.")
            }
        }
    }

    // MARK: - Device Section

    private var deviceSection: some View {
        Section("Polar H10") {
            HStack {
                Text("Status")
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 9, height: 9)
                    Text(engine.connection.displayName)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Gerät")
                Spacer()
                Text(engine.deviceName ?? "Kein Gerät verbunden")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Text("Akku")
                Spacer()
                if let pct = engine.preciseBatteryPercent {
                    let pctStr = String(format: "%.1f %%", pct).replacingOccurrences(of: ".", with: ",")
                    let rawPart = engine.batteryLevel.map { " (\($0) %)" } ?? ""
                    Label("\(pctStr)\(rawPart)", systemImage: UIStyle.batteryIconName(for: Int(pct.rounded())))
                        .foregroundStyle(pct < 25 ? .red : (pct < 45 ? .orange : .secondary))
                        .monospacedDigit()
                } else if let battery = engine.batteryLevel {
                    Label("\(battery) %", systemImage: UIStyle.batteryIconName(for: battery))
                        .foregroundStyle(battery <= 15 ? .red : .secondary)
                        .monospacedDigit()
                } else {
                    Text("–")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("Stromverbrauch")
                Spacer()
                if engine.sensorCurrentDrawMA > 0 {
                    let drawStr = String(format: "%.2f mA", engine.sensorCurrentDrawMA).replacingOccurrences(of: ".", with: ",")
                    Text(drawStr)
                        .foregroundStyle(engine.sensorCurrentDrawMA >= 1.0 ? .orange : .green)
                        .monospacedDigit()
                } else {
                    Text("0,00 mA")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if let hours = engine.estimatedRemainingHours, hours.isFinite, hours > 0 {
                HStack {
                    Text("Geschätzte Restlaufzeit")
                    Spacer()
                    Text("ca. \(Int(hours.rounded())) Std.")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Button {
                showPowerSheet = true
            } label: {
                Label("Energie- & Akku-Details", systemImage: "bolt.batteryblock")
            }

            if engine.connection.isActiveOrBusy {
                Button("Trennen") {
                    engine.disconnect()
                }
            } else {
                Button("Verbinden") {
                    engine.connect()
                }
            }

            if engine.deviceName != nil || engine.connection.isActiveOrBusy {
                Button("Gerät vergessen", role: .destructive) {
                    showForgetAlert = true
                }
            }
        }
    }

    // MARK: - Profile & Age Section

    private var profileSection: some View {
        Section {
            Stepper("Alter: \(engine.userAge) Jahre", value: $engine.userAge, in: 15...90)

            HStack {
                Text("Geschätzte Max-HF")
                Spacer()
                Text("\(Int(engine.estimatedMaxHR.rounded())) bpm (Tanaka-Formel)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Profil & Alter")
        } footer: {
            Text("Wird für altersabhängige HRV-Referenzskalen und die Herzfrequenzzonen (Zone 1–5) im Aktivitätsmodus verwendet.")
        }
    }

    // MARK: - Detection Strictness Section

    private var strictnessSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Erkennungs-Strenge")
                    Spacer()
                    Text(strictnessLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }

                Slider(
                    value: $engine.config.detectionStrictness,
                    in: 0.0...1.0,
                    step: 0.05
                )

                HStack {
                    Text("Ausgewogen")
                    Spacer()
                    Text("\(Int((engine.config.detectionStrictness * 100).rounded())) %")
                        .monospacedDigit()
                    Spacer()
                    Text("Maximal streng")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Arrhythmie-Filter")
        } footer: {
            Text("Höhere Strenge reduziert Fehlalarme durch Atem-Sinusarrhythmie oder Muskelrauschen. Standard ist Konservativ (65 %).")
        }
    }

    // MARK: - Thresholds Section

    private var thresholdsSection: some View {
        Section {
            Stepper(
                value: $engine.config.bradycardiaBPM,
                in: 30...70,
                step: 1
            ) {
                HStack {
                    Text("Bradykardie")
                    Spacer()
                    Text("< \(Int(engine.config.bradycardiaBPM.rounded())) bpm")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Stepper(
                value: $engine.config.tachycardiaBPM,
                in: 80...200,
                step: 5
            ) {
                HStack {
                    Text("Tachykardie")
                    Spacer()
                    Text("> \(Int(engine.config.tachycardiaBPM.rounded())) bpm")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Stepper(
                value: $engine.config.pauseSeconds,
                in: 1.5...5.0,
                step: 0.1
            ) {
                HStack {
                    Text("Pause")
                    Spacer()
                    Text(String(format: "> %.1f s", engine.config.pauseSeconds))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } header: {
            Text("Grenzwerte")
        } footer: {
            Text("Änderungen wirken sofort auf die laufende Analyse. Im Aktivitätsmodus werden Tachykardie-Hinweise automatisch unterdrückt.")
        }
    }

    // MARK: - Notifications

    private var notificationsSection: some View {
        Section {
            Toggle("Hinweise bei AF-Verdacht & Pausen", isOn: $engine.alertsEnabled)
        } header: {
            Text("Mitteilungen")
        } footer: {
            Text("Sendet eine lokale Mitteilung bei Vorhofflimmern-Verdacht oder längeren Pausen.")
        }
    }

    // MARK: - SideStore Note

    private var sideStoreSection: some View {
        Section("SideStore & Aktualisierung") {
            VStack(alignment: .leading, spacing: 6) {
                Label("Automatisches Refresh alle 7 Tage", systemImage: "arrow.triangle.2.circlepath.circle")
                    .font(.subheadline.weight(.semibold))
                Text("Bei Installation über SideStore läuft die Signatur nach 7 Tagen ab. Halte LocalDevVPN aktiv oder aktualisiere die App rechtzeitig in SideStore, damit sie weiterhin startet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - About & Disclaimer

    private var aboutSection: some View {
        Section("Über & Haftungsausschluss") {
            HStack {
                Text("Version")
                Spacer()
                Text(appVersion)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Kein Medizinprodukt")
                    .font(.subheadline.bold())
                Text(DisclaimerCopy.fullText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
}
