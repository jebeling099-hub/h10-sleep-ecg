import XCTest
@testable import H10Analysis

final class H10AnalysisTests: XCTestCase {

    // MARK: - HRVCalculator

    func testHRVCalculatorHandValues() {
        let nn = [800.0, 850.0, 800.0, 900.0, 800.0]

        let rmssd = HRVCalculator.rmssd(nn)
        XCTAssertNotNil(rmssd)
        XCTAssertEqual(rmssd!, 6250.0.squareRoot(), accuracy: 1e-6)

        let sdnn = HRVCalculator.sdnn(nn)
        XCTAssertNotNil(sdnn)
        XCTAssertEqual(sdnn!, 2000.0.squareRoot(), accuracy: 1e-6)

        let pnn50 = HRVCalculator.pnn50(nn)
        XCTAssertNotNil(pnn50)
        XCTAssertEqual(pnn50!, 50.0, accuracy: 1e-6)
    }

    func testHRVCalculatorEdgeCases() {
        XCTAssertNil(HRVCalculator.rmssd([]))
        XCTAssertNil(HRVCalculator.rmssd([800.0]))
        XCTAssertNil(HRVCalculator.sdnn([]))
        XCTAssertNil(HRVCalculator.sdnn([800.0]))
        XCTAssertNil(HRVCalculator.pnn50([]))
        XCTAssertNil(HRVCalculator.pnn50([800.0]))
    }

    // MARK: - R-Peak Detection Sensitivity & PPV

    func testRPeakDetectionSensitivityAndPPVPositivePolarity() {
        assertRPeakAccuracy(polarity: 1.0)
    }

    func testRPeakDetectionSensitivityAndPPVNegativePolarity() {
        assertRPeakAccuracy(polarity: -1.0)
    }

    private func assertRPeakAccuracy(polarity: Double) {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        while t < 59.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.8
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: 60.0,
            sampleRate: 130.0,
            startTime: startTime,
            polarity: polarity
        )

        let analyzer = RealtimeAnalyzer()
        var detectedBeats: [Beat] = []
        let chunkSize = 130
        var idx = 0
        while idx < samples.count {
            let end = min(samples.count, idx + chunkSize)
            let out = analyzer.process(ecg: Array(samples[idx..<end]))
            detectedBeats.append(contentsOf: out.beats)
            idx = end
        }

        let tolerance = 0.050
        var truePositives = 0
        var usedDetected = Set<Int>()
        for spec in specs {
            let expectedT = startTime + spec.time
            if let matchIdx = detectedBeats.indices.first(where: { i in
                !usedDetected.contains(i) && abs(detectedBeats[i].t - expectedT) <= tolerance
            }) {
                truePositives += 1
                usedDetected.insert(matchIdx)
            }
        }

        let sensitivity = Double(truePositives) / Double(specs.count)
        let ppv = detectedBeats.isEmpty ? 0.0 : Double(truePositives) / Double(detectedBeats.count)

        XCTAssertGreaterThan(sensitivity, 0.98, "Sensitivity too low: \(sensitivity)")
        XCTAssertGreaterThan(ppv, 0.98, "PPV too low: \(ppv)")
        XCTAssertEqual(analyzer.signalQuality, .good)
        XCTAssertNotNil(analyzer.currentHeartRate)
        if let hr = analyzer.currentHeartRate {
            XCTAssertEqual(hr, 75.0, accuracy: 2.0)
        }
        XCTAssertNotNil(analyzer.currentHRV)
    }

    // MARK: - Beat Classification: True VES & True SVES

    func testPrematureWideBeatClassifiedAsVES() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 15 normal beats (learning + stable template)
        for _ in 0..<15 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        // True VES: abrupt -25% coupling interval (0.58 s) + compensatory pause (1.02 s)
        let vesTime = (t - 0.80) + 0.58
        specs.append(SyntheticBeatSpec(time: vesTime, kind: .ves))
        t = vesTime + 1.02
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let vesBeats = output.beats.filter { $0.cls == .ves }
        XCTAssertGreaterThanOrEqual(vesBeats.count, 1, "Expected at least one VES beat")

        let vesEvents = output.events.filter { $0.type == .ves }
        XCTAssertGreaterThanOrEqual(vesEvents.count, 1, "Expected a VES rhythm event")
        XCTAssertNotNil(vesEvents.first?.snippet, "Expected ECG snippet attached to VES event")
    }

    func testPrematureNormalBeatClassifiedAsSVES() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<15 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        // True SVES: abrupt -30% coupling interval (0.55 s) + non-compensatory pause (0.90 s)
        let svesTime = (t - 0.80) + 0.55
        specs.append(SyntheticBeatSpec(time: svesTime, kind: .sves))
        t = svesTime + 0.90
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let svesBeats = output.beats.filter { $0.cls == .sves }
        XCTAssertGreaterThanOrEqual(svesBeats.count, 1, "Expected at least one SVES beat")

        let svesEvents = output.events.filter { $0.type == .sves }
        XCTAssertGreaterThanOrEqual(svesEvents.count, 1, "Expected an SVES rhythm event")
        XCTAssertNotNil(svesEvents.first?.snippet)
    }

    // MARK: - Phase 2 False-Positive Regression Tests

    func testSmoothRSAAccelerationProducesZeroEctopicsAndZeroAFib() {
        // Reproduces real-world RSA shift: 800 -> 640 -> 720 ms
        let startTime: Timestamp = 1_700_000_000.0
        let rrSequence: [Double] = [
            0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80,
            0.76, 0.72, 0.68, 0.65, 0.64, 0.64, 0.65, 0.67, 0.70, 0.72, 0.72, 0.72, 0.74, 0.76,
            0.78, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80, 0.80
        ]
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        specs.append(SyntheticBeatSpec(time: t, kind: .normal))
        for rr in rrSequence {
            t += rr
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.beats.filter { $0.cls == .sves }.isEmpty, "Smooth RSA must not produce SVES")
        XCTAssertTrue(output.beats.filter { $0.cls == .ves }.isEmpty, "Smooth RSA must not produce VES")
        XCTAssertTrue(output.events.filter { $0.type == .sves || $0.type == .ves || $0.type == .afibSuspected }.isEmpty)
    }

    func testRSAWithBriefEMGBurstProducesZeroEctopics() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for i in 0..<40 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            let rr = 0.78 + 0.08 * sin(Double(i) * 0.4)
            t += rr
        }

        // Inject brief 50 Hz EMG burst right across beats 18..21
        let burstStart = specs[18].time - 0.15
        let burstEnd = specs[21].time + 0.10
        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime,
            emgBurstWindows: [burstStart...burstEnd],
            emgAmplitudeUV: 240.0
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.beats.filter { $0.cls == .sves }.isEmpty, "RSA + EMG burst must not produce SVES")
        XCTAssertTrue(output.beats.filter { $0.cls == .ves }.isEmpty, "RSA + EMG burst must not produce VES")
    }

    func testStrongSinusRSAWaveYieldsNoAFibSuspected() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 155 s of strong 15% sinusoidal RSA at 0.2 Hz (with normal P-waves)
        while t < 155.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            let rr = 0.85 * (1.0 + 0.15 * sin(2.0 * Double.pi * 0.20 * t))
            t += rr
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.events.filter { $0.type == .afibSuspected }.isEmpty, "Strong RSA must not trigger AFib")
        XCTAssertFalse(analyzer.ongoingConditions.contains(.afibSuspected))
    }

    func testMissedRPeakInRawECGSuppressesFalsePause() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<14 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        // Insert a 3.2 s gap with a 420 uV deflection right in the middle
        let midGap = (t - 0.80) + 1.60
        specs.append(SyntheticBeatSpec(time: midGap, kind: .smallMissed))
        t = (t - 0.80) + 3.20
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let pauseEvents = output.events.filter { $0.type == .pause }
        XCTAssertTrue(pauseEvents.isEmpty, "Missed R-peak in raw ECG must not produce a false pause")
    }

    func testEveryEmittedECGEventHasSnippet() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<15 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        // Two isolated VES events only ~8 s apart (within old 30-s cooldown)
        let ves1 = (t - 0.80) + 0.56
        specs.append(SyntheticBeatSpec(time: ves1, kind: .ves))
        t = ves1 + 1.04
        for _ in 0..<8 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        let ves2 = (t - 0.80) + 0.56
        specs.append(SyntheticBeatSpec(time: ves2, kind: .ves))
        t = ves2 + 1.04
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let vesEvents = output.events.filter { $0.type == .ves }
        XCTAssertGreaterThanOrEqual(vesEvents.count, 2, "Expected two VES events")
        for ev in output.events {
            XCTAssertNotNil(ev.snippet, "Every ECG event must carry a non-nil ECGSnippet")
        }
    }

    func testActivityModeSuppressesTachycardia() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 45 seconds at 140 bpm (RR = 0.428 s > 120 bpm threshold)
        while t < 46.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.428
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        analyzer.isActivityActive = true
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.events.filter { $0.type == .tachycardia }.isEmpty, "isActivityActive must suppress tachycardia")
        XCTAssertFalse(analyzer.ongoingConditions.contains(.tachycardia))
    }

    // MARK: - Phase 2d Hardening Tests

    func testVESCoupletEmitsVesCoupletEvent() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<15 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        // Two consecutive premature wide VES followed by compensatory pause
        let ves1 = (t - 0.80) + 0.55
        let ves2 = ves1 + 0.55
        specs.append(SyntheticBeatSpec(time: ves1, kind: .ves))
        specs.append(SyntheticBeatSpec(time: ves2, kind: .ves))
        t = ves2 + 1.05
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertGreaterThanOrEqual(output.beats.filter { $0.cls == .ves }.count, 2, "Expected both couplet beats classified as VES")
        XCTAssertTrue(output.events.contains { $0.type == .vesCouplet }, "Expected .vesCouplet event")
    }

    func testBigeminyKeepsBaselineAnchoredAndEmitsBigeminy() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<15 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        // 4 cycles of N - VES (0.56 s coupling + 1.04 s pause)
        var lastT = t - 0.80
        for _ in 0..<4 {
            let vesT = lastT + 0.56
            specs.append(SyntheticBeatSpec(time: vesT, kind: .ves))
            let normT = vesT + 1.04
            specs.append(SyntheticBeatSpec(time: normT, kind: .normal))
            lastT = normT
        }
        t = lastT + 0.80
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.events.contains { $0.type == .bigeminy }, "Expected .bigeminy event across 4 N-VES cycles")
    }

    func testFastSinusWithTWaveInPreQRSWindowDoesNotSuppressTrueVES() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 125 bpm (RR = 0.48 s -> preceding T-wave at +0.24 s falls at -0.24 s..-0.10 s)
        for _ in 0..<16 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.48
        }
        let vesT = (t - 0.48) + 0.36
        specs.append(SyntheticBeatSpec(time: vesT, kind: .ves))
        t = vesT + 0.62
        for _ in 0..<14 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.48
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertGreaterThanOrEqual(output.beats.filter { $0.cls == .ves }.count, 1, "25 Hz HPF must not falsely suppress VES at 125 bpm")
    }

    func testSubSamplePhaseJitterProducesZeroFalseVES() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // Alternating +0.5 sample (0.00385 s at 130 Hz) sub-sample phase shift
        for i in 0..<40 {
            let jitter = (i % 2 == 0) ? 0.0 : 0.00385
            specs.append(SyntheticBeatSpec(time: t + jitter, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 2.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.beats.filter { $0.cls == .ves }.isEmpty, "Sub-sample 130 Hz jitter must not cause false VES")
    }

    func testRapidAFibNotMaskedByPRCheck() {
        let startTime: Timestamp = 1_700_000_000.0
        var rng = SeededRNG(seed: 135)
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // ~135 bpm rapid AFib (RR in 0.33...0.56 s, mean ~0.445 s < 0.545 s)
        while t < 160.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .afib))
            t += rng.nextDouble(in: 0.33...0.56)
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        analyzer.isActivityActive = true // suppress tachycardia while testing rapid AFib
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.events.contains { $0.type == .afibSuspected }, "Rapid AFib (>110 bpm) must not be masked by PR check")
    }

    func testSingleIrregularBurstInNormalRhythmProducesNoAFib() {
        let startTime: Timestamp = 1_700_000_000.0
        var rng = SeededRNG(seed: 99)
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 60 s regular -> 20 s irregular burst -> 60 s regular
        while t < 60.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        while t < 80.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .afib))
            t += rng.nextDouble(in: 0.45...1.15)
        }
        while t < 145.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.events.filter { $0.type == .afibSuspected }.isEmpty, "Disjoint 60 s halves must reject a single 20 s irregular burst")
    }

    func testInterpolatedVESAtLowRestingHRDetected() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 55 bpm resting HR (RR = 1.09 s >= 0.95 s)
        for _ in 0..<15 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 1.09
        }
        // Interpolated VES at +0.52 s, next normal beat at +0.57 s (sum = 1.09 s = 1.0 * med)
        let vesT = (t - 1.09) + 0.52
        specs.append(SyntheticBeatSpec(time: vesT, kind: .ves))
        t = vesT + 0.57
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 1.09
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        XCTAssertGreaterThanOrEqual(output.beats.filter { $0.cls == .ves }.count, 1, "Interpolated VES at 55 bpm should be detected")
    }

    func testTemplateFreezesDuringHighACCMovement() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<40 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 2.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        // Feed moderate-high ACC movement (~120 mg) during beats 15..28, then still again
        var acc: [ACCSample] = []
        let accFs = 25.0
        let totalAcc = Int((t + 2.0) * accFs)
        for i in 0..<totalAcc {
            let relT = Double(i) / accFs
            let motion = (relT >= 12.0 && relT <= 24.0) ? (120.0 * sin(2.0 * Double.pi * 2.0 * relT)) : 0.0
            acc.append(ACCSample(t: startTime + relT, x: 0, y: 0, z: Int32(round(1000.0 + motion))))
        }

        let analyzer = RealtimeAnalyzer()
        analyzer.process(acc: acc)
        let output = analyzer.process(ecg: samples)

        XCTAssertTrue(output.beats.filter { $0.cls == .ves }.isEmpty, "Template frozen during ACC movement must not drift into false VES")
    }

    // MARK: - Pause Detection

    func testPauseDetection() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<14 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.8
        }
        // Genuine 3.2 s flat pause (> default 2.5 s)
        t += 2.4
        for _ in 0..<12 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.8
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let pauseEvents = output.events.filter { $0.type == .pause }
        XCTAssertEqual(pauseEvents.count, 1, "Expected exactly one pause event")
        XCTAssertNotNil(pauseEvents.first?.snippet)
    }

    // MARK: - AFib Suspicion vs Regular Rhythm

    func testIrregularRRTriggersAFibSuspected() {
        let startTime: Timestamp = 1_700_000_000.0
        var rng = SeededRNG(seed: 42)
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        // 160 seconds of strongly irregular RR intervals (0.45 s ... 1.15 s), no organized P-waves
        while t < 160.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .afib))
            t += rng.nextDouble(in: 0.45...1.15)
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let afibEvents = output.events.filter { $0.type == .afibSuspected }
        XCTAssertGreaterThanOrEqual(afibEvents.count, 1, "Expected afibSuspected event for irregular RR")
        XCTAssertTrue(analyzer.ongoingConditions.contains(.afibSuspected))
    }

    func testRegularRRYieldsNoAFibSuspected() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        var idx = 0
        while t < 155.0 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            let rsa = 0.015 * sin(Double(idx) * 0.5)
            t += 0.85 + rsa
            idx += 1
        }

        let samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 6.0,
            sampleRate: 130.0,
            startTime: startTime
        )

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)

        let afibEvents = output.events.filter { $0.type == .afibSuspected }
        XCTAssertTrue(afibEvents.isEmpty, "Regular sinus rhythm must not trigger afibSuspected")
        XCTAssertFalse(analyzer.ongoingConditions.contains(.afibSuspected))
    }

    // MARK: - ACC Respiration & Epochs

    func testRespirationEstimationAndEpochs() {
        let analyzer = RealtimeAnalyzer()
        let startTime: Timestamp = 1_700_000_000.0
        let fs = 25.0
        var acc: [ACCSample] = []
        let total = Int(65.0 * fs)
        acc.reserveCapacity(total)
        for i in 0..<total {
            let t = Double(i) / fs
            let breath = 15.0 * sin(2.0 * Double.pi * 0.25 * t)
            acc.append(ACCSample(t: startTime + t, x: 0, y: 0, z: Int32(round(1000.0 + breath))))
        }

        analyzer.process(acc: acc)
        XCTAssertNotNil(analyzer.currentRespirationRate)
        if let resp = analyzer.currentRespirationRate {
            XCTAssertEqual(resp, 15.0, accuracy: 2.5)
        }

        let epochs = analyzer.drainEpochs()
        XCTAssertGreaterThanOrEqual(epochs.count, 2)
        XCTAssertTrue(analyzer.drainEpochs().isEmpty)
    }

    // MARK: - RR Fallback & RRBackupAnalyzer

    func testRRBackupEpochsAndMerge() {
        let startTime: Timestamp = 1_700_000_000.0
        var rrs: [RRInterval] = []
        var t = startTime
        for _ in 0..<120 {
            t += 0.8
            rrs.append(RRInterval(t: t, ms: 800.0))
        }

        let backup = RRBackupAnalyzer.epochs(from: rrs, epochSeconds: 30)
        XCTAssertGreaterThanOrEqual(backup.count, 3)
        XCTAssertTrue(backup.allSatisfy { $0.source == .backupRR })

        let streamEpoch = EpochSummary(
            start: backup[0].start,
            duration: 30,
            meanHR: 72,
            minHR: 70,
            rmssd: 45,
            activity: 3,
            respirationRate: 14,
            vesCount: 0,
            svesCount: 0,
            artifactFraction: 0,
            source: .stream
        )
        let merged = RRBackupAnalyzer.merge(stream: [streamEpoch], backup: backup)
        XCTAssertEqual(merged.count, backup.count)
        XCTAssertEqual(merged[0].source, .stream)
        XCTAssertEqual(merged[1].source, .backupRR)
    }

    // MARK: - SleepAnalyzer

    func testSleepAnalyzerSyntheticNight() {
        let startTime: Timestamp = 1_700_000_000.0
        var epochs: [EpochSummary] = []
        for i in 0..<960 {
            let t = startTime + Double(i) * 30.0
            let meanHR: Double
            let rmssd: Double
            let activity: Double
            let resp: Double

            if i < 30 || i >= 930 {
                meanHR = 76.0
                rmssd = 25.0
                activity = 65.0
                resp = 16.0
            } else {
                let sleepIdx = i - 30
                let cyclePos = sleepIdx % 180
                if cyclePos < 50 {
                    meanHR = 52.0
                    rmssd = 68.0
                    activity = 2.0
                    resp = 12.5
                } else if cyclePos >= 130 && sleepIdx >= 120 {
                    let swing = (i % 2 == 0) ? 4.5 : -4.5
                    meanHR = 63.0 + swing
                    rmssd = 32.0
                    activity = 4.0
                    resp = 15.0 + ((i % 2 == 0) ? 2.5 : -2.5)
                } else {
                    meanHR = 59.0
                    rmssd = 46.0
                    activity = 6.0
                    resp = 14.0
                }
            }

            epochs.append(EpochSummary(
                start: t,
                duration: 30,
                meanHR: meanHR,
                minHR: meanHR - 2.0,
                rmssd: rmssd,
                activity: activity,
                respirationRate: resp,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0,
                source: .stream
            ))
        }

        let result = SleepAnalyzer.analyze(epochs: epochs)
        XCTAssertEqual(result.stages.count, epochs.count)
        XCTAssertNotNil(result.sleepOnset)
        XCTAssertNotNil(result.wakeTime)
        XCTAssertGreaterThan(result.totalSleepMinutes, 360.0)
        XCTAssertGreaterThan(result.deepMinutes, 30.0)
        XCTAssertGreaterThan(result.remMinutes, 30.0)
        XCTAssertGreaterThanOrEqual(result.score, 60)
        XCTAssertLessThanOrEqual(result.score, 100)

        let expectedNames = ["Schlafdauer", "Effizienz", "Tiefschlaf", "REM", "Erholung", "Unruhe"]
        let expectedMax = [30, 20, 15, 15, 10, 10]
        XCTAssertEqual(result.scoreComponents.map { $0.name }, expectedNames)
        XCTAssertEqual(result.scoreComponents.map { $0.maxPoints }, expectedMax)
    }

    func testEmptyInputsDoNotCrash() {
        let analyzer = RealtimeAnalyzer()
        let ecgOut = analyzer.process(ecg: [])
        XCTAssertTrue(ecgOut.beats.isEmpty)
        XCTAssertTrue(ecgOut.events.isEmpty)

        analyzer.process(acc: [])
        let rrOut = analyzer.process(rr: [])
        XCTAssertTrue(rrOut.beats.isEmpty)
        XCTAssertTrue(rrOut.events.isEmpty)
        XCTAssertTrue(analyzer.drainEpochs().isEmpty)
        analyzer.reset()

        let emptySleep = SleepAnalyzer.analyze(epochs: [])
        XCTAssertEqual(emptySleep.score, 0)
        XCTAssertTrue(emptySleep.stages.isEmpty)
        XCTAssertNil(emptySleep.sleepOnset)
        XCTAssertEqual(emptySleep.scoreComponents.count, 6)

        XCTAssertTrue(RRBackupAnalyzer.epochs(from: []).isEmpty)
        XCTAssertTrue(RRBackupAnalyzer.merge(stream: [], backup: []).isEmpty)
    }

    func testSleepAnalyzerRejectsMorningHighHRVAsDeepAndFilters600msSpikes() {
        let startTime: Timestamp = 1_700_000_000.0
        var epochs: [EpochSummary] = []

        // Simulate the 21.12. pattern: 7.5 h night with 300-600 ms RMSSD spikes,
        // missing respiration, and elevated/variable HRV in the last 2.5 hours.
        for i in 0..<900 {
            let t = startTime + Double(i) * 30.0
            let meanHR: Double
            var rmssd: Double
            let activity: Double?

            if i < 40 {
                // Sleep latency
                meanHR = 76.0
                rmssd = 28.0
                activity = 55.0
            } else if i < 240 {
                // First third: real deep sleep in first 100 min, then light
                let inDeep = (i >= 50 && i < 190)
                meanHR = inDeep ? 58.0 : 63.0
                rmssd = inDeep ? 46.0 : 34.0
                activity = 2.0
            } else if i < 600 {
                // Mid night: light + some backup epochs with nil activity
                meanHR = 63.0
                rmssd = 33.0
                activity = (i % 120 < 40) ? nil : 4.0
            } else {
                // Morning (last 2.5 h): fluctuating HR 62-78 bpm + high/unstable RMSSD (60-130 ms)
                let wave = sin(Double(i) * 0.45)
                meanHR = 66.0 + 7.0 * wave
                rmssd = 72.0 + 38.0 * abs(wave)
                activity = 4.0
            }

            // Inject isolated 300-600 ms contact-loss RMSSD spikes
            if i == 180 || i == 880 {
                rmssd = (i == 880) ? 590.0 : 310.0
            }

            epochs.append(EpochSummary(
                start: t,
                duration: 30,
                meanHR: meanHR,
                minHR: meanHR - 2.0,
                rmssd: rmssd,
                activity: activity,
                respirationRate: nil,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0,
                source: activity == nil ? .backupRR : .stream
            ))
        }

        let result = SleepAnalyzer.analyze(epochs: epochs, userAge: 30)
        XCTAssertEqual(result.stages.count, epochs.count)
        XCTAssertNotNil(result.avgRMSSD)
        XCTAssertLessThan(result.avgRMSSD ?? 999, 80.0, "600 ms artifact spikes must not inflate avgRMSSD")

        let deepFrac = result.totalSleepMinutes > 0 ? result.deepMinutes / result.totalSleepMinutes : 0
        XCTAssertLessThan(deepFrac, 0.35, "Morning HRV rise must not create 46% deep sleep")
        XCTAssertGreaterThan(result.remMinutes, 45.0, "Morning variable HR/HRV should classify as REM/light")

        // Morning block (last 2.5 h = indices 600..<900) must have minimal deep sleep
        let morningDeep = result.stages[600..<900].filter { $0 == .deep }.count
        XCTAssertLessThan(morningDeep, 30, "Morning hours should not be dominated by deep sleep")
    }

    func testSleepAnalyzerDetectsDeepSleepWithChestStrapBreathingMotion() {
        let startTime: Timestamp = 1_700_000_000.0
        var epochs: [EpochSummary] = []

        // Simulate a 7.5 h night where the chest strap has a 12-14 mg breathing/mattress vibration baseline
        // (previously caused 0 min deep sleep because rawAct >= 10 mg lost the stillness bonus).
        for i in 0..<900 {
            let t = startTime + Double(i) * 30.0
            let meanHR: Double
            let rmssd: Double
            let activity: Double
            if i < 20 || i >= 880 {
                meanHR = 74.0
                rmssd = 25.0
                activity = 55.0
            } else if i >= 40 && i < 200 {
                // First-third real N3 deep sleep bout with mild 12 mg breathing vibration
                meanHR = 56.0
                rmssd = 48.0
                activity = 12.0
            } else if i >= 620 && i < 760 {
                // Late-night REM with variable HR and slight noise
                meanHR = 65.0 + ((i % 2 == 0) ? 3.5 : -3.5)
                rmssd = 34.0 + ((i % 3 == 0) ? 12.0 : -4.0)
                activity = 14.0
            } else {
                // Light sleep baseline with 13 mg breathing vibration
                meanHR = 61.5
                rmssd = 36.0
                activity = 13.0
            }

            epochs.append(EpochSummary(
                start: t,
                duration: 30,
                meanHR: meanHR,
                minHR: meanHR - 2.0,
                rmssd: rmssd,
                activity: activity,
                respirationRate: (i >= 40 && i < 200) ? 13.0 : 14.5 + ((i % 2 == 0) ? 1.5 : -1.5),
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0,
                source: .stream
            ))
        }

        let result = SleepAnalyzer.analyze(epochs: epochs, userAge: 28)
        XCTAssertGreaterThan(result.deepMinutes, 35.0, "Hybrid Z-score + adaptive motion floor should detect real N3 deep sleep even at 12 mg chest-strap baseline")
        let morningDeep = result.stages[620..<880].filter { $0 == .deep }.count
        XCTAssertLessThan(morningDeep, 15, "Morning REM must still be rejected as deep sleep")
    }

    func testRRBackupAnalyzerRejectsContactLossJumpOutliers() {
        let startTime: Timestamp = 1_700_000_000.0
        var rrs: [RRInterval] = []
        var t = startTime
        for i in 0..<40 {
            let ms: Double = (i == 20) ? 1650.0 : (i == 21 ? 390.0 : 820.0)
            t += ms / 1000.0
            rrs.append(RRInterval(t: t, ms: ms))
        }
        let epochs = RRBackupAnalyzer.epochs(from: rrs, epochSeconds: 30)
        XCTAssertFalse(epochs.isEmpty)
        for ep in epochs {
            if let r = ep.rmssd {
                XCTAssertLessThan(r, 80.0, "Jump outlier must not inflate backup RMSSD to 300-600 ms")
            }
        }
    }

    func testRespirationSubtleACCAndRSAFallback() {
        let startTime: Timestamp = 1_700_000_000.0
        let analyzer = RealtimeAnalyzer()
        // Realistic subtle 2.0 milli-g chest respiration at 15 breaths/min (0.25 Hz) over 40 s
        var acc: [ACCSample] = []
        let totalSamples = Int(40.0 * 25.0)
        for i in 0..<totalSamples {
            let dt = Double(i) / 25.0
            let z = Int32(round(1000.0 + 2.0 * sin(2.0 * .pi * 0.25 * dt)))
            acc.append(ACCSample(t: startTime + dt, x: 0, y: 0, z: z))
        }
        analyzer.process(acc: acc)
        XCTAssertNotNil(analyzer.currentRespirationRate, "Subtle chest ACC respiration (2 mg) should be detected")

        // Also verify RSA respiration fallback when ACC is absent (> 30 s so first epoch completes)
        let rrAnalyzer = RealtimeAnalyzer()
        var rrs: [RRInterval] = []
        var t = startTime
        for _ in 0..<45 {
            let breathPhase = sin(2.0 * .pi * 0.25 * (t - startTime))
            let ms = 850.0 + 60.0 * breathPhase
            t += ms / 1000.0
            rrs.append(RRInterval(t: t, ms: ms))
        }
        _ = rrAnalyzer.process(rr: rrs)
        let epochs = rrAnalyzer.drainEpochs()
        XCTAssertNotNil(epochs.first?.respirationRate, "RSA respiration fallback should estimate breaths/min from RR")
    }

    // MARK: - Frozen v2 Sleep Methodology Edge-Case Tests

    func testSleepRRCodecRoundTripAndCompactSize() {
        let base: Timestamp = 1_700_000_000.0
        var samples: [RawSleepRR] = []
        samples.reserveCapacity(30_000)
        var t = base
        for i in 0..<30_000 {
            let ms = Double(850 + (i % 41) - 20)
            t += ms / 1000.0
            let src: EpochSource = (i >= 10_000 && i < 12_000) ? .backupRR : .stream
            samples.append(RawSleepRR(t: t, ms: ms, source: src))
        }

        let encoded = SleepRRCodec.encode(samples)
        XCTAssertNotNil(encoded)
        if let data = encoded {
            XCTAssertLessThan(data.count, 140_000, "30,000 beats packed + LZFSE should stay compact (< 140 KB)")
            let decoded = SleepRRCodec.decode(data)
            XCTAssertEqual(decoded.count, samples.count)
            XCTAssertEqual(decoded[0].ms, samples[0].ms, accuracy: 0.5)
            XCTAssertEqual(decoded[10_500].source, .backupRR)
            XCTAssertEqual(decoded[20_000].source, .stream)
            XCTAssertEqual(decoded.last!.t, samples.last!.t, accuracy: 0.002)
        }
    }

    func testRRFilteringPairMaskedNoCrossGapAndLowHRHybridMin() {
        // 1. Constant 900 ms with 20 ms alternation + single 1650 ms outlier in the middle
        var rrs: [Double] = []
        for i in 0..<32 {
            rrs.append(i == 16 ? 1650.0 : (i % 2 == 0 ? 900.0 : 920.0))
        }
        let valid = RRFiltering.validityFlags(for: rrs)
        XCTAssertFalse(valid[16], "1650 ms outlier must be flagged invalid")
        let rmssd = RRFiltering.pairMaskedRMSSD(rrs: rrs, valid: valid, epochSeconds: 30.0)
        XCTAssertNotNil(rmssd)
        if let r = rmssd {
            XCTAssertEqual(r, 20.0, accuracy: 1.0, "Pair-masked RMSSD must not diff across invalid beat")
        }

        // 2. Low resting HR (~48 bpm = 1250 ms, 24 beats in 30 s) with 2 artifacts -> still valid
        var lowHR: [Double] = Array(repeating: 1250.0, count: 24)
        for i in 0..<24 { lowHR[i] += (i % 2 == 0 ? 15.0 : -15.0) }
        lowHR[5] = 2100.0
        lowHR[18] = 400.0
        let lowValid = RRFiltering.validityFlags(for: lowHR)
        let lowRMSSD = RRFiltering.pairMaskedRMSSD(rrs: lowHR, valid: lowValid, epochSeconds: 30.0)
        XCTAssertNotNil(lowRMSSD, "Hybrid minimum pair gate must allow athletic 48 bpm epochs with 2 artifacts")

        // 3. Heavily corrupted epoch (< 10 valid pairs) -> nil
        var corrupt = Array(repeating: 850.0, count: 30)
        for i in stride(from: 0, to: 30, by: 2) { corrupt[i] = 1900.0 }
        let corruptValid = RRFiltering.validityFlags(for: corrupt)
        XCTAssertNil(RRFiltering.pairMaskedRMSSD(rrs: corrupt, valid: corruptValid, epochSeconds: 30.0))

        // 4. Unphysiologically huge oscillation (> 180 ms RMSSD) -> nil (never clamped to 180)
        var huge: [Double] = []
        for i in 0..<34 {
            huge.append(i % 2 == 0 ? 740.0 : 950.0) // diff = 210 ms, within 30% median and <= 220 ms jump
        }
        let hugeValid = RRFiltering.validityFlags(for: huge)
        XCTAssertNil(RRFiltering.pairMaskedRMSSD(rrs: huge, valid: hugeValid, epochSeconds: 30.0))
    }

    func testRSABatchFiltfiltCleanSignalAndMaxGapSplit() {
        let startTime: Timestamp = 1_700_000_000.0
        var rawRR: [RawSleepRR] = []
        var t = startTime
        // 150 s clean 15 breaths/min (0.25 Hz) RSA with 30 ms amplitude
        while t < startTime + 150.0 {
            let phase = sin(2.0 * .pi * 0.25 * (t - startTime))
            let ms = 900.0 + 30.0 * phase
            t += ms / 1000.0
            rawRR.append(RawSleepRR(t: t, ms: ms, source: .backupRR))
        }
        var epochs: [EpochSummary] = []
        for k in 0..<5 {
            epochs.append(EpochSummary(
                start: startTime + Double(k) * 30.0,
                duration: 30.0,
                meanHR: 66.7,
                minHR: 64.0,
                rmssd: 35.0,
                activity: nil,
                respirationRate: nil,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0,
                source: .backupRR
            ))
        }

        let resps = RSARespirationEstimator.estimatePerEpoch(rawRR: rawRR, epochs: epochs)
        XCTAssertEqual(resps.count, epochs.count)
        let midResp = resps[2]
        XCTAssertNotNil(midResp, "Clean 15/min RSA should be detected in centered batch filtfilt")
        if let r = midResp {
            XCTAssertEqual(r, 15.0, accuracy: 2.0)
        }

        // Now remove a 10 s chunk inside epoch 2 -> max-gap split (> 3 s) must avoid hallucinating across the gap
        let gappedRR = rawRR.filter { $0.t < startTime + 70.0 || $0.t > startTime + 80.0 }
        let gappedResps = RSARespirationEstimator.estimatePerEpoch(rawRR: gappedRR, epochs: epochs)
        XCTAssertNil(gappedResps[2], "Epoch straddling a 10 s gap must return nil instead of spline hallucination")
    }

    func testSleepAnalyzerTwoPassPostSmoothingEdgeCases() {
        // 1. deep (2m = 4 ep) -> awake (30s = 1 ep) -> deep (2m = 4 ep) must preserve BOTH deep blocks AND awake
        let microArousal: [SleepStage] =
            Array(repeating: .light, count: 4) +
            Array(repeating: .deep, count: 4) +
            [.awake] +
            Array(repeating: .deep, count: 4) +
            Array(repeating: .light, count: 4)
        let smoothedArousal = SleepAnalyzer.postSmoothStages(microArousal, epochSeconds: 30.0)
        XCTAssertEqual(smoothedArousal[8], .awake, "Micro-arousal awake epoch must remain untouched")
        XCTAssertEqual(smoothedArousal[4..<8].filter { $0 == .deep }.count, 4, "First 2m deep segment must survive")
        XCTAssertEqual(smoothedArousal[9..<13].filter { $0 == .deep }.count, 4, "Second 2m deep segment must survive")

        // 2. deep (5m = 10 ep) -> light (1m = 2 ep) -> rem (5m = 10 ep) must keep light bridge (zero deep<->rem)
        let deepLightRem: [SleepStage] =
            Array(repeating: .deep, count: 10) +
            [.light, .light] +
            Array(repeating: .rem, count: 10)
        let smoothedBridge = SleepAnalyzer.postSmoothStages(deepLightRem, epochSeconds: 30.0)
        XCTAssertEqual(smoothedBridge[10], .light)
        XCTAssertEqual(smoothedBridge[11], .light)
        for i in 1..<smoothedBridge.count {
            let pair = (smoothedBridge[i - 1], smoothedBridge[i])
            XCTAssertFalse(pair == (.deep, .rem) || pair == (.rem, .deep), "Direct deep<->rem jump is forbidden")
        }

        // 3. deep (5m) -> light (1m) -> deep (5m) closes light bridge to deep
        let deepLightDeep: [SleepStage] =
            Array(repeating: .deep, count: 10) +
            [.light, .light] +
            Array(repeating: .deep, count: 10)
        let closed = SleepAnalyzer.postSmoothStages(deepLightDeep, epochSeconds: 30.0)
        XCTAssertTrue(closed.allSatisfy { $0 == .deep })

        // 4. Short isolated REM (1.5m = 3 ep) inside light -> smoothed to light
        let shortRem: [SleepStage] =
            Array(repeating: .light, count: 6) +
            Array(repeating: .rem, count: 3) +
            Array(repeating: .light, count: 6)
        let smoothedRem = SleepAnalyzer.postSmoothStages(shortRem, epochSeconds: 30.0)
        XCTAssertTrue(smoothedRem.allSatisfy { $0 == .light })
    }

    func testSleepAnalyzerSlidingWindowOnsetAndWakeExactTimestamps() {
        let startTime: Timestamp = 1_700_000_000.0
        var epochs: [EpochSummary] = []
        // 20 epochs awake (10m), then 10 epochs sleep (5m), 1 epoch toss-and-turn (30s),
        // then 50 epochs sleep (25m), then 10 epochs awake (5m).
        for i in 0..<91 {
            let t = startTime + Double(i) * 30.0
            let awake = (i < 20) || (i == 30) || (i >= 81)
            epochs.append(EpochSummary(
                start: t,
                duration: 30.0,
                meanHR: awake ? 82.0 : 58.0,
                minHR: awake ? 78.0 : 56.0,
                rmssd: awake ? 25.0 : 48.0,
                activity: awake ? 65.0 : 2.0,
                respirationRate: 14.0,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0,
                source: .stream
            ))
        }
        let result = SleepAnalyzer.analyze(epochs: epochs)
        XCTAssertEqual(result.sleepOnset, startTime + 20.0 * 30.0, "Sliding window must land on exact first sleep epoch despite 30s turn at minute 5")
        XCTAssertEqual(result.wakeTime, startTime + 81.0 * 30.0, "Sliding window must land on exact end of last sleep epoch")
    }

    func testSleepAnalyzerCausalHistoricalBaselineAndScoreBlending() {
        let now: Timestamp = 1_700_000_000.0
        // 20 identical tight nights (MAD = 0) strictly before `now`
        var tightHistory: [HistoricalNightMetrics] = []
        for d in 1...20 {
            tightHistory.append(HistoricalNightMetrics(
                date: now - Double(d) * 86_400.0,
                totalSleepMinutes: 450.0,
                restingHR: 58.0,
                avgRMSSD: 42.0
            ))
        }
        // Variance floor must prevent Z-score explosion for a tiny 1.5 bpm / 2 ms deviation
        let scoreSlightlyOff = SleepAnalyzer.scoreRecovery(
            restingHR: 59.5,
            avgRMSSD: 40.0,
            userAge: 35,
            currentDate: now,
            history: tightHistory
        )
        XCTAssertGreaterThanOrEqual(scoreSlightlyOff, 5, "Variance floor must prevent Z-score collapse on tight history")

        // Future nights (date > now) must be strictly ignored (no future leakage)
        let futureOnly: [HistoricalNightMetrics] = (1...20).map { d in
            HistoricalNightMetrics(
                date: now + Double(d) * 86_400.0,
                totalSleepMinutes: 450.0,
                restingHR: 45.0,
                avgRMSSD: 110.0
            )
        }
        let withFuture = SleepAnalyzer.scoreRecovery(
            restingHR: 60.0,
            avgRMSSD: 42.0,
            userAge: 35,
            currentDate: now,
            history: futureOnly
        )
        let withEmpty = SleepAnalyzer.scoreRecovery(
            restingHR: 60.0,
            avgRMSSD: 42.0,
            userAge: 35,
            currentDate: now,
            history: []
        )
        XCTAssertEqual(withFuture, withEmpty, "Future nights must never affect historical re-analysis")
    }

    // MARK: - SmartAlarmEvaluator Tests

    func testSmartAlarmEvaluatorWindowDeepArousalAndFallback() {
        let target: Timestamp = 1_700_025_200.0 // e.g. 07:00
        let windowMin = 30
        let medHR = 60.0
        let medRMSSD = 45.0

        func makeEpoch(endAt t: Timestamp, hr: Double, act: Double, rmssd: Double = 45.0) -> EpochSummary {
            EpochSummary(
                start: t - 30.0, duration: 30.0,
                meanHR: hr, minHR: hr - 1.0, rmssd: rmssd,
                activity: act, respirationRate: 14.0,
                vesCount: 0, svesCount: 0, artifactFraction: 0, source: .stream
            )
        }

        // 1. Before wake window (06:20) -> never trigger even with movement
        let before = target - 40.0 * 60.0
        let decBefore = SmartAlarmEvaluator.evaluate(
            now: before, targetTime: target, windowMinutes: windowMin,
            recentEpochs: [makeEpoch(endAt: before, hr: 75.0, act: 40.0)],
            nightMedianHR: medHR, nightMedianRMSSD: medRMSSD
        )
        XCTAssertFalse(decBefore.shouldTrigger)

        // 2. Inside window (06:40) in deep sleep (very still, low HR) -> must NOT trigger
        let inDeepTime = target - 20.0 * 60.0
        let decDeep = SmartAlarmEvaluator.evaluate(
            now: inDeepTime, targetTime: target, windowMinutes: windowMin,
            recentEpochs: [makeEpoch(endAt: inDeepTime, hr: 56.0, act: 2.0)],
            nightMedianHR: medHR, nightMedianRMSSD: medRMSSD
        )
        XCTAssertFalse(decDeep.shouldTrigger)

        // 3a. Harmless single turn in bed (act=30, HR=+1 bpm < +4 bpm) early in window -> must NOT trigger microArousal
        let earlyTurnTime = target - 25.0 * 60.0
        let decTurn = SmartAlarmEvaluator.evaluate(
            now: earlyTurnTime, targetTime: target, windowMinutes: windowMin,
            recentEpochs: [makeEpoch(endAt: earlyTurnTime, hr: 61.0, act: 30.0)],
            nightMedianHR: medHR, nightMedianRMSSD: medRMSSD
        )
        XCTAssertNotEqual(decTurn.reason, .microArousal, "Moderate turn without +4 bpm HR lift should not trigger immediate microArousal")

        // 3b. Inside window (06:45) with true micro-arousal (movement >= 25 AND HR >= medHR + 4 bpm) -> immediate trigger
        let arousalTime = target - 15.0 * 60.0
        let decArousal = SmartAlarmEvaluator.evaluate(
            now: arousalTime, targetTime: target, windowMinutes: windowMin,
            recentEpochs: [makeEpoch(endAt: arousalTime, hr: 65.0, act: 32.0)],
            nightMedianHR: medHR, nightMedianRMSSD: medRMSSD
        )
        XCTAssertTrue(decArousal.shouldTrigger)
        XCTAssertEqual(decArousal.reason, .microArousal)

        // 4. Hard fallback at target time even with empty epochs (e.g. BLE disconnected)
        let decFallback = SmartAlarmEvaluator.evaluate(
            now: target, targetTime: target, windowMinutes: windowMin,
            recentEpochs: [], nightMedianHR: medHR, nightMedianRMSSD: medRMSSD
        )
        XCTAssertTrue(decFallback.shouldTrigger)
        XCTAssertEqual(decFallback.reason, .targetTimeFallback)

        // 5. Smart Snooze: grace period < 120 s does not trigger early; >= 120 s with HR drop triggers early
        let snoozeStart = target
        XCTAssertFalse(SmartAlarmEvaluator.shouldEndSnoozeEarly(
            now: snoozeStart + 60.0, snoozeStart: snoozeStart,
            snoozeDurationSeconds: 420.0, currentHR: 55.0, nightMedianHR: medHR
        ))
        XCTAssertTrue(SmartAlarmEvaluator.shouldEndSnoozeEarly(
            now: snoozeStart + 150.0, snoozeStart: snoozeStart,
            snoozeDurationSeconds: 420.0, currentHR: 56.0, nightMedianHR: medHR
        ))
    }

    // MARK: - ReadinessCalculator & SleepInsightsGenerator Tests

    func testSleepInsightsReconciledTotalsLatencyAndFeedback() {
        let start: Timestamp = 1_700_000_000.0
        // 15 min latency (30 awake epochs), then 440 min sleep with 10 min WASO
        let result = SleepAnalysisResult(
            sleepOnset: start + 15.0 * 60.0,
            wakeTime: start + 465.0 * 60.0,
            totalSleepMinutes: 439.2,
            sleepEfficiency: 0.94,
            stages: [],
            awakeMinutes: 25.0,
            lightMinutes: 241.4,
            deepMinutes: 100.4,
            remMinutes: 97.4,
            restingHR: 56.0,
            avgRMSSD: 52.0,
            avgRespirationRate: 14.0,
            vesCount: 0,
            svesCount: 0,
            score: 88,
            scoreComponents: []
        )
        let insights = SleepInsightsGenerator.generate(
            recordingStart: start,
            result: result,
            epochs: [],
            history: []
        )
        XCTAssertEqual(insights.onsetLatencyMinutes ?? -1, 15.0, accuracy: 0.1)
        XCTAssertEqual(
            insights.displayDeepMinutes + insights.displayRemMinutes + insights.displayLightMinutes,
            insights.displayTotalSleepMinutes,
            "Displayed sleep stage minutes must sum EXACTLY to displayed total sleep"
        )
        XCTAssertFalse(insights.strengths.isEmpty)
    }

    func testReadinessCalculatorRespondsToSleepAndPriorStrain() {
        let now: Timestamp = 1_700_000_000.0
        let goodNight = SleepAnalysisResult(
            sleepOnset: now, wakeTime: now + 8 * 3600,
            totalSleepMinutes: 460, sleepEfficiency: 0.94,
            stages: [], awakeMinutes: 20, lightMinutes: 250, deepMinutes: 105, remMinutes: 105,
            restingHR: 54, avgRMSSD: 58, avgRespirationRate: 14,
            vesCount: 0, svesCount: 0, score: 92, scoreComponents: []
        )
        let fresh = ReadinessCalculator.calculate(
            latestNightDate: now, sleepResult: goodNight,
            history: [], userAge: 32, priorDayHighZoneMinutes: 0, subjectiveRecovery: 5
        )
        let fatigued = ReadinessCalculator.calculate(
            latestNightDate: now, sleepResult: goodNight,
            history: [], userAge: 32, priorDayHighZoneMinutes: 95, subjectiveRecovery: 2
        )
        XCTAssertGreaterThanOrEqual(fresh.score, 80)
        XCTAssertGreaterThan(fresh.score, fatigued.score)
        XCTAssertEqual(fresh.factors.count, 4)
    }

    // MARK: - WorkoutAnalytics (DFA-alpha1, GAP, Cardiac Drift, Splits, GPX) Tests

    func testWorkoutAnalyticsDFAAlpha1CorrelatedVsNoiseAndArtifactGate() {
        // 1. Strongly correlated AR(1) physiological RR series -> alpha1 > 0.85, high R²
        var rngCorr: UInt64 = 12345
        var correlated: [Double] = []
        var state = 0.0
        for _ in 0..<240 {
            rngCorr = rngCorr &* 6364136223846793005 &+ 1442695040888963407
            let u = (Double(rngCorr >> 33) / Double(UInt32.max >> 1)) - 1.0
            state = 0.88 * state + 8.0 * u
            correlated.append(750.0 + state)
        }
        let resCorr = WorkoutAnalytics.computeDFAResult(rrMs: correlated)
        XCTAssertNotNil(resCorr)
        if let res = resCorr {
            XCTAssertGreaterThan(res.alpha1, 0.85, "Correlated AR(1) RR series should yield high DFA-alpha1")
            XCTAssertGreaterThan(res.rSquared, 0.90, "Log-log fit should be strongly linear")
            XCTAssertEqual(res.artifactFraction, 0.0, accuracy: 1e-9)
        }

        // 2. Bidirectional symmetry: reversing the clean series yields the exact same alpha1
        if let resClean = resCorr, let resRev = WorkoutAnalytics.computeDFAResult(rrMs: Array(correlated.reversed())) {
            XCTAssertEqual(resClean.alpha1, resRev.alpha1, accuracy: 1e-9, "Bidirectional DFA-alpha1 must be time-reversal symmetric")
        }

        // 3. Uncorrelated pseudo-random white noise -> alpha1 near 0.50 (< 0.72)
        var rng: UInt64 = 42
        var white: [Double] = []
        for _ in 0..<240 {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let u = (Double(rng >> 33) / Double(UInt32.max >> 1)) - 1.0
            white.append(600.0 + 18.0 * u)
        }
        let a1White = WorkoutAnalytics.computeDFAAlpha1(rrMs: white)
        XCTAssertNotNil(a1White)
        if let val = a1White {
            XCTAssertLessThan(val, 0.72, "Uncorrelated RR series should yield lower DFA-alpha1 near 0.5")
        }

        // 4. Small ectopic contamination (<= 5%, here 3/240 = 1.25%) -> interpolated cleanly, alpha1 stays close
        var mildArtifacts = correlated
        mildArtifacts[40] = 1150.0
        mildArtifacts[120] = 420.0
        mildArtifacts[190] = 1080.0
        if let resClean = resCorr, let resMild = WorkoutAnalytics.computeDFAResult(rrMs: mildArtifacts) {
            XCTAssertEqual(resMild.artifactFraction, 3.0 / 240.0, accuracy: 0.005)
            XCTAssertEqual(resMild.alpha1, resClean.alpha1, accuracy: 0.10, "Interpolated mild ectopy should preserve DFA-alpha1")
        } else {
            XCTFail("Mild <= 5% artifacts should be interpolated instead of returning nil")
        }

        // 5. > 5% artifacts (here 15/240 = 6.25%) -> must return nil
        var corrupted = correlated
        for i in stride(from: 10, to: 235, by: 16) { corrupted[i] = 1350.0 }
        XCTAssertNil(WorkoutAnalytics.computeDFAAlpha1(rrMs: corrupted), "DFA-alpha1 must return nil when artifact fraction > 5%")

        // 6. Too few beats (< 100) -> must return nil
        XCTAssertNil(WorkoutAnalytics.computeDFAAlpha1(rrMs: Array(correlated.prefix(80))), "DFA-alpha1 must require >= 100 beats")
    }

    func testDFAThresholdTestRegressionEstimatesLT1AndLT2() {
        // Synthetic progressive ramp: DFA = 2.15 - 0.01 * HR
        // => LT1 (0.75) at HR = 140 bpm, LT2 (0.50) at HR = 165 bpm
        let hrs: [Double] = [115, 125, 135, 145, 155, 165, 175]
        let samples = hrs.enumerated().map { idx, hr in
            WorkoutAnalytics.DFAThresholdSample(
                timestamp: 1_700_000_000.0 + Double(idx * 60),
                stepIndex: idx + 1,
                heartRate: hr,
                dfaAlpha1: 2.15 - 0.01 * hr,
                artifactFraction: 0.01,
                rSquared: 0.96
            )
        }
        let result = WorkoutAnalytics.computeThresholdTestResult(samples: samples, activityType: .running)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.lt1HeartRateBPM, 140)
        XCTAssertEqual(result?.lt2HeartRateBPM, 165)
        XCTAssertGreaterThan(result?.rSquared ?? 0, 0.99)
    }

    func testRealtimeAnalyzerClassifiesSleepPositionFromH10Accelerometer() {
        let analyzer = RealtimeAnalyzer()
        let t0: Timestamp = 1_700_000_000.0

        // Epoch 1 (0..30s): Lying on back (z = +980 mg)
        var acc1: [ACCSample] = []
        for k in 0..<250 {
            acc1.append(ACCSample(t: t0 + Double(k) * 0.12, x: 40, y: -30, z: 980))
        }
        analyzer.process(acc: acc1)

        // Epoch 2 (30..65s): Lying on left side (y = +970 mg) + triggers flush of epoch 1
        var acc2: [ACCSample] = []
        for k in 0..<300 {
            acc2.append(ACCSample(t: t0 + 30.0 + Double(k) * 0.12, x: 30, y: 970, z: 20))
        }
        analyzer.process(acc: acc2)

        // Epoch 3 (66..100s): Lying on stomach (z = -990 mg) + triggers flush of epoch 2
        var acc3: [ACCSample] = []
        for k in 0..<300 {
            acc3.append(ACCSample(t: t0 + 66.0 + Double(k) * 0.12, x: 20, y: -10, z: -990))
        }
        analyzer.process(acc: acc3)

        let epochs = analyzer.drainEpochs()
        XCTAssertGreaterThanOrEqual(epochs.count, 2)
        XCTAssertEqual(epochs[0].sleepPosition, .back)
        XCTAssertEqual(epochs[1].sleepPosition, .leftSide)
    }

    func testWorkoutAnalyticsSplitsDriftGAPBestEffortsAndGPXRoundTrip() {
        // Simulate a 2.2 km run straight north at 3.33 m/s (5:00/km) with cardiac drift in 2nd half
        let startT: Timestamp = 1_700_000_000.0
        let metersPerDegLat = 111_132.0
        var pts: [RoutePoint] = []
        let totalSteps = 220 // 10 m per step = 2200 m, 3 s per step = 660 s
        for i in 0...totalSteps {
            let dist = Double(i) * 10.0
            let t = startT + Double(i) * 3.0
            let lat = 52.5200 + (dist / metersPerDegLat)
            let alt = 40.0 + (dist / 100.0) * 1.0 // gentle +1% grade (+22 m total)
            let hr = i < (totalSteps / 2) ? 148 : 162 // clear positive cardiac drift
            pts.append(RoutePoint(t: t, lat: lat, lon: 13.4050, alt: alt, speed: 3.33, hr: hr))
        }

        // GAP uphill must be faster (smaller sec/km) than raw pace
        let gapUphill = WorkoutAnalytics.gradeAdjustedPace(paceSecondsPerKm: 330.0, grade: 0.08)
        XCTAssertLessThan(gapUphill, 300.0)

        // Cardiac drift must be positive (~8-9%)
        let drift = WorkoutAnalytics.computeCardiacDriftPercent(points: pts)
        XCTAssertNotNil(drift)
        XCTAssertGreaterThan(drift ?? 0, 5.0)

        // Splits: 2 full km splits
        let splits = WorkoutAnalytics.computeKilometerSplits(points: pts)
        XCTAssertEqual(splits.count, 2)
        XCTAssertEqual(splits[0].paceSecondsPerKm, 300.0, accuracy: 15.0)

        // Best efforts: at least 1 km
        let efforts = WorkoutAnalytics.computeBestEfforts(points: pts)
        XCTAssertTrue(efforts.contains(where: { $0.label == "1 km" }))

        // GPX export + parse round-trip & codec round-trip
        let gpx = WorkoutAnalytics.generateGPX(name: "Testlauf", activityType: .running, startDate: Date(timeIntervalSince1970: startT), points: pts)
        XCTAssertTrue(gpx.contains("<gpxtpx:hr>148</gpxtpx:hr>"))
        let parsed = WorkoutAnalytics.parseGPXRoute(from: Data(gpx.utf8))
        XCTAssertEqual(parsed.count, pts.count)

        let encoded = WorkoutRouteCodec.encode(pts)
        XCTAssertNotNil(encoded)
        XCTAssertEqual(WorkoutRouteCodec.decode(encoded!).count, pts.count)

        let csv = WorkoutAnalytics.generateActivityCSV(
            activityType: .indoorCycling,
            startDate: Date(timeIntervalSince1970: startT),
            durationSeconds: 660,
            distanceMeters: 2200,
            avgHR: 155,
            maxHR: 165,
            avgRMSSD: 22,
            avgDFAAlpha1: 0.78,
            samples: [ActivityHRSample(t: startT + 3, hr: 148, rmssd: 24, dfaAlpha1: 0.82)],
            routePoints: []
        )
        XCTAssertTrue(csv.contains("Indoor-Rad"))
        XCTAssertTrue(csv.contains("148;24.0;0.820"))
    }

    func testRecomputeZonesAndTRIMPWithCustomMaxHR() {
        let startT: Timestamp = 1_700_000_000.0
        // 30 minutes at constant 150 bpm (1 sample every 5 s = 360 samples)
        var samples: [ActivityHRSample] = []
        for i in 0..<360 {
            samples.append(ActivityHRSample(t: startT + Double(i) * 5.0, hr: 150, rmssd: 25, dfaAlpha1: 0.72))
        }

        // With Max HR = 200 bpm -> 150/200 = 75% (Zone 3 -> Edwards weight 3 -> 30 min * 3 = 90 TRIMP)
        let highMax = WorkoutAnalytics.recomputeZonesAndTRIMP(samples: samples, totalDurationSeconds: 1800, maxHR: 200.0)
        XCTAssertNotNil(highMax)
        XCTAssertEqual(highMax?.zone3Seconds ?? 0, 1800.0, accuracy: 1.0)
        XCTAssertEqual(highMax?.trimpScore ?? 0, 90.0, accuracy: 1.0)

        // With Max HR = 175 bpm -> 150/175 = 85.7% (Zone 4 -> Edwards weight 4 -> 30 min * 4 = 120 TRIMP)
        let lowerMax = WorkoutAnalytics.recomputeZonesAndTRIMP(samples: samples, totalDurationSeconds: 1800, maxHR: 175.0)
        XCTAssertNotNil(lowerMax)
        XCTAssertEqual(lowerMax?.zone4Seconds ?? 0, 1800.0, accuracy: 1.0)
        XCTAssertEqual(lowerMax?.trimpScore ?? 0, 120.0, accuracy: 1.0)

        // With Karvonen (Max HR = 200, Resting HR = 60 -> reserve = 140):
        // 150 bpm -> (150 - 60) / 140 = 64.3% -> Zone 2 (weight 2 -> 30 min * 2 = 60 TRIMP)
        let karvonen = WorkoutAnalytics.recomputeZonesAndTRIMP(samples: samples, totalDurationSeconds: 1800, maxHR: 200.0, restingHR: 60.0)
        XCTAssertNotNil(karvonen)
        XCTAssertEqual(karvonen?.zone2Seconds ?? 0, 1800.0, accuracy: 1.0)
        XCTAssertEqual(karvonen?.trimpScore ?? 0, 60.0, accuracy: 1.0)
    }

    func testRunningDynamicsCadenceAndBounceFrom25HzChestACC() {
        var analyzer = RunningDynamicsAnalyzer(sampleRate: 25.0)
        let fs = 25.0
        let stepFreqHz = 174.0 / 60.0 // 2.90 Hz = 174 spm
        let omega = 2.0 * Double.pi * stepFreqHz
        // Target 8 cm peak-to-peak vertical oscillation -> A = 0.04 m -> peak acc = omega^2 * A ≈ 13.28 m/s^2 ≈ 1354 mG
        let ampMG = (omega * omega * 0.04 / 9.80665) * 1000.0

        for i in 0..<(10 * 25) {
            let t = Double(i) / fs
            let zDyn = ampMG * sin(omega * t)
            let sample = ACCSample(t: t, x: 50, y: -30, z: Int32((1000.0 + zDyn).rounded()))
            analyzer.process(sample)
        }

        XCTAssertNotNil(analyzer.currentCadenceSPM, "Should detect running cadence from 25 Hz chest ACC")
        XCTAssertNotNil(analyzer.currentVerticalOscillationCm, "Should detect vertical oscillation from 25 Hz chest ACC")
        if let cad = analyzer.currentCadenceSPM {
            XCTAssertEqual(cad, 174.0, accuracy: 6.0)
        }
        if let bounce = analyzer.currentVerticalOscillationCm {
            XCTAssertGreaterThan(bounce, 4.0)
            XCTAssertLessThan(bounce, 14.0)
        }

        // Stillness must clear cadence/bounce
        for i in (10 * 25)..<(16 * 25) {
            let t = Double(i) / fs
            analyzer.process(ACCSample(t: t, x: 0, y: 0, z: 1000))
        }
        XCTAssertNil(analyzer.currentCadenceSPM)
    }

    func testSleepHammockRecoveryClassification() {
        let onset: Timestamp = 1_700_000_000.0
        let totalEpochs = 800 // 400 min (~6h 40m)
        var epochsOptimal: [EpochSummary] = []
        var epochsLate: [EpochSummary] = []
        let stages = Array(repeating: SleepStage.light, count: totalEpochs)

        for i in 0..<totalEpochs {
            let t = onset + Double(i) * 30.0
            let frac = Double(i) / Double(totalEpochs)
            // Optimal hammock: dips from 68 bpm down to 54 bpm around frac = 0.40, then rises gently
            let hrOpt = 54.0 + 14.0 * pow((frac - 0.40) / 0.40, 2.0)
            // Late drop: stays elevated at 68 bpm until frac = 0.80, drops to 56 bpm near morning
            let hrLate = 68.0 - 12.0 * min(1.0, max(0.0, (frac - 0.55) / 0.30))

            epochsOptimal.append(EpochSummary(start: t, duration: 30, meanHR: hrOpt, minHR: hrOpt - 1, rmssd: 45, activity: 2, respirationRate: 14, vesCount: 0, svesCount: 0, artifactFraction: 0, source: .stream))
            epochsLate.append(EpochSummary(start: t, duration: 30, meanHR: hrLate, minHR: hrLate - 1, rmssd: 35, activity: 2, respirationRate: 14, vesCount: 0, svesCount: 0, artifactFraction: 0, source: .stream))
        }

        let res = SleepAnalysisResult(
            sleepOnset: onset,
            wakeTime: onset + Double(totalEpochs) * 30.0,
            totalSleepMinutes: 400,
            sleepEfficiency: 0.95,
            stages: stages,
            awakeMinutes: 0,
            lightMinutes: 220,
            deepMinutes: 90,
            remMinutes: 90,
            restingHR: 55,
            avgRMSSD: 45,
            avgRespirationRate: 14,
            vesCount: 0,
            svesCount: 0,
            score: 82,
            scoreComponents: []
        )

        let opt = SleepHammockAnalyzer.analyze(result: res, epochs: epochsOptimal)
        XCTAssertEqual(opt?.classification, .optimalHammock)

        let late = SleepHammockAnalyzer.analyze(result: res, epochs: epochsLate)
        XCTAssertEqual(late?.classification, .lateDrop)
    }

    func testTrainingLoadThresholdVO2SynergyAndRegularity() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())

        // 1. Training Load CTL / ATL / ACWR
        var loadInputs: [TrainingLoadAnalyzer.ActivityLoadInput] = []
        for dayOffset in stride(from: 45, through: 1, by: -2) {
            if let d = cal.date(byAdding: .day, value: -dayOffset, to: today) {
                loadInputs.append(.init(date: d, trimp: 75.0))
            }
        }
        let load = TrainingLoadAnalyzer.analyze(activities: loadInputs, days: 42, now: today, calendar: cal)
        XCTAssertGreaterThan(load.currentCTL, 20.0)
        XCTAssertGreaterThan(load.currentATL, 20.0)
        XCTAssertGreaterThan(load.trimp7Days, 150.0)

        // 1b. Cold-start consistent training (24 days) must NOT spike above 2.0
        let shortInputs: [TrainingLoadAnalyzer.ActivityLoadInput] = (0..<24).compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: today).map { .init(date: $0, trimp: 60.0) }
        }
        let shortLoad = TrainingLoadAnalyzer.analyze(activities: shortInputs, days: 42, now: today, calendar: cal)
        XCTAssertTrue(shortLoad.isCalibrating)
        XCTAssertEqual(shortLoad.status, .calibrating)
        XCTAssertLessThan(shortLoad.currentACWR, 1.35, "Cold-start seed should prevent artificial >2.0 ACWR spikes")
        XCTAssertGreaterThan(shortLoad.currentACWR, 0.80)

        // 1c. Sleep/HRV-weighted fatigue: poor sleep raises adjusted ACWR and triggers hidden fatigue
        let steadyInputs: [TrainingLoadAnalyzer.ActivityLoadInput] = (0..<40).compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: today).map { .init(date: $0, trimp: 60.0) }
        }
        let goodNights: [TrainingLoadAnalyzer.NightRecoveryInput] = (0..<30).compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: today).map {
                .init(date: $0, sleepScore: 88, totalSleepMinutes: 480, rmssd: 72, restingHR: 50)
            }
        }
        let poorRecentNights: [TrainingLoadAnalyzer.NightRecoveryInput] = (0..<30).compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            if offset < 7 {
                return .init(date: d, sleepScore: 54, totalSleepMinutes: 365, rmssd: 50, restingHR: 56)
            }
            return .init(date: d, sleepScore: 85, totalSleepMinutes: 470, rmssd: 68, restingHR: 51)
        }
        let severeDeprivationNights: [TrainingLoadAnalyzer.NightRecoveryInput] = (0..<30).compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            if offset < 7 {
                return .init(date: d, sleepScore: 38, totalSleepMinutes: 290, rmssd: 28, restingHR: 64)
            }
            return .init(date: d, sleepScore: 85, totalSleepMinutes: 470, rmssd: 68, restingHR: 51)
        }
        let wellRecovered = TrainingLoadAnalyzer.analyze(activities: steadyInputs, nights: goodNights, days: 42, now: today, calendar: cal)
        let fatigued = TrainingLoadAnalyzer.analyze(activities: steadyInputs, nights: poorRecentNights, days: 42, now: today, calendar: cal)
        let overloaded = TrainingLoadAnalyzer.analyze(activities: steadyInputs, nights: severeDeprivationNights, days: 42, now: today, calendar: cal)
        XCTAssertGreaterThan(fatigued.currentRecoveryAdjustedACWR, wellRecovered.currentRecoveryAdjustedACWR)
        XCTAssertGreaterThan(wellRecovered.dynamicUpperSweetSpot, fatigued.dynamicUpperSweetSpot)
        XCTAssertFalse(fatigued.isCalibrating)
        XCTAssertEqual(fatigued.recoveryLoadStatus, .hiddenFatigue)
        XCTAssertEqual(overloaded.recoveryLoadStatus, .overloadRisk)

        // 2. Automatic LT1 from DFA-alpha1 & VO2max trend
        let samples1 = (0..<12).map { i in
            ActivityHRSample(t: Double(i * 15), hr: 148 + (i % 3), rmssd: 22, dfaAlpha1: 0.74 + Double(i % 2) * 0.02)
        }
        let w1 = ThresholdAndVO2Analyzer.WorkoutInput(
            id: UUID(),
            date: today.addingTimeInterval(-10 * 86_400),
            activityType: .running,
            distanceMeters: 6000,
            movingSeconds: 1800, // 5:00/km = 200 m/min
            avgHR: 155,
            samples: samples1
        )
        let w2 = ThresholdAndVO2Analyzer.WorkoutInput(
            id: UUID(),
            date: today.addingTimeInterval(-2 * 86_400),
            activityType: .running,
            distanceMeters: 6200,
            movingSeconds: 1800,
            avgHR: 152,
            samples: samples1
        )
        let thr = ThresholdAndVO2Analyzer.analyze(workouts: [w1, w2], maxHR: 192.0, restingHR: 54.0)
        XCTAssertEqual(Double(thr.lt1HeartRateBPM ?? 0), 149.0, accuracy: 3.0)
        XCTAssertEqual(thr.vo2Trend.count, 2)
        XCTAssertNotNil(thr.latestVO2max)
        XCTAssertGreaterThan(thr.vo2Delta30Days ?? -10, 0.0, "Faster pace at lower HR should increase VO2max")

        // 3. Training-to-Sleep Synergy (Rest vs Evening Training)
        let restNightStart = cal.date(bySettingHour: 23, minute: 0, second: 0, of: today.addingTimeInterval(-3 * 86_400))!
        let eveNightStart = cal.date(bySettingHour: 23, minute: 0, second: 0, of: today.addingTimeInterval(-1 * 86_400))!
        let eveWorkoutEnd = cal.date(bySettingHour: 20, minute: 15, second: 0, of: today.addingTimeInterval(-1 * 86_400))!

        let synergy = TrainingSleepSynergyAnalyzer.analyze(
            nights: [
                .init(startDate: restNightStart, score: 86, restingHR: 52, avgRMSSD: 58, deepPercent: 22, hammockHoursAfterOnset: 2.5),
                .init(startDate: eveNightStart, score: 74, restingHR: 59, avgRMSSD: 42, deepPercent: 16, hammockHoursAfterOnset: 4.3)
            ],
            workouts: [
                .init(startDate: eveWorkoutEnd.addingTimeInterval(-3600), endDate: eveWorkoutEnd, trimp: 110, highZoneMinutes: 20)
            ],
            calendar: cal
        )
        XCTAssertGreaterThanOrEqual(synergy.buckets.count, 2)
        XCTAssertFalse(synergy.insights.isEmpty)

        // 4. Sleep Regularity
        let reg = SleepRegularityAnalyzer.analyze(
            nights: [
                .init(id: UUID(), date: restNightStart, onset: restNightStart, wake: restNightStart.addingTimeInterval(7.5 * 3600)),
                .init(id: UUID(), date: eveNightStart, onset: eveNightStart.addingTimeInterval(600), wake: eveNightStart.addingTimeInterval(7.6 * 3600))
            ],
            calendar: cal
        )
        XCTAssertNotNil(reg)
        XCTAssertGreaterThan(reg?.regularityScore ?? 0, 85)
    }

    func testBugFixesRoundingInvariantAndPostMidnightEveningSynergy() {
        // Bug 17: Even when deep & rem both round up, deep + rem + light must strictly equal totalSleep
        let onset: Timestamp = 1_700_000_000.0
        let edgeResult = SleepAnalysisResult(
            sleepOnset: onset,
            wakeTime: onset + 21.2 * 60.0,
            totalSleepMinutes: 21.2,
            sleepEfficiency: 1.0,
            stages: [],
            awakeMinutes: 0,
            lightMinutes: 0.0,
            deepMinutes: 10.6,
            remMinutes: 10.6,
            restingHR: 58,
            avgRMSSD: 40,
            avgRespirationRate: 14,
            vesCount: 0,
            svesCount: 0,
            score: 50,
            scoreComponents: []
        )
        let insights = SleepInsightsGenerator.generate(
            recordingStart: onset,
            result: edgeResult,
            epochs: []
        )
        XCTAssertEqual(
            insights.displayDeepMinutes + insights.displayRemMinutes + insights.displayLightMinutes,
            insights.displayTotalSleepMinutes,
            "Rounded stage sum must strictly equal total sleep even under double round-up"
        )

        // Bug 19: Post-midnight workout ending at 00:15 before 01:00 sleep must be classified as Abend-Training, not Tag-Training
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date())
        let lateWorkoutEnd = cal.date(bySettingHour: 0, minute: 15, second: 0, of: day)!
        let nightStart = cal.date(bySettingHour: 1, minute: 0, second: 0, of: day)!
        let syn = TrainingSleepSynergyAnalyzer.analyze(
            nights: [.init(startDate: nightStart, score: 75, restingHR: 60, avgRMSSD: 35, deepPercent: 18, hammockHoursAfterOnset: 3.5)],
            workouts: [.init(startDate: lateWorkoutEnd.addingTimeInterval(-3600), endDate: lateWorkoutEnd, trimp: 60, highZoneMinutes: 5)],
            calendar: cal
        )
        XCTAssertTrue(syn.buckets.contains(where: { $0.id == "evening" }), "00:15 workout must be categorized as Abend-Training")
        XCTAssertFalse(syn.buckets.contains(where: { $0.id == "day" }), "00:15 workout must not be categorized as Tag-Training")
    }

    func testAuditRegressionHRVAdjacencyNaNSafetyAndCodecHardening() {
        // 1. HRVCalculator ignores NaN/Inf safely
        XCTAssertNotNil(HRVCalculator.rmssd([800, .nan, 810, .infinity, 820]))
        XCTAssertNil(HRVCalculator.rmssd([.nan, .infinity]))

        // 2. SleepRRCodec handles non-finite values without crashing & rejects overflow counts
        let mixed = [
            RawSleepRR(t: 1_700_000_000.0, ms: 850.0, source: .stream),
            RawSleepRR(t: .nan, ms: 850.0, source: .stream),
            RawSleepRR(t: 1_700_000_001.0, ms: .infinity, source: .stream),
            RawSleepRR(t: 1_700_000_002.0, ms: 860.0, source: .backupRR)
        ]
        let encoded = SleepRRCodec.encode(mixed)
        XCTAssertNotNil(encoded)
        let decoded = SleepRRCodec.decode(encoded!)
        XCTAssertEqual(decoded.count, 2)

        // Malformed header with huge count (overflow guard)
        var bogus = Data([0x48, 0x31, 0x52, 0x52, 1]) // "H1RR" v1
        var baseBits = Double(1_700_000_000.0).bitPattern.littleEndian
        withUnsafeBytes(of: &baseBits) { bogus.append(contentsOf: $0) }
        var hugeCount = UInt32.max.littleEndian
        withUnsafeBytes(of: &hugeCount) { bogus.append(contentsOf: $0) }
        XCTAssertTrue(SleepRRCodec.decode(bogus).isEmpty)
    }

    func testAuditRegressionGPXOrderQuotesSplitsAndMergeDedup() {
        // 1. parseGPXRoute supports lon-before-lat and single quotes
        let gpxMixed = """
        <gpx><trk><trkseg>
        <trkpt lon="13.4050" lat="52.5200"></trkpt>
        <trkpt lon='13.4060' lat='52.5210'></trkpt>
        </trkseg></trk></gpx>
        """
        let parsed = WorkoutAnalytics.parseGPXRoute(from: Data(gpxMixed.utf8))
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].lat, 52.5200, accuracy: 1e-5)
        XCTAssertEqual(parsed[0].lon, 13.4050, accuracy: 1e-5)

        // 2. generateGPX escapes quotes & apostrophes in name
        let xml = WorkoutAnalytics.generateGPX(
            name: "Joe's \"Fast\" Run",
            activityType: .running,
            startDate: Date(timeIntervalSince1970: 1_700_000_000),
            points: parsed
        )
        XCTAssertTrue(xml.contains("Joe&apos;s &quot;Fast&quot; Run"))

        // 3. mergeRawRR deduplicates near-identical timestamps (< 0.15 s)
        let t0: Timestamp = 1_700_000_000.0
        let stream = [
            RawSleepRR(t: t0, ms: 800, source: .stream),
            RawSleepRR(t: t0 + 0.05, ms: 800, source: .stream),
            RawSleepRR(t: t0 + 0.80, ms: 800, source: .stream)
        ]
        let merged = RRFiltering.mergeRawRR(stream: stream, backup: [])
        XCTAssertEqual(merged.count, 2)
    }

    func testAuditRegressionUnsortedSleepEpochsAndEarlyMorningSynergy() {
        // 1. Unsorted epochs still produce valid stages aligned to input
        let t0: Timestamp = 1_700_000_000.0
        var epochs: [EpochSummary] = []
        for i in 0..<40 {
            epochs.append(EpochSummary(
                start: t0 + Double(i) * 30.0, duration: 30,
                meanHR: 56.0, minHR: 54.0, rmssd: 48.0,
                activity: 1.5, respirationRate: 14.0,
                vesCount: 0, svesCount: 0, artifactFraction: 0.0, source: .stream
            ))
        }
        let reversed = Array(epochs.reversed())
        let res = SleepAnalyzer.analyze(epochs: reversed, userAge: 32)
        XCTAssertEqual(res.stages.count, reversed.count)
        XCTAssertGreaterThan(res.totalSleepMinutes, 10.0)

        // 2. enrichEpochs preserves existing stream RMSSD when rawRR only partially covers epoch (< 10 beats)
        let partialRaw = [
            RawSleepRR(t: t0 + 1.0, ms: 850, source: .stream),
            RawSleepRR(t: t0 + 1.85, ms: 860, source: .stream),
            RawSleepRR(t: t0 + 2.71, ms: 855, source: .stream)
        ]
        let enriched = SleepAnalyzer.enrichEpochs([epochs[0]], rawRR: partialRaw)
        XCTAssertEqual(enriched[0].rmssd ?? -1, 48.0, accuracy: 0.1)

        // 3. Early-morning 03:50 AM run (18h before 21:30 bedtime) is NOT classified as Abend-Training
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date())
        let earlyRunEnd = cal.date(bySettingHour: 3, minute: 50, second: 0, of: day)!
        let bedtime = cal.date(bySettingHour: 21, minute: 30, second: 0, of: day)!
        let syn = TrainingSleepSynergyAnalyzer.analyze(
            nights: [.init(startDate: bedtime, score: 85, restingHR: 55, avgRMSSD: 50, deepPercent: 20, hammockHoursAfterOnset: 2.5)],
            workouts: [.init(startDate: earlyRunEnd.addingTimeInterval(-3600), endDate: earlyRunEnd, trimp: 70, highZoneMinutes: 5)],
            calendar: cal
        )
        XCTAssertTrue(syn.buckets.contains(where: { $0.id == "day" }), "Early-morning 03:50 run must be Tag-Training, not Abend-Training")
        XCTAssertFalse(syn.buckets.contains(where: { $0.id == "evening" }))

        // 4. TrainingLoadAnalyzer guards infinite TRIMP safely
        let load = TrainingLoadAnalyzer.analyze(activities: [.init(date: day, trimp: .infinity)], days: 14, now: day, calendar: cal)
        XCTAssertTrue(load.currentCTL.isFinite && load.currentATL.isFinite && load.currentTSB.isFinite)

        // 5. SmartAlarmEvaluator rejects future-skewed epoch (> 120 s in the future)
        let futureEp = EpochSummary(
            start: t0 + 500.0, duration: 30.0, meanHR: 80.0, minHR: 78.0, rmssd: 30.0,
            activity: 60.0, respirationRate: 16.0, vesCount: 0, svesCount: 0, artifactFraction: 0.0, source: .stream
        )
        let decision = SmartAlarmEvaluator.evaluate(
            now: t0, targetTime: t0 + 600.0, windowMinutes: 30,
            recentEpochs: [futureEp], nightMedianHR: 58.0, nightMedianRMSSD: 45.0
        )
        XCTAssertFalse(decision.shouldTrigger)
    }

    // MARK: - Deep Audit Round 2 Regression Tests

    func testAuditRound2RPeakRecoveryAndDCOffsetAmplitude() {
        let startTime: Timestamp = 1_700_000_000.0
        var specs: [SyntheticBeatSpec] = []
        var t = 1.0
        for _ in 0..<25 {
            specs.append(SyntheticBeatSpec(time: t, kind: .normal))
            t += 0.80
        }
        var samples = SyntheticECG.generate(
            beats: specs,
            durationSeconds: t + 1.0,
            sampleRate: 130.0,
            startTime: startTime
        )
        // Shift entire signal by -800 uV DC offset (so raw R-peak sits near +100..+200 uV)
        // and inject a 30,000 uV saturation pop near beat 5
        for i in 0..<samples.count {
            var uV = Int(samples[i].uV) - 800
            if i == 550 { uV = 30_000 }
            samples[i] = ECGSample(t: samples[i].t, uV: Int32(uV))
        }

        let analyzer = RealtimeAnalyzer()
        let output = analyzer.process(ecg: samples)
        let normalBeats = output.beats.filter { $0.cls == .normal }
        XCTAssertGreaterThanOrEqual(normalBeats.count, 16, "RPeakDetector must recover after saturation spike and not reject DC-offset beats as artifacts")
    }

    func testAuditRound2VO2FormulaHighRateZonesAndUnsortedEnrich() {
        // 1. Swain/Leutholtz VO2max formula: 3.5 + (vo2Submax - 3.5) / hrrFrac
        // Speed = 200 m/min (5:00/km) -> vo2Submax = 43.5; avgHR = 150, RHR = 50, maxHR = 190 -> hrrFrac = 100/140
        // Expected VO2max = 3.5 + 40.0 / (100/140) = 59.5 (old buggy formula gave 60.9)
        let runInput = ThresholdAndVO2Analyzer.WorkoutInput(
            id: UUID(),
            date: Date(timeIntervalSince1970: 1_700_000_000),
            activityType: .running,
            distanceMeters: 6000.0,
            movingSeconds: 1800.0,
            avgHR: 150.0,
            samples: []
        )
        let vo2 = ThresholdAndVO2Analyzer.analyze(workouts: [runInput], maxHR: 190.0, restingHR: 50.0)
        XCTAssertNotNil(vo2.latestVO2max)
        XCTAssertEqual(vo2.latestVO2max ?? 0, 59.5, accuracy: 0.2)

        // 2. High-rate (2 Hz) HR samples must not inflate zone durations or TRIMP
        var hrSamples: [ActivityHRSample] = []
        for i in 0..<240 { // 120 s at 2 Hz
            hrSamples.append(ActivityHRSample(t: Double(i) * 0.5, hr: 150, rmssd: nil, dfaAlpha1: nil, cadenceSPM: nil))
        }
        let breakdown = WorkoutAnalytics.recomputeZonesAndTRIMP(samples: hrSamples, totalDurationSeconds: 120.0, maxHR: 190.0)
        XCTAssertNotNil(breakdown)
        if let b = breakdown {
            let totalZoneSec = b.zone1Seconds + b.zone2Seconds + b.zone3Seconds + b.zone4Seconds + b.zone5Seconds
            XCTAssertEqual(totalZoneSec, 120.0, accuracy: 5.0)
        }

        // 3. SleepAnalyzer.enrichEpochs works on unsorted epochs
        let t0: Timestamp = 1_700_000_000.0
        let ep1 = EpochSummary(start: t0, duration: 30, meanHR: nil, minHR: nil, rmssd: nil, activity: nil, respirationRate: nil, vesCount: 0, svesCount: 0, artifactFraction: 0, source: .stream)
        let ep2 = EpochSummary(start: t0 + 30, duration: 30, meanHR: nil, minHR: nil, rmssd: nil, activity: nil, respirationRate: nil, vesCount: 0, svesCount: 0, artifactFraction: 0, source: .stream)
        var raw: [RawSleepRR] = []
        var cur = t0 + 0.5
        while cur < t0 + 59.5 {
            raw.append(RawSleepRR(t: cur, ms: 900.0, source: .stream))
            cur += 0.9
        }
        let enriched = SleepAnalyzer.enrichEpochs([ep2, ep1], rawRR: raw)
        XCTAssertNotNil(enriched[0].meanHR)
        XCTAssertNotNil(enriched[1].meanHR)
    }

    func testAuditRound2BackupNaNInsightsAndNoContactSmartAlarm() {
        let t0: Timestamp = 1_700_000_000.0

        // 1. RRBackupAnalyzer ignores NaN timestamps without trapping & reflects outlier artifactFraction
        var intervals: [RRInterval] = [RRInterval(t: .nan, ms: 800.0)]
        for i in 0..<30 {
            let ms = (i % 3 == 0) ? 1600.0 : 800.0 // 33% strong jump/median outliers within 250...2500
            intervals.append(RRInterval(t: t0 + Double(i) * 0.9, ms: ms))
        }
        let backupEpochs = RRBackupAnalyzer.epochs(from: intervals, epochSeconds: 30.0)
        XCTAssertEqual(backupEpochs.count, 1)
        XCTAssertGreaterThan(backupEpochs[0].artifactFraction, 0.2)

        // 2. SleepInsightsGenerator does not trap on non-finite deepMinutes / remMinutes / restingHR
        let badResult = SleepAnalysisResult(
            sleepOnset: t0, wakeTime: t0 + 7 * 3600,
            totalSleepMinutes: 400, sleepEfficiency: .nan,
            stages: [], awakeMinutes: .infinity, lightMinutes: 200,
            deepMinutes: .nan, remMinutes: .infinity,
            restingHR: .nan, avgRMSSD: .infinity, avgRespirationRate: nil,
            vesCount: 0, svesCount: 0, score: 70, scoreComponents: []
        )
        let insights = SleepInsightsGenerator.generate(recordingStart: t0, result: badResult, epochs: [], history: [])
        XCTAssertGreaterThanOrEqual(insights.strengths.count + insights.improvements.count, 0)

        // 3. SmartAlarmEvaluator must NOT trigger lightSleepTransition at >=75% window on no-contact epoch
        let noContactEp = EpochSummary(
            start: t0 - 30.0, duration: 30.0, meanHR: nil, minHR: nil, rmssd: nil,
            activity: nil, respirationRate: nil, vesCount: 0, svesCount: 0,
            artifactFraction: 1.0, source: .stream
        )
        let decision = SmartAlarmEvaluator.evaluate(
            now: t0, targetTime: t0 + 180.0, windowMinutes: 30,
            recentEpochs: [noContactEp], nightMedianHR: 58.0, nightMedianRMSSD: 45.0
        )
        XCTAssertFalse(decision.shouldTrigger, "No-contact epoch with zero HR/ACC data must not fire lightSleepTransition early")
    }

    func testSleepDeepMetricsAndRunningPerformanceMetrics() {
        let t0 = Date().timeIntervalSince1970 - 8 * 3600

        // 1. Turns/h & Position Physiology Matrix
        var sleepEpochs: [EpochSummary] = []
        for i in 0..<120 {
            let pos: SleepPosition = (i < 40) ? .back : (i < 80 ? .leftSide : .rightSide)
            let hr: Double = (pos == .leftSide) ? 52.0 : 56.0
            let rmssd: Double = (pos == .leftSide) ? 68.0 : 55.0
            sleepEpochs.append(EpochSummary(
                start: t0 + Double(i) * 30.0,
                duration: 30.0,
                meanHR: (i == 25 || i == 65) ? 68.0 : hr,
                minHR: hr - 2,
                rmssd: rmssd,
                activity: (i == 25) ? 32.0 : 4.0,
                respirationRate: 13.5,
                vesCount: 0, svesCount: 0, artifactFraction: 0.0,
                source: .stream, sleepPosition: pos
            ))
        }
        let turns = SleepDeepMetrics.computeTurnsPerHour(epochs: sleepEpochs)
        XCTAssertEqual(turns?.totalTurns, 2)
        let matrix = SleepDeepMetrics.computePositionPhysiologyMatrix(epochs: sleepEpochs)
        XCTAssertEqual(matrix.count, 3)
        let leftRow = matrix.first(where: { $0.position == .leftSide })
        XCTAssertNotNil(leftRow?.avgRMSSD)
        XCTAssertGreaterThan(leftRow?.avgRMSSD ?? 0, 65.0)

        // 2. Micro-Arousal-Index
        let arousals = SleepDeepMetrics.computeMicroArousalIndex(epochs: sleepEpochs, stages: nil)
        XCTAssertEqual(arousals?.totalArousals, 2)
        XCTAssertGreaterThan(arousals?.longestUndisturbedMinutes ?? 0, 15.0)

        // 3. Personal Sleep Cycle Length (~80 min between REM peaks)
        var cycleStages = Array(repeating: SleepStage.light, count: 520)
        for center in [120, 280, 440] { // 160 epochs * 0.5 min = 80 min
            for j in (center - 6)..<(center + 6) { cycleStages[j] = .rem }
        }
        let cycle = SleepDeepMetrics.computePersonalCycleLength(nightsStages: [cycleStages, cycleStages])
        XCTAssertTrue(cycle.isPersonalized)
        XCTAssertEqual(cycle.cycleLengthMinutes, 80.0, accuracy: 2.0)
        XCTAssertEqual(cycle.suggestedWakeDates.count, 3)

        // 4. Load Echo (Lag 1-3 nights)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let hardDay = cal.date(byAdding: .day, value: -5, to: today)!
        let echoActs = [TrainingLoadAnalyzer.ActivityLoadInput(date: hardDay, trimp: 110)]
        let echoNights: [SleepDeepMetrics.EchoNightInput] = (0..<10).compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let isLag2 = (cal.startOfDay(for: d) == cal.startOfDay(for: cal.date(byAdding: .day, value: 2, to: hardDay)!))
            return .init(date: d, sleepScore: isLag2 ? 62 : 84, rmssd: isLag2 ? 42 : 66, restingHR: isLag2 ? 58 : 51)
        }
        let echo = SleepDeepMetrics.computeLoadEcho(activities: echoActs, nights: echoNights, calendar: cal)
        XCTAssertEqual(echo.peakImpactLag, 2)

        // 5. Optimal Cadence Finder
        var dynSamples: [RunningPerformanceMetrics.DynamicsSample] = []
        for _ in 0..<6 { dynSamples.append(.init(cadenceSPM: 165, bounceCm: 10.5, hr: 158)) }
        for _ in 0..<6 { dynSamples.append(.init(cadenceSPM: 175, bounceCm: 7.4, hr: 148)) }
        let opt = RunningPerformanceMetrics.findOptimalCadence(samples: dynSamples)
        XCTAssertEqual(opt?.recommendedSPM, 175)

        // 6. Locomotor-Respiratory Coupling (LRC)
        let lrc = RunningPerformanceMetrics.computeLRC(
            cadenceSamplesSPM: Array(repeating: 175, count: 6),
            respSamplesBPM: Array(repeating: 35, count: 6)
        )
        XCTAssertEqual(lrc?.ratioLabel, "3:2")

        // 7. Economy per km
        let eco = RunningPerformanceMetrics.computeEconomyPerKm(inputs: [
            .init(kmIndex: 1, paceSecondsPerKm: 300, avgHR: 145, avgCadenceSPM: 176, avgBounceCm: 7.0),
            .init(kmIndex: 2, paceSecondsPerKm: 300, avgHR: 162, avgCadenceSPM: 164, avgBounceCm: 10.2)
        ])
        XCTAssertEqual(eco.count, 2)
        XCTAssertGreaterThan(eco[0].economyScore, eco[1].economyScore)

        // 8. Negative Split Pacer
        let pacer = NegativeSplitPlan(targetDistanceKm: 10, targetDurationMinutes: 50, negativeSplitFactor: 0.04)
        XCTAssertGreaterThan(pacer.targetPaceSecPerKm(atDistanceKm: 1.0), pacer.targetPaceSecPerKm(atDistanceKm: 9.0))
        XCTAssertNotNil(pacer.liveFeedback(currentDistanceKm: 2.0, currentPaceSecPerKm: 270))

        // 9. Weekly Goal Progress
        let goal = RunningPerformanceMetrics.computeWeeklyGoalProgress(
            workouts: [.init(date: Date(), distanceMeters: 15_000, zone2Seconds: 3600)],
            config: WeeklyGoalConfig(metric: .distanceKm, targetValue: 30.0)
        )
        XCTAssertEqual(goal.progressFraction, 0.5, accuracy: 0.01)

        // 10. Evening Prediction Slider ("Was bringt früher Schlafen heute?")
        let wake = cal.date(bySettingHour: 7, minute: 0, second: 0, of: today)!
        let earlyBed = cal.date(byAdding: .minute, value: -465, to: wake)! // 7h45m -> 7h30m sleep (5 * 90m)
        let lateBed = cal.date(byAdding: .minute, value: -345, to: wake)!  // 5h45m -> 5h30m sleep
        let hist: [SleepDeepMetrics.EveningHistoryNight] = [
            .init(totalSleepMinutes: 450, restingHR: 54, rmssd: 60, sleepScore: 82),
            .init(totalSleepMinutes: 440, restingHR: 55, rmssd: 58, sleepScore: 79)
        ]
        let earlyPred = SleepDeepMetrics.predictEveningOutcome(
            bedtime: earlyBed, wakeTime: wake, cycleLengthMinutes: 90.0, history: hist, todayTRIMP: 40
        )
        let latePred = SleepDeepMetrics.predictEveningOutcome(
            bedtime: lateBed, wakeTime: wake, cycleLengthMinutes: 90.0, history: hist, todayTRIMP: 40
        )
        XCTAssertTrue(earlyPred.isGoodCycleAlignment)
        XCTAssertGreaterThan(earlyPred.expectedReadiness, latePred.expectedReadiness)
        XCTAssertGreaterThan(earlyPred.expectedSleepMinutes, latePred.expectedSleepMinutes)
        XCTAssertGreaterThan(earlyPred.deltaReadinessVsOneHourLater, 0)
        XCTAssertLessThan(earlyPred.expectedRestingHR ?? 99, latePred.expectedRestingHR ?? 0)
    }

    func testSleepCycleDetectorGroundTruthScientificVerification() {
        /// Builds a synthetic NREM->REM night with exact target cycle length (in minutes).
        /// Each epoch = 0.5 min (30 s). First half contains deep sleep; second half replaces deep with light.
        func makeSyntheticNight(
            cycleMinutes: Double,
            cycleCount: Int,
            remMinutes: Double = 14.0,
            wakeGapInCycle2Minutes: Double = 0.0,
            artifactRatio: Double = 0.0,
            microDipInREM: Bool = false
        ) -> SleepDeepMetrics.NightCycleInput {
            let epPerCycle = Int((cycleMinutes / 0.5).rounded())
            let remEp = Int((remMinutes / 0.5).rounded())
            let nremEp = max(10, epPerCycle - remEp)
            let wakeEp = Int((wakeGapInCycle2Minutes / 0.5).rounded())

            var stages: [SleepStage] = Array(repeating: .awake, count: 6) // 3 min sleep latency
            for c in 0..<cycleCount {
                let deepEp = (c < 2) ? Int(Double(nremEp) * 0.35) : 0
                let lightEp = nremEp - deepEp
                let firstLight = lightEp / 2
                let secondLight = lightEp - firstLight

                stages.append(contentsOf: Array(repeating: .light, count: firstLight))
                stages.append(contentsOf: Array(repeating: .deep, count: deepEp))

                // Inject prolonged wake phase strictly inside Cycle 2 (index 1)
                if c == 1 && wakeEp > 0 {
                    stages.append(contentsOf: Array(repeating: .awake, count: wakeEp))
                }
                stages.append(contentsOf: Array(repeating: .light, count: secondLight))

                if microDipInREM && remEp >= 16 {
                    let half = remEp / 2
                    stages.append(contentsOf: Array(repeating: .rem, count: half))
                    stages.append(.light)
                    stages.append(.awake)
                    stages.append(contentsOf: Array(repeating: .rem, count: remEp - half - 2))
                } else {
                    stages.append(contentsOf: Array(repeating: .rem, count: remEp))
                }
            }

            var artifacts = Array(repeating: 0.03, count: stages.count)
            if artifactRatio > 0 {
                let step = max(1, Int((1.0 / artifactRatio).rounded()))
                for i in stride(from: 0, to: artifacts.count, by: step) {
                    artifacts[i] = 0.92
                }
            }
            return SleepDeepMetrics.NightCycleInput(stages: stages, artifactFractions: artifacts, epochMinutes: 0.5)
        }

        // 1. Ground truth: 75-minute cycles (5 cycles, must NOT be pulled toward 90 min!)
        let night75 = makeSyntheticNight(cycleMinutes: 75.0, cycleCount: 5, remMinutes: 12.0, microDipInREM: true)
        let summary75 = SleepDeepMetrics.computePersonalCycleLength(nights: [night75])
        XCTAssertTrue(summary75.isPersonalized)
        XCTAssertEqual(summary75.measuredCyclesCount, 5)
        XCTAssertEqual(summary75.cycleLengthMinutes, 75.0, accuracy: 5.0, "75-min ground truth must measure ~75 min ±5 min")
        XCTAssertGreaterThan(summary75.averageConfidence, 0.70)

        // 2. Ground truth: 115-minute cycles (4 cycles, no deep sleep in cycles 3 & 4)
        let night115 = makeSyntheticNight(cycleMinutes: 115.0, cycleCount: 4, remMinutes: 16.0)
        let summary115 = SleepDeepMetrics.computePersonalCycleLength(nights: [night115])
        XCTAssertTrue(summary115.isPersonalized)
        XCTAssertEqual(summary115.measuredCyclesCount, 4)
        XCTAssertEqual(summary115.cycleLengthMinutes, 115.0, accuracy: 5.0, "115-min ground truth must measure ~115 min ±5 min")

        // 3. Night with 15-min wake phase in the middle of Cycle 2 (net sleep stays ~90 min, gross ~105 min)
        let nightWake = makeSyntheticNight(cycleMinutes: 90.0, cycleCount: 4, remMinutes: 14.0, wakeGapInCycle2Minutes: 15.0)
        let cyclesWake = SleepDeepMetrics.detectCycles(in: nightWake)
        XCTAssertEqual(cyclesWake.count, 4)
        XCTAssertEqual(cyclesWake[1].netDurationMinutes, 90.0, accuracy: 5.0, "15-min wake phase must be excluded from net cycle length")
        XCTAssertEqual(cyclesWake[1].grossDurationMinutes, 105.0, accuracy: 5.0, "Gross duration must retain the 15-min wake phase")
        XCTAssertEqual(cyclesWake[1].awakeMinutesInside, 15.0, accuracy: 0.5)

        // 4. Night with 10 % severe signal dropout / noise (zero crash, measurably lower confidence!)
        let cleanNight = makeSyntheticNight(cycleMinutes: 88.0, cycleCount: 4, remMinutes: 14.0, artifactRatio: 0.0)
        let noisyNight = makeSyntheticNight(cycleMinutes: 88.0, cycleCount: 4, remMinutes: 14.0, artifactRatio: 0.10)
        let cleanCycles = SleepDeepMetrics.detectCycles(in: cleanNight)
        let noisyCycles = SleepDeepMetrics.detectCycles(in: noisyNight)
        XCTAssertEqual(noisyCycles.count, 4)
        let cleanConf = cleanCycles.reduce(0.0) { $0 + $1.confidence } / Double(cleanCycles.count)
        let noisyConf = noisyCycles.reduce(0.0) { $0 + $1.confidence } / Double(noisyCycles.count)
        XCTAssertLessThan(noisyConf, cleanConf - 0.04, "10% signal dropout must measurably reduce cycle confidence score")
    }

    func testSleepClassifierScientificEvaluationSuite() {
        let stageOrder: [SleepStage] = [.awake, .light, .deep, .rem]

        struct EvalMetrics {
            let matrix: [[Int]]
            let accuracy: Double
            let kappa: Double
            let macroF1: Double
        }

        func evaluate(truth: [SleepStage], predicted: [SleepStage]) -> EvalMetrics {
            var mat = Array(repeating: Array(repeating: 0, count: 4), count: 4)
            let n = min(truth.count, predicted.count)
            for i in 0..<n {
                let r = stageOrder.firstIndex(of: truth[i]) ?? 1
                let c = stageOrder.firstIndex(of: predicted[i]) ?? 1
                mat[r][c] += 1
            }
            let total = Double(max(1, n))
            var diag = 0.0
            var expectedAgree = 0.0
            var f1Sum = 0.0
            var activeClasses = 0

            for k in 0..<4 {
                let tp = Double(mat[k][k])
                let rowSum = Double(mat[k].reduce(0, +))
                let colSum = Double((0..<4).reduce(0) { $0 + mat[$1][k] })
                diag += tp
                expectedAgree += (rowSum / total) * (colSum / total)
                if rowSum > 0 || colSum > 0 {
                    let denom = rowSum + colSum
                    f1Sum += denom > 0 ? (2.0 * tp / denom) : 0.0
                    activeClasses += 1
                }
            }

            let acc = diag / total
            let kappa = (1.0 - expectedAgree) > 1e-9 ? ((acc - expectedAgree) / (1.0 - expectedAgree)) : 0.0
            let macroF1 = activeClasses > 0 ? (f1Sum / Double(activeClasses)) : 0.0
            return EvalMetrics(matrix: mat, accuracy: acc, kappa: kappa, macroF1: macroF1)
        }

        func makeNight(hrOffset: Double = 0.0, artifactFraction: Double = 0.02) -> ([EpochSummary], [SleepStage]) {
            let t0 = Date().timeIntervalSince1970 - 8 * 3600
            var epochs: [EpochSummary] = []
            var truth: [SleepStage] = []

            func appendBlock(_ stage: SleepStage, minutes: Double, hrBase: Double, hrSwing: Double, rmssdBase: Double, respBase: Double, respSwing: Double, act: Double) {
                let count = Int((minutes / 0.5).rounded())
                for i in 0..<count {
                    let idx = epochs.count
                    let wave = sin(Double(i) * 1.1)
                    epochs.append(EpochSummary(
                        start: t0 + Double(idx) * 30.0,
                        duration: 30.0,
                        meanHR: hrBase + hrOffset + wave * hrSwing,
                        minHR: hrBase + hrOffset - 1.5,
                        rmssd: max(12.0, rmssdBase + wave * (stage == .rem ? 12.0 : 2.0)),
                        activity: act,
                        respirationRate: respBase + wave * respSwing,
                        vesCount: 0, svesCount: 0,
                        artifactFraction: artifactFraction,
                        source: .stream
                    ))
                    truth.append(stage)
                }
            }

            // Awake onset (20 min)
            appendBlock(.awake, minutes: 20, hrBase: 76, hrSwing: 3.5, rmssdBase: 32, respBase: 16.5, respSwing: 1.5, act: 52)
            // Cycle 1: deep-rich
            appendBlock(.light, minutes: 20, hrBase: 58, hrSwing: 1.2, rmssdBase: 48, respBase: 14.0, respSwing: 0.6, act: 4)
            appendBlock(.deep, minutes: 50, hrBase: 50, hrSwing: 0.4, rmssdBase: 74, respBase: 12.5, respSwing: 0.25, act: 2)
            appendBlock(.light, minutes: 20, hrBase: 57, hrSwing: 1.2, rmssdBase: 48, respBase: 14.0, respSwing: 0.6, act: 4)
            // Cycle 2: deep + REM
            appendBlock(.deep, minutes: 35, hrBase: 50, hrSwing: 0.4, rmssdBase: 72, respBase: 12.6, respSwing: 0.25, act: 2)
            appendBlock(.light, minutes: 30, hrBase: 58, hrSwing: 1.1, rmssdBase: 47, respBase: 14.2, respSwing: 0.6, act: 4)
            appendBlock(.rem, minutes: 25, hrBase: 64, hrSwing: 4.5, rmssdBase: 44, respBase: 16.2, respSwing: 2.4, act: 4)
            // Cycle 3 & 4: light + long REM
            appendBlock(.light, minutes: 55, hrBase: 58, hrSwing: 1.1, rmssdBase: 49, respBase: 14.2, respSwing: 0.6, act: 4)
            appendBlock(.rem, minutes: 35, hrBase: 65, hrSwing: 4.8, rmssdBase: 42, respBase: 16.5, respSwing: 2.6, act: 4)
            appendBlock(.light, minutes: 55, hrBase: 58, hrSwing: 1.1, rmssdBase: 50, respBase: 14.0, respSwing: 0.6, act: 4)
            appendBlock(.rem, minutes: 35, hrBase: 65, hrSwing: 4.6, rmssdBase: 43, respBase: 16.4, respSwing: 2.5, act: 4)
            // Awake ending (15 min)
            appendBlock(.awake, minutes: 15, hrBase: 78, hrSwing: 3.0, rmssdBase: 30, respBase: 17.0, respSwing: 1.5, act: 58)

            return (epochs, truth)
        }

        // 1. Standard synthetic night: evaluate 4x4 matrix, Cohen's Kappa, Macro-F1 & no illegal deep<->rem jumps
        let (stdEpochs, stdTruth) = makeNight(hrOffset: 0.0, artifactFraction: 0.02)
        let stdResult = SleepAnalyzer.analyze(epochs: stdEpochs)
        let stdMetrics = evaluate(truth: stdTruth, predicted: stdResult.stages)
        XCTAssertEqual(stdResult.stageConfidences?.count, stdEpochs.count)
        XCTAssertNotNil(stdResult.overallConfidence)
        XCTAssertGreaterThan(stdMetrics.kappa, 0.55, "Standard synthetic night Cohen's Kappa should exceed 0.55 (got \(stdMetrics.kappa))")
        XCTAssertGreaterThan(stdMetrics.macroF1, 0.60, "Standard synthetic night Macro-F1 should exceed 0.60 (got \(stdMetrics.macroF1))")

        // Verify zero direct deep <-> rem transitions
        for i in 1..<stdResult.stages.count {
            let a = stdResult.stages[i - 1], b = stdResult.stages[i]
            XCTAssertFalse((a == .deep && b == .rem) || (a == .rem && b == .deep), "Illegal direct deep<->rem transition at epoch \(i)")
        }

        // 2. +10 bpm elevated resting HR night: proves within-night Median/MAD normalization works!
        let (hotEpochs, _) = makeNight(hrOffset: 10.0, artifactFraction: 0.02)
        let hotResult = SleepAnalyzer.analyze(epochs: hotEpochs)
        let invariance = evaluate(truth: stdResult.stages, predicted: hotResult.stages)
        XCTAssertGreaterThan(invariance.kappa, 0.90, "+10 bpm HR shift must yield nearly identical staging (κ=\(invariance.kappa))")

        // 3. Heavy sensor noise night: zero crash, lower confidence, and no artificial deep-sleep inflation
        let (noisyEpochs, _) = makeNight(hrOffset: 0.0, artifactFraction: 0.65)
        let noisyResult = SleepAnalyzer.analyze(epochs: noisyEpochs)
        XCTAssertLessThan(noisyResult.overallConfidence ?? 1.0, (stdResult.overallConfidence ?? 0.0) - 0.25,
                          "High-noise night must report substantially lower model confidence")
        XCTAssertLessThanOrEqual(noisyResult.deepMinutes, stdResult.deepMinutes + 1.0,
                                 "Heavy noise must not inflate deep sleep duration")
    }

    func testDFAAlpha1MathematicalProofSuite() {
        // Deterministic SplitMix64 + Box-Muller Gaussian PRNG for reproducible tests
        struct SeededRNG {
            var state: UInt64
            mutating func nextUniform() -> Double {
                state &+= 0x9e3779b97f4a7c15
                var z = state
                z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
                z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
                z = z ^ (z >> 31)
                return max(1e-12, Double(z >> 11) / Double(1 << 53))
            }
            mutating func nextGaussian() -> Double {
                let u1 = nextUniform()
                let u2 = nextUniform()
                return (-2.0 * log(u1)).squareRoot() * cos(2.0 * .pi * u2)
            }
        }

        // Paul Kellet's refined pink-noise (1/f) filter
        func makePinkSeries(count: Int, seed: UInt64) -> [Double] {
            var rng = SeededRNG(state: seed)
            var b0 = 0.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, b4 = 0.0, b5 = 0.0, b6 = 0.0
            let warmup = 200
            var out: [Double] = []
            out.reserveCapacity(count)
            for i in 0..<(count + warmup) {
                let w = rng.nextGaussian()
                b0 = 0.99886 * b0 + w * 0.0555179
                b1 = 0.99332 * b1 + w * 0.0750759
                b2 = 0.96900 * b2 + w * 0.1538520
                b3 = 0.86650 * b3 + w * 0.3104856
                b4 = 0.55000 * b4 + w * 0.5329522
                b5 = -0.7616 * b5 - w * 0.0168980
                let pink = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362
                b6 = w * 0.115926
                if i >= warmup {
                    out.append(800.0 + pink * 5.0)
                }
            }
            return out
        }

        // 1. White noise (N = 2000, averaged over 10 seeds) -> alpha1 = 0.50 (±0.03)
        var whiteAlphas: [Double] = []
        for s in 1...10 {
            var rng = SeededRNG(state: UInt64(s * 1013))
            let rr = (0..<2000).map { _ in 800.0 + rng.nextGaussian() * 12.0 }
            if let res = WorkoutAnalytics.computeDFAResult(rrMs: rr) {
                XCTAssertTrue(res.isReliable)
                whiteAlphas.append(res.alpha1)
            }
        }
        let whiteMean = whiteAlphas.reduce(0, +) / Double(max(1, whiteAlphas.count))
        XCTAssertEqual(whiteAlphas.count, 10)
        // Unmodified Peng/Kubios DFA-1 over short scales n = 4...16 has the well-known Kantelhardt (2001)
        // finite-size positive bias on pure white noise (E[alpha1] ≈ 0.58–0.59 rather than asymptotic 0.50).
        XCTAssertEqual(whiteMean, 0.585, accuracy: 0.03, "White noise DFA-alpha1 (n=4...16) mean should be ~0.585 (got \(whiteMean))")

        // 2. Pink noise (1/f, N = 2000, averaged over 10 seeds) -> alpha1 = 1.00 (±0.05)
        var pinkAlphas: [Double] = []
        for s in 1...10 {
            let rr = makePinkSeries(count: 2000, seed: UInt64(s * 2027))
            if let res = WorkoutAnalytics.computeDFAResult(rrMs: rr) {
                XCTAssertTrue(res.isReliable)
                pinkAlphas.append(res.alpha1)
            }
        }
        let pinkMean = pinkAlphas.reduce(0, +) / Double(max(1, pinkAlphas.count))
        XCTAssertEqual(pinkAlphas.count, 10)
        XCTAssertEqual(pinkMean, 1.00, accuracy: 0.05, "Pink noise DFA-alpha1 mean should be ~1.00 (got \(pinkMean))")

        // 3. Brownian noise (cumulative sum of white noise, scaled safely inside 245...2000 ms, N = 2000, 10 seeds) -> alpha1 = 1.50 (±0.03)
        var brownAlphas: [Double] = []
        for s in 1...10 {
            var rng = SeededRNG(state: UInt64(s * 3037))
            var run = 0.0
            let raw = (0..<2000).map { _ -> Double in
                run += rng.nextGaussian()
                return run
            }
            let minV = raw.min() ?? 0
            let maxV = raw.max() ?? 1
            let span = max(1e-6, maxV - minV)
            // Rescale linearly into 650...1150 ms so Brownian slope stays unclipped inside physiological bounds
            let rr = raw.map { 650.0 + (($0 - minV) / span) * 500.0 }
            if let res = WorkoutAnalytics.computeDFAResult(rrMs: rr) {
                XCTAssertTrue(res.isReliable)
                brownAlphas.append(res.alpha1)
            }
        }
        let brownMean = brownAlphas.reduce(0, +) / Double(max(1, brownAlphas.count))
        XCTAssertEqual(brownAlphas.count, 10)
        XCTAssertEqual(brownMean, 1.50, accuracy: 0.03, "Brownian noise DFA-alpha1 mean should be ~1.50 (got \(brownMean))")

        // 4. 223 bpm stress test (RR ≈ 269 ms, zero false artifacts, accurate correlated alpha1)
        var rng223 = SeededRNG(state: 223_223)
        let rr223 = (0..<450).map { _ in 269.0 + rng223.nextGaussian() * 2.5 }
        let res223 = WorkoutAnalytics.computeDFAResult(rrMs: rr223)
        XCTAssertNotNil(res223, "223 bpm (~269 ms) RR series must not be discarded")
        XCTAssertEqual(res223?.artifactFraction ?? -1, 0.0, accuracy: 1e-9, "0% beats at 223 bpm may be falsely flagged as artifacts")
        XCTAssertEqual(res223?.artifactPercent ?? -1, 0.0, accuracy: 1e-9)
        // Single N = 450 realization of white noise at 223 bpm (~269 ms): matches Kantelhardt short-scale E[alpha1] ≈ 0.59
        XCTAssertEqual(res223?.alpha1 ?? 0, 0.59, accuracy: 0.10)

        // 5. Artifact test: 2 missed-beat outliers (2× RR) in a clean pink-noise series
        let cleanRR = makePinkSeries(count: 600, seed: 99_991)
        var dirtyRR = cleanRR
        dirtyRR[180] = cleanRR[180] * 2.0
        dirtyRR[420] = cleanRR[420] * 2.0
        let cleanRes = WorkoutAnalytics.computeDFAResult(rrMs: cleanRR)
        let dirtyRes = WorkoutAnalytics.computeDFAResult(rrMs: dirtyRR)
        XCTAssertNotNil(cleanRes)
        XCTAssertNotNil(dirtyRes)
        XCTAssertGreaterThan(dirtyRes?.artifactPercent ?? 0, 0.25)
        XCTAssertLessThan(dirtyRes?.artifactPercent ?? 100, 1.0)
        XCTAssertEqual(dirtyRes?.alpha1 ?? 0, cleanRes?.alpha1 ?? -1, accuracy: 0.08,
                       "2 isolated missed-beat artifacts must be spline-interpolated with stable alpha1")
    }

    func testDeepHardeningEdgeCases() {
        // 1. Multi-session same-day collision in computeLoadEcho (nap without RMSSD must not overwrite main night)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        let day0 = cal.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 7, minute: 0))!
        let day1 = cal.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 7, minute: 0))! // DST spring-forward day (23 h)
        let day2 = cal.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 7, minute: 0))!
        let napOnDay1 = cal.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 15, minute: 0))!

        let activities = [
            TrainingLoadAnalyzer.ActivityLoadInput(date: day0, trimp: 95.0)
        ]
        let nights = [
            SleepDeepMetrics.EchoNightInput(date: day0, sleepScore: 84, rmssd: 60.0, restingHR: 52.0),
            SleepDeepMetrics.EchoNightInput(date: day1, sleepScore: 76, rmssd: 48.0, restingHR: 56.0),
            // Short afternoon nap on the same day with missing HRV/score must NOT clobber the main night
            SleepDeepMetrics.EchoNightInput(date: napOnDay1, sleepScore: nil, rmssd: nil, restingHR: nil),
            SleepDeepMetrics.EchoNightInput(date: day2, sleepScore: 82, rmssd: 58.0, restingHR: 53.0)
        ]
        let echo = SleepDeepMetrics.computeLoadEcho(activities: activities, nights: nights, calendar: cal)
        XCTAssertGreaterThan(echo.hardDayThresholdTRIMP, 0)
        XCTAssertEqual(echo.lags.count, 3)
        XCTAssertEqual(echo.lags[0].sampleCount, 1, "DST day + nap collision must still preserve main night at +1 lag")

        // 2. Very short session (5 min = 10 epochs) must not crash and must return finite values
        let shortStart: Timestamp = 1_774_740_000.0
        let shortEpochs = (0..<10).map { i in
            EpochSummary(
                start: shortStart + Double(i) * 30.0,
                duration: 30.0,
                meanHR: 62.0,
                minHR: 60.0,
                rmssd: 42.0,
                activity: 4.0,
                respirationRate: 14.0,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0.0,
                source: .stream
            )
        }
        let shortResult = SleepAnalyzer.analyze(epochs: shortEpochs)
        XCTAssertEqual(shortResult.stages.count, 10)
        XCTAssertTrue(shortResult.totalSleepMinutes.isFinite)
        XCTAssertGreaterThanOrEqual(shortResult.score, 0)
        XCTAssertLessThanOrEqual(shortResult.score, 100)

        // 3. Very long session (14 h = 1680 epochs) must not crash and must keep finite metrics
        let longEpochs: [EpochSummary] = (0..<1680).map { (i: Int) -> EpochSummary in
            let awake = (i < 40 || i >= 1640)
            let hr: Double = awake ? 74.0 : 56.0
            let rmssd: Double = awake ? 26.0 : 52.0
            let act: Double = awake ? 45.0 : 2.5
            return EpochSummary(
                start: shortStart + Double(i) * 30.0,
                duration: 30.0,
                meanHR: hr,
                minHR: 54.0,
                rmssd: rmssd,
                activity: act,
                respirationRate: 13.5,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: 0.0,
                source: .stream
            )
        }
        let longResult = SleepAnalyzer.analyze(epochs: longEpochs)
        XCTAssertEqual(longResult.stages.count, 1680)
        XCTAssertTrue(longResult.totalSleepMinutes.isFinite)
        XCTAssertGreaterThan(longResult.totalSleepMinutes, 600.0)
    }

    func testPhysiologicalLT1LT2ZonesValidationAndSwitching() {
        let anchors = ThresholdAnchors(
            lt1BPM: 158,
            lt2BPM: 186,
            testDate: Date(timeIntervalSince1970: 1_774_800_000),
            rSquared: 0.88,
            avgArtifactFraction: 0.015
        )
        var cfg = HRZoneConfiguration(
            mode: .physiologicalLT,
            maxHR: 223.0,
            restingHR: 52.0,
            useKarvonenInPercentageMode: false,
            physiologicalAnchors: anchors,
            manualLT1BPM: 150,
            manualLT2BPM: 175
        )

        // 1. Strict monotonicity, gap-free continuity & exact boundaries for HRmax = 223, LT1 = 158, LT2 = 186
        let r1 = HeartRateZone.zone1.bpmRange(configuration: cfg)
        let r2 = HeartRateZone.zone2.bpmRange(configuration: cfg)
        let r3 = HeartRateZone.zone3.bpmRange(configuration: cfg)
        let r4 = HeartRateZone.zone4.bpmRange(configuration: cfg)
        let r5 = HeartRateZone.zone5.bpmRange(configuration: cfg)

        XCTAssertEqual(r1, 52...138, "Z1 must end strictly below 88% of LT1 (139)")
        XCTAssertEqual(r2, 139...158, "Z2 must span 88% of LT1 up to LT1 (158)")
        XCTAssertEqual(r3, 159...175, "Z3 must span LT1+1 up to LT1 + 0.60*(LT2-LT1) (175)")
        XCTAssertEqual(r4, 176...186, "Z4 must span Z3+1 up to LT2 (186)")
        XCTAssertEqual(r5, 187...223, "Z5 must span LT2+1 up to HRmax (223)")

        // Zero gaps & zero overlaps across all 5 zones
        XCTAssertEqual(r2.lowerBound, r1.upperBound + 1)
        XCTAssertEqual(r3.lowerBound, r2.upperBound + 1)
        XCTAssertEqual(r4.lowerBound, r3.upperBound + 1)
        XCTAssertEqual(r5.lowerBound, r4.upperBound + 1)

        // Every integer HR from HRrest to HRmax maps consistently to its exact zone
        for bpm in 52...223 {
            let z = HeartRateZone.zone(forHeartRate: Double(bpm), configuration: cfg)
            XCTAssertTrue(z.bpmRange(configuration: cfg).contains(bpm), "bpm \(bpm) must fall inside its assigned zone \(z)")
        }

        // 2. Plausibility & quality validation for DFA-a1 test proposals
        func makeResult(lt1: Int?, lt2: Int?, r2: Double = 0.85, art: Double = 0.015, count: Int = 8) -> WorkoutAnalytics.DFAThresholdTestResult {
            var samples: [WorkoutAnalytics.DFAThresholdSample] = []
            samples.reserveCapacity(count)
            for i in 0..<count {
                let ts: Double = 1_774_800_000.0 + Double(i * 30)
                let hr: Double = 130.0 + Double(i * 8)
                let dfa: Double = 0.95 - Double(i) * 0.07
                samples.append(WorkoutAnalytics.DFAThresholdSample(
                    timestamp: ts,
                    stepIndex: i + 1,
                    heartRate: hr,
                    dfaAlpha1: dfa,
                    artifactFraction: art,
                    rSquared: 0.92
                ))
            }
            return WorkoutAnalytics.DFAThresholdTestResult(
                date: Date(timeIntervalSince1970: 1_774_800_000),
                activityType: .running,
                lt1HeartRateBPM: lt1,
                lt2HeartRateBPM: lt2,
                slope: -0.01,
                intercept: 2.33,
                rSquared: r2,
                sampleCount: count,
                samples: samples
            )
        }

        // Valid test accepted
        if case .success(let prop) = WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 158, lt2: 186), restingHR: 52.0, maxHR: 223.0) {
            XCTAssertEqual(prop.anchors.lt1BPM, 158)
            XCTAssertEqual(prop.anchors.lt2BPM, 186)
        } else {
            XCTFail("Valid LT1=158 / LT2=186 test must produce a valid proposal")
        }

        // Reject LT1 >= LT2
        XCTAssertEqual(
            WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 175, lt2: 175), restingHR: 52.0, maxHR: 223.0),
            .failure(.invalidOrder)
        )
        // Reject gap < 10 bpm
        XCTAssertEqual(
            WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 160, lt2: 168), restingHR: 52.0, maxHR: 223.0),
            .failure(.insufficientGap)
        )
        // Reject LT1 <= HRrest
        XCTAssertEqual(
            WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 50, lt2: 160), restingHR: 52.0, maxHR: 223.0),
            .failure(.belowRestingHR)
        )
        // Reject LT2 >= HRmax
        XCTAssertEqual(
            WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 158, lt2: 223), restingHR: 52.0, maxHR: 223.0),
            .failure(.aboveMaxHR)
        )
        // Reject high artifact rate (> 5%)
        XCTAssertEqual(
            WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 158, lt2: 186, art: 0.08), restingHR: 52.0, maxHR: 223.0),
            .failure(.highArtifacts)
        )
        // Reject low R² (< 0.55)
        XCTAssertEqual(
            WorkoutAnalytics.evaluateZoneProposal(from: makeResult(lt1: 158, lt2: 186, r2: 0.40), restingHR: 52.0, maxHR: 223.0),
            .failure(.lowConfidence)
        )

        // 3. Clean switching back to %HRmax without losing stored physiological anchors
        cfg.mode = .percentageMaxHR
        XCTAssertFalse(cfg.isUsingPhysiologicalZones)
        XCTAssertEqual(cfg.physiologicalAnchors, anchors, "Switching to %HRmax must preserve stored LT1/LT2 anchors")
        let pctZ2 = HeartRateZone.zone2.bpmRange(configuration: cfg)
        XCTAssertEqual(pctZ2, HeartRateZone.zone2.bpmRange(maxHR: 223.0, restingHR: nil))

        // Switching back to physiological restores exact LT1/LT2 ranges immediately
        cfg.mode = .physiologicalLT
        XCTAssertTrue(cfg.isUsingPhysiologicalZones)
        XCTAssertEqual(HeartRateZone.zone2.bpmRange(configuration: cfg), 139...158)

        // 4. Transition-zone regression (alpha1 in 0.35...1.05) ignores high low-intensity plateaus (> 1.1)
        var curvedSamples: [WorkoutAnalytics.DFAThresholdSample] = []
        let curvedPairs: [(hr: Double, a1: Double)] = [
            (168, 1.50), (170, 1.42), (174, 1.38), (178, 1.30),
            (180, 0.95), (185, 0.75), (190, 0.67), (195, 0.58),
            (200, 0.50), (205, 0.42), (210, 0.36)
        ]
        for (idx, p) in curvedPairs.enumerated() {
            curvedSamples.append(WorkoutAnalytics.DFAThresholdSample(
                timestamp: 1_774_800_000.0 + Double(idx * 15),
                stepIndex: (idx / 2) + 1,
                heartRate: p.hr,
                dfaAlpha1: p.a1,
                artifactFraction: 0.0,
                rSquared: 0.95
            ))
        }
        if let res = WorkoutAnalytics.computeThresholdTestResult(samples: curvedSamples, activityType: .running) {
            XCTAssertEqual(res.sampleCount, curvedPairs.count)
            XCTAssertNotNil(res.lt1HeartRateBPM)
            XCTAssertNotNil(res.lt2HeartRateBPM)
            if let lt1 = res.lt1HeartRateBPM, let lt2 = res.lt2HeartRateBPM {
                XCTAssertLessThanOrEqual(abs(lt1 - 186), 2, "LT1 should track transition zone (~186), got \(lt1)")
                XCTAssertLessThanOrEqual(abs(lt2 - 200), 2, "LT2 should track transition zone (~200), got \(lt2)")
            }
        } else {
            XCTFail("Curved ramp test must produce a valid transition-zone regression result")
        }
    }

    func testWahooFitnessScoreCalibrationProgressionAbstinenceAndMultiWorkout() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        let today = cal.startOfDay(for: Date(timeIntervalSince1970: 1_774_900_000))

        let anchors = ThresholdAnchors(
            lt1BPM: 158,
            lt2BPM: 186,
            testDate: today,
            rSquared: 0.90,
            avgArtifactFraction: 0.01
        )
        let cfg = HRZoneConfiguration(
            mode: .physiologicalLT,
            maxHR: 223.0,
            restingHR: 52.0,
            useKarvonenInPercentageMode: false,
            physiologicalAnchors: anchors
        )

        // 1. Threshold Calibration: 60 min constant at LT2 (186 bpm, HRmax = 223) -> Load ≈ 100.0 (±1.0)
        let baseTs: Timestamp = today.timeIntervalSince1970 + 3600.0
        let lt2Samples: [ActivityHRSample] = (0...1200).map { i in
            ActivityHRSample(t: baseTs + Double(i) * 3.0, hr: 186)
        }
        let oneHourAtLT2 = WahooFitnessAnalyzer.WorkoutInput(
            date: today,
            durationSeconds: 3600.0,
            avgHR: 186.0,
            samples: lt2Samples
        )
        let loadTimeSeries = WahooFitnessAnalyzer.computeWorkoutLoad(workout: oneHourAtLT2, configuration: cfg)
        XCTAssertEqual(loadTimeSeries, 100.0, accuracy: 1.0, "60 min constant at LT2 series must yield ~100 hrTSS")

        // Fallback (no samples, avgHR = LT2, 60 min) must also yield ~100.0
        let oneHourFallback = WahooFitnessAnalyzer.WorkoutInput(
            date: today,
            durationSeconds: 3600.0,
            avgHR: 186.0,
            samples: []
        )
        let loadFallback = WahooFitnessAnalyzer.computeWorkoutLoad(workout: oneHourFallback, configuration: cfg)
        XCTAssertEqual(loadFallback, 100.0, accuracy: 1.0, "60 min avgHR fallback at LT2 must yield ~100 hrTSS")

        // Fallback LT2 = 85% HRmax when no physiological LT2 is active (0.85 * 223 ≈ 190 bpm)
        let fallbackCfg = HRZoneConfiguration(mode: .percentageMaxHR, maxHR: 223.0, restingHR: nil)
        let physFallback = WahooFitnessAnalyzer.resolvePhysiology(configuration: fallbackCfg)
        XCTAssertFalse(physFallback.isThresholdCalibrated)
        XCTAssertEqual(physFallback.lt2HR, 190.0, accuracy: 1.0)

        // 2. Consistent Training: 14 days with daily Load = 60 (36 min at LT2 = 2160 s) -> strictly monotonic rise
        var fourteenWorkouts: [WahooFitnessAnalyzer.WorkoutInput] = []
        for offset in stride(from: 13, through: 0, by: -1) {
            let d = cal.date(byAdding: .day, value: -offset, to: today)!
            fourteenWorkouts.append(
                WahooFitnessAnalyzer.WorkoutInput(date: d, durationSeconds: 2160.0, avgHR: 186.0, samples: [])
            )
        }
        let buildSummary = WahooFitnessAnalyzer.analyze(
            workouts: fourteenWorkouts,
            configuration: cfg,
            now: today,
            calendar: cal
        )
        XCTAssertEqual(buildSummary.timeline.count, 14)
        for i in 1..<buildSummary.timeline.count {
            XCTAssertGreaterThan(
                buildSummary.timeline[i].fitness,
                buildSummary.timeline[i - 1].fitness,
                "Fitnessscore must rise monotonically on every training day (day \(i))"
            )
        }
        XCTAssertEqual(buildSummary.status, .building)
        XCTAssertGreaterThan(buildSummary.delta7Days, 5.0)

        // 3. Abstinence Decay: initialFitnessSeed = 50, followed by 14 rest days with Load = 0 -> ~50 * (41/42)^14 ≈ 35.66
        let restStart = cal.date(byAdding: .day, value: -13, to: today)! // 14 calendar days inclusive through `today`
        let decaySummary = WahooFitnessAnalyzer.analyze(
            workouts: [],
            configuration: cfg,
            initialFitnessSeed: 50.0,
            seedStartDate: restStart,
            now: today,
            calendar: cal
        )
        let expected14dDecay = 50.0 * pow(41.0 / 42.0, 14.0) // ≈ 35.6584
        XCTAssertEqual(decaySummary.timeline.count, 14)
        XCTAssertEqual(decaySummary.currentFitness, expected14dDecay, accuracy: 0.15,
                       "14 rest days from CTL 50 must decay to ~35.7")
        XCTAssertEqual(decaySummary.status, .detraining)
        XCTAssertLessThan(decaySummary.delta7Days, -5.0)

        // 4. Multiple Workouts on Same Calendar Day & Edge-Case Safety
        let morningHalf = WahooFitnessAnalyzer.WorkoutInput(
            date: today.addingTimeInterval(8 * 3600),
            durationSeconds: 1800.0,
            avgHR: 186.0
        )
        let eveningHalf = WahooFitnessAnalyzer.WorkoutInput(
            date: today.addingTimeInterval(18 * 3600),
            durationSeconds: 1800.0,
            avgHR: 186.0
        )
        let doubleDaySummary = WahooFitnessAnalyzer.analyze(
            workouts: [morningHalf, eveningHalf],
            configuration: cfg,
            now: today,
            calendar: cal
        )
        XCTAssertEqual(doubleDaySummary.timeline.count, 1)
        XCTAssertEqual(doubleDaySummary.timeline[0].workoutCount, 2)
        XCTAssertEqual(doubleDaySummary.timeline[0].dailyLoad, 100.0, accuracy: 0.5,
                       "Two 30-min LT2 sessions on the same day must sum to 100 hrTSS")
        XCTAssertEqual(doubleDaySummary.currentFitness, 100.0 / 42.0, accuracy: 0.05)

        // Degenerate zero/NaN edge cases must never yield NaN/Infinity
        let zeroLoad = WahooFitnessAnalyzer.computeWorkoutLoad(
            workout: WahooFitnessAnalyzer.WorkoutInput(date: today, durationSeconds: 0, avgHR: .nan),
            configuration: fallbackCfg
        )
        XCTAssertEqual(zeroLoad, 0.0)
    }
}
