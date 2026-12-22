import SwiftUI
import H10Analysis

struct LiveView: View {
    private let engine = AppEngine.shared
    @State private var gain: ECGGain = .standard10

    // Live zoom state
    @State private var liveZoom: CGFloat = 1.0
    @GestureState private var liveGestureZoom: CGFloat = 1.0

    // Pause snapshot state
    @State private var isPaused = false
    @State private var pausedSamples: [ECGSample] = []
    @State private var pausedBeats: [Beat] = []
    @State private var pausedStartTime: Timestamp = 0
    @State private var pausedDuration: Double = 10.0
    @State private var pausedHR: Int?
    @State private var pausedRR: Double?
    @State private var pausedRMSSD: Double?
    @State private var showPowerSheet = false
    @State private var showECGQuickCheck = false

    private let pointsPerMM: CGFloat = 4.0

    private var effectiveLiveZoom: CGFloat {
        min(3.0, max(0.5, liveZoom * liveGestureZoom))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    headerCard
                    bannersSection
                    ecgSection
                    HRVPanelView(hrv: engine.hrv, rrHistory: engine.rrHistory)
                    todayCountsCard
                }
                .ipadReadableContainer()
                .padding()
            }
            .navigationTitle("Live & EKG")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                AppToolbarUtilities()
            }
            .background(Color(.systemGroupedBackground))
            .sheet(isPresented: $showPowerSheet) {
                SensorPowerSheet()
            }
            .sheet(isPresented: $showECGQuickCheck) {
                ECGQuickCheckSheet()
            }
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 10, height: 10)
                    Text(engine.connection.displayName)
                        .font(.subheadline.weight(.semibold))
                }

                Spacer()

                if let name = engine.deviceName {
                    Text(name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if engine.preciseBatteryPercent != nil || engine.batteryLevel != nil || engine.sensorCurrentDrawMA > 0 {
                    Button {
                        showPowerSheet = true
                    } label: {
                        powerStatusPill
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack(alignment: .center, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "heart.fill")
                        .font(.title2)
                        .foregroundStyle(engine.heartRate != nil ? .red : .secondary)
                    Text(engine.heartRate.map { "\($0)" } ?? "–")
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("bpm")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: engine.signalQuality.iconName)
                            .foregroundStyle(engine.signalQuality.color)
                        Text(engine.signalQuality.displayName)
                            .font(.subheadline.weight(.medium))
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "lungs.fill")
                            .foregroundStyle(.teal)
                        Text(AppFormatters.value(engine.respirationRate, decimals: 0, unit: "/min"))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !engine.connection.isActiveOrBusy {
                Button {
                    engine.connect()
                } label: {
                    Label("Polar H10 verbinden", systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .appHeroCard(gradient: AppTheme.liveGradient, accent: .red)
    }

    private var powerStatusPill: some View {
        let pct = engine.preciseBatteryPercent ?? engine.batteryLevel.map { Double($0) }
        let battColor: Color = {
            guard let pct else { return .secondary }
            if pct < 25 { return .red }
            if pct < 45 { return .orange }
            return .secondary
        }()
        let iconLevel = Int((pct ?? 0).rounded())
        let drawMA = engine.sensorCurrentDrawMA

        return HStack(spacing: 6) {
            if let pct {
                let text = String(format: "%.1f %%", pct).replacingOccurrences(of: ".", with: ",")
                Label(text, systemImage: UIStyle.batteryIconName(for: iconLevel))
                    .foregroundStyle(battColor)
            }
            if drawMA > 0 {
                let drawText = String(format: "%.1f mA", drawMA).replacingOccurrences(of: ".", with: ",")
                HStack(spacing: 2) {
                    Image(systemName: "bolt.fill")
                    Text(drawText)
                }
                .foregroundStyle(drawMA >= 1.0 ? .orange : .green)
            }
        }
        .font(.caption2.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
    }

    // MARK: - Banners

    @ViewBuilder
    private var bannersSection: some View {
        let sortedConditions = engine.ongoingConditions.sorted { $0.severityOrder < $1.severityOrder }
        if !sortedConditions.isEmpty {
            VStack(spacing: 8) {
                ForEach(sortedConditions, id: \.self) { condition in
                    HStack(spacing: 12) {
                        Image(systemName: condition.iconName)
                            .font(.title3)
                            .foregroundStyle(.white)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Aktiver Hinweis: \(condition.displayName)")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                            Text(condition.explanation)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(condition.color.gradient, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }

        if let latest = engine.latestEvent {
            HStack(spacing: 12) {
                Image(systemName: latest.type.iconName)
                    .font(.title3)
                    .foregroundStyle(latest.type.color)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Letztes Ereignis: \(latest.type.displayName)")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(AppFormatters.timeWithSeconds(Date(timeIntervalSince1970: latest.start)))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(latest.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(latest.type.color.opacity(0.35), lineWidth: 1)
            )
        }
    }

    // MARK: - Live / Paused ECG

    private var ecgStreamEnabledBinding: Binding<Bool> {
        Binding(
            get: { engine.isECGStreamEnabled },
            set: { newValue in
                engine.isECGStreamEnabled = newValue
                if !newValue {
                    isPaused = false
                    pausedSamples = []
                    pausedBeats = []
                }
            }
        )
    }

    private var ecgSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(!engine.isECGStreamEnabled ? "EKG (Stromsparmodus)" : (isPaused ? "EKG (Pausiert)" : "Live-EKG"))
                        .font(.headline)
                    if engine.isECGStreamEnabled {
                        Text("Pinch-to-Zoom · Doppeltipp = 1×")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                HStack(spacing: 12) {
                    Button {
                        showECGQuickCheck = true
                    } label: {
                        Label("30-s-Check", systemImage: "timer")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .disabled(engine.connection != .connected)

                    if engine.isECGStreamEnabled {
                        Button {
                            togglePause()
                        } label: {
                            Label(isPaused ? "Fortsetzen" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(isPaused ? .orange : .secondary)
                    }
                }
            }

            Toggle(isOn: ecgStreamEnabledBinding) {
                Label("130 Hz EKG", systemImage: engine.isECGStreamEnabled ? "waveform.path.ecg" : "leaf.fill")
                    .font(.subheadline.weight(.medium))
            }
            .tint(.red)

            if !engine.isECGStreamEnabled {
                VStack(spacing: 12) {
                    Image(systemName: "leaf.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.green)

                    Text("Stromsparmodus aktiv (1 Hz)")
                        .font(.headline)

                    Text("130-Hz-EKG am Polar H10 gestoppt. Puls, HRV, Pausen & AFib-RR-Analyse laufen sparsam weiter.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)

                    Button {
                        engine.isECGStreamEnabled = true
                    } label: {
                        Label("130-Hz-EKG einschalten", systemImage: "waveform.path.ecg")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity, minHeight: 190)
                .padding()
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            } else {
                HStack {
                    Text("Verstärkung")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Verstärkung", selection: $gain) {
                        ForEach(ECGGain.allCases) { option in
                            Text("\(Int(option.mmPerMV)) mm").tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }

                if isPaused {
                    ZStack(alignment: .topLeading) {
                        ZoomableECGSnippetView(
                            samples: pausedSamples,
                            beats: pausedBeats,
                            startTime: pausedStartTime,
                            durationSeconds: pausedDuration,
                            gain: gain,
                            height: 220,
                            pointsPerMM: pointsPerMM,
                            showPausedBadge: true,
                            initialScrollToEnd: true
                        )

                        ecgValuesOverlay(hr: pausedHR, rrMs: pausedRR, rmssd: pausedRMSSD)
                            .padding(8)
                    }
                } else {
                    ZStack {
                        GeometryReader { geo in
                            let width = max(120, geo.size.width)
                            let zoom = effectiveLiveZoom
                            let windowSeconds = max(1.5, Double(width / (pointsPerMM * zoom)) / ECGPaperCanvas.mmPerSecond)

                            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
                                let samples = engine.ecgWindow(seconds: windowSeconds)
                                if samples.isEmpty {
                                    ZStack {
                                        ECGPaperCanvas(
                                            samples: [],
                                            beats: [],
                                            startTime: 0,
                                            durationSeconds: windowSeconds,
                                            gain: gain,
                                            pointsPerMM: pointsPerMM,
                                            horizontalZoom: zoom,
                                            showRRIntervals: false
                                        )
                                        VStack(spacing: 8) {
                                            Image(systemName: "waveform.path.ecg")
                                                .font(.title2)
                                                .foregroundStyle(.secondary)
                                            Text(engine.ecgStatusMessage ?? "Keine Daten – Gurt anlegen und befeuchten")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.secondary)
                                                .multilineTextAlignment(.center)
                                                .padding(.horizontal)
                                        }
                                    }
                                } else {
                                    let endTime = samples.last?.t ?? Date().timeIntervalSince1970
                                    let startTime = endTime - windowSeconds
                                    ECGPaperCanvas(
                                        samples: samples,
                                        beats: engine.recentBeats,
                                        startTime: startTime,
                                        durationSeconds: windowSeconds,
                                        gain: gain,
                                        pointsPerMM: pointsPerMM,
                                        horizontalZoom: zoom,
                                        showRRIntervals: true
                                    )
                                }
                            }
                        }
                        .frame(height: 220)
                        .gesture(
                            MagnificationGesture()
                                .updating($liveGestureZoom) { value, state, _ in
                                    state = value
                                }
                                .onEnded { value in
                                    liveZoom = min(3.0, max(0.5, liveZoom * value))
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                liveZoom = 1.0
                            }
                        }

                        VStack {
                            HStack {
                                ecgValuesOverlay(
                                    hr: engine.heartRate,
                                    rrMs: engine.rrHistory.last?.ms,
                                    rmssd: engine.hrv?.rmssd60
                                )
                                Spacer()
                            }
                            Spacer()
                            HStack {
                                Spacer()
                                liveScaleOverlay
                            }
                        }
                        .padding(8)
                        .allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    )
                }

                HStack(spacing: 14) {
                    markerLegend(label: "V", title: "VES", color: .orange, textColor: .white)
                    markerLegend(label: "S", title: "SVES", color: .yellow, textColor: .black)
                    markerLegend(label: "A", title: "Artefakt", color: .gray, textColor: .white)
                    Spacer()
                    if isPaused {
                        Text("Analyse läuft im Hintergrund weiter")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption)
            }
        }
        .appCard()
        .onChange(of: engine.isECGStreamEnabled) { _, newValue in
            if !newValue {
                isPaused = false
                pausedSamples = []
                pausedBeats = []
            }
        }
    }

    private func togglePause() {
        if isPaused {
            isPaused = false
            pausedSamples = []
            pausedBeats = []
        } else {
            let snap = engine.ecgWindow(seconds: 30)
            pausedSamples = snap
            pausedBeats = engine.recentBeats
            if let first = snap.first, let last = snap.last {
                pausedStartTime = first.t
                pausedDuration = max(2.0, last.t - first.t)
            } else {
                pausedStartTime = Date().timeIntervalSince1970 - 10.0
                pausedDuration = 10.0
            }
            pausedHR = engine.heartRate
            pausedRR = engine.rrHistory.last?.ms
            pausedRMSSD = engine.hrv?.rmssd60
            isPaused = true
        }
    }

    private func ecgValuesOverlay(hr: Int?, rrMs: Double?, rmssd: Double?) -> some View {
        let hrText = hr.map { "\($0) bpm" } ?? "– bpm"
        let rrText = rrMs.flatMap { $0.isFinite ? "\(Int($0.rounded())) ms" : nil } ?? "– ms"
        let rmssdText = rmssd.flatMap { $0.isFinite ? "RMSSD \(Int($0.rounded()))" : nil } ?? "RMSSD –"

        return HStack(spacing: 8) {
            Text(hrText)
                .foregroundStyle(.red)
            Text("·")
                .foregroundStyle(.white.opacity(0.5))
            Text(rrText)
                .foregroundStyle(.white)
            Text("·")
                .foregroundStyle(.white.opacity(0.5))
            Text(rmssdText)
                .foregroundStyle(.green)
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.68), in: Capsule())
    }

    private var liveScaleOverlay: some View {
        let zoom = effectiveLiveZoom
        let speed = Int((ECGPaperCanvas.mmPerSecond * Double(zoom)).rounded())
        var text = "\(speed) mm/s · \(gain.displayName)"
        if abs(zoom - 1.0) > 0.03 {
            let zoomStr = String(format: "%.1f×", Double(zoom)).replacingOccurrences(of: ".", with: ",")
            text += " · \(zoomStr)"
        }
        return Text(text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.65), in: Capsule())
    }

    private func markerLegend(label: String, title: String, color: Color, textColor: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(textColor)
                .frame(width: 16, height: 16)
                .background(color, in: RoundedRectangle(cornerRadius: 4))
            Text(title)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Subordinate Rhythm Events Card (with link to full archive)

    private var todayCountsCard: some View {
        let nonZeroTypes = RhythmEventType.allCases.filter { (engine.todayCounts[$0] ?? 0) > 0 }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppSectionHeader(
                    title: "Herzrhythmus-Ereignisse",
                    icon: "list.bullet.clipboard",
                    color: .red,
                    subtitle: "Heute erkannte Hinweise & Sitzungs-Archiv"
                )
            }

            if nonZeroTypes.isEmpty {
                Text("Heute bisher keine Auffälligkeiten registriert.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 10)], spacing: 10) {
                    ForEach(nonZeroTypes, id: \.self) { type in
                        HStack(spacing: 6) {
                            Image(systemName: type.iconName)
                                .foregroundStyle(type.color)
                                .font(.caption)
                            Text(type.displayName)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text("\(engine.todayCounts[type] ?? 0)")
                                .font(.subheadline.bold().monospacedDigit())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }

            NavigationLink {
                EventsView(embedded: true)
            } label: {
                HStack {
                    Label("Alle Rhythmus-Ereignisse & EKG-Streifen öffnen", systemImage: "waveform.path.ecg")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }
}
