import Foundation

/// Physically sound RR outlier flagging, pair-masked RMSSD calculation,
/// and batch zero-phase (`filtfilt`) RSA respiration estimation with max-gap splitting.
public enum RRFiltering {
    /// Canonical physiological RR bounds shared across R-peak tracking, beat classification,
    /// HRV, DFA-α1, arrhythmia detection, and sleep/backup filters.
    /// Lower bound `245 ms` (~245 bpm) preserves maximal efforts up to 223+ bpm (~269 ms);
    /// upper bound `2200 ms` (~27 bpm) preserves athletic resting bradycardia without keeping dropouts.
    public static let minPhysiologicalRRMs: Double = 245.0
    public static let maxPhysiologicalRRMs: Double = 2200.0

    /// Returns per-beat validity flags without shrinking the array:
    /// 1. Bounds check (`minPhysiologicalRRMs...maxPhysiologicalRRMs`, i.e. 245...2200 ms)
    /// 2. Median deviation check (> 30% from local median)
    /// 3. Strictly adjacent physical neighbor jump check `(i-1, i)` — rejects whichever beat
    ///    is farther from the local median, never comparing across gaps.
    public static func validityFlags(for rrs: [Double]) -> [Bool] {
        let n = rrs.count
        guard n > 0 else { return [] }

        var valid = Array(repeating: true, count: n)
        var bounded: [Double] = []
        bounded.reserveCapacity(n)

        for i in 0..<n {
            let v = rrs[i]
            if v.isFinite && v >= Self.minPhysiologicalRRMs && v <= Self.maxPhysiologicalRRMs {
                bounded.append(v)
            } else {
                valid[i] = false
            }
        }
        guard !bounded.isEmpty else { return valid }

        bounded.sort()
        let med = bounded[bounded.count / 2]

        // Pass 1: Median gate (> 30% deviation)
        if med > 1.0 {
            for i in 0..<n where valid[i] {
                if abs(rrs[i] - med) / med > 0.30 {
                    valid[i] = false
                }
            }
        }

        // Pass 2: Strictly adjacent physical neighbor jump check `(i-1, i)`
        if n >= 2 {
            var postJump = valid
            for i in 1..<n {
                guard valid[i - 1] && valid[i] else { continue }
                let a = rrs[i - 1]
                let b = rrs[i]
                let limit = max(220.0, 0.22 * min(a, b))
                if abs(b - a) > limit {
                    // Reject whichever beat deviates farther from the local median
                    if abs(b - med) >= abs(a - med) {
                        postJump[i] = false
                    } else {
                        postJump[i - 1] = false
                    }
                }
            }
            valid = postJump
        }

        return valid
    }

    /// Computes RMSSD strictly over physically adjacent valid pairs `(i-1, i)`.
    /// Requires hybrid minimum pairs: `>= 10` AND `>= 50%` of expected intervals in the epoch.
    /// Returns `nil` (never clamps!) if RMSSD exceeds 180 ms.
    public static func pairMaskedRMSSD(
        rrs: [Double],
        valid: [Bool],
        epochSeconds: Double = 30.0
    ) -> Double? {
        let n = min(rrs.count, valid.count)
        guard n >= 2 else { return nil }

        // Estimate expected beat count in epoch from valid median RR
        var validVals: [Double] = []
        validVals.reserveCapacity(n)
        for i in 0..<n where valid[i] {
            validVals.append(rrs[i])
        }
        guard !validVals.isEmpty else { return nil }
        validVals.sort()
        let medRR = validVals[validVals.count / 2]
        let expectedBeats = medRR > 1.0 ? Int(round((epochSeconds * 1000.0) / medRR)) : n
        let expectedPairs = max(1, expectedBeats - 1)
        let minPairs = max(10, Int(ceil(0.50 * Double(expectedPairs))))

        var sumSq = 0.0
        var pairCount = 0
        for i in 1..<n {
            if valid[i - 1] && valid[i] {
                let d = rrs[i] - rrs[i - 1]
                sumSq += d * d
                pairCount += 1
            }
        }

        guard pairCount >= minPairs else { return nil }
        let rmssd = (sumSq / Double(pairCount)).squareRoot()
        guard rmssd.isFinite, rmssd > 0, rmssd <= 180.0 else { return nil }
        return rmssd
    }

    /// Mean and min HR computed strictly from valid RR intervals.
    public static func hrStats(rrs: [Double], valid: [Bool]) -> (meanHR: Double?, minHR: Double?) {
        let n = min(rrs.count, valid.count)
        var sum = 0.0
        var maxRR = 0.0
        var count = 0
        for i in 0..<n where valid[i] {
            let v = rrs[i]
            sum += v
            if v > maxRR { maxRR = v }
            count += 1
        }
        guard count > 0 else { return (nil, nil) }
        let meanRR = sum / Double(count)
        let meanHR = meanRR > 1.0 ? (60_000.0 / meanRR) : nil
        let minHR = maxRR > 1.0 ? (60_000.0 / maxRR) : nil
        return (meanHR, minHR)
    }

    /// Merge live stream raw RR and H10 backup RR (stream wins; backup fills gaps > 3 s,
    /// deduplicating near-identical timestamps < 0.15 s to prevent artificial 0-ms jumps).
    public static func mergeRawRR(stream: [RawSleepRR], backup: [RawSleepRR]) -> [RawSleepRR] {
        let sortedStream = deduplicate(stream.filter { $0.t.isFinite && $0.ms.isFinite }.sorted { $0.t < $1.t })
        let sortedBackup = deduplicate(backup.filter { $0.t.isFinite && $0.ms.isFinite }.sorted { $0.t < $1.t })
        guard !sortedBackup.isEmpty else { return sortedStream }
        guard !sortedStream.isEmpty else { return sortedBackup }

        // Build covered intervals of stream beats (gaps <= 3.5 s count as covered)
        var covered: [(Timestamp, Timestamp)] = []
        var curStart = sortedStream[0].t
        var curEnd = sortedStream[0].t
        for i in 1..<sortedStream.count {
            let t = sortedStream[i].t
            if t - curEnd <= 3.5 {
                curEnd = t
            } else {
                covered.append((curStart - 0.5, curEnd + 0.5))
                curStart = t
                curEnd = t
            }
        }
        covered.append((curStart - 0.5, curEnd + 0.5))

        var merged = sortedStream
        merged.reserveCapacity(sortedStream.count + sortedBackup.count)
        var covIdx = 0
        for b in sortedBackup {
            while covIdx < covered.count && covered[covIdx].1 < b.t {
                covIdx += 1
            }
            let isCovered = covIdx < covered.count && b.t >= covered[covIdx].0 && b.t <= covered[covIdx].1
            if !isCovered {
                merged.append(b)
            }
        }
        merged.sort { $0.t < $1.t }
        return deduplicate(merged)
    }

    private static func deduplicate(_ sorted: [RawSleepRR]) -> [RawSleepRR] {
        guard sorted.count >= 2 else { return sorted }
        var out: [RawSleepRR] = [sorted[0]]
        out.reserveCapacity(sorted.count)
        for i in 1..<sorted.count {
            if (sorted[i].t - out[out.count - 1].t) >= 0.15 {
                out.append(sorted[i])
            }
        }
        return out
    }
}

/// Batch zero-phase (`filtfilt`) RSA respiration estimator on real-timestamped RR series.
/// - Splits at gaps > 3.0 s (never interpolates across long gaps)
/// - Interpolates valid beats onto a uniform 4 Hz grid
/// - Applies zero-phase 0.10–0.50 Hz Butterworth bandpass
/// - Evaluates centered 60 s windows per epoch using spectral peak concentration + Nyquist guard.
public enum RSARespirationEstimator {
    private static let resampleHz: Double = 4.0
    private static let maxGapSeconds: Double = 3.0

    /// Returns an array aligned 1:1 with `epochs` containing estimated breaths/min (or `nil`).
    /// When `onlyMissing` is true, epochs that already have a valid `respirationRate` skip DFT work.
    public static func estimatePerEpoch(rawRR: [RawSleepRR], epochs: [EpochSummary], onlyMissing: Bool = false) -> [Double?] {
        guard !rawRR.isEmpty, !epochs.isEmpty else {
            return Array(repeating: nil, count: epochs.count)
        }
        if onlyMissing && !epochs.contains(where: { $0.respirationRate == nil }) {
            return Array(repeating: nil, count: epochs.count)
        }

        let sorted = rawRR.filter { $0.t.isFinite && $0.ms.isFinite }.sorted { $0.t < $1.t }

        // 1. Validate RR in ~60 s local blocks so slow HR drift across the night doesn't trip the 30% median gate
        var validPoints: [(t: Timestamp, ms: Double)] = []
        validPoints.reserveCapacity(sorted.count)

        var blockStartIdx = 0
        while blockStartIdx < sorted.count {
            let t0 = sorted[blockStartIdx].t
            var blockEndIdx = blockStartIdx + 1
            while blockEndIdx < sorted.count && (sorted[blockEndIdx].t - t0) < 60.0 {
                blockEndIdx += 1
            }
            let slice = sorted[blockStartIdx..<blockEndIdx]
            let rrs = slice.map { $0.ms }
            let flags = RRFiltering.validityFlags(for: rrs)
            for (offset, item) in slice.enumerated() where flags[offset] {
                validPoints.append((t: item.t, ms: item.ms))
            }
            blockStartIdx = blockEndIdx
        }

        guard validPoints.count >= 20 else {
            return Array(repeating: nil, count: epochs.count)
        }

        // 2. Split into contiguous segments at gaps > 3.0 s
        var segments: [[(t: Timestamp, ms: Double)]] = []
        var currentSeg: [(t: Timestamp, ms: Double)] = [validPoints[0]]
        for i in 1..<validPoints.count {
            if (validPoints[i].t - validPoints[i - 1].t) > maxGapSeconds {
                if currentSeg.count >= 20 {
                    segments.append(currentSeg)
                }
                currentSeg = [validPoints[i]]
            } else {
                currentSeg.append(validPoints[i])
            }
        }
        if currentSeg.count >= 20 {
            segments.append(currentSeg)
        }

        // 3. Resample each contiguous segment to 4 Hz & zero-phase bandpass (0.10–0.50 Hz)
        struct FilteredSegment {
            let startTime: Timestamp
            let endTime: Timestamp
            let filtered4Hz: [Double]
            let meanRRMs: Double
        }

        var filteredSegments: [FilteredSegment] = []
        for seg in segments {
            let tStart = seg[0].t
            let tEnd = seg[seg.count - 1].t
            let duration = tEnd - tStart
            // Guard against corrupted timestamps causing absurd multi-GB allocations (max 24 h contiguous)
            guard duration.isFinite, duration >= 30.0, duration <= 86_400.0 else { continue }

            let meanRR = seg.reduce(0.0) { $0 + $1.ms } / Double(seg.count)
            let sampleCount = Int(floor(duration * resampleHz)) + 1
            guard sampleCount >= 120, sampleCount <= 400_000 else { continue }

            // Linear interpolation onto 4 Hz grid (avoids cubic spline ringing)
            var uniform = Array(repeating: 0.0, count: sampleCount)
            var srcIdx = 0
            for k in 0..<sampleCount {
                let tk = tStart + Double(k) / resampleHz
                while srcIdx + 1 < seg.count && seg[srcIdx + 1].t < tk {
                    srcIdx += 1
                }
                if srcIdx + 1 < seg.count {
                    let tA = seg[srcIdx].t
                    let tB = seg[srcIdx + 1].t
                    let dt = tB - tA
                    if dt > 1e-6 {
                        let frac = min(1.0, max(0.0, (tk - tA) / dt))
                        uniform[k] = seg[srcIdx].ms * (1.0 - frac) + seg[srcIdx + 1].ms * frac
                    } else {
                        uniform[k] = seg[srcIdx].ms
                    }
                } else {
                    uniform[k] = seg[seg.count - 1].ms
                }
            }

            // Remove DC mean before zero-phase bandpass
            let uMean = uniform.reduce(0.0, +) / Double(sampleCount)
            for k in 0..<sampleCount {
                uniform[k] -= uMean
            }

            let bp = zeroPhaseBandpass(uniform, lowHz: 0.10, highHz: 0.50, sampleRate: resampleHz)
            filteredSegments.append(FilteredSegment(
                startTime: tStart,
                endTime: tEnd,
                filtered4Hz: bp,
                meanRRMs: meanRR
            ))
        }

        // 4. Evaluate each epoch in chronological order (mapping results back to original indices)
        var results: [Double?] = Array(repeating: nil, count: epochs.count)
        guard !filteredSegments.isEmpty else { return results }

        let epochOrder = epochs.indices
            .filter { epochs[$0].start.isFinite && epochs[$0].duration.isFinite && epochs[$0].duration > 0 }
            .sorted { epochs[$0].start < epochs[$1].start }
        var segIdx = 0
        for eIdx in epochOrder {
            let ep = epochs[eIdx]
            if onlyMissing && ep.respirationRate != nil {
                continue
            }
            let epCenter = ep.start + ep.duration * 0.5
            while segIdx < filteredSegments.count && filteredSegments[segIdx].endTime < ep.start {
                segIdx += 1
            }
            guard segIdx < filteredSegments.count else { break }
            let seg = filteredSegments[segIdx]

            // Require the epoch itself to lie inside the contiguous gap-free segment (2 s edge tolerance for first/last beat)
            guard ep.start >= seg.startTime - 2.0 && (ep.start + ep.duration) <= seg.endTime + 2.0 else {
                continue
            }

            let winStart = max(seg.startTime, epCenter - 30.0)
            let winEnd = min(seg.endTime, epCenter + 30.0)
            guard (winEnd - winStart) >= 30.0 else { continue }

            let idxLow = max(0, Int(floor((winStart - seg.startTime) * resampleHz)))
            let idxHigh = min(seg.filtered4Hz.count - 1, Int(ceil((winEnd - seg.startTime) * resampleHz)))
            let winLen = idxHigh - idxLow + 1
            guard winLen >= 120 else { continue }

            let window = Array(seg.filtered4Hz[idxLow...idxHigh])
            // Respect Nyquist limit of the underlying heart rate (max f = 0.48 * HR_Hz)
            let hrHz = seg.meanRRMs > 1.0 ? (1000.0 / seg.meanRRMs) : 1.0
            let nyquistCapHz = min(0.50, 0.48 * hrHz)
            guard nyquistCapHz >= 0.16 else { continue }

            results[eIdx] = spectralRespirationRate(window: window, sampleRate: resampleHz, maxHz: nyquistCapHz)
        }

        return results
    }

    /// Zero-phase (`filtfilt`) 2nd-order Butterworth bandpass with reflected edge padding.
    private static func zeroPhaseBandpass(
        _ signal: [Double],
        lowHz: Double,
        highHz: Double,
        sampleRate: Double
    ) -> [Double] {
        let n = signal.count
        guard n >= 16 else { return signal }
        let pad = min(24, n - 1)

        var padded: [Double] = []
        padded.reserveCapacity(n + 2 * pad)
        for i in stride(from: pad, through: 1, by: -1) {
            padded.append(2.0 * signal[0] - signal[i])
        }
        padded.append(contentsOf: signal)
        for i in 1...pad {
            padded.append(2.0 * signal[n - 1] - signal[n - 1 - i])
        }

        // Forward pass
        var fwd = Array(repeating: 0.0, count: padded.count)
        var bpFwd = BandpassFilter(lowCutoffHz: lowHz, highCutoffHz: highHz, sampleRate: sampleRate)
        for i in 0..<padded.count {
            fwd[i] = bpFwd.process(padded[i])
        }

        // Reverse pass
        var rev = Array(repeating: 0.0, count: padded.count)
        var bpRev = BandpassFilter(lowCutoffHz: lowHz, highCutoffHz: highHz, sampleRate: sampleRate)
        for i in stride(from: padded.count - 1, through: 0, by: -1) {
            rev[i] = bpRev.process(fwd[i])
        }

        return Array(rev[pad..<(pad + n)])
    }

    /// Estimates dominant respiratory frequency via Hann-windowed DFT with spectral concentration gate
    /// and a low 4 ms RMS amplitude floor (avoids deleting real low-HRV RSA while rejecting flat noise).
    private static func spectralRespirationRate(
        window: [Double],
        sampleRate: Double,
        maxHz: Double
    ) -> Double? {
        let n = window.count
        guard n >= 64 else { return nil }

        // Check RMS amplitude floor (>= 4.0 ms)
        var sumSq = 0.0
        for v in window { sumSq += v * v }
        let rms = (sumSq / Double(n)).squareRoot()
        guard rms >= 4.0 else { return nil }

        // Apply Hann window
        var wSig = Array(repeating: 0.0, count: n)
        let denom = Double(max(1, n - 1))
        for i in 0..<n {
            let hann = 0.5 * (1.0 - cos(2.0 * .pi * Double(i) / denom))
            wSig[i] = window[i] * hann
        }

        // Evaluate DFT power on 0.01 Hz grid from 0.10 Hz to maxHz using Goertzel's algorithm
        // (zero trig calls inside the inner loop -> ~80-100x faster, mathematically identical power).
        guard maxHz.isFinite, maxHz > 0.10 else { return nil }
        let stepHz = 0.01
        let numBins = max(1, Int(floor((maxHz - 0.10) / stepHz)) + 1)
        var freqs = Array(repeating: 0.0, count: numBins)
        var powers = Array(repeating: 0.0, count: numBins)
        var totalPower = 0.0
        var peakBin = 0
        var peakPower = -1.0

        for b in 0..<numBins {
            let f = 0.10 + Double(b) * stepHz
            freqs[b] = f
            let omega = 2.0 * .pi * f / sampleRate
            let coeff = 2.0 * cos(omega)
            var s1 = 0.0
            var s2 = 0.0
            for i in 0..<n {
                let s0 = wSig[i] + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            let p = max(0.0, s1 * s1 + s2 * s2 - coeff * s1 * s2)
            powers[b] = p
            totalPower += p
            if p > peakPower {
                peakPower = p
                peakBin = b
            }
        }

        guard totalPower > 1e-9 else { return nil }

        // Spectral concentration around main peak (±0.04 Hz = ±4 bins)
        let lowB = max(0, peakBin - 4)
        let highB = min(numBins - 1, peakBin + 4)
        var bandPower = 0.0
        for b in lowB...highB {
            bandPower += powers[b]
        }
        let concentration = bandPower / totalPower
        guard concentration >= 0.35 else { return nil }

        let bpm = freqs[peakBin] * 60.0
        return (bpm >= 6.0 && bpm <= 30.0) ? bpm : nil
    }
}
