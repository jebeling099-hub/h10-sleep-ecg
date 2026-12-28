import Foundation

/// Detects rhythm events from classified beats (or fallback RR intervals),
/// merges sustained patterns into single events, enforces Phase 2 false-positive guards
/// (strictness scaling, lag-1 autocorrelation, P-wave consistency, 2-window AFib confirmation,
/// raw-ECG pause verification, 10-beat trimmed HR with >=85% clean beats, activity tachycardia suppression),
/// and attaches an `ECGSnippet` to every ECG-based event.
struct ArrhythmiaDetector {
    private struct PendingEvent {
        let type: RhythmEventType
        let start: Timestamp
        let end: Timestamp
        let heartRate: Double?
        let detail: String
        let wantsSnippet: Bool
        let readyAt: Timestamp
    }

    var config: AnalyzerConfig
    var isActivityActive: Bool = false {
        didSet {
            if isActivityActive {
                tachyStart = nil
                tachyMaxHR = 0
                tachyEmitted = false
                ongoingConditions.remove(.tachycardia)
            }
        }
    }

    private(set) var ongoingConditions: Set<RhythmEventType> = []
    private var pendingEvents: [PendingEvent] = []

    // Recent non-artifact beats for HR smoothing (10-beat trimmed median) & bigeminy/trigeminy detection
    private var recentBeats: RingBuffer<Beat>
    private var recentValidRRs: RingBuffer<Double>
    private var rateBeatFlags = Deque<(t: Timestamp, isClean: Bool)>()
    private var lastBeatClass: BeatClass = .unknown

    // Held VES / VES couplet state
    private var vesRunStart: Timestamp?
    private var vesRunEnd: Timestamp?
    private var vesRunCount: Int = 0
    private var vesRunFirstRR: Double?
    private var vesRunHR: Double?

    // Bigeminy / Trigeminy pattern state
    private var bigeminyActive: Bool = false
    private var bigeminyStart: Timestamp = 0
    private var bigeminyEnd: Timestamp = 0
    private var bigeminyCycles: Int = 0

    private var trigeminyActive: Bool = false
    private var trigeminyStart: Timestamp = 0
    private var trigeminyEnd: Timestamp = 0
    private var trigeminyCycles: Int = 0

    // Bradycardia / Tachycardia state
    private var bradyStart: Timestamp?
    private var bradyLastTime: Timestamp = 0
    private var bradyMinHR: Double = 999
    private var bradyEmitted: Bool = false

    private var tachyStart: Timestamp?
    private var tachyLastTime: Timestamp = 0
    private var tachyMaxHR: Double = 0
    private var tachyEmitted: Bool = false

    // AFib suspicion state (with 2-window confirmation, clean-beat ratio, and PR-segment consistency)
    private var afibRRs = Deque<(t: Timestamp, rrMs: Double)>()
    private var afibBeatFlags = Deque<(t: Timestamp, isClean: Bool)>()
    private var afibPRSegments = Deque<(t: Timestamp, pr: [Double])>()
    private var beatsSinceAfibEval: Int = 0
    private var afibActive: Bool = false
    private var afibStart: Timestamp = 0
    private var afibEmittedForEpisode: Bool = false

    init(config: AnalyzerConfig) {
        self.config = config
        self.recentBeats = RingBuffer<Beat>(capacity: 12)
        self.recentValidRRs = RingBuffer<Double>(capacity: 10)
    }

    mutating func processBeat(
        _ beat: Beat,
        prSegment: [Double]?,
        signalQuality: SignalQuality,
        hasECG: Bool,
        verifyPauseGap: (_ gapStart: Timestamp, _ gapEnd: Timestamp) -> Bool
    ) {
        let isCleanBeat = (beat.cls != .artifact && signalQuality != .noContact && signalQuality != .poor)

        // Track clean-beat ratio for rate & AFib windows
        rateBeatFlags.append((t: beat.t, isClean: isCleanBeat))
        let rateWin = max(10.0, config.rateEventMinSeconds)
        while let first = rateBeatFlags.first, (beat.t - first.t) > rateWin {
            rateBeatFlags.popFirst()
        }

        afibBeatFlags.append((t: beat.t, isClean: isCleanBeat))
        while let first = afibBeatFlags.first, (beat.t - first.t) > config.afibWindowSeconds {
            afibBeatFlags.popFirst()
        }

        // Never produce rhythm events from artifact beats or poor/no-contact segments
        if !isCleanBeat {
            flushVesRun(hasECG: hasECG)
            endBigeminyIfActive(hasECG: hasECG)
            endTrigeminyIfActive(hasECG: hasECG)
            recentBeats.removeAll()
            lastBeatClass = .artifact
            if afibActive, let lastAfib = afibRRs.last, (beat.t - lastAfib.t) > 30.0 {
                afibActive = false
                afibEmittedForEpisode = false
                ongoingConditions.remove(.afibSuspected)
            }
            return
        }

        // 1. Pause detection (with raw-ECG missed-beat / artifact verification)
        if let rrMs = beat.rrMs, lastBeatClass != .artifact {
            let rrSec = rrMs / 1000.0
            if rrSec > config.pauseSeconds && rrSec < 15.0 {
                let start = beat.t - rrSec
                if verifyPauseGap(start, beat.t) {
                    let detail = String(format: "Pause von %.1f s", rrSec)
                    queueEvent(
                        type: .pause,
                        start: start,
                        end: beat.t,
                        heartRate: smoothedHR(),
                        detail: detail,
                        hasECG: hasECG
                    )
                }
            }
        }

        // Update 10-beat trimmed median HR from plausible RRs
        if let rrMs = beat.rrMs, rrMs >= RRFiltering.minPhysiologicalRRMs && rrMs <= RRFiltering.maxPhysiologicalRRMs {
            recentValidRRs.append(rrMs)
        }
        let currentHR = smoothedHR()

        // 2. Bradycardia / Tachycardia
        if let hr = currentHR {
            updateRateConditions(hr: hr, t: beat.t, hasECG: hasECG)
        }

        // 3. AFib suspicion (exclude VES and beats immediately after VES/artifact)
        if let rrMs = beat.rrMs,
           (beat.cls == .normal || beat.cls == .sves),
           (lastBeatClass == .normal || lastBeatClass == .sves),
           rrMs >= RRFiltering.minPhysiologicalRRMs && rrMs <= RRFiltering.maxPhysiologicalRRMs {
            afibRRs.append((t: beat.t, rrMs: rrMs))
            while let first = afibRRs.first, (beat.t - first.t) > config.afibWindowSeconds {
                afibRRs.popFirst()
            }
            if let pr = prSegment, !pr.isEmpty {
                afibPRSegments.append((t: beat.t, pr: pr))
                while let first = afibPRSegments.first, (beat.t - first.t) > config.afibWindowSeconds {
                    afibPRSegments.popFirst()
                }
            }
            beatsSinceAfibEval += 1
            if beatsSinceAfibEval >= 10 {
                beatsSinceAfibEval = 0
                evaluateAFib(currentTime: beat.t, currentHR: currentHR, hasECG: hasECG)
            }
        } else if afibActive, let lastAfib = afibRRs.last, (beat.t - lastAfib.t) > 30.0 {
            // Clear stuck AFib condition if rhythm shifted to sustained bigeminy/ectopy for > 30 s
            afibActive = false
            afibEmittedForEpisode = false
            ongoingConditions.remove(.afibSuspected)
        }

        // 4. Ectopic patterns (only when we have beat classification from ECG)
        if hasECG {
            recentBeats.append(beat)
            updateEctopicPatterns(beat: beat, currentHR: currentHR, hasECG: hasECG)
        }

        lastBeatClass = beat.cls
    }

    /// Drain all pending events whose `readyAt <= currentTime`.
    mutating func drainReadyEvents(
        currentTime: Timestamp,
        makeSnippet: (_ start: Timestamp, _ end: Timestamp) -> ECGSnippet?
    ) -> [RhythmEvent] {
        guard !pendingEvents.isEmpty else { return [] }
        var ready: [RhythmEvent] = []
        var remaining: [PendingEvent] = []
        remaining.reserveCapacity(pendingEvents.count)

        for item in pendingEvents {
            if currentTime >= item.readyAt {
                let snippet: ECGSnippet?
                if item.wantsSnippet {
                    let snipStart = max(item.start - config.snippetPreSeconds, item.end - 20.0)
                    let snipEnd = item.end + config.snippetPostSeconds
                    snippet = makeSnippet(snipStart, snipEnd)
                } else {
                    snippet = nil
                }
                ready.append(RhythmEvent(
                    type: item.type,
                    start: item.start,
                    end: item.end,
                    heartRate: item.heartRate,
                    detail: item.detail,
                    snippet: snippet
                ))
            } else {
                remaining.append(item)
            }
        }
        pendingEvents = remaining
        return ready
    }

    // MARK: - Ectopic patterns (VES, SVES, Couplet, Bigeminy, Trigeminy)

    private mutating func updateEctopicPatterns(beat: Beat, currentHR: Double?, hasECG: Bool) {
        if beat.cls == .ves {
            if vesRunCount == 0 {
                vesRunStart = beat.t
                vesRunEnd = beat.t
                vesRunCount = 1
                vesRunFirstRR = beat.rrMs
                vesRunHR = currentHR
            } else {
                vesRunEnd = beat.t
                vesRunCount += 1
            }
        } else {
            flushVesRun(hasECG: hasECG)
        }

        let isEctopic = (beat.cls == .ves || beat.cls == .sves)
        if bigeminyActive {
            let prev = recentBeats.count >= 2 ? recentBeats[recentBeats.count - 2] : nil
            let prevEctopic = prev.map { $0.cls == .ves || $0.cls == .sves } ?? false
            if (isEctopic && !prevEctopic) || (!isEctopic && prevEctopic) {
                bigeminyEnd = beat.t
                if isEctopic { bigeminyCycles += 1 }
            } else {
                endBigeminyIfActive(hasECG: hasECG)
            }
        } else if isEctopic && matchesBigeminyStart() {
            bigeminyActive = true
            bigeminyStart = recentBeats[recentBeats.count - 6].t
            bigeminyEnd = beat.t
            bigeminyCycles = 3
            ongoingConditions.insert(.bigeminy)
        }

        if trigeminyActive {
            if continuesTrigeminy() {
                trigeminyEnd = beat.t
                if isEctopic { trigeminyCycles += 1 }
            } else {
                endTrigeminyIfActive(hasECG: hasECG)
            }
        } else if !bigeminyActive && isEctopic && matchesTrigeminyStart() {
            trigeminyActive = true
            trigeminyStart = recentBeats[recentBeats.count - 9].t
            trigeminyEnd = beat.t
            trigeminyCycles = 3
            ongoingConditions.insert(.trigeminy)
        }

        if beat.cls == .sves && !bigeminyActive && !trigeminyActive && !afibActive {
            let hrText = currentHR.map { "\(Int(round($0))) bpm" } ?? "–"
            let rrText = beat.rrMs.map { String(format: ", Kopplungsintervall %.0f ms", $0) } ?? ""
            queueEvent(
                type: .sves,
                start: beat.t,
                end: beat.t,
                heartRate: currentHR,
                detail: "SVES bei \(hrText)\(rrText)",
                hasECG: hasECG
            )
        }
    }

    private mutating func flushVesRun(hasECG: Bool) {
        guard vesRunCount > 0, let start = vesRunStart, let end = vesRunEnd else { return }
        if vesRunCount >= 2 {
            let detail = vesRunCount == 2
                ? "VES-Couplet (2 aufeinanderfolgende VES)"
                : "VES-Salve (\(vesRunCount) aufeinanderfolgende VES)"
            queueEvent(
                type: .vesCouplet,
                start: start,
                end: end,
                heartRate: vesRunHR,
                detail: detail,
                hasECG: hasECG
            )
        } else if !bigeminyActive && !trigeminyActive {
            let hrText = vesRunHR.map { "\(Int(round($0))) bpm" } ?? "–"
            let rrText = vesRunFirstRR.map { String(format: ", Kopplungsintervall %.0f ms", $0) } ?? ""
            queueEvent(
                type: .ves,
                start: start,
                end: end,
                heartRate: vesRunHR,
                detail: "VES bei \(hrText)\(rrText)",
                hasECG: hasECG
            )
        }
        clearVesRun()
    }

    private mutating func clearVesRun() {
        vesRunStart = nil
        vesRunEnd = nil
        vesRunCount = 0
        vesRunFirstRR = nil
        vesRunHR = nil
    }

    private func matchesBigeminyStart() -> Bool {
        let n = recentBeats.count
        guard n >= 6 else { return false }
        for offset in 0..<6 {
            let b = recentBeats[n - 6 + offset]
            if offset > 0 {
                let dt = b.t - recentBeats[n - 6 + offset - 1].t
                if dt <= 0 || dt > 3.0 { return false }
            }
            let cls = b.cls
            let expectEctopic = (offset % 2 == 1)
            let isEctopic = (cls == .ves || cls == .sves)
            if expectEctopic && !isEctopic { return false }
            if !expectEctopic && cls != .normal { return false }
        }
        return true
    }

    private func matchesTrigeminyStart() -> Bool {
        let n = recentBeats.count
        guard n >= 9 else { return false }
        for offset in 0..<9 {
            let b = recentBeats[n - 9 + offset]
            if offset > 0 {
                let dt = b.t - recentBeats[n - 9 + offset - 1].t
                if dt <= 0 || dt > 3.0 { return false }
            }
            let cls = b.cls
            let expectEctopic = (offset % 3 == 2)
            let isEctopic = (cls == .ves || cls == .sves)
            if expectEctopic && !isEctopic { return false }
            if !expectEctopic && cls != .normal { return false }
        }
        return true
    }

    private func continuesTrigeminy() -> Bool {
        let n = recentBeats.count
        guard n >= 3 else { return false }
        let b0 = recentBeats[n - 3].cls
        let b1 = recentBeats[n - 2].cls
        let b2 = recentBeats[n - 1].cls
        let e0 = (b0 == .ves || b0 == .sves)
        let e1 = (b1 == .ves || b1 == .sves)
        let e2 = (b2 == .ves || b2 == .sves)
        let ectopicCount = (e0 ? 1 : 0) + (e1 ? 1 : 0) + (e2 ? 1 : 0)
        return ectopicCount == 1
    }

    private mutating func endBigeminyIfActive(hasECG: Bool) {
        guard bigeminyActive else { return }
        let dur = max(0, bigeminyEnd - bigeminyStart)
        let detail = String(format: "Bigeminus über %d Zyklen (%.0f s)", bigeminyCycles, dur)
        queueEvent(
            type: .bigeminy,
            start: bigeminyStart,
            end: bigeminyEnd,
            heartRate: smoothedHR(),
            detail: detail,
            hasECG: hasECG
        )
        bigeminyActive = false
        bigeminyCycles = 0
        ongoingConditions.remove(.bigeminy)
    }

    private mutating func endTrigeminyIfActive(hasECG: Bool) {
        guard trigeminyActive else { return }
        let dur = max(0, trigeminyEnd - trigeminyStart)
        let detail = String(format: "Trigeminus über %d Zyklen (%.0f s)", trigeminyCycles, dur)
        queueEvent(
            type: .trigeminy,
            start: trigeminyStart,
            end: trigeminyEnd,
            heartRate: smoothedHR(),
            detail: detail,
            hasECG: hasECG
        )
        trigeminyActive = false
        trigeminyCycles = 0
        ongoingConditions.remove(.trigeminy)
    }

    // MARK: - Bradycardia / Tachycardia

    private mutating func updateRateConditions(hr: Double, t: Timestamp, hasECG: Bool) {
        let cleanFrac = cleanBeatFraction(in: rateBeatFlags)

        // Reset sustained rate timers if there was a > 5 s artifact/no-contact gap
        if bradyStart != nil && (t - bradyLastTime) > 5.0 {
            bradyStart = nil
            bradyMinHR = 999
            bradyEmitted = false
            ongoingConditions.remove(.bradycardia)
        }
        if tachyStart != nil && (t - tachyLastTime) > 5.0 {
            tachyStart = nil
            tachyMaxHR = 0
            tachyEmitted = false
            ongoingConditions.remove(.tachycardia)
        }

        // Bradycardia
        if hr < config.bradycardiaBPM {
            if bradyStart == nil {
                bradyStart = t
                bradyMinHR = hr
                bradyEmitted = false
            } else {
                bradyMinHR = min(bradyMinHR, hr)
            }
            bradyLastTime = t
            if let start = bradyStart, (t - start) >= config.rateEventMinSeconds, cleanFrac >= 0.85 {
                ongoingConditions.insert(.bradycardia)
                if !bradyEmitted {
                    let dur = t - start
                    let detail = String(format: "Bradykardie: min. %.0f bpm über %.0f s", bradyMinHR, dur)
                    queueEvent(
                        type: .bradycardia,
                        start: start,
                        end: t,
                        heartRate: bradyMinHR,
                        detail: detail,
                        hasECG: hasECG
                    )
                    bradyEmitted = true
                }
            }
        } else if hr >= config.bradycardiaBPM + 2.0 {
            bradyStart = nil
            bradyMinHR = 999
            bradyEmitted = false
            ongoingConditions.remove(.bradycardia)
        } else if bradyStart != nil {
            // Keep timestamp alive inside the 2 bpm hysteresis dead-band so continuous clean ECG does not false-reset
            bradyLastTime = t
        }

        // Tachycardia (suppressed while activity mode is active)
        if isActivityActive {
            tachyStart = nil
            tachyMaxHR = 0
            tachyEmitted = false
            ongoingConditions.remove(.tachycardia)
            return
        }

        if hr > config.tachycardiaBPM {
            if tachyStart == nil {
                tachyStart = t
                tachyMaxHR = hr
                tachyEmitted = false
            } else {
                tachyMaxHR = max(tachyMaxHR, hr)
            }
            tachyLastTime = t
            if let start = tachyStart, (t - start) >= config.rateEventMinSeconds, cleanFrac >= 0.85 {
                ongoingConditions.insert(.tachycardia)
                if !tachyEmitted {
                    let dur = t - start
                    let detail = String(format: "Tachykardie: max. %.0f bpm über %.0f s", tachyMaxHR, dur)
                    queueEvent(
                        type: .tachycardia,
                        start: start,
                        end: t,
                        heartRate: tachyMaxHR,
                        detail: detail,
                        hasECG: hasECG
                    )
                    tachyEmitted = true
                }
            }
        } else if hr <= config.tachycardiaBPM - 2.0 {
            tachyStart = nil
            tachyMaxHR = 0
            tachyEmitted = false
            ongoingConditions.remove(.tachycardia)
        } else if tachyStart != nil {
            // Keep timestamp alive inside the 2 bpm hysteresis dead-band
            tachyLastTime = t
        }
    }

    // MARK: - AFib Suspicion

    private mutating func evaluateAFib(currentTime: Timestamp, currentHR: Double?, hasECG: Bool) {
        guard afibRRs.count >= 30, let first = afibRRs.first else { return }
        let span = currentTime - first.t
        let minSpan = min(config.afibWindowSeconds * 0.85, 100.0)
        guard span >= minSpan else { return }

        // Require >= 80% clean beats in the AFib window
        let cleanFrac = cleanBeatFraction(in: afibBeatFlags)
        guard cleanFrac >= 0.80 else {
            if afibActive && cleanFrac < 0.50 {
                afibActive = false
                afibEmittedForEpisode = false
                ongoingConditions.remove(.afibSuspected)
            }
            return
        }

        // Split into two strictly disjoint halves and reject windows containing large no-contact gaps (> 15 s)
        let midTime = currentTime - config.afibWindowSeconds * 0.5
        var half1: [Double] = []
        var half2: [Double] = []
        var allRRs: [Double] = []
        allRRs.reserveCapacity(afibRRs.count)
        var prevBeatTime: Timestamp?
        var maxGap: Double = 0.0
        afibRRs.forEach { entry in
            if let pt = prevBeatTime {
                let g = entry.t - pt
                if g > maxGap { maxGap = g }
            }
            prevBeatTime = entry.t
            allRRs.append(entry.rrMs)
            if entry.t < midTime {
                half1.append(entry.rrMs)
            } else {
                half2.append(entry.rrMs)
            }
        }
        guard maxGap <= 15.0, half1.count >= 16, half2.count >= 16 else {
            if afibActive && maxGap > 15.0 {
                afibActive = false
                afibEmittedForEpisode = false
                ongoingConditions.remove(.afibSuspected)
            }
            return
        }

        let meanRR = allRRs.reduce(0.0, +) / Double(allRRs.count)
        guard meanRR > 1.0 else { return }

        let s = min(1.0, max(0.0, config.detectionStrictness))
        let pConsThresh = lerp(0.65, 0.50, s)

        // HR-adaptive PR-segment check: skip when HR > 110 bpm (meanRR < 545 ms) to avoid T-wave overlap
        let pConsistency: Double
        if !hasECG || meanRR < 545.0 {
            pConsistency = 0.0
        } else if meanRR < 650.0 {
            // 92-110 bpm: use only rear ~60% of PR segment (-150...-50 ms) to exclude T-wave tail
            pConsistency = computePWaveConsistency(rearFractionOnly: true)
        } else {
            pConsistency = computePWaveConsistency(rearFractionOnly: false)
        }

        let half1Matches = halfMatchesAFib(half1, strictness: s)
        let half2Matches = halfMatchesAFib(half2, strictness: s)
        let confirmedAFib = half1Matches && half2Matches && (pConsistency <= pConsThresh)

        if confirmedAFib {
            if !afibActive {
                afibActive = true
                afibStart = first.t
                afibEmittedForEpisode = false
                ongoingConditions.insert(.afibSuspected)
            }
            if !afibEmittedForEpisode {
                let hrVal = currentHR ?? (60_000.0 / meanRR)
                let detail = String(
                    format: "Unregelmäßige RR-Intervalle über %.0f s (mittlere HF %.0f bpm)",
                    span, hrVal
                )
                queueEvent(
                    type: .afibSuspected,
                    start: afibStart,
                    end: currentTime,
                    heartRate: hrVal,
                    detail: detail,
                    hasECG: hasECG
                )
                afibEmittedForEpisode = true
            }
        } else if afibActive && (!half2Matches || pConsistency > pConsThresh) {
            afibActive = false
            afibEmittedForEpisode = false
            ongoingConditions.remove(.afibSuspected)
        }
    }

    private func halfMatchesAFib(_ rrs: [Double], strictness s: Double) -> Bool {
        guard rrs.count >= 16, let rmssd = HRVCalculator.rmssd(rrs) else { return false }
        let meanRR = rrs.reduce(0.0, +) / Double(rrs.count)
        guard meanRR > 1.0 else { return false }

        let nRMSSD = rmssd / meanRR
        let shannon = computeShannonEntropy(rrs)
        let tpr = computeTurningPointRatio(rrs)
        let autocorr1 = computeLag1Autocorrelation(rrs, mean: meanRR)

        let nRmssdThresh = lerp(0.10, 0.14, s)
        let shannonThresh = lerp(0.58, 0.68, s)
        let autocorrThresh = lerp(0.30, 0.15, s)

        return (nRMSSD > nRmssdThresh)
            && (shannon > shannonThresh)
            && (tpr >= 0.48 && tpr <= 0.88)
            && (autocorr1 < autocorrThresh)
    }

    private func computeShannonEntropy(_ rrs: [Double]) -> Double {
        guard rrs.count >= 16 else { return 0 }
        var minVal = rrs[0]
        var maxVal = rrs[0]
        for v in rrs {
            if v < minVal { minVal = v }
            if v > maxVal { maxVal = v }
        }
        let range = maxVal - minVal
        guard range >= 100.0 else { return 0 }

        let binCount = 16
        var bins = Array(repeating: 0, count: binCount)
        for v in rrs {
            let norm = (v - minVal) / range
            let idx = min(binCount - 1, max(0, Int(norm * Double(binCount))))
            bins[idx] += 1
        }

        let n = Double(rrs.count)
        var entropy = 0.0
        for count in bins where count > 0 {
            let p = Double(count) / n
            entropy -= p * log(p)
        }
        return entropy / log(Double(binCount))
    }

    private func computeTurningPointRatio(_ rrs: [Double]) -> Double {
        guard rrs.count >= 4 else { return 0 }
        var turningPoints = 0
        for i in 1..<(rrs.count - 1) {
            let a = rrs[i - 1]
            let b = rrs[i]
            let c = rrs[i + 1]
            if (b > a && b > c) || (b < a && b < c) {
                turningPoints += 1
            }
        }
        return Double(turningPoints) / Double(rrs.count - 2)
    }

    /// Lag-1 autocorrelation of RR intervals. Sinus RSA has strong positive rho_1 (> 0.35),
    /// whereas AFib is near 0.
    private func computeLag1Autocorrelation(_ rrs: [Double], mean: Double) -> Double {
        guard rrs.count >= 6 else { return 0 }
        var num = 0.0
        var den = 0.0
        for i in 0..<rrs.count {
            let d = rrs[i] - mean
            den += d * d
            if i + 1 < rrs.count {
                num += d * (rrs[i + 1] - mean)
            }
        }
        guard den > 1e-9 else { return 0 }
        return num / den
    }

    /// Mean correlation of PR segments (-220...-50 ms before R, or rear ~60% at 92-110 bpm)
    /// against their window average template.
    /// Returns 0 if no clear P-wave deflection (> 30 µV peak-to-peak) is present in the average template.
    private func computePWaveConsistency(rearFractionOnly: Bool) -> Double {
        guard afibPRSegments.count >= 15 else { return 0 }
        let fullLen = afibPRSegments[0].pr.count
        let startIdx = rearFractionOnly ? Int(Double(fullLen) * 0.40) : 0
        let segLen = fullLen - startIdx
        guard segLen >= 5 else { return 0 }

        var meanTemplate = Array(repeating: 0.0, count: segLen)
        var validCount = 0
        afibPRSegments.forEach { entry in
            if entry.pr.count == fullLen {
                for i in 0..<segLen {
                    meanTemplate[i] += entry.pr[startIdx + i]
                }
                validCount += 1
            }
        }
        guard validCount >= 15 else { return 0 }
        for i in 0..<segLen {
            meanTemplate[i] /= Double(validCount)
        }

        var minT = meanTemplate[0]
        var maxT = meanTemplate[0]
        for v in meanTemplate {
            if v < minT { minT = v }
            if v > maxT { maxT = v }
        }
        guard (maxT - minT) >= 30.0 else { return 0 }

        let tMean = meanTemplate.reduce(0.0, +) / Double(segLen)
        var tVar = 0.0
        for v in meanTemplate {
            let d = v - tMean
            tVar += d * d
        }
        guard tVar > 1e-9 else { return 0 }

        var corrSum = 0.0
        afibPRSegments.forEach { entry in
            guard entry.pr.count == fullLen else { return }
            var sMean = 0.0
            for i in 0..<segLen { sMean += entry.pr[startIdx + i] }
            sMean /= Double(segLen)
            var num = 0.0
            var sVar = 0.0
            for i in 0..<segLen {
                let ds = entry.pr[startIdx + i] - sMean
                let dt = meanTemplate[i] - tMean
                num += ds * dt
                sVar += ds * ds
            }
            let denom = (sVar * tVar).squareRoot()
            if denom > 1e-9 {
                corrSum += num / denom
            }
        }
        return corrSum / Double(validCount)
    }

    // MARK: - Helpers

    /// 10-beat trimmed median HR (drops min & max when >= 6 intervals available).
    private func smoothedHR() -> Double? {
        guard !recentValidRRs.isEmpty else { return nil }
        var vals = recentValidRRs.toArray()
        vals.sort()
        let slice: ArraySlice<Double>
        if vals.count >= 6 {
            slice = vals[1..<(vals.count - 1)]
        } else {
            slice = vals[...]
        }
        let midIdx = slice.startIndex + slice.count / 2
        let median = slice[midIdx]
        guard median > 1.0 else { return nil }
        return 60_000.0 / median
    }

    private func cleanBeatFraction(in flags: Deque<(t: Timestamp, isClean: Bool)>) -> Double {
        guard !flags.isEmpty else { return 1.0 }
        var clean = 0
        flags.forEach { if $0.isClean { clean += 1 } }
        return Double(clean) / Double(flags.count)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        return a + (b - a) * t
    }

    private mutating func queueEvent(
        type: RhythmEventType,
        start: Timestamp,
        end: Timestamp,
        heartRate: Double?,
        detail: String,
        hasECG: Bool
    ) {
        // Every ECG event gets an ECGSnippet (no 30-s cooldown suppression).
        let wantsSnippet = hasECG
        let readyAt = wantsSnippet ? (end + config.snippetPostSeconds) : end
        pendingEvents.append(PendingEvent(
            type: type,
            start: start,
            end: end,
            heartRate: heartRate,
            detail: detail,
            wantsSnippet: wantsSnippet,
            readyAt: readyAt
        ))
    }

    mutating func reset() {
        ongoingConditions.removeAll()
        pendingEvents.removeAll()
        recentBeats.removeAll()
        recentValidRRs.removeAll()
        rateBeatFlags.removeAll()
        lastBeatClass = .unknown
        clearVesRun()
        bigeminyActive = false
        bigeminyCycles = 0
        trigeminyActive = false
        trigeminyCycles = 0
        bradyStart = nil
        bradyMinHR = 999
        bradyEmitted = false
        tachyStart = nil
        tachyMaxHR = 0
        tachyEmitted = false
        afibRRs.removeAll()
        afibBeatFlags.removeAll()
        afibPRSegments.removeAll()
        beatsSinceAfibEval = 0
        afibActive = false
        afibEmittedForEpisode = false
    }
}
