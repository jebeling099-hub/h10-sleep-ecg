import Foundation

/// Pure, unit-testable endurance sports analytics for Polar H10 + GPS:
/// - Real-time DFA-alpha1 (Detrended Fluctuation Analysis, scales 4...16) with artifact gate
/// - Minetti Grade Adjusted Pace (GAP)
/// - Aerobic Decoupling / Cardiac Drift (Pa:Hr %)
/// - Kilometer Splits & Best Efforts (1 km, 3 km, 5 km, 10 km)
/// - Edwards TRIMP training load
/// - Standard GPX 1.1 export (with Garmin TrackPointExtension `<gpxtpx:hr>` & `<gpxtpx:cad>`) & GPX route parser
public enum WorkoutAnalytics {
    // MARK: - 1. Real-Time DFA-alpha1 (Short-term fractal correlation scaling exponent)

    public struct DFAResult: Sendable, Equatable {
        public let alpha1: Double
        /// Fraction of beats flagged & interpolated (`0.0...0.05` when accepted).
        public let artifactFraction: Double
        /// Percentage of beats flagged & interpolated (`0.0...5.0 %` when accepted).
        public var artifactPercent: Double { artifactFraction * 100.0 }
        /// Number of RR intervals in the analyzed window.
        public let beatCount: Int
        /// Coefficient of determination (`R²`) of the log-log fit over scales 4...16.
        public let rSquared: Double
        /// True when artifact rate, beat count, and log-log fit meet Kubios/Rogers quality standards.
        public var isReliable: Bool {
            beatCount >= 100 && artifactFraction <= 0.05 && rSquared >= 0.80
        }

        public init(alpha1: Double, artifactFraction: Double, beatCount: Int, rSquared: Double) {
            self.alpha1 = alpha1
            self.artifactFraction = artifactFraction
            self.beatCount = beatCount
            self.rSquared = rSquared
        }
    }

    /// Computes short-term DFA-alpha1 over a ~2-minute RR window (typically 180–360 beats at exercise HR)
    /// following the Peng et al. (1995) / Rogers et al. (2021) / Kubios HRV standard:
    /// 1. Local centered 11-beat median filter (excluding the center beat) with adaptive 20% threshold
    ///    so HR drift across a 2-min ramp doesn't cause false rejections or hide small ectopy.
    /// 2. Strict 5% artifact quality gate (`artifactFraction <= 0.05`, `count >= 100`).
    /// 3. **Cubic Hermite (Catmull-Rom) spline interpolation replacement** of flagged beats (never deleting/shifting the series!).
    /// 4. **Bidirectional non-overlapping linear detrending** (forward + backward) over scales `4...16`.
    /// 5. OLS log-log regression with `R² >= 0.80` linearity check.
    public static func computeDFAAlpha1(rrMs: [Double]) -> Double? {
        computeDFAResult(rrMs: rrMs)?.alpha1
    }

    public static func computeDFAResult(rrMs: [Double]) -> DFAResult? {
        let rawCount = rrMs.count
        guard rawCount >= 100 else { return nil }

        // 1. Flag physiologically impossible beats & local-median outliers (excluding center beat)
        var valid = Array(repeating: true, count: rawCount)
        var scratch: [Double] = []
        scratch.reserveCapacity(12)

        for i in 0..<rawCount {
            let v = rrMs[i]
            // Allow down to 245 ms (~245 bpm) so maximal HR 223 bpm (~269 ms) is never clipped
            if !v.isFinite || v < RRFiltering.minPhysiologicalRRMs || v > RRFiltering.maxPhysiologicalRRMs {
                valid[i] = false
            }
        }

        for i in 0..<rawCount where valid[i] {
            scratch.removeAll(keepingCapacity: true)
            let lo = max(0, i - 5)
            let hi = min(rawCount - 1, i + 5)
            for j in lo...hi where j != i && valid[j] {
                scratch.append(rrMs[j])
            }
            guard scratch.count >= 3 else { continue }
            scratch.sort()
            let localMed = scratch[scratch.count / 2]
            // 20% threshold from local neighborhood median (Kubios-style ectopic/artifact detection)
            let maxDiff = max(60.0, 0.20 * localMed)
            if abs(rrMs[i] - localMed) > maxDiff {
                valid[i] = false
            }
        }

        var invalidCount = 0
        for isValid in valid where !isValid { invalidCount += 1 }
        let artifactFrac = Double(invalidCount) / Double(rawCount)

        // 2. Strict 5% artifact gate (Rogers et al. 2021)
        guard artifactFrac <= 0.05 else { return nil }

        // 3. Cubic Hermite (Catmull-Rom) spline interpolation replacement (Lipponen & Tarvainen / Kubios style)
        //    preserves exact beat count, temporal alignment, and smooth short-scale fluctuations (n = 4...6).
        var corrected = rrMs
        if invalidCount > 0 {
            let validIndices = (0..<rawCount).filter { valid[$0] }
            guard !validIndices.isEmpty else { return nil }

            func findPrevValid(before idx: Int) -> Int? {
                var k = idx - 1
                while k >= 0 { if valid[k] { return k }; k -= 1 }
                return nil
            }
            func findNextValid(after idx: Int) -> Int? {
                var k = idx + 1
                while k < rawCount { if valid[k] { return k }; k += 1 }
                return nil
            }

            var i = 0
            while i < rawCount {
                if valid[i] { i += 1; continue }
                let gapStart = i
                while i < rawCount && !valid[i] { i += 1 }
                let gapEnd = i - 1

                let p1Idx = findPrevValid(before: gapStart)
                let p2Idx = findNextValid(after: gapEnd)

                if let i1 = p1Idx, let i2 = p2Idx {
                    let y1 = rrMs[i1]
                    let y2 = rrMs[i2]
                    let span = Double(i2 - i1)
                    if let i0 = findPrevValid(before: i1), let i3 = findNextValid(after: i2) {
                        let y0 = rrMs[i0]
                        let y3 = rrMs[i3]
                        let m1 = (y2 - y0) / max(1.0, Double(i2 - i0)) * span
                        let m2 = (y3 - y1) / max(1.0, Double(i3 - i1)) * span
                        for k in gapStart...gapEnd {
                            let t = Double(k - i1) / span
                            let t2 = t * t
                            let t3 = t2 * t
                            let h00 = 2.0 * t3 - 3.0 * t2 + 1.0
                            let h10 = t3 - 2.0 * t2 + t
                            let h01 = -2.0 * t3 + 3.0 * t2
                            let h11 = t3 - t2
                            let interp = h00 * y1 + h10 * m1 + h01 * y2 + h11 * m2
                            corrected[k] = min(RRFiltering.maxPhysiologicalRRMs, max(RRFiltering.minPhysiologicalRRMs, interp))
                        }
                    } else {
                        for k in gapStart...gapEnd {
                            let t = Double(k - i1) / span
                            corrected[k] = y1 + t * (y2 - y1)
                        }
                    }
                } else if let i1 = p1Idx {
                    let fill = rrMs[i1]
                    for k in gapStart...gapEnd { corrected[k] = fill }
                } else if let i2 = p2Idx {
                    let fill = rrMs[i2]
                    for k in gapStart...gapEnd { corrected[k] = fill }
                } else {
                    return nil
                }
            }
        }

        // 4. Zero-mean integrated profile y(k) = sum_{i=0..k} (RR_i - mean) — forward AND reversed
        //    so bidirectional DFA is 100% mathematically time-reversal symmetric (Peng et al. 1995).
        let n = corrected.count
        let mean = corrected.reduce(0.0, +) / Double(n)
        var yFwd = Array(repeating: 0.0, count: n)
        var yRev = Array(repeating: 0.0, count: n)
        var runFwd = 0.0
        var runRev = 0.0
        for i in 0..<n {
            runFwd += corrected[i] - mean
            yFwd[i] = runFwd
            runRev += corrected[n - 1 - i] - mean
            yRev[i] = runRev
        }

        // 5. Bidirectional non-overlapping linear detrending across scales 4...16
        let scales = 4...16
        var logN: [Double] = []
        var logF: [Double] = []
        logN.reserveCapacity(scales.count)
        logF.reserveCapacity(scales.count)

        for boxSize in scales {
            let numBoxes = n / boxSize
            guard numBoxes >= 4 else { continue }

            let m = Double(boxSize)
            let meanX = (m - 1.0) * 0.5
            var varX = 0.0
            for j in 0..<boxSize {
                let dx = Double(j) - meanX
                varX += dx * dx
            }
            guard varX > 1e-9 else { continue }

            var sumSqErr = 0.0

            // Forward pass (0 ..< numBoxes * boxSize)
            for b in 0..<numBoxes {
                let base = b * boxSize
                sumSqErr += boxLinearDetrendSSE(y: yFwd, base: base, boxSize: boxSize, m: m, meanX: meanX, varX: varX)
            }
            // Reversed pass (0 ..< numBoxes * boxSize of reversed profile -> uses tail beats identically)
            for b in 0..<numBoxes {
                let base = b * boxSize
                sumSqErr += boxLinearDetrendSSE(y: yRev, base: base, boxSize: boxSize, m: m, meanX: meanX, varX: varX)
            }

            let totalSamples = Double(2 * numBoxes * boxSize)
            let rms = (sumSqErr / totalSamples).squareRoot()
            if rms > 1e-9 && rms.isFinite {
                logN.append(log(m))
                logF.append(log(rms))
            }
        }

        guard logN.count >= 8 else { return nil }

        // 6. OLS log-log linear regression + R² goodness-of-fit check
        let countD = Double(logN.count)
        let mx = logN.reduce(0.0, +) / countD
        let my = logF.reduce(0.0, +) / countD
        var num = 0.0
        var den = 0.0
        var ssTot = 0.0
        for i in 0..<logN.count {
            let dx = logN[i] - mx
            let dy = logF[i] - my
            num += dx * dy
            den += dx * dx
            ssTot += dy * dy
        }
        guard den > 1e-9 else { return nil }
        let alpha1 = num / den
        guard alpha1.isFinite, alpha1 >= 0.15, alpha1 <= 2.5 else { return nil }

        let intercept = my - alpha1 * mx
        var ssRes = 0.0
        for i in 0..<logN.count {
            let err = logF[i] - (intercept + alpha1 * logN[i])
            ssRes += err * err
        }
        let rSquared = ssTot > 1e-12 ? max(0.0, min(1.0, 1.0 - (ssRes / ssTot))) : 1.0
        guard rSquared >= 0.80 else { return nil }

        return DFAResult(
            alpha1: alpha1,
            artifactFraction: artifactFrac,
            beatCount: n,
            rSquared: rSquared
        )
    }

    // MARK: - 1b. Guided DFA-alpha1 Step/Ramp Threshold Test (LT1 & LT2 Regression)

    public struct DFAThresholdSample: Sendable, Codable, Equatable, Identifiable {
        public let id: UUID
        public let timestamp: Timestamp
        public let stepIndex: Int
        public let heartRate: Double
        public let dfaAlpha1: Double
        public let artifactFraction: Double
        public let rSquared: Double

        public init(
            id: UUID = UUID(),
            timestamp: Timestamp,
            stepIndex: Int,
            heartRate: Double,
            dfaAlpha1: Double,
            artifactFraction: Double,
            rSquared: Double
        ) {
            self.id = id
            self.timestamp = timestamp
            self.stepIndex = stepIndex
            self.heartRate = heartRate
            self.dfaAlpha1 = dfaAlpha1
            self.artifactFraction = artifactFraction
            self.rSquared = rSquared
        }
    }

    public struct DFAThresholdTestResult: Sendable, Codable, Equatable {
        public let date: Date
        public let activityType: ActivityType
        public let lt1HeartRateBPM: Int?
        public let lt2HeartRateBPM: Int?
        public let slope: Double
        public let intercept: Double
        public let rSquared: Double
        public let sampleCount: Int
        public let samples: [DFAThresholdSample]

        public init(
            date: Date,
            activityType: ActivityType,
            lt1HeartRateBPM: Int?,
            lt2HeartRateBPM: Int?,
            slope: Double,
            intercept: Double,
            rSquared: Double,
            sampleCount: Int,
            samples: [DFAThresholdSample]
        ) {
            self.date = date
            self.activityType = activityType
            self.lt1HeartRateBPM = lt1HeartRateBPM
            self.lt2HeartRateBPM = lt2HeartRateBPM
            self.slope = slope
            self.intercept = intercept
            self.rSquared = rSquared
            self.sampleCount = sampleCount
            self.samples = samples
        }
    }

    /// Fits an OLS linear regression `DFA-alpha1 = intercept + slope * HR` across clean ramp-test samples
    /// (`artifactFraction <= 0.05`) to estimate LT1 (`alpha1 = 0.75`) and LT2 (`alpha1 = 0.50`) in bpm.
    ///
    /// Following Rogers & Gronwald's DFA-alpha1 guidance, the regression targets the physiologically
    /// linear transition zone (`alpha1` in `0.35...1.05`) so high low-intensity plateaus (`> 1.1`)
    /// do not bias LT1/LT2 upward. Falls back to `0.25...1.20` and then all valid samples when needed.
    public static func computeThresholdTestResult(
        samples: [DFAThresholdSample],
        activityType: ActivityType,
        date: Date = Date()
    ) -> DFAThresholdTestResult? {
        let valid = samples.filter {
            $0.artifactFraction <= 0.05 &&
            $0.heartRate.isFinite && $0.heartRate >= 80.0 && $0.heartRate <= 235.0 &&
            $0.dfaAlpha1.isFinite && $0.dfaAlpha1 >= 0.20 && $0.dfaAlpha1 <= 1.80
        }
        guard valid.count >= 4 else { return nil }

        let allHrs = valid.map(\.heartRate)
        guard let allMinHR = allHrs.min(), let allMaxHR = allHrs.max(), (allMaxHR - allMinHR) >= 12.0 else {
            return nil
        }

        func hasSufficientSpread(_ subset: [DFAThresholdSample], minSpan: Double) -> Bool {
            guard subset.count >= 4 else { return false }
            let hrs = subset.map(\.heartRate)
            guard let lo = hrs.min(), let hi = hrs.max() else { return false }
            return (hi - lo) >= minSpan
        }

        let primaryZone = valid.filter { $0.dfaAlpha1 >= 0.35 && $0.dfaAlpha1 <= 1.05 }
        let widerZone = valid.filter { $0.dfaAlpha1 >= 0.25 && $0.dfaAlpha1 <= 1.20 }
        let fitSet: [DFAThresholdSample]
        if hasSufficientSpread(primaryZone, minSpan: 10.0) {
            fitSet = primaryZone
        } else if hasSufficientSpread(widerZone, minSpan: 10.0) {
            fitSet = widerZone
        } else {
            fitSet = valid
        }

        let fitHrs = fitSet.map(\.heartRate)
        let n = Double(fitSet.count)
        let meanX = fitHrs.reduce(0.0, +) / n
        let meanY = fitSet.map(\.dfaAlpha1).reduce(0.0, +) / n

        var num = 0.0
        var den = 0.0
        var ssTot = 0.0
        for s in fitSet {
            let dx = s.heartRate - meanX
            let dy = s.dfaAlpha1 - meanY
            num += dx * dy
            den += dx * dx
            ssTot += dy * dy
        }
        guard den > 1e-9 else { return nil }
        let slope = num / den
        // DFA-alpha1 must decrease with increasing HR for a valid progressive ramp
        guard slope < -0.002 else { return nil }
        let intercept = meanY - slope * meanX

        var ssRes = 0.0
        for s in fitSet {
            let err = s.dfaAlpha1 - (intercept + slope * s.heartRate)
            ssRes += err * err
        }
        let rSquared = ssTot > 1e-12 ? max(0.0, min(1.0, 1.0 - (ssRes / ssTot))) : 0.0

        let rawLT1 = (0.75 - intercept) / slope
        let rawLT2 = (0.50 - intercept) / slope

        let lt1: Int? = (rawLT1.isFinite && rawLT1 >= 85.0 && rawLT1 <= 230.0) ? Int(rawLT1.rounded()) : nil
        let lt2: Int? = (rawLT2.isFinite && rawLT2 >= 100.0 && rawLT2 <= 235.0 && (lt1 == nil || rawLT2 > rawLT1)) ? Int(rawLT2.rounded()) : nil

        return DFAThresholdTestResult(
            date: date,
            activityType: activityType,
            lt1HeartRateBPM: lt1,
            lt2HeartRateBPM: lt2,
            slope: slope,
            intercept: intercept,
            rSquared: rSquared,
            sampleCount: valid.count,
            samples: valid
        )
    }

    /// Strictly validates a completed DFA-α1 threshold test before proposing a 5-zone update:
    /// requires valid LT1 & LT2, `HRrest < LT1 < LT2 < HRmax`, `(LT2 - LT1) >= 10 bpm`,
    /// `sampleCount >= 4`, `R² >= 0.55`, and low artifact rate (`<= 5%` average & per-sample).
    public static func evaluateZoneProposal(
        from result: DFAThresholdTestResult,
        restingHR: Double?,
        maxHR: Double
    ) -> Result<ThresholdZoneProposal, ThresholdValidationError> {
        guard let lt1 = result.lt1HeartRateBPM, let lt2 = result.lt2HeartRateBPM else {
            return .failure(.missingThresholds)
        }
        guard result.sampleCount >= 4, result.rSquared.isFinite, result.rSquared >= 0.55 else {
            return .failure(.lowConfidence)
        }
        let sampleArtifacts = result.samples.map(\.artifactFraction).filter(\.isFinite)
        let avgArtifact = sampleArtifacts.isEmpty ? 0.0 : (sampleArtifacts.reduce(0.0, +) / Double(sampleArtifacts.count))
        let maxArtifact = sampleArtifacts.max() ?? 0.0
        guard avgArtifact <= 0.05 && maxArtifact <= 0.05 else {
            return .failure(.highArtifacts)
        }
        if let rhr = restingHR, rhr.isFinite, rhr >= 25.0, Double(lt1) <= rhr {
            return .failure(.belowRestingHR)
        }
        guard lt1 < lt2 else {
            return .failure(.invalidOrder)
        }
        guard (lt2 - lt1) >= 10 else {
            return .failure(.insufficientGap)
        }
        guard maxHR.isFinite, Double(lt2) < maxHR else {
            return .failure(.aboveMaxHR)
        }

        let anchors = ThresholdAnchors(
            lt1BPM: lt1,
            lt2BPM: lt2,
            testDate: result.date,
            rSquared: result.rSquared,
            avgArtifactFraction: avgArtifact,
            sourceLabel: "DFA-α1-Schwellentest (\(result.activityType.displayName))"
        )
        return .success(ThresholdZoneProposal(
            anchors: anchors,
            rSquared: result.rSquared,
            avgArtifactFraction: avgArtifact,
            sampleCount: result.sampleCount
        ))
    }

    @inline(__always)
    private static func boxLinearDetrendSSE(
        y: [Double],
        base: Int,
        boxSize: Int,
        m: Double,
        meanX: Double,
        varX: Double
    ) -> Double {
        var sumY = 0.0
        for j in 0..<boxSize { sumY += y[base + j] }
        let meanY = sumY / m

        var covXY = 0.0
        for j in 0..<boxSize {
            covXY += (Double(j) - meanX) * (y[base + j] - meanY)
        }
        let slope = covXY / varX
        let intercept = meanY - slope * meanX

        var sse = 0.0
        for j in 0..<boxSize {
            let diff = y[base + j] - (intercept + slope * Double(j))
            sse += diff * diff
        }
        return sse
    }
    // MARK: - 2. Haversine Distance & Grade Adjusted Pace (GAP)

    public static func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        let c = 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
        return r * c
    }

    /// Minetti (2002) metabolic cost polynomial for running on grade `g` (-0.30...+0.30).
    /// Returns Grade Adjusted Pace in seconds/km (equivalent flat-ground pace).
    public static func gradeAdjustedPace(paceSecondsPerKm: Double, grade: Double) -> Double {
        guard paceSecondsPerKm.isFinite, paceSecondsPerKm > 0 else { return paceSecondsPerKm }
        let g = min(0.30, max(-0.30, grade))
        let costAtGrade = 155.4 * pow(g, 5) - 30.4 * pow(g, 4) - 43.3 * pow(g, 3) + 46.3 * pow(g, 2) + 19.5 * g + 3.6
        let flatCost = 3.6
        let factor = max(0.65, min(2.4, costAtGrade / flatCost))
        return paceSecondsPerKm / factor
    }

    // MARK: - 3. Aerobic Decoupling / Cardiac Drift (Pa:Hr %)

    /// Compares Speed/HR efficiency in the 1st half vs. 2nd half of the route.
    /// Positive percentage indicates cardiac drift (HR rose for the same speed; < 5% = strong aerobic base).
    public static func computeCardiacDriftPercent(points: [RoutePoint]) -> Double? {
        let moving = points.filter { $0.speed >= 1.0 && ($0.hr ?? 0) >= 70 }
        guard moving.count >= 40 else { return nil }
        let mid = moving.count / 2
        let first = moving[0..<mid]
        let second = moving[mid..<moving.count]

        let speed1 = first.reduce(0.0) { $0 + $1.speed } / Double(first.count)
        let hr1 = first.reduce(0.0) { $0 + Double($1.hr ?? 0) } / Double(first.count)
        let speed2 = second.reduce(0.0) { $0 + $1.speed } / Double(second.count)
        let hr2 = second.reduce(0.0) { $0 + Double($1.hr ?? 0) } / Double(second.count)

        guard hr1 > 1, hr2 > 1, speed1 > 0.1 else { return nil }
        let ef1 = speed1 / hr1
        let ef2 = speed2 / hr2
        guard ef1 > 1e-9 else { return nil }
        let drift = ((ef1 - ef2) / ef1) * 100.0
        return drift.isFinite ? drift : nil
    }

    // MARK: - 4. Kilometer Splits

    public static func computeKilometerSplits(points: [RoutePoint]) -> [KilometerSplit] {
        guard points.count >= 2 else { return [] }
        var splits: [KilometerSplit] = []

        var kmIndex = 1
        var accumDist = 0.0
        var splitStartTime = points[0].t
        var splitHRSum = 0.0
        var splitHRCount = 0
        var splitGain = 0.0
        var splitLoss = 0.0
        var lastAltRef: Double? = points[0].alt.isFinite ? points[0].alt : nil

        for i in 1..<points.count {
            let p0 = points[i - 1]
            let p1 = points[i]
            guard p0.lat.isFinite, p0.lon.isFinite, p1.lat.isFinite, p1.lon.isFinite,
                  p0.t.isFinite, p1.t.isFinite, p1.t >= p0.t else { continue }
            let segDist = haversineMeters(lat1: p0.lat, lon1: p0.lon, lat2: p1.lat, lon2: p1.lon)
            if !segDist.isFinite || segDist > 200.0 { continue } // ignore GPS teleport gaps

            let prevAccum = accumDist
            accumDist += segDist
            if let hr = p1.hr, hr > 30 {
                splitHRSum += Double(hr)
                splitHRCount += 1
            }

            if p1.alt.isFinite {
                if let ref = lastAltRef {
                    let dAlt = p1.alt - ref
                    if dAlt >= 2.0 {
                        splitGain += dAlt
                        lastAltRef = p1.alt
                    } else if dAlt <= -2.0 {
                        splitLoss += abs(dAlt)
                        lastAltRef = p1.alt
                    }
                } else {
                    lastAltRef = p1.alt
                }
            }

            // Linearly interpolate exact 1000 m crossing time and carry over any overshoot
            while accumDist >= 1000.0 {
                let needed = max(0.0, 1000.0 - prevAccum)
                let frac = segDist > 1e-6 ? min(1.0, max(0.0, needed / segDist)) : 1.0
                let crossTime = p0.t + frac * (p1.t - p0.t)
                let dur = max(1.0, crossTime - splitStartTime)
                let pace = dur // exactly 1.0 km
                let netGrade = (splitGain - splitLoss) / 1000.0
                let gap = gradeAdjustedPace(paceSecondsPerKm: pace, grade: netGrade)
                let avgHR = splitHRCount > 0 ? (splitHRSum / Double(splitHRCount)) : nil

                splits.append(KilometerSplit(
                    kmIndex: kmIndex,
                    durationSeconds: dur,
                    paceSecondsPerKm: pace,
                    gapSecondsPerKm: gap,
                    avgHR: avgHR,
                    elevationGain: splitGain,
                    elevationLoss: splitLoss
                ))

                kmIndex += 1
                accumDist -= 1000.0
                splitStartTime = crossTime
                splitHRSum = 0.0
                splitHRCount = 0
                splitGain = 0.0
                splitLoss = 0.0
            }
        }
        return splits
    }

    // MARK: - 5. Best Efforts (Fastest 1 km, 3 km, 5 km, 10 km inside a workout)

    public static func computeBestEfforts(points: [RoutePoint]) -> [BestEffort] {
        guard points.count >= 4 else { return [] }
        var cumDist = Array(repeating: 0.0, count: points.count)
        for i in 1..<points.count {
            let d = haversineMeters(
                lat1: points[i - 1].lat, lon1: points[i - 1].lon,
                lat2: points[i].lat, lon2: points[i].lon
            )
            cumDist[i] = cumDist[i - 1] + (d <= 200.0 ? d : 0.0)
        }
        let totalDist = cumDist.last ?? 0.0
        let targets: [(String, Double)] = [
            ("1 km", 1_000.0),
            ("3 km", 3_000.0),
            ("5 km", 5_000.0),
            ("10 km", 10_000.0)
        ]

        var results: [BestEffort] = []
        for (label, targetDist) in targets where totalDist >= targetDist {
            var bestDur = Double.greatestFiniteMagnitude
            var left = 0
            for right in 1..<points.count {
                while left < right && (cumDist[right] - cumDist[left]) >= targetDist {
                    let segDist = cumDist[right] - cumDist[left]
                    let rawDur = points[right].t - points[left].t
                    if rawDur > 10.0 && segDist >= targetDist {
                        let scaledDur = rawDur * (targetDist / segDist)
                        if scaledDur < bestDur {
                            bestDur = scaledDur
                        }
                    }
                    left += 1
                }
            }
            if bestDur < Double.greatestFiniteMagnitude {
                let pace = bestDur / (targetDist / 1000.0)
                results.append(BestEffort(
                    label: label,
                    distanceMeters: targetDist,
                    durationSeconds: bestDur,
                    paceSecondsPerKm: pace
                ))
            }
        }
        return results
    }

    // MARK: - 6. Edwards TRIMP Load & Zone Recalculation

    public struct ActivityZoneBreakdown: Sendable, Equatable {
        public let zone1Seconds: Double
        public let zone2Seconds: Double
        public let zone3Seconds: Double
        public let zone4Seconds: Double
        public let zone5Seconds: Double
        public let trimpScore: Double

        public init(
            zone1Seconds: Double,
            zone2Seconds: Double,
            zone3Seconds: Double,
            zone4Seconds: Double,
            zone5Seconds: Double,
            trimpScore: Double
        ) {
            self.zone1Seconds = zone1Seconds
            self.zone2Seconds = zone2Seconds
            self.zone3Seconds = zone3Seconds
            self.zone4Seconds = zone4Seconds
            self.zone5Seconds = zone5Seconds
            self.trimpScore = trimpScore
        }
    }

    /// Recomputes HR zone durations (Z1–Z5) and Edwards TRIMP from stored `ActivityHRSample`s
    /// using the active `HRZoneConfiguration` (physiological LT1/LT2, manual LT1/LT2, or %HRmax/Karvonen).
    public static func recomputeZonesAndTRIMP(
        samples: [ActivityHRSample],
        totalDurationSeconds: Double,
        configuration: HRZoneConfiguration
    ) -> ActivityZoneBreakdown? {
        guard !samples.isEmpty, configuration.maxHR.isFinite, configuration.maxHR > 80.0 else { return nil }
        let sorted = samples
            .filter { $0.t.isFinite && $0.hr > 30 && $0.hr <= 255 }
            .sorted { $0.t < $1.t }
        guard !sorted.isEmpty else { return nil }
        var z: [HeartRateZone: Double] = [:]

        if sorted.count == 1 {
            let zone = HeartRateZone.zone(forHeartRate: Double(sorted[0].hr), configuration: configuration)
            z[zone] = max(0, totalDurationSeconds)
        } else {
            var measuredSum = 0.0
            for i in 0..<(sorted.count - 1) {
                let dt = min(15.0, max(0.0, sorted[i + 1].t - sorted[i].t))
                guard dt > 0 else { continue }
                let zone = HeartRateZone.zone(forHeartRate: Double(sorted[i].hr), configuration: configuration)
                z[zone, default: 0] += dt
                measuredSum += dt
            }
            if measuredSum > 0, totalDurationSeconds > 0 {
                let scale = totalDurationSeconds / measuredSum
                if scale >= 0.5 && scale <= 2.0 {
                    for key in HeartRateZone.allCases {
                        z[key] = (z[key] ?? 0) * scale
                    }
                }
            }
        }

        let z1 = z[.zone1, default: 0]
        let z2 = z[.zone2, default: 0]
        let z3 = z[.zone3, default: 0]
        let z4 = z[.zone4, default: 0]
        let z5 = z[.zone5, default: 0]
        let trimp = computeEdwardsTRIMP(zone1Sec: z1, zone2Sec: z2, zone3Sec: z3, zone4Sec: z4, zone5Sec: z5)
        return ActivityZoneBreakdown(
            zone1Seconds: z1,
            zone2Seconds: z2,
            zone3Seconds: z3,
            zone4Seconds: z4,
            zone5Seconds: z5,
            trimpScore: trimp
        )
    }

    /// Backwards-compatible wrapper for callers passing `maxHR` + optional `restingHR`.
    public static func recomputeZonesAndTRIMP(
        samples: [ActivityHRSample],
        totalDurationSeconds: Double,
        maxHR: Double,
        restingHR: Double? = nil
    ) -> ActivityZoneBreakdown? {
        let cfg = HRZoneConfiguration(
            mode: .percentageMaxHR,
            maxHR: maxHR,
            restingHR: restingHR,
            useKarvonenInPercentageMode: restingHR != nil
        )
        return recomputeZonesAndTRIMP(samples: samples, totalDurationSeconds: totalDurationSeconds, configuration: cfg)
    }

    public static func computeEdwardsTRIMP(
        zone1Sec: Double,
        zone2Sec: Double,
        zone3Sec: Double,
        zone4Sec: Double,
        zone5Sec: Double
    ) -> Double {
        (zone1Sec * 1.0 + zone2Sec * 2.0 + zone3Sec * 3.0 + zone4Sec * 4.0 + zone5Sec * 5.0) / 60.0
    }

    // MARK: - 7. Standard GPX 1.1 Export (Strava / Komoot / Garmin Compatible)

    public static func generateGPX(
        name: String,
        activityType: ActivityType,
        startDate: Date,
        points: [RoutePoint]
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let gpxType: String
        switch activityType {
        case .running: gpxType = "running"
        case .cycling, .indoorCycling: gpxType = "cycling"
        case .walking: gpxType = "walking"
        case .strength: gpxType = "workout"
        case .other: gpxType = "other"
        }

        let safeName = name
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")

        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx creator="H10 Sleep &amp; ECG" version="1.1"
             xmlns="http://www.topografix.com/GPX/1/1"
             xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
          <metadata>
            <name>\(safeName)</name>
            <time>\(iso.string(from: startDate))</time>
          </metadata>
          <trk>
            <name>\(safeName)</name>
            <type>\(gpxType)</type>
            <trkseg>
        """

        for pt in points where pt.lat.isFinite && pt.lon.isFinite && pt.t.isFinite {
            let tStr = iso.string(from: Date(timeIntervalSince1970: pt.t))
            let safeAlt = pt.alt.isFinite ? pt.alt : 0.0
            xml += String(format: "\n      <trkpt lat=\"%.7f\" lon=\"%.7f\">\n", pt.lat, pt.lon)
            xml += String(format: "        <ele>%.1f</ele>\n", safeAlt)
            xml += "        <time>\(tStr)</time>\n"
            if pt.hr != nil || (pt.cadence?.isFinite == true) {
                xml += "        <extensions><gpxtpx:TrackPointExtension>"
                if let hr = pt.hr { xml += "<gpxtpx:hr>\(hr)</gpxtpx:hr>" }
                if let cad = pt.cadence, cad.isFinite { xml += "<gpxtpx:cad>\(Int((cad / 2.0).rounded()))</gpxtpx:cad>" }
                xml += "</gpxtpx:TrackPointExtension></extensions>\n"
            }
            xml += "      </trkpt>"
        }

        xml += """

            </trkseg>
          </trk>
        </gpx>
        """
        return xml
    }

    // MARK: - 8. Lightweight GPX Route Parser (for Breadcrumb Navigation)

    public static func parseGPXRoute(from data: Data) -> [RoutePoint] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        // Attribute-order-independent and quote-style-independent (<trkpt> / <rtept>) extraction
        let tagPattern = #"<(?:trkpt|rtept)\b([^>]*)>"#
        let latPattern = #"\blat\s*=\s*["']([+-]?\d+(?:\.\d+)?)["']"#
        let lonPattern = #"\blon\s*=\s*["']([+-]?\d+(?:\.\d+)?)["']"#
        guard let tagRegex = try? NSRegularExpression(pattern: tagPattern, options: [.caseInsensitive]),
              let latRegex = try? NSRegularExpression(pattern: latPattern, options: [.caseInsensitive]),
              let lonRegex = try? NSRegularExpression(pattern: lonPattern, options: [.caseInsensitive]) else {
            return []
        }
        let ns = text as NSString
        let matches = tagRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var pts: [RoutePoint] = []
        pts.reserveCapacity(matches.count)
        for m in matches where m.numberOfRanges >= 2 {
            let attrs = ns.substring(with: m.range(at: 1))
            let attrsNS = attrs as NSString
            let attrsRange = NSRange(location: 0, length: attrsNS.length)
            guard let latM = latRegex.firstMatch(in: attrs, range: attrsRange),
                  let lonM = lonRegex.firstMatch(in: attrs, range: attrsRange),
                  let lat = Double(attrsNS.substring(with: latM.range(at: 1))),
                  let lon = Double(attrsNS.substring(with: lonM.range(at: 1))),
                  lat.isFinite, lon.isFinite, abs(lat) <= 90.0, abs(lon) <= 180.0 else {
                continue
            }
            pts.append(RoutePoint(t: Double(pts.count), lat: lat, lon: lon, alt: 0, speed: 0))
        }
        return pts
    }

    // MARK: - 9. Complete Activity CSV Data Export (Works for both Indoor & Outdoor)

    public static func generateActivityCSV(
        activityType: ActivityType,
        startDate: Date,
        durationSeconds: Double,
        distanceMeters: Double,
        avgHR: Double?,
        maxHR: Int?,
        avgRMSSD: Double?,
        avgDFAAlpha1: Double?,
        samples: [ActivityHRSample],
        routePoints: [RoutePoint]
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = []
        lines.append("# H10 Sleep & ECG Aktivitaetsexport")
        lines.append("# Sportart: \(activityType.displayName)")
        lines.append("# Start: \(iso.string(from: startDate))")
        let avgHRHeader = avgHR.flatMap { $0.isFinite ? String(format: "%.0f", $0) : nil } ?? "N/A"
        let maxHRHeader = maxHR.map(String.init) ?? "N/A"
        let avgRMSSDHeader = avgRMSSD.flatMap { $0.isFinite ? String(format: "%.1f", $0) : nil } ?? "N/A"
        let avgDFAHeader = avgDFAAlpha1.flatMap { $0.isFinite ? String(format: "%.2f", $0) : nil } ?? "N/A"
        lines.append(String(format: "# Dauer_s: %.0f | Distanz_km: %.2f | AvgHR: %@ | MaxHR: %@ | AvgRMSSD_ms: %@ | AvgDFA_Alpha1: %@",
                            durationSeconds.isFinite ? durationSeconds : 0,
                            distanceMeters.isFinite ? distanceMeters / 1000.0 : 0,
                            avgHRHeader,
                            maxHRHeader,
                            avgRMSSDHeader,
                            avgDFAHeader))
        lines.append("Timestamp_UTC;Relativ_s;Herzfrequenz_bpm;HRV_RMSSD_ms;DFA_Alpha1;Kadenz_spm;Bounce_cm;Latitude;Longitude;Hoehe_m;Tempo_kmh")

        let startTs = startDate.timeIntervalSince1970
        let sortedSamples = samples.filter { $0.t.isFinite }.sorted { $0.t < $1.t }
        let sortedRoute = routePoints.filter { $0.t.isFinite }.sorted { $0.t < $1.t }
        var routeIdx = 0

        if !sortedSamples.isEmpty {
            for s in sortedSamples {
                while routeIdx + 1 < sortedRoute.count && sortedRoute[routeIdx + 1].t <= s.t {
                    routeIdx += 1
                }
                let matchedRoute: RoutePoint? = {
                    guard !sortedRoute.isEmpty else { return nil }
                    let cand = sortedRoute[routeIdx]
                    return abs(cand.t - s.t) <= 10.0 ? cand : nil
                }()

                let tIso = iso.string(from: Date(timeIntervalSince1970: s.t))
                let rel = max(0.0, s.t - startTs)
                let rmssdStr = s.rmssd.map { String(format: "%.1f", $0) } ?? ""
                let dfaStr = s.dfaAlpha1.map { String(format: "%.3f", $0) } ?? ""
                let cadStr = s.cadenceSPM.map { String(format: "%.0f", $0) } ?? ""
                let bounceStr = s.verticalOscillationCm.map { String(format: "%.1f", $0) } ?? ""
                let latStr = matchedRoute.map { String(format: "%.6f", $0.lat) } ?? ""
                let lonStr = matchedRoute.map { String(format: "%.6f", $0.lon) } ?? ""
                let altStr = matchedRoute.map { String(format: "%.1f", $0.alt) } ?? ""
                let spdStr = matchedRoute.map { String(format: "%.2f", $0.speed * 3.6) } ?? ""

                lines.append("\(tIso);\(Int(rel.rounded()));\(s.hr);\(rmssdStr);\(dfaStr);\(cadStr);\(bounceStr);\(latStr);\(lonStr);\(altStr);\(spdStr)")
            }
        } else {
            for pt in sortedRoute {
                let tIso = iso.string(from: Date(timeIntervalSince1970: pt.t))
                let rel = max(0.0, pt.t - startTs)
                let hrStr = pt.hr.map(String.init) ?? ""
                let dfaStr = pt.dfaAlpha1.map { String(format: "%.3f", $0) } ?? ""
                let cadStr = pt.cadence.map { String(format: "%.0f", $0) } ?? ""
                lines.append("\(tIso);\(Int(rel.rounded()));\(hrStr);;\(dfaStr);\(cadStr);;\(String(format: "%.6f", pt.lat));\(String(format: "%.6f", pt.lon));\(String(format: "%.1f", pt.alt));\(String(format: "%.2f", pt.speed * 3.6))")
            }
        }

        return lines.joined(separator: "\n")
    }
}
