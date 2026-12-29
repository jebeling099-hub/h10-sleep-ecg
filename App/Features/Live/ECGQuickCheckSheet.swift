import SwiftUI
import H10Analysis

/// Guided 30-second resting 1-lead ECG check using the Polar H10 (130 Hz).
/// Guides the user through preparation, records 30 s with live strip, computes HR/RMSSD/ectopy,
/// renders a zoomable 30 s strip, and lets the user run multimodal Gemini ECG image analysis.
struct ECGQuickCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var engine = AppEngine.shared

    private enum Phase {
        case ready
        case countdown(Int)
        case recording(remaining: Double)
        case completed(QuickCheckSummary)
    }

    private struct QuickCheckSummary {
        let snippet: ECGSnippet
        let avgHR: Double?
        let minHR: Double?
        let maxHR: Double?
        let rmssd: Double?
        let beatCount: Int
        let vesCount: Int
        let svesCount: Int
        let impressionTitle: String
        let impressionDetail: String
        let impressionColor: Color
    }

    @State private var phase: Phase = .ready
    @State private var timerTask: Task<Void, Never>?
    @State private var gain: ECGGain = .standard10
    @State private var aiContext: AIAnalysisContext?
    @State private var temporarilyEnabledECG = false
    @State private var hapticStartTrigger = 0
    @State private var hapticCompleteTrigger = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch phase {
                    case .ready:
                        readyView
                    case let .countdown(sec):
                        countdownView(sec)
                    case let .recording(remaining):
                        recordingView(remaining: remaining)
                    case let .completed(summary):
                        completedView(summary)
                    }
                }
                .padding()
            }
            .background(AppTheme.screenBackground)
            .navigationTitle("30-s-EKG-Ruhecheck")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") {
                        cleanup()
                        dismiss()
                    }
                }
            }
            .sheet(item: $aiContext) { ctx in
                AIAnalysisSheet(context: ctx)
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: hapticStartTrigger)
            .sensoryFeedback(.success, trigger: hapticCompleteTrigger)
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase != .active {
                    switch phase {
                    case .countdown, .recording:
                        cleanup()
                        phase = .ready
                    case .ready, .completed:
                        break
                    }
                }
            }
            .onDisappear {
                cleanup()
            }
        }
    }

    // MARK: - Ready

    private var readyView: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.largeTitle)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Geführter 30-Sekunden-Check")
                        .font(.headline)
                    Text("130 Hz Polar H10 · 1-Kanal-Ruhe-EKG")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("Ruhig hinsetzen, Rücken anlehnen & Arme entspannen.", systemImage: "figure.seated.side")
                Label("Gleichmäßig und ruhig atmen, nicht sprechen.", systemImage: "lungs.fill")
                Label("Signalqualität: \(engine.signalQuality.displayName)", systemImage: engine.signalQuality.iconName)
                    .foregroundStyle(engine.signalQuality.color)
            }
            .font(.subheadline)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if engine.connection != .connected {
                Label("Bitte zuerst deinen Polar H10 verbinden.", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if !engine.isECGStreamEnabled {
                Label("130-Hz-EKG wird für den Check automatisch aktiviert.", systemImage: "bolt.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                startCheck()
            } label: {
                Label("30-Sekunden-Check starten", systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(engine.connection != .connected)
        }
    }

    // MARK: - Countdown

    private func countdownView(_ sec: Int) -> some View {
        VStack(spacing: 20) {
            Text("Ruhig sitzen & entspannen…")
                .font(.headline)
                .foregroundStyle(.secondary)

            Text("\(sec)")
                .font(.system(size: 76, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.red)
                .contentTransition(.numericText())
                .animation(.spring(duration: 0.35), value: sec)

            Text("Aufzeichnung startet gleich automatisch.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    // MARK: - Recording

    private func recordingView(remaining: Double) -> some View {
        let progress = min(1.0, max(0.0, (30.0 - remaining) / 30.0))

        return VStack(spacing: 16) {
            HStack {
                ZStack {
                    Circle()
                        .stroke(Color.red.opacity(0.2), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: CGFloat(progress))
                        .stroke(Color.red, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(ceil(remaining))) s")
                        .font(.headline.monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(.spring(duration: 0.35), value: Int(ceil(remaining)))
                }
                .frame(width: 68, height: 68)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Aufzeichnung läuft…")
                        .font(.headline)
                    Text("Ruhig bleiben · Signal: \(engine.signalQuality.displayName)")
                        .font(.caption)
                        .foregroundStyle(engine.signalQuality.color)
                }

                Spacer()

                if let hr = engine.heartRate {
                    VStack(alignment: .trailing) {
                        Text("\(hr)")
                            .font(.title.bold().monospacedDigit())
                            .foregroundStyle(.red)
                        Text("bpm")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            GeometryReader { geo in
                let windowSeconds = max(1.5, Double(max(120.0, geo.size.width) / 4.0) / ECGPaperCanvas.mmPerSecond)
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
                    let samples = engine.ecgWindow(seconds: windowSeconds)
                    let endT = samples.last?.t ?? Date().timeIntervalSince1970
                    let startT = endT - windowSeconds
                    ECGPaperCanvas(
                        samples: samples,
                        beats: engine.recentBeats.filter { $0.t >= startT && $0.t <= endT },
                        startTime: startT,
                        durationSeconds: windowSeconds,
                        gain: gain,
                        pointsPerMM: 4.0,
                        horizontalZoom: 1.0,
                        showRRIntervals: true
                    )
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                }
            }
            .frame(height: 190)

            Button("Abbrechen", role: .destructive) {
                cleanup()
                phase = .ready
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
    }

    // MARK: - Completed

    private func completedView(_ summary: QuickCheckSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label(summary.impressionTitle, systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(summary.impressionColor)
                Text(summary.impressionDetail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                tile("Ø Puls", summary.avgHR.map { "\(Int($0.rounded())) bpm" } ?? "–", .red)
                tile("RMSSD (30 s)", summary.rmssd.map { "\(Int($0.rounded())) ms" } ?? "–", .green)
                tile("Schläge", "\(summary.beatCount)", .indigo)
                tile("VES / SVES", "\(summary.vesCount) / \(summary.svesCount)", (summary.vesCount + summary.svesCount) > 0 ? .orange : .secondary)
            }

            let canRunAI = summary.beatCount >= 10 && !summary.snippet.samplesUV.isEmpty

            Button {
                let png = ECGSnippetRenderer.renderPNG(snippet: summary.snippet, maxDurationSeconds: 12.0)
                let dataText = """
                === 30-SEKUNDEN-EKG-RUHECHECK (Polar H10, 130 Hz) ===
                Eindruck: \(summary.impressionTitle)
                Ø HF: \(summary.avgHR.map { "\(Int($0.rounded())) bpm" } ?? "–") | Min: \(summary.minHR.map { "\(Int($0.rounded())) bpm" } ?? "–") | Max: \(summary.maxHR.map { "\(Int($0.rounded())) bpm" } ?? "–")
                RMSSD (paar-maskiert): \(summary.rmssd.map { "\(Int($0.rounded())) ms" } ?? "–")
                Erkannte Schläge: \(summary.beatCount) | VES: \(summary.vesCount) | SVES: \(summary.svesCount)
                """
                aiContext = AIAnalysisContext(
                    title: "KI-EKG-Check (Visuell)",
                    subtitle: "30-s-Ruhe-EKG",
                    dataSummary: dataText,
                    initialPrompt: "Beurteile diesen 30-Sekunden-Ruhe-EKG-Check anhand der Kennzahlen und des beigefügten EKG-Bildes (25 mm/s, 10 mm/mV): 1) Grundrhythmus & P-Wellen/QRS-Eindruck, 2) Herzfrequenz & HRV-Einordnung, 3) Eventuelle Extrasystolen oder Artefakte.",
                    quickQuestions: [
                        "Sieht der Rhythmus nach Sinusrhythmus aus?",
                        "Wie bewertest du meine 30-s-RMSSD?",
                        "Gibt es sichtbare Artefakte im Streifen?"
                    ],
                    imagePNGData: png
                )
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mit Gemini KI (inkl. EKG-Bild) auswerten")
                            .font(.subheadline.weight(.semibold))
                        Text(canRunAI
                             ? "Multimodale Prüfung des EKG-Streifens & Rückfragen"
                             : "Mind. 10 saubere Schläge & EKG-Signal erforderlich")
                            .font(.caption2)
                            .opacity(0.85)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                }
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(canRunAI ? Color.indigo : Color.secondary.opacity(0.35), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(!canRunAI)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("30-Sekunden-EKG-Streifen")
                        .font(.headline)
                    Spacer()
                    Picker("Verstärkung", selection: $gain) {
                        ForEach(ECGGain.allCases) { g in
                            Text("\(Int(g.mmPerMV)) mm").tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 190)
                }

                ZoomableECGSnippetView(snippet: summary.snippet, gain: gain, height: 220)
                Text("Horizontal wischen & Pinch-to-Zoom für den kompletten 30-Sekunden-Streifen.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))

            Button {
                phase = .ready
            } label: {
                Label("Neuen 30-s-Check starten", systemImage: "arrow.clockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Text(DisclaimerCopy.shortNotice)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func tile(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Logic

    private func startCheck() {
        cleanup()
        hapticStartTrigger += 1
        if !engine.isECGStreamEnabled {
            temporarilyEnabledECG = true
            engine.isECGStreamEnabled = true
        }

        timerTask = Task { @MainActor in
            for sec in stride(from: 3, through: 1, by: -1) {
                if Task.isCancelled { return }
                phase = .countdown(sec)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }

            let startDate = Date()
            while !Task.isCancelled {
                if engine.connection != .connected {
                    cleanup()
                    phase = .ready
                    return
                }
                let elapsed = Date().timeIntervalSince(startDate)
                let rem = max(0.0, 30.0 - elapsed)
                phase = .recording(remaining: rem)
                if rem <= 0.05 { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard !Task.isCancelled else { return }

            let summary = buildSummary(recordingStart: startDate.timeIntervalSince1970)
            if temporarilyEnabledECG {
                temporarilyEnabledECG = false
                engine.isECGStreamEnabled = false
            }
            hapticCompleteTrigger += 1
            phase = .completed(summary)
        }
    }

    private func buildSummary(recordingStart: Timestamp) -> QuickCheckSummary {
        // Strictly restrict samples & beats to the active 30-s window so a stalled/no-contact
        // ECG stream never presents stale pre-check data as a freshly recorded check.
        let minTimestamp = recordingStart - 0.5
        let samples = engine.ecgWindow(seconds: 32.0).filter { $0.t >= minTimestamp }
        let startT = samples.first?.t ?? recordingStart
        let endT = samples.last?.t ?? Date().timeIntervalSince1970
        let beats = engine.recentBeats.filter { $0.t >= minTimestamp && $0.t >= startT && $0.t <= endT }

        // Exclude non-normal beats (.artifact, .ves, .sves) from NN validity mask so ectopics never inflate 30-s RMSSD
        let beatsWithRR = beats.compactMap { b -> (rr: Double, isNormal: Bool)? in
            guard let rr = b.rrMs, rr.isFinite, rr > 0 else { return nil }
            return (rr, b.cls == .normal)
        }
        let rrs = beatsWithRR.map(\.rr)
        var valid = RRFiltering.validityFlags(for: rrs)
        for i in 0..<beatsWithRR.count where !beatsWithRR[i].isNormal {
            valid[i] = false
        }
        let stats = RRFiltering.hrStats(rrs: rrs, valid: valid)
        let rmssd = RRFiltering.pairMaskedRMSSD(rrs: rrs, valid: valid, epochSeconds: 30.0)
        let validRRs = zip(rrs, valid).compactMap { $0.1 ? $0.0 : nil }
        let maxHR = validRRs.min().map { 60_000.0 / $0 }

        let vesCount = beats.filter { $0.cls == .ves }.count
        let svesCount = beats.filter { $0.cls == .sves }.count

        let title: String
        let detail: String
        let color: Color
        if samples.isEmpty || beats.count < 10 {
            title = "Unzureichendes Signal"
            detail = "Es wurden zu wenige saubere Schläge erfasst. Bitte Elektroden anfeuchten und erneut messen."
            color = .orange
        } else if vesCount == 0 && svesCount == 0 {
            title = "Regelmäßiger Grundrhythmus"
            detail = "Keine Extrasystolen im 30-Sekunden-Ruhefenster erkannt."
            color = .green
        } else {
            title = "Extrasystolen im 30-s-Fenster"
            detail = "Es wurden \(vesCount) VES und \(svesCount) SVES markiert. Prüfe den Streifen unten oder per KI-Bildanalyse."
            color = .orange
        }

        let snippet = ECGSnippet(
            start: startT,
            sampleRate: engine.config.ecgSampleRate,
            samplesUV: samples.map(\.uV),
            beats: beats
        )

        return QuickCheckSummary(
            snippet: snippet,
            avgHR: stats.meanHR,
            minHR: stats.minHR,
            maxHR: maxHR,
            rmssd: rmssd,
            beatCount: beats.count,
            vesCount: vesCount,
            svesCount: svesCount,
            impressionTitle: title,
            impressionDetail: detail,
            impressionColor: color
        )
    }

    private func cleanup() {
        timerTask?.cancel()
        timerTask = nil
        if temporarilyEnabledECG {
            temporarilyEnabledECG = false
            engine.isECGStreamEnabled = false
        }
    }
}
