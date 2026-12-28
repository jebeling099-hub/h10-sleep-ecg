import Foundation

/// Standard time-domain HRV metric calculations on clean NN intervals (in milliseconds).
public enum HRVCalculator {
    /// Root mean square of successive differences (ms). Requires at least 2 finite intervals.
    public static func rmssd(_ nnMs: [Double]) -> Double? {
        let clean = nnMs.filter { $0.isFinite }
        guard clean.count >= 2 else { return nil }
        var sumSq = 0.0
        for i in 1..<clean.count {
            let diff = clean[i] - clean[i - 1]
            sumSq += diff * diff
        }
        let val = (sumSq / Double(clean.count - 1)).squareRoot()
        return val.isFinite ? val : nil
    }

    /// Sample standard deviation of NN intervals (ms). Requires at least 2 finite intervals.
    public static func sdnn(_ nnMs: [Double]) -> Double? {
        let clean = nnMs.filter { $0.isFinite }
        guard clean.count >= 2 else { return nil }
        var sum = 0.0
        for v in clean { sum += v }
        let mean = sum / Double(clean.count)
        var sumSq = 0.0
        for v in clean {
            let d = v - mean
            sumSq += d * d
        }
        let val = (sumSq / Double(clean.count - 1)).squareRoot()
        return val.isFinite ? val : nil
    }

    /// Percentage of successive NN differences exceeding 50 ms (0...100 %). Requires at least 2 finite intervals.
    public static func pnn50(_ nnMs: [Double]) -> Double? {
        let clean = nnMs.filter { $0.isFinite }
        guard clean.count >= 2 else { return nil }
        var countOver50 = 0
        for i in 1..<clean.count {
            if abs(clean[i] - clean[i - 1]) > 50.0 {
                countOver50 += 1
            }
        }
        return (Double(countOver50) / Double(clean.count - 1)) * 100.0
    }
}

/// Streaming HRV tracker maintaining clean NN intervals over 60 s and 300 s windows.
/// Tracks physical beat sequence numbers so successive differences (RMSSD / pNN50)
/// NEVER bridge across skipped ectopic or artifact beats.
struct HRVTracker {
    private struct Entry {
        let seq: Int64
        let t: Timestamp
        let nnMs: Double
    }

    private var window300 = Deque<Entry>()
    private var beatSeq: Int64 = 0
    private var lastBeatWasNormal: Bool = false
    private(set) var currentHRV: HRVMetrics?

    mutating func processBeat(_ beat: Beat) {
        beatSeq &+= 1
        let isNormal = (beat.cls == .normal)

        // Evict intervals older than 300 s
        while let first = window300.first, (beat.t - first.t) > 300.0 {
            window300.popFirst()
        }

        // Only include clean NN intervals (both bounding beats normal, plausible physiological range)
        if isNormal && lastBeatWasNormal, let rr = beat.rrMs, rr.isFinite, rr >= RRFiltering.minPhysiologicalRRMs && rr <= RRFiltering.maxPhysiologicalRRMs {
            window300.append(Entry(seq: beatSeq, t: beat.t, nnMs: rr))
        }
        lastBeatWasNormal = isNormal

        guard !window300.isEmpty else {
            currentHRV = nil
            return
        }

        var entries300: [Entry] = []
        entries300.reserveCapacity(window300.count)
        var entries60: [Entry] = []
        let cutoff60 = beat.t - 60.0
        window300.forEach { entry in
            entries300.append(entry)
            if entry.t >= cutoff60 {
                entries60.append(entry)
            }
        }

        let nn300 = entries300.map(\.nnMs)
        let nn60 = entries60.map(\.nnMs)

        let hrSource = nn60.isEmpty ? nn300 : nn60
        let meanNN = hrSource.reduce(0.0, +) / Double(hrSource.count)
        let meanHR = meanNN > 1.0 ? (60_000.0 / meanNN) : nil

        currentHRV = HRVMetrics(
            t: beat.t,
            meanHR: meanHR,
            rmssd60: Self.adjacentRMSSD(entries60),
            rmssd300: Self.adjacentRMSSD(entries300),
            sdnn300: HRVCalculator.sdnn(nn300),
            pnn50: Self.adjacentPNN50(entries300),
            beatCount: nn300.count
        )
    }

    private static func adjacentRMSSD(_ entries: [Entry]) -> Double? {
        guard entries.count >= 2 else { return nil }
        var sumSq = 0.0
        var pairCount = 0
        for i in 1..<entries.count {
            if entries[i].seq == entries[i - 1].seq + 1 {
                let d = entries[i].nnMs - entries[i - 1].nnMs
                sumSq += d * d
                pairCount += 1
            }
        }
        guard pairCount >= 1 else { return nil }
        return (sumSq / Double(pairCount)).squareRoot()
    }

    private static func adjacentPNN50(_ entries: [Entry]) -> Double? {
        guard entries.count >= 2 else { return nil }
        var over50 = 0
        var pairCount = 0
        for i in 1..<entries.count {
            if entries[i].seq == entries[i - 1].seq + 1 {
                if abs(entries[i].nnMs - entries[i - 1].nnMs) > 50.0 {
                    over50 += 1
                }
                pairCount += 1
            }
        }
        guard pairCount >= 1 else { return nil }
        return (Double(over50) / Double(pairCount)) * 100.0
    }

    mutating func reset() {
        window300.removeAll()
        beatSeq = 0
        lastBeatWasNormal = false
        currentHRV = nil
    }
}
