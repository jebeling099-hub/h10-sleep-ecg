import Foundation

// MARK: - 1. Drehfrequenz pro Stunde (Turns/h)

public struct TurnFrequencySummary: Sendable, Equatable {
    public let totalTurns: Int
    public let sleepHours: Double
    public let turnsPerHour: Double
    public let label: String

    public init(totalTurns: Int, sleepHours: Double, turnsPerHour: Double, label: String) {
        self.totalTurns = totalTurns
        self.sleepHours = sleepHours
        self.turnsPerHour = turnsPerHour
        self.label = label
    }
}

// MARK: - 2. Schlafposition × Physiologie-Matrix

public struct PositionPhysiologyRow: Sendable, Equatable, Identifiable {
    public var id: SleepPosition { position }
    public let position: SleepPosition
    public let minutes: Double
    public let percent: Double
    public let avgHR: Double?
    public let avgRMSSD: Double?
    public let avgRespiration: Double?
    public let avgActivityMG: Double?
    public let movementSpikes: Int

    public init(
        position: SleepPosition,
        minutes: Double,
        percent: Double,
        avgHR: Double?,
        avgRMSSD: Double?,
        avgRespiration: Double?,
        avgActivityMG: Double?,
        movementSpikes: Int
    ) {
        self.position = position
        self.minutes = minutes
        self.percent = percent
        self.avgHR = avgHR
        self.avgRMSSD = avgRMSSD
        self.avgRespiration = avgRespiration
        self.avgActivityMG = avgActivityMG
        self.movementSpikes = movementSpikes
    }
}

// MARK: - 3. Mikro-Arousal-Index

public struct MicroArousalSummary: Sendable, Equatable {
    public let totalArousals: Int
    public let arousalsPerHour: Double
    public let longestUndisturbedMinutes: Double
    public let label: String

    public init(totalArousals: Int, arousalsPerHour: Double, longestUndisturbedMinutes: Double, label: String) {
        self.totalArousals = totalArousals
        self.arousalsPerHour = arousalsPerHour
        self.longestUndisturbedMinutes = longestUndisturbedMinutes
        self.label = label
    }
}

// MARK: - 4. Persönlicher „Schlafzyklus-Takt“ (NREM→REM Ultradian-Modell + Konfidenz)

public struct DetectedSleepCycle: Sendable, Equatable, Identifiable {
    public let id: Int
    public let index: Int
    /// Net sleep minutes (excluding prolonged wake phases inside the cycle).
    public let netDurationMinutes: Double
    /// Wall-clock minutes from cycle start to REM end (including wake phases).
    public let grossDurationMinutes: Double
    /// Total awake minutes excluded from `netDurationMinutes`.
    public let awakeMinutesInside: Double
    /// Duration of the consolidated REM episode closing this cycle.
    public let remEpisodeMinutes: Double
    /// Objective confidence score (`0.0 ... 1.0`) from signal quality, REM sharpness, and continuity.
    public let confidence: Double

    public init(
        id: Int,
        index: Int,
        netDurationMinutes: Double,
        grossDurationMinutes: Double,
        awakeMinutesInside: Double,
        remEpisodeMinutes: Double,
        confidence: Double
    ) {
        self.id = id
        self.index = index
        self.netDurationMinutes = netDurationMinutes
        self.grossDurationMinutes = grossDurationMinutes
        self.awakeMinutesInside = awakeMinutesInside
        self.remEpisodeMinutes = remEpisodeMinutes
        self.confidence = confidence
    }
}

public struct PersonalSleepCycleSummary: Sendable, Equatable {
    /// Measured median cycle length in minutes (`90.0` only as explicit non-personalized fallback when `isPersonalized == false`).
    public let cycleLengthMinutes: Double
    public let measuredCyclesCount: Int
    public let isPersonalized: Bool
    /// Interquartile range (IQR) in minutes indicating how consistent the user's cycles are.
    public let spreadMinutes: Double?
    /// Mean confidence (`0.0 ... 1.0`) across accepted cycles.
    public let averageConfidence: Double
    /// Human-readable confidence badge label ("Hoch", "Mittel", "Niedrig", "Richtwert").
    public let confidenceLabel: String
    /// Individual detected cycles from the analyzed nights (for diagnostics / transparency).
    public let detectedCycles: [DetectedSleepCycle]
    /// Ideal wake-up timestamps if going to sleep right now (assuming 15 min onset buffer).
    public let suggestedWakeDates: [Date]

    public init(
        cycleLengthMinutes: Double,
        measuredCyclesCount: Int,
        isPersonalized: Bool,
        spreadMinutes: Double? = nil,
        averageConfidence: Double = 0.0,
        confidenceLabel: String = "Richtwert",
        detectedCycles: [DetectedSleepCycle] = [],
        suggestedWakeDates: [Date]
    ) {
        self.cycleLengthMinutes = cycleLengthMinutes
        self.measuredCyclesCount = measuredCyclesCount
        self.isPersonalized = isPersonalized
        self.spreadMinutes = spreadMinutes
        self.averageConfidence = averageConfidence
        self.confidenceLabel = confidenceLabel
        self.detectedCycles = detectedCycles
        self.suggestedWakeDates = suggestedWakeDates
    }
}

// MARK: - 5. Persönlicher „Belastungs-Echo“-Rechner (Lag 1–3 Nächte)

public struct LoadEchoLagResult: Sendable, Equatable, Identifiable {
    public var id: Int { lagNights }
    public let lagNights: Int
    public let sampleCount: Int
    public let avgDeltaRMSSD: Double?
    public let avgDeltaRestingHR: Double?
    public let avgDeltaSleepScore: Double?

    public init(
        lagNights: Int,
        sampleCount: Int,
        avgDeltaRMSSD: Double?,
        avgDeltaRestingHR: Double?,
        avgDeltaSleepScore: Double?
    ) {
        self.lagNights = lagNights
        self.sampleCount = sampleCount
        self.avgDeltaRMSSD = avgDeltaRMSSD
        self.avgDeltaRestingHR = avgDeltaRestingHR
        self.avgDeltaSleepScore = avgDeltaSleepScore
    }
}

public struct LoadEchoSummary: Sendable, Equatable {
    public let lags: [LoadEchoLagResult]
    public let peakImpactLag: Int?
    public let hardDayThresholdTRIMP: Double
    public let headline: String

    public init(lags: [LoadEchoLagResult], peakImpactLag: Int?, hardDayThresholdTRIMP: Double, headline: String) {
        self.lags = lags
        self.peakImpactLag = peakImpactLag
        self.hardDayThresholdTRIMP = hardDayThresholdTRIMP
        self.headline = headline
    }
}

public enum SleepDeepMetrics {
    // MARK: 1. Turns / h

    /// Counts posture transitions (e.g. Back → Left) from H10 3-axis ACC `sleepPosition` values,
    /// requiring a brief stability debounce (at least 2 consecutive epochs in the new posture)
    /// so single noisy frames do not inflate the turn count.
    public static func computeTurnsPerHour(epochs: [EpochSummary], stages: [SleepStage]? = nil) -> TurnFrequencySummary? {
        let sleepIndices: [Int] = epochs.indices.filter { idx in
            guard epochs[idx].sleepPosition != nil else { return false }
            if let stages, idx < stages.count {
                return stages[idx] != .awake
            }
            return true
        }
        guard sleepIndices.count >= 10 else { return nil }

        let totalMinutes = sleepIndices.reduce(0.0) { $0 + epochs[$1].duration } / 60.0
        let hours = max(0.25, totalMinutes / 60.0)

        var confirmedPosture: SleepPosition?
        var candidatePosture: SleepPosition?
        var candidateCount = 0
        var turns = 0

        for idx in sleepIndices {
            guard let pos = epochs[idx].sleepPosition else { continue }
            guard let current = confirmedPosture else {
                confirmedPosture = pos
                continue
            }
            if pos == current {
                candidatePosture = nil
                candidateCount = 0
            } else if pos == candidatePosture {
                candidateCount += 1
                if candidateCount >= 2 {
                    turns += 1
                    confirmedPosture = pos
                    candidatePosture = nil
                    candidateCount = 0
                }
            } else {
                candidatePosture = pos
                candidateCount = 1
            }
        }

        let perHour = Double(turns) / hours
        let label: String
        if perHour < 1.5 {
            label = "Sehr ruhig"
        } else if perHour < 3.5 {
            label = "Normal"
        } else if perHour < 6.0 {
            label = "Etwas unruhig"
        } else {
            label = "Häufiges Umlagern"
        }

        return TurnFrequencySummary(
            totalTurns: turns,
            sleepHours: hours,
            turnsPerHour: perHour,
            label: label
        )
    }

    // MARK: 2. Schlafposition × Physiologie-Matrix

    public static func computePositionPhysiologyMatrix(
        epochs: [EpochSummary],
        stages: [SleepStage]? = nil
    ) -> [PositionPhysiologyRow] {
        struct Bucket {
            var minutes: Double = 0
            var hrSum: Double = 0
            var hrCount: Int = 0
            var rmssdSum: Double = 0
            var rmssdCount: Int = 0
            var respSum: Double = 0
            var respCount: Int = 0
            var actSum: Double = 0
            var actCount: Int = 0
            var spikes: Int = 0
        }

        var buckets: [SleepPosition: Bucket] = [:]
        var totalMinutes = 0.0

        for idx in epochs.indices {
            let ep = epochs[idx]
            guard let pos = ep.sleepPosition else { continue }
            if let stages, idx < stages.count, stages[idx] == .awake { continue }

            var b = buckets[pos] ?? Bucket()
            let mins = ep.duration / 60.0
            b.minutes += mins
            totalMinutes += mins

            if let hr = ep.meanHR, hr.isFinite, hr > 25, hr < 220 {
                b.hrSum += hr; b.hrCount += 1
            }
            if let r = ep.rmssd, r.isFinite, r > 0, r <= 200 {
                b.rmssdSum += r; b.rmssdCount += 1
            }
            if let resp = ep.respirationRate, resp.isFinite, resp >= 4, resp <= 40 {
                b.respSum += resp; b.respCount += 1
            }
            if let act = ep.activity, act.isFinite, act >= 0 {
                b.actSum += act; b.actCount += 1
                if act > 25.0 { b.spikes += 1 }
            }
            buckets[pos] = b
        }

        guard totalMinutes > 0 else { return [] }

        return buckets.map { pos, b in
            PositionPhysiologyRow(
                position: pos,
                minutes: b.minutes,
                percent: (b.minutes / totalMinutes) * 100.0,
                avgHR: b.hrCount > 0 ? (b.hrSum / Double(b.hrCount)) : nil,
                avgRMSSD: b.rmssdCount > 0 ? (b.rmssdSum / Double(b.rmssdCount)) : nil,
                avgRespiration: b.respCount > 0 ? (b.respSum / Double(b.respCount)) : nil,
                avgActivityMG: b.actCount > 0 ? (b.actSum / Double(b.actCount)) : nil,
                movementSpikes: b.spikes
            )
        }
        .sorted { $0.minutes > $1.minutes }
    }

    // MARK: 3. Mikro-Arousal-Index

    /// Detects autonomic micro-arousals inside non-awake sleep epochs:
    /// an abrupt HR jump (`>= 8 bpm` above the local 5-epoch median) or a sharp movement spike
    /// (`> 25 mg` accompanied by `>= 5 bpm` HR jump), debounced so contiguous spikes count once.
    public static func computeMicroArousalIndex(
        epochs: [EpochSummary],
        stages: [SleepStage]?
    ) -> MicroArousalSummary? {
        guard epochs.count >= 12 else { return nil }

        var sleepHRs: [Double] = []
        sleepHRs.reserveCapacity(epochs.count)
        var sleepMinutes = 0.0

        for idx in epochs.indices {
            let isAwake = (stages != nil && idx < stages!.count && stages![idx] == .awake)
            if !isAwake {
                sleepMinutes += epochs[idx].duration / 60.0
            }
        }
        guard sleepMinutes >= 30.0 else { return nil }

        var arousals = 0
        var inArousal = false
        var currentQuietStreakMin = 0.0
        var longestQuietStreakMin = 0.0

        for idx in epochs.indices {
            let ep = epochs[idx]
            let isAwake = (stages != nil && idx < stages!.count && stages![idx] == .awake)
            if isAwake {
                inArousal = false
                currentQuietStreakMin = 0
                continue
            }

            let durMin = ep.duration / 60.0
            var triggered = false

            if let hr = ep.meanHR, hr.isFinite, hr > 25, hr < 220 {
                // Local baseline from up to 6 prior/neighboring valid epochs
                var neigh: [Double] = []
                let lo = max(0, idx - 6)
                let hi = min(epochs.count - 1, idx + 2)
                for j in lo...hi where j != idx {
                    if let h = epochs[j].meanHR, h.isFinite, h > 25, h < 220 {
                        neigh.append(h)
                    }
                }
                if neigh.count >= 3 {
                    neigh.sort()
                    let localMed = neigh[neigh.count / 2]
                    let delta = hr - localMed
                    let hasMovement = (ep.activity ?? 0) > 25.0
                    if delta >= 8.0 || (hasMovement && delta >= 5.0) {
                        triggered = true
                    }
                }
            }

            if triggered {
                if !inArousal {
                    arousals += 1
                    inArousal = true
                }
                currentQuietStreakMin = 0
            } else {
                inArousal = false
                currentQuietStreakMin += durMin
                if currentQuietStreakMin > longestQuietStreakMin {
                    longestQuietStreakMin = currentQuietStreakMin
                }
            }
        }

        let perHour = Double(arousals) / (sleepMinutes / 60.0)
        let label: String
        if perHour < 5.0 {
            label = "Sehr ruhig"
        } else if perHour < 10.0 {
            label = "Normal"
        } else if perHour < 16.0 {
            label = "Leicht unruhig"
        } else {
            label = "Erhöhte Fragmentierung"
        }

        return MicroArousalSummary(
            totalArousals: arousals,
            arousalsPerHour: perHour,
            longestUndisturbedMinutes: longestQuietStreakMin,
            label: label
        )
    }

    // MARK: 4. Persönlicher „Schlafzyklus-Takt“ (NREM→REM + Hysterese + Konfidenz)

    public struct NightCycleInput: Sendable {
        public let stages: [SleepStage]
        public let artifactFractions: [Double]?
        public let epochMinutes: Double

        public init(stages: [SleepStage], artifactFractions: [Double]? = nil, epochMinutes: Double = 0.5) {
            self.stages = stages
            self.artifactFractions = artifactFractions
            self.epochMinutes = max(0.25, epochMinutes)
        }
    }

    private struct ConsolidatedREMEpisode {
        let startIndex: Int
        let endIndex: Int // exclusive
        let pureREMEpochs: Int
        let spanEpochs: Int
    }

    /// Detects consolidated REM episodes using Feinberg & Floyd (1979)-style hysteresis:
    /// merges `.rem` blocks separated by brief `.light` dips (`<= 5 min`) or micro-arousals
    /// (`<= 2 min` awake), and discards spurious REM blips shorter than `4 min` pure REM.
    private static func consolidateREMEpisodes(stages: [SleepStage], epochMinutes: Double) -> [ConsolidatedREMEpisode] {
        // 1. Collect raw contiguous .rem segments
        var raw: [(start: Int, end: Int, remCount: Int)] = []
        var i = 0
        while i < stages.count {
            guard stages[i] == .rem else { i += 1; continue }
            let start = i
            while i < stages.count && stages[i] == .rem { i += 1 }
            raw.append((start: start, end: i, remCount: i - start))
        }
        guard !raw.isEmpty else { return [] }

        let maxLightGapEpochs = Int((5.0 / epochMinutes).rounded())
        let maxAwakeGapEpochs = Int((2.0 / epochMinutes).rounded())
        let minPureREMEpochs = max(2, Int((4.0 / epochMinutes).rounded()))

        // 2. Merge raw segments across brief non-REM interruptions (no deep-sleep bridging!)
        var merged: [(start: Int, end: Int, remCount: Int)] = [raw[0]]
        for seg in raw.dropFirst() {
            var last = merged.removeLast()
            let gapLen = seg.start - last.end
            let gapSlice = stages[last.end..<seg.start]
            let hasDeep = gapSlice.contains(.deep)
            let awakeCount = gapSlice.filter { $0 == .awake }.count
            let lightCount = gapSlice.filter { $0 == .light }.count

            let canMerge = !hasDeep &&
                awakeCount <= maxAwakeGapEpochs &&
                lightCount <= maxLightGapEpochs &&
                gapLen <= (maxLightGapEpochs + maxAwakeGapEpochs)

            if canMerge {
                last.end = seg.end
                last.remCount += seg.remCount
                merged.append(last)
            } else {
                merged.append(last)
                merged.append(seg)
            }
        }

        // 3. Keep only genuine REM episodes (>= 4 min pure REM)
        return merged.compactMap { ep in
            guard ep.remCount >= minPureREMEpochs else { return nil }
            return ConsolidatedREMEpisode(
                startIndex: ep.start,
                endIndex: ep.end,
                pureREMEpochs: ep.remCount,
                spanEpochs: ep.end - ep.start
            )
        }
    }

    /// Detects physiological ultradian NREM→REM sleep cycles (net sleep duration `65...130 min`,
    /// prolonged awake periods excluded from net cycle length) with objective per-cycle confidence.
    public static func detectCycles(in input: NightCycleInput, startingId: Int = 0) -> [DetectedSleepCycle] {
        let stages = input.stages
        let epMin = input.epochMinutes
        guard stages.count >= Int(65.0 / epMin) else { return [] }

        let remEpisodes = consolidateREMEpisodes(stages: stages, epochMinutes: epMin)
        guard !remEpisodes.isEmpty else { return [] }

        var cycles: [DetectedSleepCycle] = []
        var searchCursor = 0

        for (idx, remEp) in remEpisodes.enumerated() {
            // Find true NREM/sleep onset starting from `searchCursor` (skipping leading awake epochs)
            var cycleStart = searchCursor
            while cycleStart < remEp.startIndex && stages[cycleStart] == .awake {
                cycleStart += 1
            }
            guard cycleStart < remEp.endIndex else {
                searchCursor = remEp.endIndex
                continue
            }

            let slice = stages[cycleStart..<remEp.endIndex]
            let grossEpochs = slice.count
            let awakeEpochs = slice.filter { $0 == .awake }.count
            let netEpochs = grossEpochs - awakeEpochs

            let grossMin = Double(grossEpochs) * epMin
            let netMin = Double(netEpochs) * epMin
            let awakeMin = Double(awakeEpochs) * epMin
            let remMin = Double(remEp.pureREMEpochs) * epMin

            searchCursor = remEp.endIndex

            // Physiological acceptance range for a single ultradian NREM→REM cycle (65...130 min net sleep)
            guard netMin >= 65.0 && netMin <= 130.0 else { continue }

            // 1. Signal quality score (45 %): penalizes artifactFraction / missing signal
            let signalScore: Double = {
                guard let artifacts = input.artifactFractions, artifacts.count == stages.count else {
                    return 0.78 // neutral when epoch-level artifact array isn't provided
                }
                let sliceArt = artifacts[cycleStart..<remEp.endIndex]
                let validArt = sliceArt.map { $0.isFinite ? max(0.0, min(1.0, $0)) : 1.0 }
                let meanArt = validArt.reduce(0.0, +) / Double(max(1, validArt.count))
                return max(0.0, min(1.0, 1.0 - meanArt * 1.4))
            }()

            // 2. REM consolidation & transition sharpness (35 %)
            let remPurity = Double(remEp.pureREMEpochs) / Double(max(1, remEp.spanEpochs))
            let remLengthFactor = min(1.0, remMin / 10.0)
            let remScore = 0.65 * remPurity + 0.35 * remLengthFactor

            // 3. Sleep continuity (20 %): penalizes heavy fragmentation inside the cycle
            let awakeFrac = Double(awakeEpochs) / Double(max(1, grossEpochs))
            let continuityScore = max(0.0, min(1.0, 1.0 - awakeFrac * 2.0))

            let confidence = max(0.0, min(1.0, 0.45 * signalScore + 0.35 * remScore + 0.20 * continuityScore))

            cycles.append(DetectedSleepCycle(
                id: startingId + cycles.count,
                index: idx + 1,
                netDurationMinutes: netMin,
                grossDurationMinutes: grossMin,
                awakeMinutesInside: awakeMin,
                remEpisodeMinutes: remMin,
                confidence: confidence
            ))
        }

        return cycles
    }

    /// Computes personal ultradian sleep-cycle length from multiple nights with full signal-quality
    /// weighting and transparent confidence (never pulling artificially toward 90 minutes).
    public static func computePersonalCycleLength(
        nights: [NightCycleInput],
        bedtime: Date = Date()
    ) -> PersonalSleepCycleSummary {
        var allCycles: [DetectedSleepCycle] = []
        for night in nights {
            let detected = detectCycles(in: night, startingId: allCycles.count)
            allCycles.append(contentsOf: detected)
        }

        // Only use cycles with sufficient confidence (>= 0.40) for the personal median
        let usable = allCycles.filter { $0.confidence >= 0.40 }
        let sortedDurations = usable.map(\.netDurationMinutes).sorted()
        let isPersonalized = sortedDurations.count >= 3

        let cycleMin: Double
        let spread: Double?
        let avgConf: Double
        let label: String

        if isPersonalized {
            let mid = sortedDurations.count / 2
            cycleMin = sortedDurations.count % 2 == 0
                ? (sortedDurations[mid - 1] + sortedDurations[mid]) * 0.5
                : sortedDurations[mid]

            let q1Idx = Int(Double(sortedDurations.count - 1) * 0.25)
            let q3Idx = Int(Double(sortedDurations.count - 1) * 0.75)
            spread = sortedDurations[q3Idx] - sortedDurations[q1Idx]

            avgConf = usable.reduce(0.0) { $0 + $1.confidence } / Double(usable.count)
            if avgConf >= 0.78 && (spread ?? 99) <= 15.0 {
                label = "Hoch"
            } else if avgConf >= 0.58 {
                label = "Mittel"
            } else {
                label = "Niedrig"
            }
        } else {
            cycleMin = 90.0
            spread = nil
            avgConf = allCycles.isEmpty ? 0.0 : (allCycles.reduce(0.0) { $0 + $1.confidence } / Double(allCycles.count))
            label = "Richtwert"
        }

        let onset = bedtime.addingTimeInterval(15.0 * 60.0)
        let wakeDates = [4, 5, 6].map { cycles in
            onset.addingTimeInterval(Double(cycles) * cycleMin * 60.0)
        }

        return PersonalSleepCycleSummary(
            cycleLengthMinutes: cycleMin,
            measuredCyclesCount: usable.count,
            isPersonalized: isPersonalized,
            spreadMinutes: spread,
            averageConfidence: avgConf,
            confidenceLabel: label,
            detectedCycles: allCycles,
            suggestedWakeDates: wakeDates
        )
    }

    /// Backwards-compatible convenience wrapper accepting stage arrays directly.
    public static func computePersonalCycleLength(
        nightsStages: [[SleepStage]],
        epochMinutes: Double = 0.5,
        bedtime: Date = Date()
    ) -> PersonalSleepCycleSummary {
        let inputs = nightsStages.map { NightCycleInput(stages: $0, artifactFractions: nil, epochMinutes: epochMinutes) }
        return computePersonalCycleLength(nights: inputs, bedtime: bedtime)
    }

    // MARK: 5. Persönlicher „Belastungs-Echo“-Rechner (Lag 1–3 Nächte)

    public struct EchoNightInput: Sendable {
        public let date: Date
        public let sleepScore: Int?
        public let rmssd: Double?
        public let restingHR: Double?

        public init(date: Date, sleepScore: Int?, rmssd: Double?, restingHR: Double?) {
            self.date = date
            self.sleepScore = sleepScore
            self.rmssd = rmssd
            self.restingHR = restingHR
        }
    }

    /// Computes lagged recovery impact of hard training days (+1, +2, +3 nights later)
    /// relative to the user's rest-day nights (baseline).
    public static func computeLoadEcho(
        activities: [TrainingLoadAnalyzer.ActivityLoadInput],
        nights: [EchoNightInput],
        calendar: Calendar = .current
    ) -> LoadEchoSummary {
        var trimpByDay: [Date: Double] = [:]
        for act in activities {
            let d = calendar.startOfDay(for: act.date)
            trimpByDay[d, default: 0] += act.trimp
        }

        var nightByDay: [Date: EchoNightInput] = [:]
        for n in nights {
            let day = calendar.startOfDay(for: n.date)
            if let existing = nightByDay[day] {
                // Keep the primary night when multiple sessions share a calendar day (e.g. nap + night sleep)
                let existingRichness = (existing.rmssd != nil ? 2 : 0) + (existing.restingHR != nil ? 1 : 0) + (existing.sleepScore != nil ? 1 : 0)
                let newRichness = (n.rmssd != nil ? 2 : 0) + (n.restingHR != nil ? 1 : 0) + (n.sleepScore != nil ? 1 : 0)
                let existingScore = existing.sleepScore ?? -1
                let newScore = n.sleepScore ?? -1
                if newRichness > existingRichness || (newRichness == existingRichness && newScore > existingScore) {
                    nightByDay[day] = n
                }
            } else {
                nightByDay[day] = n
            }
        }

        let positiveDays = trimpByDay.values.filter { $0 >= 15.0 }.sorted()
        let threshold: Double = {
            if positiveDays.count >= 4 {
                let p65 = positiveDays[Int(Double(positiveDays.count - 1) * 0.65)]
                return max(50.0, min(110.0, p65))
            }
            return 75.0
        }()

        // Baseline: nights whose preceding day had low load (< 20 TRIMP)
        var baseRMSSDs: [Double] = []
        var baseRHRs: [Double] = []
        var baseScores: [Double] = []

        for (day, night) in nightByDay {
            let prevDay = calendar.date(byAdding: .day, value: -1, to: day).map { calendar.startOfDay(for: $0) }
            let prevLoad = prevDay.flatMap { trimpByDay[$0] } ?? 0
            if prevLoad < 20.0 {
                if let r = night.rmssd, r.isFinite, r > 5 { baseRMSSDs.append(r) }
                if let hr = night.restingHR, hr.isFinite, hr > 30 { baseRHRs.append(hr) }
                if let sc = night.sleepScore { baseScores.append(Double(sc)) }
            }
        }

        // Fall back to global average if user trains almost every day
        if baseRMSSDs.isEmpty {
            baseRMSSDs = nightByDay.values.compactMap { $0.rmssd }.filter { $0.isFinite && $0 > 5 }
        }
        if baseRHRs.isEmpty {
            baseRHRs = nightByDay.values.compactMap { $0.restingHR }.filter { $0.isFinite && $0 > 30 }
        }
        if baseScores.isEmpty {
            baseScores = nightByDay.values.compactMap { $0.sleepScore.map(Double.init) }
        }

        let baseRMSSD = baseRMSSDs.isEmpty ? nil : baseRMSSDs.reduce(0, +) / Double(baseRMSSDs.count)
        let baseRHR = baseRHRs.isEmpty ? nil : baseRHRs.reduce(0, +) / Double(baseRHRs.count)
        let baseScore = baseScores.isEmpty ? nil : baseScores.reduce(0, +) / Double(baseScores.count)

        let hardDays = trimpByDay.filter { $0.value >= threshold }.map(\.key)
        var lagResults: [LoadEchoLagResult] = []

        for lag in 1...3 {
            var dRMSSDs: [Double] = []
            var dRHRs: [Double] = []
            var dScores: [Double] = []

            for hardDay in hardDays {
                guard let targetDay = calendar.date(byAdding: .day, value: lag, to: hardDay).map({ calendar.startOfDay(for: $0) }),
                      let night = nightByDay[targetDay] else { continue }
                if let r = night.rmssd, let b = baseRMSSD { dRMSSDs.append(r - b) }
                if let hr = night.restingHR, let b = baseRHR { dRHRs.append(hr - b) }
                if let sc = night.sleepScore, let b = baseScore { dScores.append(Double(sc) - b) }
            }

            let count = max(dRMSSDs.count, max(dRHRs.count, dScores.count))
            lagResults.append(LoadEchoLagResult(
                lagNights: lag,
                sampleCount: count,
                avgDeltaRMSSD: dRMSSDs.isEmpty ? nil : dRMSSDs.reduce(0, +) / Double(dRMSSDs.count),
                avgDeltaRestingHR: dRHRs.isEmpty ? nil : dRHRs.reduce(0, +) / Double(dRHRs.count),
                avgDeltaSleepScore: dScores.isEmpty ? nil : dScores.reduce(0, +) / Double(dScores.count)
            ))
        }

        // Peak impact = lag with most negative RMSSD delta (or highest positive RHR delta)
        let ranked = lagResults.filter { $0.sampleCount >= 1 }
        let peakLag: Int? = ranked.max { a, b in
            let scoreA = -(a.avgDeltaRMSSD ?? 0) + (a.avgDeltaRestingHR ?? 0) * 1.8
            let scoreB = -(b.avgDeltaRMSSD ?? 0) + (b.avgDeltaRestingHR ?? 0) * 1.8
            return scoreA < scoreB
        }?.lagNights

        let headline: String
        if let peak = peakLag, let res = lagResults.first(where: { $0.lagNights == peak }), res.sampleCount >= 1 {
            if let dr = res.avgDeltaRMSSD, dr < -1.5 {
                headline = String(format: "Nach harten Tagen (TRIMP ≥ %.0f) sinkt deine HRV am stärksten in Nacht %d (%.1f ms).", threshold, peak, dr)
                    .replacingOccurrences(of: ".", with: ",")
            } else if let dh = res.avgDeltaRestingHR, dh > 0.8 {
                headline = String(format: "Nach harten Tagen (TRIMP ≥ %.0f) steigt dein Ruhepuls am stärksten in Nacht %d (+%.1f bpm).", threshold, peak, dh)
                    .replacingOccurrences(of: ".", with: ",")
            } else {
                headline = "Du verkraftest harte Einheiten über alle 3 Folgenächte stabil."
            }
        } else {
            headline = "Zeichne noch ein paar harte Einheiten und Folgenächte auf, um dein persönliches Belastungs-Echo zu sehen."
        }

        return LoadEchoSummary(
            lags: lagResults,
            peakImpactLag: peakLag,
            hardDayThresholdTRIMP: threshold,
            headline: headline
        )
    }

    // MARK: 6. Abend-Vorhersage-Schieberegler („Was bringt früher Schlafen heute?“)

    public struct EveningHistoryNight: Sendable {
        public let totalSleepMinutes: Double
        public let restingHR: Double?
        public let rmssd: Double?
        public let sleepScore: Int?

        public init(totalSleepMinutes: Double, restingHR: Double?, rmssd: Double?, sleepScore: Int?) {
            self.totalSleepMinutes = totalSleepMinutes
            self.restingHR = restingHR
            self.rmssd = rmssd
            self.sleepScore = sleepScore
        }
    }

    public struct EveningPredictionResult: Sendable, Equatable {
        public let expectedSleepMinutes: Double
        public let completedCycles: Double
        public let expectedReadiness: Int
        public let expectedSleepScore: Int
        public let expectedRestingHR: Double?
        public let expectedRMSSD: Double?
        /// Distance (minutes) from the nearest ideal sleep cycle boundary (0 = perfect, ~45 = mid-deep-sleep).
        public let minutesFromCycleBoundary: Double
        public let isGoodCycleAlignment: Bool
        public let alignmentLabel: String
        /// Gain compared to going to sleep 60 minutes later (for the same wake time).
        public let deltaReadinessVsOneHourLater: Int
        public let deltaRestingHRVsOneHourLater: Double?
        public let deltaRMSSDVsOneHourLater: Double?
        public let usedPersonalHistoryCount: Int
    }

    /// Predicts tomorrow morning's sleep duration, readiness, sleep score, resting HR, RMSSD,
    /// and cycle-boundary wake alignment for a planned bedtime & wake time using stored night baselines
    /// plus today's training load (TRIMP).
    public static func predictEveningOutcome(
        bedtime: Date,
        wakeTime: Date,
        cycleLengthMinutes: Double,
        history: [EveningHistoryNight],
        todayTRIMP: Double = 0.0,
        onsetBufferMinutes: Double = 15.0
    ) -> EveningPredictionResult {
        let validHistory = history.filter { $0.totalSleepMinutes.isFinite && $0.totalSleepMinutes >= 180 }
        let safeCycle = max(60.0, min(130.0, cycleLengthMinutes))

        // Baselines from personal history (or neutral physiological defaults if < 3 nights)
        let baseSleepMin: Double = {
            guard !validHistory.isEmpty else { return 450.0 }
            return validHistory.reduce(0.0) { $0 + $1.totalSleepMinutes } / Double(validHistory.count)
        }()
        let validRHRs = validHistory.compactMap(\.restingHR).filter { $0.isFinite && $0 > 30 && $0 < 120 }
        let baseRHR: Double? = validRHRs.isEmpty ? nil : (validRHRs.reduce(0.0, +) / Double(validRHRs.count))
        let validRMSSDs = validHistory.compactMap(\.rmssd).filter { $0.isFinite && $0 > 5 && $0 < 220 }
        let baseRMSSD: Double? = validRMSSDs.isEmpty ? nil : (validRMSSDs.reduce(0.0, +) / Double(validRMSSDs.count))
        let validScores = validHistory.compactMap { $0.sleepScore.map(Double.init) }
        let baseScore: Double = validScores.isEmpty ? 76.0 : (validScores.reduce(0.0, +) / Double(validScores.count))

        // Estimate sleep duration for a given bedtime relative to `wakeTime`
        func sleepMinutes(forBedtime start: Date) -> Double {
            var diffMin = wakeTime.timeIntervalSince(start) / 60.0
            if diffMin <= 0 { diffMin += 1440.0 }
            return max(120.0, min(720.0, diffMin - onsetBufferMinutes))
        }

        // Sleep-duration response curves (sports-science & wearable norms anchored on personal baseline)
        func scoreEstimate(forSleepMin mins: Double) -> Double {
            let diffFromNeed = mins - max(420.0, min(510.0, baseSleepMin))
            let strainPenalty = min(10.0, max(0.0, (todayTRIMP - 60.0) * 0.08))
            let raw = baseScore + diffFromNeed * 0.14 - strainPenalty
            return max(25.0, min(98.0, raw))
        }

        func readinessEstimate(forSleepMin mins: Double, alignmentGood: Bool) -> Double {
            let targetMin = max(435.0, min(510.0, baseSleepMin))
            let durationBonus = (mins - targetMin) * 0.17
            let strainPenalty = min(16.0, max(0.0, (todayTRIMP - 50.0) * 0.11))
            let alignBonus = alignmentGood ? 4.0 : -3.0
            let raw = 78.0 + durationBonus - strainPenalty + alignBonus
            return max(20.0, min(98.0, raw))
        }

        func rhrEstimate(forSleepMin mins: Double) -> Double? {
            guard let base = baseRHR else { return nil }
            let hoursDelta = (mins - baseSleepMin) / 60.0
            // Extra hour of sleep lowers nocturnal RHR slightly (~0.9 bpm), short sleep/strain elevates it
            let strainShift = min(5.0, max(0.0, (todayTRIMP - 60.0) * 0.03))
            return max(32.0, min(110.0, base - hoursDelta * 0.9 + strainShift))
        }

        func rmssdEstimate(forSleepMin mins: Double) -> Double? {
            guard let base = baseRMSSD else { return nil }
            let hoursDelta = (mins - baseSleepMin) / 60.0
            let strainShift = min(14.0, max(0.0, (todayTRIMP - 60.0) * 0.09))
            return max(10.0, min(200.0, base + hoursDelta * 4.5 - strainShift))
        }

        let expSleep = sleepMinutes(forBedtime: bedtime)
        let cycles = expSleep / safeCycle
        let frac = cycles - floor(cycles)
        let minFromBoundary = min(frac, 1.0 - frac) * safeCycle
        let isGoodAlign = minFromBoundary <= 18.0

        let alignLabel: String
        if minFromBoundary <= 12.0 {
            alignLabel = "Ideal am Zyklus-Ende (leichter aufwachen)"
        } else if minFromBoundary <= 22.0 {
            alignLabel = "Gut nah am Zyklus-Übergang"
        } else {
            alignLabel = "Mitten im Zyklus (Tiefschlaf möglich)"
        }

        let expReadiness = Int(readinessEstimate(forSleepMin: expSleep, alignmentGood: isGoodAlign).rounded())
        let expScore = Int(scoreEstimate(forSleepMin: expSleep).rounded())
        let expRHR = rhrEstimate(forSleepMin: expSleep)
        let expRMSSD = rmssdEstimate(forSleepMin: expSleep)

        // Compare against going to sleep 60 minutes later WITHOUT wrapping past wakeTime into a fake 12 h night
        let laterSleep = max(60.0, expSleep - 60.0)
        let laterCycles = laterSleep / safeCycle
        let laterFrac = laterCycles - floor(laterCycles)
        let laterGoodAlign = min(laterFrac, 1.0 - laterFrac) * safeCycle <= 18.0
        let laterReadiness = Int(readinessEstimate(forSleepMin: laterSleep, alignmentGood: laterGoodAlign).rounded())
        let laterRHR = rhrEstimate(forSleepMin: laterSleep)
        let laterRMSSD = rmssdEstimate(forSleepMin: laterSleep)
        let deltaRHR: Double? = {
            guard let a = expRHR, let b = laterRHR else { return nil }
            return a - b
        }()
        let deltaRMSSD: Double? = {
            guard let a = expRMSSD, let b = laterRMSSD else { return nil }
            return a - b
        }()

        return EveningPredictionResult(
            expectedSleepMinutes: expSleep,
            completedCycles: cycles,
            expectedReadiness: expReadiness,
            expectedSleepScore: expScore,
            expectedRestingHR: expRHR,
            expectedRMSSD: expRMSSD,
            minutesFromCycleBoundary: minFromBoundary,
            isGoodCycleAlignment: isGoodAlign,
            alignmentLabel: alignLabel,
            deltaReadinessVsOneHourLater: expReadiness - laterReadiness,
            deltaRestingHRVsOneHourLater: deltaRHR,
            deltaRMSSDVsOneHourLater: deltaRMSSD,
            usedPersonalHistoryCount: validHistory.count
        )
    }
}
