import Foundation

/// Finalized beat emitted by `BeatClassifier` (after 1-beat lookahead) along with its PR segment.
struct ClassifiedBeatResult {
    let beat: Beat
    let prSegment: [Double]?
}

/// Adaptive beat classifier with 1-beat lookahead distinguishing normal beats, VES, SVES, and artifacts.
/// Parameterized by `detectionStrictness` (0.0 = balanced, 0.65 = conservative default, 1.0 = max strict).
/// Rejects respiratory sinus arrhythmia (RSA), gradual rate ramps, and local EMG bursts.
struct BeatClassifier {
    private struct CandidateBeat {
        let peak: DetectedRPeak
        let waveform: [Double]?
        let prSegment: [Double]?
        let preQrsSegment: [Double]?
        let isArtifact: Bool
        let signalQuality: SignalQuality
        let movementMG: Double
    }

    let halfWindowSamples: Int
    private let sampleRate: Double
    private let learningTarget: Int = 12

    // Running normal QRS template (±100 ms)
    private var template: [Double] = []
    private var normalBeatCount: Int = 0
    private var normalQRSWidthMs: Double = 80.0

    // Fast-adapting local baseline RR (last 7 non-ectopic beats)
    private var normalRRs: RingBuffer<Double>
    private var previousBeatClass: BeatClass = .unknown
    private var prevRRMs: Double?
    private var prevPrevRRMs: Double?

    // 1-beat lookahead buffer
    private var pendingCandidate: CandidateBeat?

    init(sampleRate: Double) {
        self.sampleRate = max(1.0, sampleRate)
        self.halfWindowSamples = max(4, Int(round(0.100 * self.sampleRate)))
        self.normalRRs = RingBuffer<Double>(capacity: 7)
    }

    var localMedianRRMs: Double? {
        guard !normalRRs.isEmpty else { return nil }
        var vals = normalRRs.toArray()
        vals.sort()
        let mid = vals.count / 2
        if vals.count % 2 == 1 {
            return vals[mid]
        } else {
            return 0.5 * (vals[mid - 1] + vals[mid])
        }
    }

    /// Enqueue a new candidate beat and finalize the previous pending beat (1-beat lookahead)
    /// now that `RR_next` is known.
    mutating func processCandidate(
        peak: DetectedRPeak,
        waveform: [Double]?,
        prSegment: [Double]?,
        preQrsSegment: [Double]?,
        isArtifact: Bool,
        signalQuality: SignalQuality,
        movementMG: Double,
        strictness: Double
    ) -> ClassifiedBeatResult? {
        let incoming = CandidateBeat(
            peak: peak,
            waveform: waveform,
            prSegment: prSegment,
            preQrsSegment: preQrsSegment,
            isArtifact: isArtifact,
            signalQuality: signalQuality,
            movementMG: movementMG
        )

        guard let candidate = pendingCandidate else {
            pendingCandidate = incoming
            return nil
        }
        pendingCandidate = incoming

        let rrNextMs = incoming.peak.rrMs
        let s = min(1.0, max(0.0, strictness))
        let beat = finalize(candidate: candidate, rrNextMs: rrNextMs, strictness: s)
        return ClassifiedBeatResult(beat: beat, prSegment: candidate.prSegment)
    }

    private mutating func finalize(
        candidate: CandidateBeat,
        rrNextMs: Double?,
        strictness s: Double
    ) -> Beat {
        let peak = candidate.peak
        if candidate.isArtifact {
            previousBeatClass = .artifact
            shiftRRHistory(with: peak.rrMs)
            return Beat(t: peak.timestamp, rrMs: peak.rrMs, amplitudeUV: peak.amplitudeUV, cls: .artifact)
        }

        let qrsWidth = candidate.waveform.map { estimateQRSWidthMs($0) } ?? normalQRSWidthMs
        let medianRR = localMedianRRMs
        let afterEctopic = (previousBeatClass == .ves || previousBeatClass == .sves)
        let plausibleRR = peak.rrMs.map { $0 >= 280.0 && $0 <= 2000.0 } ?? false

        // Learning phase: first 12 clean beats build the normal QRS template & baseline RR
        if normalBeatCount < learningTarget {
            let isVeryPremature: Bool
            if let rr = peak.rrMs, let med = medianRR, normalRRs.count >= 4 {
                isVeryPremature = (rr / med) < 0.72
            } else {
                isVeryPremature = false
            }

            if !isVeryPremature {
                if let wave = candidate.waveform {
                    updateLearningTemplate(wave: wave, widthMs: qrsWidth)
                }
                if plausibleRR, let rr = peak.rrMs, !afterEctopic {
                    normalRRs.append(rr)
                }
                normalBeatCount += 1
                previousBeatClass = .normal
                shiftRRHistory(with: peak.rrMs)
                return Beat(t: peak.timestamp, rrMs: peak.rrMs, amplitudeUV: peak.amplitudeUV, cls: .normal)
            }
        }

        // Morphology features
        let correlation: Double
        if let wave = candidate.waveform, !template.isEmpty, wave.count == template.count {
            correlation = maxLagCorrelation(wave, template, maxLag: 2)
        } else {
            correlation = 1.0
        }

        // Local pre-QRS EMG noise check (-150...-40 ms)
        let emgRatio = computePreQrsEmgRatio(preQrs: candidate.preQrsSegment, qrsWave: candidate.waveform)
        let hasLocalEMG = emgRatio > lerp(0.18, 0.10, s)

        let rrRatioBase: Double? = (peak.rrMs != nil && medianRR != nil && medianRR! > 1.0)
            ? (peak.rrMs! / medianRR!) : nil
        let rrRatioPrev: Double? = (peak.rrMs != nil && prevRRMs != nil && prevRRMs! > 1.0)
            ? (peak.rrMs! / prevRRMs!) : nil

        // Check gradual monotonic ramp / RSA: RR_{i-2} > RR_{i-1} > RR_i with small steps (< 14%)
        let isGradualRamp: Bool
        if let rr = peak.rrMs, let r1 = prevRRMs, let r2 = prevPrevRRMs, r1 > 1.0, r2 > 1.0 {
            let step1 = (r2 - r1) / r2
            let step2 = (r1 - rr) / r1
            isGradualRamp = (r2 > r1 && r1 > rr && step1 < 0.14 && step2 < 0.14)
        } else {
            isGradualRamp = false
        }

        let cleanSignalForSVES = (candidate.signalQuality == .good)
            || (s < 0.30 && candidate.signalQuality == .fair)
        let cleanSignalForVES = !hasLocalEMG
            && candidate.movementMG < 150.0
            && candidate.signalQuality != .noContact
            && candidate.signalQuality != .poor

        // --- VES evaluation ---
        let wideThresh = max(lerp(115.0, 130.0, s), normalQRSWidthMs * lerp(1.38, 1.55, s))
        let isWideQRS = qrsWidth > wideThresh
        let abnormalMorphVES: Bool
        if s >= 0.50 {
            abnormalMorphVES = (correlation < 0.68) || (correlation < 0.80 && isWideQRS)
        } else {
            abnormalMorphVES = (correlation < lerp(0.78, 0.62, s)) || isWideQRS
        }

        let vesPremature: Bool
        if let rBase = rrRatioBase, let rPrev = rrRatioPrev {
            vesPremature = (rBase < lerp(0.88, 0.80, s)) && (rPrev < lerp(0.90, 0.82, s))
        } else {
            vesPremature = false
        }

        let vesPauseConfirmed: Bool
        if let rr = peak.rrMs, let rNext = rrNextMs, let med = medianRR, rr > 1.0, med > 1.0 {
            let compSum = (rr + rNext) >= lerp(1.65, 1.80, s) * med
            let nextRatio = (rNext / rr) >= lerp(1.18, 1.28, s)
            vesPauseConfirmed = compSum || nextRatio
        } else {
            vesPauseConfirmed = false
        }

        let lateDiastolicVES = (correlation < 0.50)
            && (qrsWidth > max(130.0, 1.55 * normalQRSWidthMs))
            && (candidate.signalQuality == .good)
            && (candidate.movementMG < 40.0)
            && !hasLocalEMG

        let isVES = cleanSignalForVES && (
            (abnormalMorphVES && vesPremature && vesPauseConfirmed) || lateDiastolicVES
        )

        // --- SVES evaluation ---
        var isSVES = false
        if !isVES && cleanSignalForSVES && !hasLocalEMG && !isGradualRamp {
            if let rr = peak.rrMs, let rNext = rrNextMs, let med = medianRR,
               let rBase = rrRatioBase, let rPrev = rrRatioPrev,
               let prevRR = prevRRMs, rr > 1.0, prevRR > 1.0 {
                let abruptPremature = (rBase < lerp(0.82, 0.70, s)) && (rPrev < lerp(0.84, 0.72, s))
                let notSustainedFast = abs(rr - prevRR) / prevRR >= 0.10
                let postPauseRatio = (rNext / rr) >= lerp(1.15, 1.30, s)
                let postPauseBase = rNext >= lerp(0.88, 0.96, s) * med
                let normalMorph = (correlation >= lerp(0.80, 0.88, s))
                    && (qrsWidth <= max(115.0, normalQRSWidthMs * 1.35))

                if abruptPremature && notSustainedFast && postPauseRatio && postPauseBase && normalMorph {
                    isSVES = true
                }
            }
        }

        let cls: BeatClass
        if isVES {
            cls = .ves
        } else if isSVES {
            cls = .sves
        } else {
            cls = .normal
            // Slowly adapt template on clean normal beats
            if let wave = candidate.waveform, wave.count == template.count, correlation >= 0.82, !hasLocalEMG {
                for i in 0..<template.count {
                    template[i] = 0.95 * template[i] + 0.05 * wave[i]
                }
                normalQRSWidthMs = 0.95 * normalQRSWidthMs + 0.05 * qrsWidth
            }
            // Update fast-adapting local baseline RR (skip compensatory pause right after ectopic)
            if plausibleRR, let rr = peak.rrMs, !afterEctopic {
                normalRRs.append(rr)
            }
        }

        previousBeatClass = cls
        shiftRRHistory(with: peak.rrMs)
        return Beat(t: peak.timestamp, rrMs: peak.rrMs, amplitudeUV: peak.amplitudeUV, cls: cls)
    }

    private mutating func shiftRRHistory(with rrMs: Double?) {
        prevPrevRRMs = prevRRMs
        prevRRMs = rrMs
    }

    private mutating func updateLearningTemplate(wave: [Double], widthMs: Double) {
        if template.isEmpty {
            template = wave
            normalQRSWidthMs = widthMs
        } else if template.count == wave.count {
            let n = Double(normalBeatCount)
            let wNew = 1.0 / (n + 1.0)
            let wOld = 1.0 - wNew
            for i in 0..<template.count {
                template[i] = wOld * template[i] + wNew * wave[i]
            }
            normalQRSWidthMs = wOld * normalQRSWidthMs + wNew * widthMs
        }
    }

    /// Estimate high-frequency EMG noise in `-150...-40 ms` pre-QRS segment relative to QRS peak.
    private func computePreQrsEmgRatio(preQrs: [Double]?, qrsWave: [Double]?) -> Double {
        guard let pre = preQrs, pre.count >= 4, let qrs = qrsWave, !qrs.isEmpty else { return 0.0 }
        var peakAbs = 0.0
        for v in qrs {
            let a = abs(v)
            if a > peakAbs { peakAbs = a }
        }
        guard peakAbs > 50.0 else { return 0.0 }

        var sumSqDiff = 0.0
        for i in 1..<pre.count {
            let d = pre[i] - pre[i - 1]
            sumSqDiff += d * d
        }
        let hfRms = (sumSqDiff / Double(pre.count - 1)).squareRoot()
        return hfRms / peakAbs
    }

    private func estimateQRSWidthMs(_ wave: [Double]) -> Double {
        guard !wave.isEmpty else { return 80.0 }
        let center = wave.count / 2
        let searchLow = max(0, center - 2)
        let searchHigh = min(wave.count - 1, center + 2)
        var peakIdx = center
        var peakAbs = abs(wave[center])
        for i in searchLow...searchHigh {
            let a = abs(wave[i])
            if a > peakAbs {
                peakAbs = a
                peakIdx = i
            }
        }
        guard peakAbs > 1e-6 else { return 80.0 }
        let threshold = 0.20 * peakAbs

        var left = peakIdx
        while left > 0 && abs(wave[left - 1]) >= threshold {
            left -= 1
        }
        var right = peakIdx
        while right < wave.count - 1 && abs(wave[right + 1]) >= threshold {
            right += 1
        }
        let widthSamples = right - left + 1
        return (Double(widthSamples) / sampleRate) * 1000.0
    }

    private func maxLagCorrelation(_ a: [Double], _ b: [Double], maxLag: Int) -> Double {
        let n = min(a.count, b.count)
        guard n >= 5 else { return 1.0 }
        var best = -1.0
        for lag in -maxLag...maxLag {
            let startA = max(0, lag)
            let startB = max(0, -lag)
            let len = n - abs(lag)
            guard len >= 5 else { continue }

            var meanA = 0.0
            var meanB = 0.0
            for i in 0..<len {
                meanA += a[startA + i]
                meanB += b[startB + i]
            }
            meanA /= Double(len)
            meanB /= Double(len)

            var num = 0.0
            var denA = 0.0
            var denB = 0.0
            for i in 0..<len {
                let da = a[startA + i] - meanA
                let db = b[startB + i] - meanB
                num += da * db
                denA += da * da
                denB += db * db
            }
            let denom = (denA * denB).squareRoot()
            let r = denom > 1e-9 ? (num / denom) : 0.0
            if r > best {
                best = r
            }
        }
        return best
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        return a + (b - a) * t
    }

    mutating func reset() {
        template.removeAll()
        normalBeatCount = 0
        normalQRSWidthMs = 80.0
        normalRRs.removeAll()
        previousBeatClass = .unknown
        prevRRMs = nil
        prevPrevRRMs = nil
        pendingCandidate = nil
    }
}
