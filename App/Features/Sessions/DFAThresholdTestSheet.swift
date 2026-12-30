import SwiftUI
import Charts
import H10Analysis

/// Guided progressive step/ramp test assistant for Polar H10 DFA-alpha1 threshold estimation (LT1 ≈ 0.75, LT2 ≈ 0.50).
struct DFAThresholdTestSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let engine = AppEngine.shared

    private static let savedResultKey = "h10.latestDFAThresholdTest"

    enum Phase {
        case setup
        case running
        case result
    }

    @State private var phase: Phase = .setup
    @State private var selectedSport: ActivityType = .running
    @State private var stepDurationMinutes: Int = 3
    @State private var totalSteps: Int = 6
    @State private var voicePromptsEnabled: Bool = true

    @State private var currentStep: Int = 1
    @State private var stepElapsedSec: Int = 0
    @State private var totalElapsedSec: Int = 0
    @State private var samples: [WorkoutAnalytics.DFAThresholdSample] = []
    @State private var latestDFAResult: WorkoutAnalytics.DFAResult?
    @State private var testResult: WorkoutAnalytics.DFAThresholdTestResult?
    @State private var savedLastResult: WorkoutAnalytics.DFAThresholdTestResult?
    @State private var statusNote: String?
    @State private var proposalRejectionReason: String?
    @State private var proposalActionMessage: String?
    @State private var showCancelConfirmation: Bool = false

    @State private var timer: Timer?
    @State private var testStartDate: Date?
    @State private var stepStartDate: Date?
    @State private var lastSampleAt: Date = .distantPast

    private let stepDescriptions: [String] = [
        "Stufe 1: Sehr locker einrollen / einlaufen",
        "Stufe 2: Lockeres Grundlagentempo (Nasenatmung)",
        "Stufe 3: Zügiges aerobes Tempo (nahe LT1)",
        "Stufe 4: Moderat-flott (Übergangsbereich)",
        "Stufe 5: Anspruchsvolles Schwellentempo (nahe LT2)",
        "Stufe 6: Hart (oberhalb LT2 – kontrolliert halten)",
        "Stufe 7: Sehr hart (Abschlussstufe)"
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch phase {
                    case .setup:
                        setupContent
                    case .running:
                        runningContent
                    case .result:
                        resultContent
                    }
                }
                .ipadReadableContainer(maxWidth: 720)
                .padding()
            }
            .background(AppThemeManager.shared.screenBackground)
            .navigationTitle("DFA-α1 Schwellentest")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(phase == .running)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(phase == .running ? "Abbrechen" : "Schließen") {
                        if phase == .running {
                            showCancelConfirmation = true
                        } else {
                            stopTimer()
                            dismiss()
                        }
                    }
                }
            }
            .alert("Schwellentest abbrechen?", isPresented: $showCancelConfirmation) {
                Button("Weiter testen", role: .cancel) {}
                Button("Abbrechen", role: .destructive) {
                    stopTimer()
                    UIApplication.shared.isIdleTimerDisabled = false
                    dismiss()
                }
            } message: {
                Text("Die bisher gesammelten Messpunkte dieses Tests gehen verloren.")
            }
            .onAppear {
                loadSavedResult()
            }
            .onDisappear {
                stopTimer()
                UIApplication.shared.isIdleTimerDisabled = false
            }
            .onChange(of: phase) { _, newPhase in
                UIApplication.shared.isIdleTimerDisabled = (newPhase == .running)
            }
        }
    }

    // MARK: - Setup Phase

    private var setupContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                AppSectionHeader(
                    title: "Geführter LT1 / LT2 Rampentest",
                    icon: "gauge.with.dots.needle.67percent",
                    color: .orange,
                    subtitle: "Bestimmt deine aerobe (α1 ≈ 0,75) & anaerobe (α1 ≈ 0,50) Schwelle"
                )
                Text("Steigere das Tempo in gleichmäßigen Stufen (ohne Sprints/Stopps). Der Polar H10 misst alle 15 Sekunden deinen DFA-α1-Wert mit strengem 5-%-Artefaktfilter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .appHeroCard(gradient: AppTheme.activityGradient, accent: .orange)

            if engine.connection != .connected {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Bitte verbinde zuerst deinen Polar H10 Brustgurt (gut anfeuchten für < 5 % Artefakte).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .appCard(accent: .orange, padding: 12)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Sportart")
                        .font(.subheadline)
                    Spacer()
                    Picker("Sportart", selection: $selectedSport) {
                        Text("Laufen").tag(ActivityType.running)
                        Text("Radfahren").tag(ActivityType.cycling)
                        Text("Indoor-Rad").tag(ActivityType.indoorCycling)
                    }
                    .pickerStyle(.menu)
                }

                Divider()

                HStack {
                    Text("Stufenlänge")
                        .font(.subheadline)
                    Spacer()
                    Picker("Stufenlänge", selection: $stepDurationMinutes) {
                        Text("2 Min.").tag(2)
                        Text("3 Min. (Empf.)").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 220)
                }

                Divider()

                Stepper("Stufenanzahl: \(totalSteps) (\(totalSteps * stepDurationMinutes) Min.)", value: $totalSteps, in: 4...7)
                    .font(.subheadline)

                Divider()

                Toggle("Sprachhinweis bei Stufenwechsel", isOn: $voicePromptsEnabled)
                    .font(.subheadline)
                    .tint(.orange)
            }
            .appCard()

            Button {
                startTest()
            } label: {
                Label("Schwellentest jetzt starten", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(engine.connection != .connected || engine.activeSession != nil || engine.activeActivity != nil)

            if let prev = savedLastResult {
                VStack(alignment: .leading, spacing: 10) {
                    AppSectionHeader(
                        title: "Letzter gespeicherter Test",
                        icon: "clock.arrow.circlepath",
                        color: .teal,
                        subtitle: "\(AppFormatters.shortDateTime(prev.date)) · \(prev.activityType.displayName)"
                    )
                    HStack(spacing: 10) {
                        AppMetricTile(
                            title: "LT1 (α1 = 0,75)",
                            value: prev.lt1HeartRateBPM.map { "\($0) bpm" } ?? "–",
                            icon: "gauge.with.dots.needle.33percent",
                            color: .green
                        )
                        AppMetricTile(
                            title: "LT2 (α1 = 0,50)",
                            value: prev.lt2HeartRateBPM.map { "\($0) bpm" } ?? "–",
                            icon: "flame.fill",
                            color: .orange
                        )
                    }
                    HStack(spacing: 12) {
                        Button("Auswertung ansehen") {
                            testResult = prev
                            proposalRejectionReason = nil
                            proposalActionMessage = nil
                            phase = .result
                        }
                        .font(.caption.weight(.semibold))

                        Spacer()

                        Button {
                            recalculateSavedResult(prev)
                        } label: {
                            Label("Neu berechnen", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.teal)
                        .controlSize(.small)
                    }
                }
                .appCard()
            }
        }
    }

    // MARK: - Running Phase

    private var runningContent: some View {
        let stepTotalSec = stepDurationMinutes * 60
        let remainingSec = max(0, stepTotalSec - stepElapsedSec)
        let desc = stepDescriptions[min(stepDescriptions.count - 1, max(0, currentStep - 1))]

        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    AppBadgePill(text: "Stufe \(currentStep) / \(totalSteps)", color: .orange)
                    Spacer()
                    Text("Gesamt \(AppFormatters.timer(seconds: Double(totalElapsedSec)))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Text(desc)
                    .font(.headline)

                Text(AppFormatters.timer(seconds: Double(remainingSec)))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, alignment: .center)

                ProgressView(value: Double(stepElapsedSec), total: Double(max(1, stepTotalSec)))
                    .tint(.orange)
            }
            .appHeroCard(gradient: AppTheme.activityGradient, accent: .orange)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                AppMetricTile(
                    title: "Herzfrequenz",
                    value: engine.heartRate.map { "\($0) bpm" } ?? "–",
                    icon: "heart.fill",
                    color: .red
                )
                let dfaVal = latestDFAResult?.alpha1
                let dfaColor: Color = dfaVal.map { $0 >= 0.75 ? .green : ($0 >= 0.50 ? .orange : .red) } ?? .secondary
                AppMetricTile(
                    title: "Live DFA-α1",
                    value: dfaVal.map { String(format: "%.2f", $0).replacingOccurrences(of: ".", with: ",") } ?? "Sammelt…",
                    icon: "waveform.path.ecg",
                    color: dfaColor
                )
                let artText = latestDFAResult.map { String(format: "%.1f %%", $0.artifactFraction * 100.0).replacingOccurrences(of: ".", with: ",") } ?? "–"
                AppMetricTile(
                    title: "Artefakte",
                    value: artText,
                    icon: "checkmark.shield.fill",
                    color: (latestDFAResult?.artifactFraction ?? 0) <= 0.03 ? .green : .orange,
                    subtitle: "\(samples.count) Messpunkte"
                )
            }

            if samples.count >= 2 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Live-Kurve (DFA-α1 über Puls)")
                        .font(.subheadline.weight(.semibold))
                    thresholdScatterChart(samples: samples, result: nil)
                }
                .appCard()
            } else {
                Text("Die ersten sauberen DFA-α1-Messpunkte erscheinen nach ca. 60–90 Sekunden gleichmäßiger Bewegung (≥ 100 saubere Herzschläge).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .appCard(padding: 12)
            }

            if let note = statusNote {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 12) {
                if currentStep < totalSteps {
                    Button {
                        advanceStep()
                    } label: {
                        Label("Nächste Stufe", systemImage: "forward.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                }

                Button {
                    finishAndEvaluate()
                } label: {
                    Label("Test auswerten", systemImage: "checkmark.circle.fill")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
        }
    }

    // MARK: - Result Phase

    @ViewBuilder
    private var resultContent: some View {
        if let res = testResult {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    AppSectionHeader(
                        title: "Schwellentest-Ergebnis",
                        icon: "checkmark.seal.fill",
                        color: .green,
                        subtitle: "\(res.sampleCount) saubere Messpunkte · R² = \(String(format: "%.2f", res.rSquared).replacingOccurrences(of: ".", with: ","))"
                    )

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        AppMetricTile(
                            title: "Aerobe Schwelle (LT1)",
                            value: res.lt1HeartRateBPM.map { "\($0) bpm" } ?? "Nicht erreicht",
                            icon: "gauge.with.dots.needle.33percent",
                            color: .green,
                            subtitle: "bei DFA-α1 = 0,75"
                        )
                        AppMetricTile(
                            title: "Anaerobe Schwelle (LT2)",
                            value: res.lt2HeartRateBPM.map { "\($0) bpm" } ?? "Nicht erreicht",
                            icon: "flame.fill",
                            color: .orange,
                            subtitle: "bei DFA-α1 = 0,50"
                        )
                    }
                }
                .appHeroCard(gradient: AppTheme.trendsGradient, accent: .green)

                if let proposal = engine.pendingThresholdProposal {
                    ThresholdZoneProposalCard(
                        proposal: proposal,
                        currentConfig: engine.activeZoneConfiguration,
                        onAccept: {
                            _ = engine.acceptPendingThresholdProposal(recalculateExistingActivities: false)
                            proposalActionMessage = "Physiologische Zonen (LT1 \(proposal.anchors.lt1BPM) / LT2 \(proposal.anchors.lt2BPM) bpm) wurden übernommen."
                        },
                        onDecline: {
                            engine.declinePendingThresholdProposal()
                            proposalActionMessage = "Vorschlag abgelehnt – deine bisherigen Trainingszonen bleiben unverändert."
                        }
                    )
                } else if let actionMsg = proposalActionMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(actionMsg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                } else if let reason = proposalRejectionReason {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(.orange)
                        Text("Keine Zonen-Anpassung vorgeschlagen: \(reason)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("DFA-α1 vs. Herzfrequenz (Regression)")
                        .font(.headline)
                    Text("Regression im linearen Übergangsbereich (α1 = 0,35–1,05), damit hohe Anfangsplateaus die Schwellen nicht nach oben verzerren.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    thresholdScatterChart(samples: res.samples, result: res)
                }
                .appCard()

                HStack(spacing: 12) {
                    Button {
                        recalculateSavedResult(res)
                    } label: {
                        Label("Neu berechnen", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(.teal)

                    Button {
                        phase = .setup
                    } label: {
                        Label("Neuen Test starten", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                }
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("Noch nicht genug auswertbare Daten")
                    .font(.headline)
                Text("Für eine valide Regression braucht der Test mindestens 4 saubere Messpunkte (< 5 % Artefakte) über mindestens 12 bpm Pulsanstieg mit abfallendem DFA-α1.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Zurück") {
                    phase = .setup
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            }
            .frame(maxWidth: .infinity)
            .appCard()
        }
    }

    private func thresholdScatterChart(
        samples: [WorkoutAnalytics.DFAThresholdSample],
        result: WorkoutAnalytics.DFAThresholdTestResult?
    ) -> some View {
        let hrs = samples.map(\.heartRate).filter(\.isFinite)
        let minHR = min(215.0, max(70.0, (hrs.min() ?? 100.0) - 8.0))
        let maxHR = min(235.0, max(minHR + 15.0, (hrs.max() ?? 180.0) + 8.0))

        return Chart {
            RuleMark(y: .value("LT1", 0.75))
                .foregroundStyle(.green.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                .annotation(position: .top, alignment: .trailing) {
                    Text("LT1 (0,75)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }

            RuleMark(y: .value("LT2", 0.50))
                .foregroundStyle(.orange.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                .annotation(position: .bottom, alignment: .trailing) {
                    Text("LT2 (0,50)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }

            ForEach(samples) { pt in
                PointMark(
                    x: .value("Puls", pt.heartRate),
                    y: .value("DFA-α1", pt.dfaAlpha1)
                )
                .foregroundStyle(pt.dfaAlpha1 >= 0.75 ? .green : (pt.dfaAlpha1 >= 0.50 ? .orange : .red))
                .symbolSize(45)
            }

            if let res = result {
                let yStart = min(1.8, max(0.2, res.intercept + res.slope * minHR))
                let yEnd = min(1.8, max(0.2, res.intercept + res.slope * maxHR))
                LineMark(x: .value("Puls", minHR), y: .value("Trend", yStart))
                    .foregroundStyle(.indigo)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                LineMark(x: .value("Puls", maxHR), y: .value("Trend", yEnd))
                    .foregroundStyle(.indigo)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
        }
        .chartXScale(domain: minHR...maxHR)
        .chartYScale(domain: 0.2...1.5)
        .frame(height: 190)
    }

    // MARK: - Test Control

    private func startTest() {
        guard engine.activeSession == nil, engine.activeActivity == nil else {
            statusNote = "Bitte zuerst die laufende Aufzeichnung beenden."
            return
        }
        let now = Date()
        currentStep = 1
        stepElapsedSec = 0
        totalElapsedSec = 0
        samples = []
        latestDFAResult = nil
        testResult = nil
        statusNote = nil
        testStartDate = now
        stepStartDate = now
        lastSampleAt = now
        phase = .running

        if voicePromptsEnabled {
            engine.speakCoachAnnouncement("Schwellentest gestartet. Stufe 1: Sehr locker beginnen.")
        }

        stopTimer()
        let newTimer = Timer(timeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                tick()
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func tick() {
        guard phase == .running else { return }
        let now = Date()
        if let testStart = testStartDate {
            totalElapsedSec = max(0, Int(now.timeIntervalSince(testStart)))
        }
        if let stepStart = stepStartDate {
            stepElapsedSec = max(0, Int(now.timeIntervalSince(stepStart)))
        }

        if now.timeIntervalSince(lastSampleAt) >= 15.0 {
            lastSampleAt = now
            sampleDFA(at: now)
        }

        if stepElapsedSec >= stepDurationMinutes * 60 {
            if currentStep < totalSteps {
                advanceStep()
            } else {
                finishAndEvaluate()
            }
        }
    }

    private func advanceStep() {
        currentStep += 1
        stepStartDate = Date()
        stepElapsedSec = 0
        if voicePromptsEnabled {
            engine.speakCoachAnnouncement("Stufe \(currentStep) von \(totalSteps). Tempo jetzt leicht erhöhen.")
        }
    }

    private func sampleDFA(at now: Date) {
        // Wait for step-change settling so the 120-s RR window reflects the current step instead of
        // mixing the previous (easier) step with the new higher heart rate.
        let minStepSettleSec = 60
        if stepElapsedSec < minStepSettleSec || totalElapsedSec < 60 {
            let remaining = max(0, minStepSettleSec - stepElapsedSec)
            if currentStep >= 2 && remaining > 0 {
                statusNote = "Einschwingphase nach Stufenwechsel (noch \(remaining) s) – Messpunkt wird danach erfasst."
            }
            return
        }

        let rrHistory = engine.rrHistory
        guard let anchorT = rrHistory.last?.t else { return }
        let cutoff = anchorT - 120.0
        let cleanWindowRRs = rrHistory
            .filter { $0.t >= cutoff }
            .map(\.ms)
            .filter { $0.isFinite && $0 >= RRFiltering.minPhysiologicalRRMs && $0 <= RRFiltering.maxPhysiologicalRRMs }
        guard !cleanWindowRRs.isEmpty else { return }

        // Pair DFA-alpha1 with the exact mean HR of the same 120-s RR window (not instantaneous HR).
        let meanRRMs = cleanWindowRRs.reduce(0.0, +) / Double(cleanWindowRRs.count)
        guard meanRRMs.isFinite, meanRRMs > 0 else { return }
        let windowMeanHR = 60_000.0 / meanRRMs

        if let res = WorkoutAnalytics.computeDFAResult(rrMs: cleanWindowRRs) {
            latestDFAResult = res
            if windowMeanHR >= 70.0 && windowMeanHR <= 235.0 {
                let sample = WorkoutAnalytics.DFAThresholdSample(
                    timestamp: now.timeIntervalSince1970,
                    stepIndex: currentStep,
                    heartRate: windowMeanHR,
                    dfaAlpha1: res.alpha1,
                    artifactFraction: res.artifactFraction,
                    rSquared: res.rSquared
                )
                samples.append(sample)
                statusNote = nil
            }
        } else if totalElapsedSec >= 90 {
            statusNote = "Aktuelles Fenster verworfen (> 5 % Artefakte oder < 100 Schläge) – Gurt prüfen & gleichmäßig weiterlaufen."
        }
    }

    private func recalculateSavedResult(_ existing: WorkoutAnalytics.DFAThresholdTestResult) {
        proposalRejectionReason = nil
        proposalActionMessage = nil
        guard let recalculated = WorkoutAnalytics.computeThresholdTestResult(
            samples: existing.samples,
            activityType: existing.activityType,
            date: existing.date
        ) else {
            proposalRejectionReason = "Nicht genug saubere Messpunkte für eine Neuberechnung."
            testResult = existing
            phase = .result
            return
        }
        testResult = recalculated
        savedLastResult = recalculated
        if let data = try? JSONEncoder().encode(recalculated) {
            UserDefaults.standard.set(data, forKey: Self.savedResultKey)
        }
        let eval = engine.submitThresholdTestForProposal(recalculated)
        if case .failure(let err) = eval {
            proposalRejectionReason = err.localizedReason
        } else {
            proposalActionMessage = "Mit dem linearen Übergangsbereich (α1 = 0,35–1,05) neu berechnet."
        }
        phase = .result
    }

    private func finishAndEvaluate() {
        stopTimer()
        proposalRejectionReason = nil
        proposalActionMessage = nil
        if let res = WorkoutAnalytics.computeThresholdTestResult(
            samples: samples,
            activityType: selectedSport
        ) {
            testResult = res
            savedLastResult = res
            if let data = try? JSONEncoder().encode(res) {
                UserDefaults.standard.set(data, forKey: Self.savedResultKey)
            }
            let eval = engine.submitThresholdTestForProposal(res)
            if case .failure(let err) = eval {
                proposalRejectionReason = err.localizedReason
            }
            if voicePromptsEnabled, let lt1 = res.lt1HeartRateBPM {
                engine.speakCoachAnnouncement("Schwellentest beendet. Deine aerobe Schwelle liegt bei \(lt1) Schlägen pro Minute.")
            }
        } else {
            testResult = nil
        }
        phase = .result
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func loadSavedResult() {
        if let data = UserDefaults.standard.data(forKey: Self.savedResultKey),
           let decoded = try? JSONDecoder().decode(WorkoutAnalytics.DFAThresholdTestResult.self, from: data) {
            savedLastResult = decoded
        }
    }
}
