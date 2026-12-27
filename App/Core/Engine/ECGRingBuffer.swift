import Foundation
import H10Analysis

/// Thread-safe ring buffer for recent ECG samples (~30 s at 130 Hz).
/// Written on the BLE/analysis queue and read on the main thread for ~30 fps rendering.
final class ECGRingBuffer {
    private let lock = NSLock()
    private var storage: [ECGSample]
    private var head: Int = 0
    private var count: Int = 0
    private let capacity: Int

    init(capacity: Int = 4500) {
        self.capacity = max(1, capacity)
        self.storage = Array(repeating: ECGSample(t: 0, uV: 0), count: max(1, capacity))
    }

    func append(_ samples: [ECGSample]) {
        guard !samples.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }

        // If H10 RTC sync or reconnect pulls timestamps backward, clear stale future samples
        // so the live ECG waveform never folds backward over itself.
        if count > 0 {
            let newestIndex = (head - 1 + capacity) % capacity
            let newestTimestamp = storage[newestIndex].t
            if let firstValid = samples.first(where: { $0.t.isFinite }),
               firstValid.t < newestTimestamp - 0.5 {
                head = 0
                count = 0
            }
        }

        for sample in samples where sample.t.isFinite {
            storage[head] = sample
            head = (head + 1) % capacity
            if count < capacity {
                count += 1
            }
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        head = 0
        count = 0
    }

    /// Returns samples from the last `seconds` relative to the newest sample in the buffer.
    func window(seconds: Double) -> [ECGSample] {
        guard seconds.isFinite && seconds > 0 else { return [] }
        lock.lock()
        defer { lock.unlock() }

        guard count > 0 else { return [] }

        let newestIndex = (head - 1 + capacity) % capacity
        let newestTimestamp = storage[newestIndex].t
        guard newestTimestamp.isFinite else { return [] }
        let cutoff = newestTimestamp - seconds

        var result: [ECGSample] = []
        let estimated = seconds < Double(capacity) ? Int(seconds * 140.0) + 16 : capacity
        result.reserveCapacity(min(count, max(0, estimated)))

        for step in 0..<count {
            let idx = (newestIndex - step + capacity) % capacity
            let sample = storage[idx]
            if sample.t < cutoff {
                break
            }
            if sample.t <= newestTimestamp {
                result.append(sample)
            }
        }
        result.reverse()
        return result
    }
}
