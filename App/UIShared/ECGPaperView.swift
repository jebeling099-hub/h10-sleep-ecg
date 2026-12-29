import SwiftUI
import H10Analysis

enum ECGGain: Double, CaseIterable, Identifiable {
    case low5 = 5.0
    case standard10 = 10.0
    case high20 = 20.0

    var id: Double { rawValue }

    var mmPerMV: Double { rawValue }

    var displayName: String {
        switch self {
        case .low5: return "5 mm/mV"
        case .standard10: return "10 mm/mV"
        case .high20: return "20 mm/mV"
        }
    }
}

/// Classic ECG paper renderer (25 mm/s * horizontalZoom, small box 1 mm = 0.04 s / 0.1 mV, big box 5 mm).
struct ECGPaperCanvas: View {
    let samples: [ECGSample]
    let beats: [Beat]
    let startTime: Timestamp
    let durationSeconds: Double
    let gain: ECGGain
    var pointsPerMM: CGFloat = 4.0
    var horizontalZoom: CGFloat = 1.0
    var showRRIntervals: Bool = true
    var forceDarkPaper: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    /// Classic ECG paper speed: 25 mm/s.
    static let mmPerSecond: Double = 25.0

    private var useDarkStyle: Bool {
        forceDarkPaper || colorScheme == .dark
    }

    private var clampedZoom: CGFloat {
        guard horizontalZoom.isFinite else { return 1.0 }
        return min(3.0, max(0.5, horizontalZoom))
    }

    private var effectivePointsPerMMX: CGFloat {
        let base = pointsPerMM.isFinite && pointsPerMM > 0 ? pointsPerMM : 4.0
        return base * clampedZoom
    }

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0,
                  pointsPerMM.isFinite, pointsPerMM > 0,
                  clampedZoom.isFinite,
                  durationSeconds.isFinite, durationSeconds > 0 else { return }
            drawPaperGrid(in: &context, size: size)
            drawWaveform(in: &context, size: size)
            drawBeatMarkers(in: &context, size: size)
            if showRRIntervals {
                drawRRIntervalLabels(in: &context, size: size)
            }
        }
        .background(paperBackgroundColor)
    }

    private var paperBackgroundColor: Color {
        useDarkStyle
            ? Color(red: 0.11, green: 0.08, blue: 0.09)
            : Color(red: 1.0, green: 0.97, blue: 0.97)
    }

    private var minorGridColor: Color {
        useDarkStyle
            ? Color.red.opacity(0.14)
            : Color.red.opacity(0.16)
    }

    private var majorGridColor: Color {
        useDarkStyle
            ? Color.red.opacity(0.32)
            : Color.red.opacity(0.38)
    }

    private var traceColor: Color {
        useDarkStyle
            ? Color(red: 0.95, green: 0.98, blue: 0.96)
            : Color(red: 0.08, green: 0.10, blue: 0.12)
    }

    private func drawPaperGrid(in context: inout GraphicsContext, size: CGSize) {
        let minorStepX = effectivePointsPerMMX
        let minorStepY = pointsPerMM
        let majorStepY = pointsPerMM * 5.0
        guard minorStepX > 0.5, minorStepY > 0.5 else { return }

        var minorPath = Path()
        var majorPath = Path()

        var x: CGFloat = 0
        var col = 0
        while x <= size.width + 0.5 {
            if col % 5 == 0 {
                majorPath.move(to: CGPoint(x: x, y: 0))
                majorPath.addLine(to: CGPoint(x: x, y: size.height))
            } else if minorStepX >= 2.2 {
                minorPath.move(to: CGPoint(x: x, y: 0))
                minorPath.addLine(to: CGPoint(x: x, y: size.height))
            }
            x += minorStepX
            col += 1
        }

        let midY = size.height * 0.5
        let firstRowOffset = midY.truncatingRemainder(dividingBy: majorStepY)
        var y = firstRowOffset - majorStepY
        while y <= size.height + majorStepY {
            let distFromMid = abs(y - midY)
            let nearestMajor = (distFromMid / majorStepY).rounded() * majorStepY
            let isMajor = abs(distFromMid - nearestMajor) < 0.5
            if y >= 0 && y <= size.height {
                if isMajor {
                    majorPath.move(to: CGPoint(x: 0, y: y))
                    majorPath.addLine(to: CGPoint(x: size.width, y: y))
                } else {
                    minorPath.move(to: CGPoint(x: 0, y: y))
                    minorPath.addLine(to: CGPoint(x: size.width, y: y))
                }
            }
            y += minorStepY
        }

        context.stroke(minorPath, with: .color(minorGridColor), lineWidth: 0.5)
        context.stroke(majorPath, with: .color(majorGridColor), lineWidth: 1.0)
    }

    private func drawWaveform(in context: inout GraphicsContext, size: CGSize) {
        guard samples.count >= 2, durationSeconds > 0 else { return }

        let baselineRemovedMV = removeDisplayBaseline(samples: samples)
        let midY = size.height * 0.55
        let pointsPerSecond = CGFloat(Self.mmPerSecond) * effectivePointsPerMMX
        let pointsPerMV = CGFloat(gain.mmPerMV) * pointsPerMM

        var path = Path()
        var penDown = false
        var lastT: Timestamp = samples[0].t

        for index in samples.indices {
            let sample = samples[index]
            let dtFromStart = sample.t - startTime
            let x = CGFloat(dtFromStart) * pointsPerSecond
            let rawY = midY - CGFloat(baselineRemovedMV[index]) * pointsPerMV
            let y = min(size.height - 2, max(2, rawY))

            if penDown && (sample.t - lastT) > 0.1 {
                penDown = false
            }

            if !penDown {
                path.move(to: CGPoint(x: x, y: y))
                penDown = true
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
            lastT = sample.t
        }

        context.stroke(
            path,
            with: .color(traceColor),
            style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
        )
    }

    /// Lightweight O(N) moving-average baseline removal (~0.6 s window at 130 Hz) for display centering.
    private func removeDisplayBaseline(samples: [ECGSample]) -> [Double] {
        let count = samples.count
        var prefix = [Double](repeating: 0, count: count + 1)
        for i in 0..<count {
            prefix[i + 1] = prefix[i] + Double(samples[i].uV)
        }

        let halfWindow = 39
        var result = [Double](repeating: 0, count: count)
        for i in 0..<count {
            let lo = max(0, i - halfWindow)
            let hi = min(count - 1, i + halfWindow)
            let meanUV = (prefix[hi + 1] - prefix[lo]) / Double(hi - lo + 1)
            result[i] = (Double(samples[i].uV) - meanUV) / 1000.0
        }
        return result
    }

    private func drawBeatMarkers(in context: inout GraphicsContext, size: CGSize) {
        guard !beats.isEmpty, durationSeconds > 0 else { return }
        let endTime = startTime + durationSeconds
        let pointsPerSecond = CGFloat(Self.mmPerSecond) * effectivePointsPerMMX

        for beat in beats {
            guard beat.t >= startTime && beat.t <= endTime else { continue }

            let labelText: String
            let markerColor: Color
            switch beat.cls {
            case .ves:
                labelText = "V"
                markerColor = .orange
            case .sves:
                labelText = "S"
                markerColor = .yellow
            case .artifact:
                labelText = "A"
                markerColor = .gray
            case .normal, .unknown:
                continue
            }

            let x = CGFloat(beat.t - startTime) * pointsPerSecond

            var tick = Path()
            tick.move(to: CGPoint(x: x, y: 20))
            tick.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(
                tick,
                with: .color(markerColor.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )

            let badgeRect = CGRect(x: x - 9, y: 4, width: 18, height: 16)
            let badgePath = Path(roundedRect: badgeRect, cornerRadius: 4)
            context.fill(badgePath, with: .color(markerColor))

            let resolved = context.resolve(
                Text(labelText)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundColor((beat.cls == .sves || beat.cls == .ves) ? .black : .white)
            )
            context.draw(resolved, at: CGPoint(x: x, y: 12), anchor: .center)
        }
    }

    private func drawRRIntervalLabels(in context: inout GraphicsContext, size: CGSize) {
        guard beats.count >= 2, durationSeconds > 0 else { return }
        let endTime = startTime + durationSeconds
        let pointsPerSecond = CGFloat(Self.mmPerSecond) * effectivePointsPerMMX

        let cleanBeats = beats.filter { $0.cls != .artifact }.sorted { $0.t < $1.t }
        guard cleanBeats.count >= 2 else { return }

        let labelY = size.height - 14
        for i in 1..<cleanBeats.count {
            let prev = cleanBeats[i - 1]
            let curr = cleanBeats[i]
            let dt = curr.t - prev.t
            guard dt >= 0.2, dt <= 6.0 else { continue }
            // Never draw a fake wide RR label across a skipped artifact gap
            if let recordedRR = curr.rrMs, abs(dt * 1000.0 - recordedRR) > 150.0 {
                continue
            }
            guard curr.t >= startTime && prev.t <= endTime else { continue }

            let x1 = CGFloat(prev.t - startTime) * pointsPerSecond
            let x2 = CGFloat(curr.t - startTime) * pointsPerSecond
            let spacing = x2 - x1
            let rrMs = Int((dt * 1000.0).rounded())
            let textStr = "\(rrMs) ms"

            let resolved = context.resolve(
                Text(textStr)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
            )
            let measuredWidth = resolved.measure(in: size).width
            let pillWidth = max(42, ceil(measuredWidth) + 8)
            guard spacing >= pillWidth + 6 else { continue }

            let midX = (x1 + x2) * 0.5
            let halfPill = pillWidth * 0.5
            guard midX >= halfPill + 2 && midX <= size.width - halfPill - 2 else { continue }

            let pillRect = CGRect(x: midX - halfPill, y: labelY - 7, width: pillWidth, height: 14)
            let pillPath = Path(roundedRect: pillRect, cornerRadius: 4)
            context.fill(pillPath, with: .color(Color.black.opacity(0.55)))
            context.draw(resolved, at: CGPoint(x: midX, y: labelY), anchor: .center)
        }
    }
}

/// Lightweight static mini ECG paper thumbnail for event rows (~76 pt height, dark-red grid, no gestures).
struct ECGMiniStripView: View {
    let snippet: ECGSnippet
    var centerTimestamp: Timestamp? = nil
    var windowSeconds: Double = 4.0
    var height: CGFloat = 76

    private var croppedSamplesAndWindow: (samples: [ECGSample], start: Timestamp, duration: Double) {
        let rate = snippet.sampleRate > 0 ? snippet.sampleRate : 130.0
        let dt = 1.0 / rate
        let totalDuration = Double(snippet.samplesUV.count) / rate
        guard totalDuration > 0 else { return ([], snippet.start, windowSeconds) }

        let snippetEnd = snippet.start + totalDuration
        let targetCenter = centerTimestamp ?? (snippet.start + totalDuration * 0.5)
        let clampedWindow = min(windowSeconds, max(1.0, totalDuration))
        let half = clampedWindow * 0.5

        var winStart = targetCenter - half
        if winStart < snippet.start {
            winStart = snippet.start
        }
        if winStart + clampedWindow > snippetEnd {
            winStart = max(snippet.start, snippetEnd - clampedWindow)
        }

        let startIdx = max(0, Int(((winStart - snippet.start) * rate).rounded(.down)))
        let endIdx = min(snippet.samplesUV.count, Int(((winStart + clampedWindow - snippet.start) * rate).rounded(.up)))
        guard startIdx < endIdx else { return ([], winStart, clampedWindow) }

        var result: [ECGSample] = []
        result.reserveCapacity(endIdx - startIdx)
        for idx in startIdx..<endIdx {
            result.append(ECGSample(t: snippet.start + Double(idx) * dt, uV: snippet.samplesUV[idx]))
        }
        return (result, winStart, clampedWindow)
    }

    var body: some View {
        let data = croppedSamplesAndWindow
        GeometryReader { geo in
            let safeWidth = max(80, geo.size.width)
            let ptsPerMM = safeWidth / CGFloat(max(1.0, data.duration) * ECGPaperCanvas.mmPerSecond)
            ECGPaperCanvas(
                samples: data.samples,
                beats: snippet.beats,
                startTime: data.start,
                durationSeconds: data.duration,
                gain: .standard10,
                pointsPerMM: max(1.6, ptsPerMM),
                horizontalZoom: 1.0,
                showRRIntervals: false,
                forceDarkPaper: true
            )
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.65, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.tileRadius * 0.65, style: .continuous)
                .stroke(Color.red.opacity(0.22), lineWidth: 0.6)
        )
    }
}

/// Interactive horizontal scrollable & pinch-zoomable ECG view (used by EventDetailView & paused LiveView).
struct ZoomableECGSnippetView: View {
    let samples: [ECGSample]
    let beats: [Beat]
    let startTime: Timestamp
    let durationSeconds: Double
    let gain: ECGGain
    var height: CGFloat = 210
    var pointsPerMM: CGFloat = 4.0
    var showPausedBadge: Bool = false
    var initialScrollToEnd: Bool = false

    @State private var zoomScale: CGFloat = 1.0
    @GestureState private var gestureMagnification: CGFloat = 1.0
    private let tiles: [StripTile]

    init(
        samples: [ECGSample],
        beats: [Beat],
        startTime: Timestamp,
        durationSeconds: Double,
        gain: ECGGain,
        height: CGFloat = 210,
        pointsPerMM: CGFloat = 4.0,
        showPausedBadge: Bool = false,
        initialScrollToEnd: Bool = false
    ) {
        self.samples = samples
        self.beats = beats
        self.startTime = startTime
        self.durationSeconds = durationSeconds
        self.gain = gain
        self.height = height
        self.pointsPerMM = pointsPerMM
        self.showPausedBadge = showPausedBadge
        self.initialScrollToEnd = initialScrollToEnd
        self.tiles = Self.buildTiles(samples: samples, beats: beats, startTime: startTime, durationSeconds: durationSeconds)
    }

    init(
        snippet: ECGSnippet,
        gain: ECGGain,
        height: CGFloat = 210,
        pointsPerMM: CGFloat = 4.0
    ) {
        let rate = snippet.sampleRate > 0 ? snippet.sampleRate : 130.0
        let dt = 1.0 / rate
        let builtSamples = snippet.samplesUV.enumerated().map { idx, uV in
            ECGSample(t: snippet.start + Double(idx) * dt, uV: uV)
        }
        let dur = max(1.0, Double(snippet.samplesUV.count) / rate)
        self.init(
            samples: builtSamples,
            beats: snippet.beats,
            startTime: snippet.start,
            durationSeconds: dur,
            gain: gain,
            height: height,
            pointsPerMM: pointsPerMM,
            showPausedBadge: false,
            initialScrollToEnd: false
        )
    }

    private var effectiveZoom: CGFloat {
        let product = zoomScale * gestureMagnification
        guard product.isFinite else { return 1.0 }
        return min(3.0, max(0.5, product))
    }

    private struct StripTile: Identifiable {
        let id: Int
        let start: Timestamp
        let duration: Double
        let samples: [ECGSample]
        let beats: [Beat]
    }

    /// Binary-search slice of a time-sorted array in O(log N + K) instead of O(N) filtering per tile.
    private static func sliceByTime<T>(_ items: [T], from loT: Timestamp, to hiT: Timestamp, time: (T) -> Timestamp) -> [T] {
        guard !items.isEmpty else { return [] }
        var lo = 0
        var hi = items.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if time(items[mid]) < loT { lo = mid + 1 } else { hi = mid }
        }
        let startIdx = lo
        hi = items.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if time(items[mid]) <= hiT { lo = mid + 1 } else { hi = mid }
        }
        return startIdx < lo ? Array(items[startIdx..<lo]) : []
    }

    /// Split long strips into 5-second tiles once at initialization so pinch-to-zoom at 60–120 Hz
    /// never re-sorts beats or re-allocates tile slices.
    private static func buildTiles(samples: [ECGSample], beats: [Beat], startTime: Timestamp, durationSeconds: Double) -> [StripTile] {
        let totalDur = max(1.0, durationSeconds)
        let tileDur = 5.0
        let tileCount = max(1, Int(ceil(totalDur / tileDur)))
        let overlap = 0.25
        let sortedBeats = beats.sorted { $0.t < $1.t }
        var result: [StripTile] = []
        result.reserveCapacity(tileCount)

        for idx in 0..<tileCount {
            let tStart = startTime + Double(idx) * tileDur
            let remaining = max(0.5, (startTime + totalDur) - tStart)
            let dur = min(tileDur, remaining)
            let tEnd = tStart + dur
            let tileSamples = Self.sliceByTime(samples, from: tStart - overlap, to: tEnd + overlap) { $0.t }
            let tileBeats = Self.sliceByTime(sortedBeats, from: tStart - 1.5, to: tEnd + 1.5) { $0.t }
            result.append(StripTile(id: idx, start: tStart, duration: dur, samples: tileSamples, beats: tileBeats))
        }
        return result
    }

    private func tileWidth(for duration: Double) -> CGFloat {
        max(80, CGFloat(duration * ECGPaperCanvas.mmPerSecond) * pointsPerMM * effectiveZoom)
    }

    private var scaleOverlayText: String {
        let speed = Int((ECGPaperCanvas.mmPerSecond * Double(effectiveZoom)).rounded())
        var parts = ["\(speed) mm/s · \(gain.displayName)"]
        if abs(effectiveZoom - 1.0) > 0.03 {
            let formatted = String(format: "%.1f×", Double(effectiveZoom)).replacingOccurrences(of: ".", with: ",")
            parts.append(formatted)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: true) {
                    LazyHStack(spacing: 0) {
                        ForEach(tiles) { tile in
                            ECGPaperCanvas(
                                samples: tile.samples,
                                beats: tile.beats,
                                startTime: tile.start,
                                durationSeconds: tile.duration,
                                gain: gain,
                                pointsPerMM: pointsPerMM,
                                horizontalZoom: effectiveZoom,
                                showRRIntervals: true
                            )
                            .frame(width: tileWidth(for: tile.duration), height: height)
                        }

                        Color.clear
                            .frame(width: 1, height: height)
                            .id("ecgEnd")
                    }
                }
                .onAppear {
                    if initialScrollToEnd {
                        proxy.scrollTo("ecgEnd", anchor: .trailing)
                    }
                }
            }
            .gesture(
                MagnificationGesture()
                    .updating($gestureMagnification) { value, state, _ in
                        state = value
                    }
                    .onEnded { value in
                        zoomScale = min(3.0, max(0.5, zoomScale * value))
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    zoomScale = 1.0
                }
            }
            .sensoryFeedback(.impact(flexibility: .soft), trigger: zoomScale == 1.0)

            HStack(spacing: 6) {
                if showPausedBadge {
                    Text("PAUSIERT")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.orange, in: Capsule())
                }
                Text(scaleOverlayText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.65), in: Capsule())
            }
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(showPausedBadge ? Color.orange.opacity(0.7) : Color.secondary.opacity(0.25), lineWidth: showPausedBadge ? 1.5 : 1)
        )
    }
}
