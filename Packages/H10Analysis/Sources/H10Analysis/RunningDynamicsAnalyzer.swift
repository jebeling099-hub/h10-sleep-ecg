import Foundation

/// Real-time running & walking biomechanics from the Polar H10 chest-mounted 25 Hz 3-axis accelerometer:
/// - Axis-independent vertical acceleration via slow gravity vector tracking
/// - Normalized autocorrelation (1.4–4.2 Hz) with parabolic peak interpolation for step cadence (spm)
/// - Fundamental-harmonic double integration for vertical oscillation / bounce (cm)
public struct RunningDynamicsAnalyzer: Sendable {
    private let sampleRate: Double
    private var gx: Double = 0
    private var gy: Double = 0
    private var gz: Double = 1000.0
    private var hasGravity: Bool = false

    private var vertBP: BandpassFilter
    private var windowBuffer: RingBuffer<Double>
    private var latWindowBuffer: RingBuffer<Double>
    private var samplesSinceEval: Int = 0
    private let evalIntervalSamples: Int
    private let minWindowSamples: Int

    public private(set) var currentCadenceSPM: Double?
    public private(set) var currentVerticalOscillationCm: Double?
    /// Estimated left/right chest sway balance (`0...100 %`; `50.0` = perfectly symmetric).
    public private(set) var currentBalanceLeftPercent: Double?

    public init(sampleRate: Double = 25.0) {
        self.sampleRate = max(10.0, sampleRate)
        self.vertBP = BandpassFilter(lowCutoffHz: 1.4, highCutoffHz: 4.2, sampleRate: self.sampleRate)
        let cap = max(40, Int(ceil(4.0 * self.sampleRate)))
        self.windowBuffer = RingBuffer<Double>(capacity: cap)
        self.latWindowBuffer = RingBuffer<Double>(capacity: cap)
        self.evalIntervalSamples = max(5, Int(round(1.0 * self.sampleRate)))
        self.minWindowSamples = max(35, Int(round(3.0 * self.sampleRate)))
    }

    public mutating func process(_ sample: ACCSample) {
        let dx = Double(sample.x)
        let dy = Double(sample.y)
        let dz = Double(sample.z)

        if !hasGravity {
            gx = dx; gy = dy; gz = dz
            hasGravity = true
        } else {
            // ~2 s low-pass gravity estimate (orientation-independent)
            let alpha = min(0.05, 0.5 / sampleRate)
            gx = (1.0 - alpha) * gx + alpha * dx
            gy = (1.0 - alpha) * gy + alpha * dy
            gz = (1.0 - alpha) * gz + alpha * dz
        }

        let gNorm = (gx * gx + gy * gy + gz * gz).squareRoot()
        guard gNorm > 200.0 else { return }

        // Dynamic acceleration projected onto vertical (gravity) axis, converted milli-g -> m/s^2
        let dynX = dx - gx
        let dynY = dy - gy
        let dynZ = dz - gz
        let vertMG = (dynX * gx + dynY * gy + dynZ * gz) / gNorm
        let vertMS2 = (vertMG / 1000.0) * 9.80665

        let filtered = vertBP.process(vertMS2)
        windowBuffer.append(filtered)

        // Lateral (left-right) dynamic acceleration along Polar H10 Y-axis orthogonalized against gravity.
        // In upright running on the chest strap, X is vertical (g), Z is forward/backward, and Y is left/right.
        let gxu = gx / gNorm
        let gyu = gy / gNorm
        let gzu = gz / gNorm
        // Project (0, 1, 0) onto the plane orthogonal to ĝ: e_lat = (0,1,0) - gyu * ĝ
        let lyRaw = 1.0 - gyu * gyu
        let lxRaw = -gyu * gxu
        let lzRaw = -gyu * gzu
        let latNorm = (lxRaw * lxRaw + lyRaw * lyRaw + lzRaw * lzRaw).squareRoot()
        let latMG: Double
        if latNorm > 0.25 {
            latMG = (dynX * lxRaw + dynY * lyRaw + dynZ * lzRaw) / latNorm
        } else {
            // Strap mounted sideways (gravity ≈ ±Y): fall back to ĝ × (1, 0, 0) = (0, gzu, -gyu)
            let fx = 0.0, fy = gzu, fz = -gyu
            let fNorm = (fy * fy + fz * fz).squareRoot()
            latMG = fNorm > 0.25 ? (dynX * fx + dynY * fy + dynZ * fz) / fNorm : 0.0
        }
        latWindowBuffer.append(latMG)

        samplesSinceEval += 1
        if samplesSinceEval >= evalIntervalSamples {
            samplesSinceEval = 0
            evaluateWindow()
        }
    }

    private mutating func evaluateWindow() {
        let n = windowBuffer.count
        guard n >= minWindowSamples else { return }

        let vals = windowBuffer.toArray()
        let mean = vals.reduce(0.0, +) / Double(n)

        var sumSq = 0.0
        var centered = Array(repeating: 0.0, count: n)
        for i in 0..<n {
            let v = vals[i] - mean
            centered[i] = v
            sumSq += v * v
        }

        let rms = (sumSq / Double(n)).squareRoot()
        // Gate out standing still or very low non-stepping tremor
        guard rms >= 0.75, sumSq > 1e-6 else {
            currentCadenceSPM = nil
            currentVerticalOscillationCm = nil
            currentBalanceLeftPercent = nil
            return
        }

        // Lag range for 90...225 steps/min (1.5...3.75 Hz)
        let minLag = max(3, Int(floor(sampleRate / 3.75)))
        let maxLag = min(n / 2, Int(ceil(sampleRate / 1.50)))
        guard maxLag > minLag + 1 else { return }

        var corr = Array(repeating: 0.0, count: maxLag + 2)
        var bestLag = minLag
        var bestCorr = -1.0

        for lag in minLag...maxLag {
            var num = 0.0
            var denomA = 0.0
            var denomB = 0.0
            let count = n - lag
            for i in 0..<count {
                let a = centered[i]
                let b = centered[i + lag]
                num += a * b
                denomA += a * a
                denomB += b * b
            }
            let denom = (denomA * denomB).squareRoot()
            let r = denom > 1e-9 ? (num / denom) : 0.0
            corr[lag] = r
            if r > bestCorr {
                bestCorr = r
                bestLag = lag
            }
        }

        guard bestCorr >= 0.35 else {
            currentCadenceSPM = nil
            currentVerticalOscillationCm = nil
            return
        }

        // Prefer the FIRST strong local peak (fundamental step period T) rather than the
        // 2*T stride subharmonic, including boundary lags `minLag` and `maxLag`.
        let peakThreshold = max(0.35, bestCorr * 0.80)
        var chosenLag = bestLag
        for lag in minLag...maxLag {
            let leftOK = (lag == minLag) || (corr[lag] >= corr[lag - 1])
            let rightOK = (lag == maxLag) || (corr[lag] >= corr[lag + 1])
            if corr[lag] >= peakThreshold && leftOK && rightOK {
                chosenLag = lag
                break
            }
        }

        // Parabolic sub-sample interpolation around chosenLag (only when strictly concave down: denom < 0)
        var refinedLag = Double(chosenLag)
        if chosenLag > minLag && chosenLag < maxLag {
            let y0 = corr[chosenLag - 1]
            let y1 = corr[chosenLag]
            let y2 = corr[chosenLag + 1]
            let denom = y0 - 2.0 * y1 + y2
            if denom < -1e-9 {
                let delta = 0.5 * (y0 - y2) / denom
                if abs(delta) <= 0.6 {
                    refinedLag += delta
                }
            }
        }

        let stepFreqHz = sampleRate / max(1.0, refinedLag)
        let rawCadence = stepFreqHz * 60.0
        guard rawCadence >= 88.0 && rawCadence <= 225.0 else {
            currentCadenceSPM = nil
            currentVerticalOscillationCm = nil
            return
        }

        // Peak-to-peak vertical oscillation from bandpassed fundamental acceleration:
        // a(t) = -omega^2 * A * sin(omega * t) => 2*A = 2 * sqrt(2) * a_rms / omega^2
        let omega = 2.0 * .pi * stepFreqHz
        let bounceMeters = (2.0 * 2.0.squareRoot() * rms) / (omega * omega)
        let rawBounceCm = min(18.0, max(2.0, bounceMeters * 100.0))

        if let prevCad = currentCadenceSPM {
            currentCadenceSPM = 0.35 * rawCadence + 0.65 * prevCad
        } else {
            currentCadenceSPM = rawCadence
        }

        if let prevBounce = currentVerticalOscillationCm {
            currentVerticalOscillationCm = 0.35 * rawBounceCm + 0.65 * prevBounce
        } else {
            currentVerticalOscillationCm = rawBounceCm
        }

        // Left-Right chest sway symmetry from lateral RMS ratio (50 % = balanced)
        let latVals = latWindowBuffer.toArray()
        if latVals.count >= minWindowSamples {
            let latMean = latVals.reduce(0.0, +) / Double(latVals.count)
            var posSq = 0.0
            var posN = 0
            var negSq = 0.0
            var negN = 0
            for v in latVals {
                let c = v - latMean
                if c >= 0 { posSq += c * c; posN += 1 }
                else { negSq += c * c; negN += 1 }
            }
            if posN >= 8 && negN >= 8 {
                let posRMS = (posSq / Double(posN)).squareRoot()
                let negRMS = (negSq / Double(negN)).squareRoot()
                let total = posRMS + negRMS
                if total > 40.0 {
                    let rawLeftPct = min(65.0, max(35.0, (posRMS / total) * 100.0))
                    if let prevBal = currentBalanceLeftPercent {
                        currentBalanceLeftPercent = 0.25 * rawLeftPct + 0.75 * prevBal
                    } else {
                        currentBalanceLeftPercent = rawLeftPct
                    }
                }
            }
        }
    }

    public mutating func reset() {
        gx = 0; gy = 0; gz = 1000.0
        hasGravity = false
        vertBP.reset()
        windowBuffer.removeAll()
        latWindowBuffer.removeAll()
        samplesSinceEval = 0
        currentCadenceSPM = nil
        currentVerticalOscillationCm = nil
        currentBalanceLeftPercent = nil
    }
}
