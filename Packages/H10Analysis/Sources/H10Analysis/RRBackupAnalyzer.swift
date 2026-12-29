import Foundation

/// Converts H10 internal RR backup recordings into epochs and merges them with live stream epochs.
public enum RRBackupAnalyzer {
    /// Build epochs from the H10 internal RR recording (used to fill gaps of the stream).
    public static func epochs(from rr: [RRInterval], epochSeconds: Double = 30) -> [EpochSummary] {
        guard !rr.isEmpty, epochSeconds.isFinite, epochSeconds > 0 else { return [] }
        let sorted = rr.filter { $0.t.isFinite }.sorted { $0.t < $1.t }
        guard !sorted.isEmpty else { return [] }
        let baseTime = sorted[0].t

        var result: [EpochSummary] = []
        var currentBucket = 0
        var rawBucketRRs: [Double] = []
        var totalCount = 0

        func flushBucket(_ bucket: Int) {
            guard totalCount > 0 else { return }
            let start = baseTime + Double(bucket) * epochSeconds
            let meanHR: Double?
            let minHR: Double?
            let rmssd: Double?
            var invalidCount = 0

            if !rawBucketRRs.isEmpty {
                let valid = RRFiltering.validityFlags(for: rawBucketRRs)
                let stats = RRFiltering.hrStats(rrs: rawBucketRRs, valid: valid)
                meanHR = stats.meanHR
                minHR = stats.minHR
                rmssd = RRFiltering.pairMaskedRMSSD(rrs: rawBucketRRs, valid: valid, epochSeconds: epochSeconds)
                for v in valid where !v { invalidCount += 1 }
            } else {
                meanHR = nil
                minHR = nil
                rmssd = nil
            }

            let artifactFraction = Double(invalidCount) / Double(totalCount)
            result.append(EpochSummary(
                start: start,
                duration: epochSeconds,
                meanHR: meanHR,
                minHR: minHR,
                rmssd: rmssd,
                activity: nil,
                respirationRate: nil,
                vesCount: 0,
                svesCount: 0,
                artifactFraction: min(1.0, max(0.0, artifactFraction)),
                source: .backupRR
            ))
        }

        let safeEpochSeconds = (epochSeconds.isFinite && epochSeconds >= 1.0) ? epochSeconds : 30.0
        for interval in sorted {
            let rawBucket = floor((interval.t - baseTime) / safeEpochSeconds)
            guard rawBucket.isFinite, rawBucket >= 0, rawBucket < Double(Int.max) else { continue }
            let bucket = Int(rawBucket)
            if bucket != currentBucket {
                flushBucket(currentBucket)
                rawBucketRRs.removeAll(keepingCapacity: true)
                totalCount = 0
                currentBucket = bucket
            }
            totalCount += 1
            // Keep all intervals in physical order so RRFiltering.validityFlags marks out-of-range
            // and outlier intervals invalid in-place without shrinking the array across gaps.
            rawBucketRRs.append(interval.ms)
        }
        flushBucket(currentBucket)

        // Batch zero-phase RSA respiration estimation over the contiguous backup RR stream
        let rawBackup = sorted.map { RawSleepRR(t: $0.t, ms: $0.ms, source: .backupRR) }
        let rsaRates = RSARespirationEstimator.estimatePerEpoch(rawRR: rawBackup, epochs: result)
        for i in 0..<result.count {
            if result[i].respirationRate == nil {
                result[i].respirationRate = rsaRates[i]
            }
        }

        return result
    }

    /// Merge: stream epochs win; backup epochs fill time ranges without stream epochs.
    public static func merge(stream: [EpochSummary], backup: [EpochSummary]) -> [EpochSummary] {
        let sortedStream = stream.sorted { $0.start < $1.start }
        guard !backup.isEmpty else { return sortedStream }
        guard !sortedStream.isEmpty else { return backup.sorted { $0.start < $1.start } }

        var merged = sortedStream
        merged.reserveCapacity(sortedStream.count + backup.count)

        let overlapTolerance = 1.0
        for b in backup {
            let bStart = b.start
            let bEnd = b.start + b.duration
            let overlapsStream = sortedStream.contains { s in
                let sStart = s.start
                let sEnd = s.start + s.duration
                let overlap = min(bEnd, sEnd) - max(bStart, sStart)
                return overlap > overlapTolerance
            }
            if !overlapsStream {
                merged.append(b)
            }
        }

        merged.sort { $0.start < $1.start }
        return merged
    }
}
