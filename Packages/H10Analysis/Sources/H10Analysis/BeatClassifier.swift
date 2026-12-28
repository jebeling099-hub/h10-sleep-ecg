import Foundation

/// Finalized beat emitted by `BeatClassifier` (after 1-beat lookahead) along with its PR segment
/// and the signal quality / movement captured at the time of that beat (not the lookahead beat).
struct ClassifiedBeatResult {
    let beat: Beat
    let prSegment: [Double]?
    let signalQuality: SignalQuality
    let movementMG: Double
}

/// Adaptive beat classifier with 1-beat lookahead, 4× Catmull-Rom cubic upsampling (520 Hz)
/// for sub-sample QRS alignment/width/correlation, strict N→N baseline tracking,
/// 25 Hz HPF EMG rejection, and `detectionStrictness` scaling.
struct BeatClassifier {
    private struct CandidateBeat {
        let peak: DetectedRPeak
        let alignedWave: [Double]?
        let qrsWidthMs: Double?
        let qrsPeakAbs: Double
        let prSegment: [Double]?
        let preQrsEmgSegment: [Double]?
        let isArtifact: Bool
        let signalQuality: SignalQuality
        let movementMG: Double
    }

    let halfWindowSamples: Int
    private let sampleRate: Double
    private let upsampledRate: Double
    private let alignedHalfSamples: Int
    private let learningTarget: Int = 12

    // Running normal QRS template (4× upsampled, peak-aligned ±80 ms)
    private var template: [Double] = []
    private var normalBeatCount: Int = 0
    private var normalQRSWidthMs: Double = 80.0

    // Fast-adapting local baseline RR (strict N→N intervals only, last 7)
    private var normalRRs: RingBuffer<Double>
    private var previousBeatClass: BeatClass = .unknown
    private var prevRRMs: Double?
    private var prevPrevRRMs: Double?

    // 1-beat lookahead buffer
    private var pendingCandidate: CandidateBeat?

    init(sampleRate: Double) {
        self.sampleRate = max(1.0, sampleRate)
        self.upsampledRate = self.sampleRate * 4.0
        self.halfWindowSamples = max(4, Int(round(0.100 * self.sampleRate)))
        self.alignedHalfSamples = max(12, Int(round(0.080 * self.upsampledRate)))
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
    /// now that `nextCandidate` (and `RR_next`) is known.
    mutating func processCandidate(
        peak: DetectedRPeak,
        waveform: [Double]?,
        prSegment: [Double]?,
        preQrsEmgSegment: [Double]?,
        isArtifact: Bool,
        signalQuality: SignalQuality,
        movementMG: Double,
        strictness: Double
    ) -> ClassifiedBeatResult? {
        let aligned = waveform.flatMap { upsampleAndAlign($0) }
        let widthMs = aligned.map { estimateQRSWidthMs($0) }
        let peakAbs = aligned.map { maxAbs($0) } ?? (waveform.map { maxAbs($0) } ?? 0.0)

        let incoming = CandidateBeat(
            peak: peak,
            alignedWave: aligned,
            qrsWidthMs: widthMs,
            qrsPeakAbs: peakAbs,
            prSegment: prSegment,
            preQrsEmgSegment: preQrsEmgSegment,
            isArtifact: isArtifact,
            signalQuality: signalQuality,
            movementMG: movementMG
        )

        guard let candidate = pendingCandidate else {
            pendingCandidate = incoming
            return nil
        }
        pendingCandidate = incoming

        let s = min(1.0, max(0.0, strictness))
        let beat = finalize(candidate: candidate, nextCandidate: incoming, strictness: s)
        return ClassifiedBeatResult(
            beat: beat,
            prSegment: candidate.prSegment,
            signalQuality: candidate.signalQuality,
            movementMG: candidate.movementMG
        )
    }

    private mutating func finalize(
        candidate: CandidateBeat,
        nextCandidate: CandidateBeat,
        strictness s: Double
    ) -> Beat {
        let peak = candidate.peak
        let rrNextMs = nextCandidate.peak.rrMs

        if candidate.isArtifact {
            previousBeatClass = .artifact
            shiftRRHistory(with: peak.rrMs)
            return Beat(t: peak.timestamp, rrMs: peak.rrMs, amplitudeUV: peak.amplitudeUV, cls: .artifact)
        }

        let qrsWidth = candidate.qrsWidthMs ?? normalQRSWidthMs
        let medianRR = localMedianRRMs
        let plausibleRR = peak.rrMs.map { $0 >= RRFiltering.minPhysiologicalRRMs && $0 <= RRFiltering.maxPhysiologicalRRMs } ?? false

        // Learning phase: first 12 clean, low-noise beats build the normal QRS template & baseline RR
        if normalBeatCount < learningTarget {
            let isVeryPremature: Bool
            if let rr = peak.rrMs, let med = medianRR, normalRRs.count >= 4 {
                isVeryPremature = (rr / med) < 0.72
            } else {
                isVeryPremature = false
            }

            let learnEmgRatio = computeHpEmgRatio(emgSegment: candidate.preQrsEmgSegment, qrsPeakAbs: candidate.qrsPeakAbs)
            let cleanForLearning = candidate.signalQuality != .poor
                && candidate.signalQuality != .noContact
                && candidate.movementMG <= 100.0
                && learnEmgRatio <= 0.12

            if !isVeryPremature {
                if cleanForLearning, let wave = candidate.alignedWave {
                    updateLearningTemplate(wave: wave, widthMs: qrsWidth)
                    normalBeatCount += 1
                }
                // Strict N→N baseline update
                if plausibleRR, let rr = peak.rrMs, previousBeatClass == .normal {
                    normalRRs.append(rr)
                }
                previousBeatClass = .normal
                shiftRRHistory(with: peak.rrMs)
                return Beat(t: peak.timestamp, rrMs: peak.rrMs, amplitudeUV: peak.amplitudeUV, cls: .normal)
            }
        }

        // Morphology features on 4× upsampled peak-aligned QRS
        let correlation = templateCorrelation(for: candidate.alignedWave)

        // True 25 Hz HPF EMG ratio in -150...-40 ms pre-QRS window
        let emgRatio = computeHpEmgRatio(emgSegment: candidate.preQrsEmgSegment, qrsPeakAbs: candidate.qrsPeakAbs)
        let hasLocalEMG = emgRatio > lerp(0.12, 0.06, s)

        let rrRatioBase: Double? = (peak.rrMs != nil && medianRR != nil && medianRR! > 1.0)
            ? (peak.rrMs! / medianRR!) : nil
        let rrRatioPrev: Double? = (peak.rrMs != nil && prevRRMs != nil && prevRRMs! > 1.0)
            ? (peak.rrMs! / prevRRMs!) : nil

        // Gradual monotonic ramp / RSA rejection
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
        let abnormalMorphVES = hasAbnormalVESMorphology(correlation: correlation, isWideQRS: isWideQRS, strictness: s)
        let strongCoupletMorphVES = (correlation < 0.65) || (correlation < 0.78 && isWideQRS)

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

        // Couplet / run lookahead: check if nextCandidate also has abnormal VES morphology
        let nextIsLikelyVES: Bool
        if !nextCandidate.isArtifact, let nextWave = nextCandidate.alignedWave, let nextWidth = nextCandidate.qrsWidthMs {
            let nextCorr = templateCorrelation(for: nextWave)
            let nextWide = nextWidth > wideThresh
            nextIsLikelyVES = hasAbnormalVESMorphology(correlation: nextCorr, isWideQRS: nextWide, strictness: s)
        } else {
            nextIsLikelyVES = false
        }

        let coupletOrRunVES = strongCoupletMorphVES
            && (vesPremature || previousBeatClass == .ves)
            && (nextIsLikelyVES || previousBeatClass == .ves)

        // Interpolated VES at low resting HR (<= 63 bpm, medianRR >= 950 ms)
        let interpolatedVES: Bool
        if let rr = peak.rrMs, let rNext = rrNextMs, let med = medianRR,
           med >= 950.0,
           (rr + rNext) >= 0.85 * med && (rr + rNext) <= 1.18 * med,
           correlation < 0.62 && isWideQRS,
           candidate.signalQuality == .good && candidate.movementMG < 50.0 && !hasLocalEMG {
            interpolatedVES = true
        } else {
            interpolatedVES = false
        }

        let lateDiastolicVES = (correlation < 0.50)
            && (qrsWidth > max(130.0, 1.55 * normalQRSWidthMs))
            && (candidate.signalQuality == .good)
            && (candidate.movementMG < 40.0)
            && !hasLocalEMG

        let isVES = cleanSignalForVES && (
            (abnormalMorphVES && vesPremature && vesPauseConfirmed)
            || coupletOrRunVES
            || interpolatedVES
            || lateDiastolicVES
        )

        // --- SVES evaluation ---
        var isSVES = false
        if !isVES && cleanSignalForSVES && !hasLocalEMG && !isGradualRamp {
            if let rr = peak.rrMs, let rNext = rrNextMs, let med = medianRR,
               let rBase = rrRatioBase, let rPrev = rrRatioPrev,
               let prevRR = prevRRMs, rr > 1.0, prevRR > 1.0 {
                let abruptPremature = (rBase < lerp(0.82, 0.70, s)) && (rPrev < lerp(0.84, 0.72, s))
                let notSustainedFast = abs(rr - prevRR) / prevRR >= 0.10
                let postPauseRatio = (rNext / rr) >= lerp(1.15, 1.28, s)
                let postPauseBase = rNext >= lerp(0.82, 0.90, s) * med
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
            // Freeze QRS template during exercise / noise; update only on clean resting normal beats
            if let wave = candidate.alignedWave,
               wave.count == template.count,
               candidate.signalQuality == .good,
               candidate.movementMG < 45.0,
               !hasLocalEMG,
               correlation >= 0.82 {
                for i in 0..<template.count {
                    template[i] = 0.95 * template[i] + 0.05 * wave[i]
                }
                normalQRSWidthMs = 0.95 * normalQRSWidthMs + 0.05 * qrsWidth
            }
            // Strict N→N baseline update (freezes cleanly during bigeminy N-E-N-E)
            if plausibleRR, let rr = peak.rrMs, previousBeatClass == .normal {
                normalRRs.append(rr)
            }
        }

        previousBeatClass = cls
        shiftRRHistory(with: peak.rrMs)
        return Beat(t: peak.timestamp, rrMs: peak.rrMs, amplitudeUV: peak.amplitudeUV, cls: cls)
    }

    private func hasAbnormalVESMorphology(correlation: Double, isWideQRS: Bool, strictness s: Double) -> Bool {
        if s >= 0.50 {
            return (correlation < 0.68) || (correlation < 0.80 && isWideQRS)
        } else {
            return (correlation < lerp(0.78, 0.62, s)) || isWideQRS
        }
    }

    private func templateCorrelation(for alignedWave: [Double]?) -> Double {
        guard let wave = alignedWave, !template.isEmpty, wave.count == template.count else {
            return 1.0
        }
        return maxLagCorrelation(wave, template, maxLag: 4)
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

    // MARK: - 4× Catmull-Rom Cubic Upsampling & Alignment

    /// Upsample a 130 Hz QRS waveform by 4× (520 Hz) via Catmull-Rom cubic interpolation
    /// and center a fixed-length ±80 ms window on the exact 520 Hz peak.
    private func upsampleAndAlign(_ raw: [Double]) -> [Double]? {
        let up = upsampleCubic4x(raw)
        let targetLen = 2 * alignedHalfSamples + 1
        guard up.count >= targetLen else { return nil }

        let center = up.count / 2
        let searchRadius = min(12, center - alignedHalfSamples)
        let low = max(alignedHalfSamples, center - max(0, searchRadius))
        let high = min(up.count - 1 - alignedHalfSamples, center + max(0, searchRadius))
        guard low <= high else { return nil }

        var peakIdx = center
        var bestAbs = abs(up[peakIdx])
        for i in low...high {
            let a = abs(up[i])
            if a > bestAbs {
                bestAbs = a
                peakIdx = i
            }
        }

        let start = peakIdx - alignedHalfSamples
        let end = peakIdx + alignedHalfSamples
        return Array(up[start...end])
    }

    private func upsampleCubic4x(_ samples: [Double]) -> [Double] {
        let n = samples.count
        guard n >= 2 else { return samples }
        var out: [Double] = []
        out.reserveCapacity((n - 1) * 4 + 1)

        for i in 0..<(n - 1) {
            let p0 = samples[max(0, i - 1)]
            let p1 = samples[i]
            let p2 = samples[i + 1]
            let p3 = samples[min(n - 1, i + 2)]

            out.append(p1)
            for step in 1...3 {
                let t = Double(step) * 0.25
                let t2 = t * t
                let t3 = t2 * t
                let v = 0.5 * (
                    (2.0 * p1)
                    + (-p0 + p2) * t
                    + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                    + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
                )
                out.append(v)
            }
        }
        out.append(samples[n - 1])
        return out
    }

    /// RMS of 25 Hz high-pass-filtered pre-QRS EMG segment (-150...-40 ms) divided by QRS peak amplitude.
    private func computeHpEmgRatio(emgSegment: [Double]?, qrsPeakAbs: Double) -> Double {
        guard let seg = emgSegment, !seg.isEmpty, qrsPeakAbs > 50.0 else { return 0.0 }
        var sumSq = 0.0
        for v in seg {
            sumSq += v * v
        }
        let rms = (sumSq / Double(seg.count)).squareRoot()
        return rms / qrsPeakAbs
    }

    private func maxAbs(_ wave: [Double]) -> Double {
        var best = 0.0
        for v in wave {
            let a = abs(v)
            if a > best { best = a }
        }
        return best
    }

    private func estimateQRSWidthMs(_ alignedWave: [Double]) -> Double {
        guard alignedWave.count >= 5 else { return 80.0 }
        let center = alignedWave.count / 2
        let centerVal = alignedWave[center]
        let rawPeakAbs = abs(centerVal)
        guard rawPeakAbs > 1e-6 else { return 80.0 }

        // Remove a local DC offset ONLY when both ±80 ms outer edges are genuinely flat and
        // symmetric (true isoelectric baseline), never when wide VES flanks or discordant
        // ST/T waves are still sloping at the window boundaries.
        let n = alignedWave.count
        let edgeCount = max(1, n / 12)
        var leftSum = 0.0
        var rightSum = 0.0
        for i in 0..<edgeCount {
            leftSum += alignedWave[i]
            rightSum += alignedWave[n - 1 - i]
        }
        let leftMean = leftSum / Double(edgeCount)
        let rightMean = rightSum / Double(edgeCount)
        let rawEdge = 0.5 * (leftMean + rightMean)
        let leftSlope = abs(alignedWave[edgeCount] - alignedWave[0])
        let rightSlope = abs(alignedWave[n - 1 - edgeCount] - alignedWave[n - 1])
        let isFlatIsoelectricEdges = (leftSlope + rightSlope) < 0.04 * rawPeakAbs
            && abs(leftMean - rightMean) < 0.04 * rawPeakAbs
            && abs(rawEdge) <= 0.25 * rawPeakAbs
        let baseline: Double = isFlatIsoelectricEdges ? rawEdge : 0.0

        let peakAbs = abs(centerVal - baseline)
        guard peakAbs > 1e-6 else { return 80.0 }
        let threshold = 0.20 * peakAbs

        var left = center
        while left > 0 && abs(alignedWave[left - 1] - baseline) >= threshold {
            left -= 1
        }
        var right = center
        while right < alignedWave.count - 1 && abs(alignedWave[right + 1] - baseline) >= threshold {
            right += 1
        }
        let widthSamples = right - left + 1
        return (Double(widthSamples) / upsampledRate) * 1000.0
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
