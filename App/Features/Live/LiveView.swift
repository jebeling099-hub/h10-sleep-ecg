import SwiftUI
import H10Analysis

struct LiveView: View {
    @Environment(\.scenePhase) private var scenePhase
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
    @State private var showECGQuickCheck = false

    private let pointsPerMM: CGFloat = 4.0

    private var effectiveLiveZoom: CGFloat {
        min(3.0, max(0.5, liveZoom * liveGestureZoom))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    AppInlinePageHeader(title: "Live & EKG")
                    headerCard
                    bannersSection
                    ecgSection
                    HRVPanelView(hrv: engine.hrv, rrHistory: engine.rrHistory)
                    todayCountsCard
                }
                .ipadReadableContainer()
                .padding(16)
            }
            .toolbar(.hidden, for: .navigationBar)
            .background(AppTheme.screenBackground)
            .sheet(isPresented: $showECGQuickCheck) {
                ECGQuickCheckSheet()
            }
            .sensoryFeedback(.impact(flexibility: .soft), trigger: isPaused)
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 8, height: 8)
                    Text(engine.connection.displayName)
                        .font(.subheadline.weight(.semibold))
                    if let name = engine.deviceName {
                        Text("· \(name)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if engine.preciseBatteryPercent != nil || engine.batteryLevel != nil || engine.sensorCurrentDrawMA > 0 {
                    Button {
                        AppRouter.shared.showPowerSheet = true
                    } label: {
                        powerStatusPill
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            HStack(alignment: .center, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "heart.fill")
                        .font(.title2)
                        .foregroundStyle(engine.heartRate != nil ? .red : .secondary)
                        .symbolEffect(.pulse, isActive: engine.heartRate != nil)
                    Text(engine.heartRate.map { "\($0)" } ?? "–")
                        .font(.system(size: 56, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                        .animation(.snappy(duration: 0.25), value: engine.heartRate)
                    Text("bpm")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: engine.signalQuality.iconName)
                            .font(.caption)
                            .foregroundStyle(engine.signalQuality.color)
                        Text(engine.signalQuality.displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "lungs.fill")
                            .font(.caption)
                            .foregroundStyle(.teal)
                        Text(AppFormatters.value(engine.respirationRate, decimals: 0, unit: "/min"))
                            .font(.caption.monospacedDigit())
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
        let accessibilityParts: [String] = {
            var parts: [String] = []
            if let pct {
                parts.append("Akku \(Int(pct.rounded())) Prozent")
            }
            if drawMA > 0 {
                parts.append(String(format: "Verbrauch %.1f Milliampere", drawMA).replacingOccurrences(of: ".", with: ","))
            }
            parts.append("Tippen für Sensor-Energie")
            return parts
        }()

        return HStack(spacing: 8) {
            if let pct {
                let text = String(format: "%.1f %%", pct).replacingOccurrences(of: ".", with: ",")
                Label(text, systemImage: UIStyle.batteryIconName(for: iconLevel))
                    .foregroundStyle(battColor)
            }
            if drawMA > 0 {
                let drawText = String(format: "%.1f mA", drawMA).replacingOccurrences(of: ".", with: ",")
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                    Text(drawText)
                }
                .foregroundStyle(drawMA >= 1.0 ? .orange : .green)
            }
        }
        .font(.caption.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(AppTheme.tileBackground, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityParts.joined(separator: ", "))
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
                    .background(condition.color.gradient, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                }
            }
        }

        if let latest = engine.latestEvent {
            HStack(spacing: 12) {
                Image(systemName: latest.type.iconName)
                    .font(.title3)
                    .foregroundStyle(latest.type.color)
                VStack(alignment: .leading, spacing: 4) {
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
            .background(latest.type.color.opacity(0.12), in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(!engine.isECGStreamEnabled ? "EKG (Stromspar)" : (isPaused ? "EKG (Pausiert)" : "Live-EKG"))
                        .font(.headline)
                    if engine.isECGStreamEnabled {
                        Text("Pinch-to-Zoom · Doppeltipp = 1×")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 4)

                Toggle(isOn: ecgStreamEnabledBinding) {
                    Label("130 Hz", systemImage: engine.isECGStreamEnabled ? "waveform.path.ecg" : "leaf.fill")
                        .font(.caption.weight(.semibold))
                }
                .toggleStyle(.button)
                .tint(engine.isECGStreamEnabled ? .red : .green)
                .controlSize(.small)
                .accessibilityLabel("130 Hz EKG")
            }

            HStack(spacing: 8) {
                Button {
                    showECGQuickCheck = true
                } label: {
                    Label("30-s-Check", systemImage: "timer")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(engine.connection != .connected)

                if engine.isECGStreamEnabled {
                    Button {
                        togglePause()
                    } label: {
                        Label(isPaused ? "Fortsetzen" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .tint(isPaused ? .orange : .secondary)
                }
            }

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
                        .padding(.horizontal, 16)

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
                .padding(16)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            } else {
                HStack(spacing: 8) {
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

                            TimelineView(.animation(
                                minimumInterval: 1.0 / 30.0,
                                paused: engine.connection != .connected || isPaused || scenePhase != .active
                            )) { _ in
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
                                                .padding(.horizontal, 16)
                                        }
                                    }
                                } else {
                                    let endTime = samples.last?.t ?? Date().timeIntervalSince1970
                                    let startTime = endTime - windowSeconds
                                    let visibleBeats = engine.recentBeats.filter { $0.t >= startTime && $0.t <= endTime }
                                    ECGPaperCanvas(
                                        samples: samples,
                                        beats: visibleBeats,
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
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                }

                HStack(spacing: 12) {
                    markerLegend(label: "V", title: "VES", color: .orange, textColor: .white)
                    markerLegend(label: "S", title: "SVES", color: .yellow, textColor: .black)
                    markerLegend(label: "A", title: "Artefakt", color: .gray, textColor: .white)
                    Spacer()
                    if isPaused {
                        Text("Analyse läuft weiter")
                            .font(.caption)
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
                .background(color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                    ForEach(nonZeroTypes, id: \.self) { type in
                        HStack(spacing: 8) {
                            Image(systemName: type.iconName)
                                .foregroundStyle(type.color)
                                .font(.caption)
                            Text(type.displayName)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(engine.todayCounts[type] ?? 0)")
                                .font(.subheadline.bold().monospacedDigit())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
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
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard()
    }
}
