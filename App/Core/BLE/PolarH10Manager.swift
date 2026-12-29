// Polar BLE SDK wrapper – the ONLY file in the app importing PolarBleSdk.
// Targets PolarBleSdk 8.6.0 (Swift Concurrency: async/await + AsyncThrowingStream; no RxSwift).

import Foundation
import CoreBluetooth
import PolarBleSdk
import H10Analysis

/// Callbacks delivered by `PolarH10Manager` to `AppEngine`.
/// Note: Data callbacks (`onECG`, `onACC`, `onHR`) may fire on background tasks;
/// state callbacks fire on `PolarH10Manager`'s BLE queue (caller hops to MainActor).
struct PolarH10Callbacks {
    var onConnectionStateChange: (ConnectionState) -> Void
    var onDeviceIdentified: (_ id: String, _ name: String) -> Void
    var onBatteryLevel: (Int) -> Void
    var onECG: ([ECGSample]) -> Void
    var onACC: ([ACCSample]) -> Void
    var onHR: (_ hr: Int, _ rrIntervals: [RRInterval], _ contact: Bool) -> Void
    var onECGStatus: (String?) -> Void
    var onActiveStreamsChanged: (_ ecgActive: Bool, _ accActive: Bool) -> Void
    var onExerciseRecordingReady: () -> Void = {}
}

final class PolarH10Manager: NSObject {
    /// Seconds between Unix epoch (1970-01-01) and Polar epoch (2000-01-01).
    private static let polarEpochOffsetSeconds: Double = 946_684_800.0
    private static let restoreIdentifier = "de.jebel.h10sleep.polar-central"

    private let bleQueue = DispatchQueue(label: "de.jebel.h10sleep.ble", qos: .userInitiated)
    private var api: PolarBleApi
    private let callbacks: PolarH10Callbacks

    // Access synchronized on `bleQueue` or via `stateLock`
    private let stateLock = NSLock()
    private var currentDeviceId: String?
    private var currentDeviceName: String?
    private var isConnected: Bool = false
    private var userInitiatedDisconnect: Bool = false
    private var wantsConnection: Bool = false
    private var pendingInitialConnect: Bool = false
    private var autoReconnectAllowed: Bool = false
    private var ecgStreamingEnabled: Bool = false
    private var accStreamingEnabled: Bool = false

    // Active streaming/scanning tasks (all read/write synchronized via `stateLock` + `streamGeneration`)
    private var scanTask: Task<Void, Never>?
    private var connectWatchdogTask: Task<Void, Never>?
    private var pmdSetupTask: Task<Void, Never>?
    private var ecgTask: Task<Void, Never>?
    private var accTask: Task<Void, Never>?
    private var hrTask: Task<Void, Never>?
    private var streamGeneration: UInt64 = 0
    private var ecgHasReceivedData: Bool = false
    private var accHasReceivedData: Bool = false

    // Per-stream clock offset fallback if H10 RTC is not synced to wall-clock time
    private var ecgClockOffset: Double?
    private var accClockOffset: Double?
    private var lastECGPolarSec: Double?
    private var lastACCPolarSec: Double?

    init(callbacks: PolarH10Callbacks) {
        self.callbacks = callbacks
        let features: Set<PolarBleSdkFeature> = [
            .feature_hr,
            .feature_battery_info,
            .feature_device_info,
            .feature_polar_online_streaming,
            .feature_polar_h10_exercise_recording,
            .feature_polar_device_time_setup,
            .feature_polar_file_transfer
        ]
        self.api = PolarBleApiDefaultImpl.polarImplementation(
            bleQueue,
            features: features,
            restoreIdentifier: Self.restoreIdentifier
        )
        super.init()

        api.observer = self
        api.powerStateObserver = self
        api.deviceInfoObserver = self
        api.deviceFeaturesObserver = self
        api.automaticReconnection = false
        api.polarFilter(true)
    }

    deinit {
        cancelAllTasks()
    }

    // MARK: - Public Control

    /// Checks initial Bluetooth authorization / power state and reports it.
    func reportInitialBluetoothState() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            if let blocked = self.bluetoothBlockedState() {
                self.callbacks.onConnectionStateChange(blocked)
            }
        }
    }

    /// Connect to a known Polar H10 device ID, or scan and connect to the first H10 found.
    func connect(rememberedDeviceId: String?) {
        bleQueue.async { [weak self] in
            guard let self = self else { return }

            let auth = CBManager.authorization
            if auth == .denied || auth == .restricted {
                self.callbacks.onConnectionStateChange(.unauthorized)
                return
            }

            // Record connection intent & remembered device BEFORE checking `isBlePowered`, so when
            // CoreBluetooth transitions `.unknown -> .poweredOn` milliseconds after cold launch,
            // `blePowerOn()` automatically resumes connecting to the remembered H10.
            self.setFlags(wantsConnection: true, userInitiatedDisconnect: false)
            self.setPendingInitialConnect(true)
            self.api.automaticReconnection = self.getAutoReconnectAllowed()
            if let deviceId = rememberedDeviceId, !deviceId.isEmpty {
                self.setCurrentDevice(id: deviceId, name: self.getCurrentDeviceName())
            }

            if !self.api.isBlePowered {
                self.callbacks.onConnectionStateChange(.bluetoothOff)
                return
            }

            if let deviceId = rememberedDeviceId, !deviceId.isEmpty {
                self.callbacks.onConnectionStateChange(.connecting)
                do {
                    try self.api.connectToDevice(deviceId)
                    self.startConnectWatchdog(timeoutSeconds: 20.0)
                } catch {
                    self.startScanningForH10()
                }
            } else {
                self.startScanningForH10()
            }
        }
    }

    func disconnect() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.setFlags(wantsConnection: false, userInitiatedDisconnect: true)
            self.setPendingInitialConnect(false)
            self.api.automaticReconnection = false
            self.cancelAllTasks()

            if let deviceId = self.getCurrentDeviceId() {
                try? self.api.disconnectFromDevice(deviceId)
            }
            self.setConnected(false)
            self.resetClockOffsets()
            self.callbacks.onConnectionStateChange(.idle)
        }
    }

    func forgetDevice() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.setFlags(wantsConnection: false, userInitiatedDisconnect: true)
            self.setPendingInitialConnect(false)
            self.api.automaticReconnection = false
            self.cancelAllTasks()

            if let deviceId = self.getCurrentDeviceId() {
                try? self.api.disconnectFromDevice(deviceId)
            }
            self.setCurrentDevice(id: nil, name: nil)
            self.setConnected(false)
            self.resetClockOffsets()
            self.callbacks.onConnectionStateChange(.idle)
        }
    }

    /// Controls whether CoreBluetooth/Polar SDK should automatically reconnect after unexpected drops.
    /// Should only be `true` during an active sleep or workout session so an idle H10 is never held awake.
    func setAutoReconnectAllowed(_ allowed: Bool) {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            self.setAutoReconnectAllowedFlag(allowed)
            self.api.automaticReconnection = allowed && self.getWantsConnection() && !self.getUserInitiatedDisconnect()
        }
    }

    /// Enables or disables 130 Hz ECG (+ 25 Hz ACC) PMD streaming on the H10.
    /// When disabled, ECG stops; 25 Hz ACC continues only if `accStreamingEnabled` is active (e.g. sleep movement tracking).
    func setECGStreamingEnabled(_ enabled: Bool) {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            let changed = (self.getECGStreamingEnabled() != enabled)
            self.setECGStreamingEnabledFlag(enabled)
            if changed || !self.hasActivePMDTasks() {
                self.reconcilePMDStreamsOnBleQueue()
            }
        }
    }

    /// Enables or disables standalone 25 Hz ACC streaming (used during 1 Hz sleep sessions for movement & sleep position
    /// without turning on the high-drain 130 Hz ECG stream).
    func setACCStreamingEnabled(_ enabled: Bool) {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            let changed = (self.getACCStreamingEnabled() != enabled)
            self.setACCStreamingEnabledFlag(enabled)
            // When 130 Hz ECG is active, ACC is already bundled with it; only reconcile when ECG is off or ACC changed.
            if changed && !self.getECGStreamingEnabled() {
                self.reconcilePMDStreamsOnBleQueue()
            }
        }
    }

    private func reconcilePMDStreamsOnBleQueue() {
        let wantECG = getECGStreamingEnabled()
        let wantACC = wantECG || getACCStreamingEnabled()

        if !wantACC {
            cancelPMDTasks()
            setECGHasReceivedData(false)
            setACCHasReceivedData(false)
            notifyActiveStreamsChanged()
            resetClockOffsets()
            if getConnected() {
                callbacks.onECGStatus("Stromsparmodus aktiv (1 Hz HR/RR)")
            } else {
                callbacks.onECGStatus(nil)
            }
            return
        }

        if getConnected(),
           let deviceId = getCurrentDeviceId(),
           api.isFeatureReady(deviceId, feature: .feature_polar_online_streaming) {
            startECGAndACCStreams(deviceId: deviceId)
        }
    }

    /// Queries the latest battery level from the Battery Service if connected.
    func refreshBatteryLevel() {
        bleQueue.async { [weak self] in
            guard let self = self else { return }
            guard self.getConnected(),
                  let deviceId = self.getCurrentDeviceId(),
                  self.api.isFeatureReady(deviceId, feature: .feature_battery_info) else {
                return
            }
            if let level = try? self.api.getBatteryLevel(identifier: deviceId), level >= 0 {
                self.callbacks.onBatteryLevel(level)
            }
        }
    }

    // MARK: - H10 Offline RR Backup Recording

    /// Best-effort start of H10 internal RR recording.
    /// Clears any stale recording first because H10 stores only one exercise at a time.
    func startH10RRRecording(exerciseId: String) async -> Bool {
        guard let deviceId = getCurrentDeviceId(), getConnected() else { return false }
        guard api.isFeatureReady(deviceId, feature: .feature_polar_h10_exercise_recording) else {
            return false
        }

        let sanitizedId = String(exerciseId.prefix(64))

        do {
            let status = try await api.requestRecordingStatus(deviceId)
            // Preserve an ongoing recording that already belongs to this active night instead of wiping it on reconnect.
            if status.ongoing {
                if status.entryId == sanitizedId {
                    return true
                }
                try? await api.stopRecording(deviceId)
            }

            var existingEntries: [PolarExerciseEntry] = []
            do {
                for try await entry in api.listExercises(deviceId) {
                    existingEntries.append(entry)
                }
            } catch {
                // Ignore listing errors when no exercises exist
            }
            // If an offline backup for this exact night is already stored on the H10, keep it intact.
            if existingEntries.contains(where: { $0.entryId == sanitizedId }) {
                return true
            }
            for entry in existingEntries {
                try? await api.removeExercise(deviceId, entry: entry)
            }

            try await api.startRecording(
                deviceId,
                exerciseId: sanitizedId,
                interval: .interval_1s,
                sampleType: .rr
            )
            return true
        } catch {
            return false
        }
    }

    /// Stops H10 internal RR recording, fetches stored RR intervals with absolute timestamps,
    /// and removes the exercise from H10 memory. Returns empty array if unavailable.
    func stopAndFetchH10RRRecording(
        expectedExerciseId: String?,
        sessionStartDate: Date
    ) async -> [RRInterval] {
        guard let deviceId = getCurrentDeviceId(), getConnected() else { return [] }
        guard api.isFeatureReady(deviceId, feature: .feature_polar_h10_exercise_recording) else {
            return []
        }

        // Stop recording only if still ongoing
        if let status = try? await api.requestRecordingStatus(deviceId), status.ongoing {
            try? await api.stopRecording(deviceId)
        }

        // List stored exercises
        var entries: [PolarExerciseEntry] = []
        do {
            for try await entry in api.listExercises(deviceId) {
                entries.append(entry)
            }
        } catch {
            return []
        }

        guard !entries.isEmpty else { return [] }

        let matchedEntry: PolarExerciseEntry?
        if let expected = expectedExerciseId,
           let byID = entries.first(where: { $0.entryId == expected }) {
            matchedEntry = byID
        } else {
            // Only fall back to an entry whose timestamp is plausibly within ±30 min of session start
            matchedEntry = entries.first(where: {
                abs($0.date.timeIntervalSince(sessionStartDate)) <= 1800.0
            })
        }
        guard let targetEntry = matchedEntry else { return [] }

        do {
            let exerciseData = try await api.fetchExercise(deviceId, entry: targetEntry)
            try? await api.removeExercise(deviceId, entry: targetEntry)

            return convertExerciseToRR(
                exerciseData: exerciseData,
                entryDate: targetEntry.date,
                sessionStartDate: sessionStartDate
            )
        } catch {
            return []
        }
    }

    /// Stops and deletes any ongoing/stored H10 internal RR recording without downloading it
    /// (used when live stream coverage is already complete to avoid a 20–40 s BLE transfer).
    func stopAndDiscardH10RRRecording(expectedExerciseId: String?) async {
        guard let deviceId = getCurrentDeviceId(), getConnected() else { return }
        guard api.isFeatureReady(deviceId, feature: .feature_polar_h10_exercise_recording) else {
            return
        }
        try? await api.stopRecording(deviceId)
        do {
            for try await entry in api.listExercises(deviceId) {
                if expectedExerciseId == nil || entry.entryId == expectedExerciseId {
                    try? await api.removeExercise(deviceId, entry: entry)
                }
            }
        } catch {
            // Best-effort cleanup
        }
    }

    /// Checks whether an orphaned internal flash recording is still running on the H10
    /// (e.g. if the strap was removed before tapping "Aufwachen") and stops it immediately.
    /// An unstopped H10 internal recording prevents deep sleep and drains a CR2025 in ~30 hours.
    @discardableResult
    func stopOrphanedH10RecordingIfAny() async -> Bool {
        guard let deviceId = getCurrentDeviceId(), getConnected() else { return false }
        guard api.isFeatureReady(deviceId, feature: .feature_polar_h10_exercise_recording) else {
            return false
        }
        do {
            let status = try await api.requestRecordingStatus(deviceId)
            if status.ongoing {
                try? await api.stopRecording(deviceId)
                do {
                    for try await entry in api.listExercises(deviceId) {
                        try? await api.removeExercise(deviceId, entry: entry)
                    }
                } catch {
                    // Best-effort cleanup
                }
                return true
            }
        } catch {
            // Best-effort status check
        }
        return false
    }

    // MARK: - Private Scanning & Streaming

    private func startScanningForH10() {
        setScanTask(nil)
        callbacks.onConnectionStateChange(.scanning)

        let task = Task { [weak self] in
            guard let self = self else { return }
            var initiatedConnect = false
            do {
                for try await device in self.api.searchForDevice(withNameContaining: "Polar") {
                    if Task.isCancelled { break }
                    let upperName = device.name.uppercased()
                    let isH10 = upperName.contains("H10")
                    if isH10 && device.connectable {
                        self.setCurrentDevice(id: device.deviceId, name: device.name)
                        self.callbacks.onDeviceIdentified(device.deviceId, device.name)
                        self.callbacks.onConnectionStateChange(.connecting)
                        try self.api.connectToDevice(device.deviceId)
                        self.startConnectWatchdog(timeoutSeconds: 20.0)
                        initiatedConnect = true
                        break
                    }
                }
                if !initiatedConnect && !Task.isCancelled && !self.getConnected() {
                    self.callbacks.onConnectionStateChange(.idle)
                }
            } catch {
                if !Task.isCancelled {
                    if let blocked = self.bluetoothBlockedState() {
                        self.callbacks.onConnectionStateChange(blocked)
                    } else {
                        self.callbacks.onConnectionStateChange(.idle)
                    }
                }
            }
        }
        setScanTask(task)
    }

    private func startHRStream(deviceId: String) {
        let task = Task { [weak self] in
            guard let self = self else { return }
            var lastRRTimestamp: Double?
            while !Task.isCancelled && self.getConnected() {
                do {
                    for try await hrData in self.api.startHrStreaming(deviceId) {
                        if Task.isCancelled { break }
                        let now = Date().timeIntervalSince1970
                        for sample in hrData {
                            let hr = Int(sample.hr)
                            var intervals: [RRInterval] = []
                            if sample.rrAvailable && !sample.rrsMs.isEmpty {
                                let totalSec = sample.rrsMs.reduce(0.0) { $0 + Double($1) / 1000.0 }
                                var cursor = now - totalSec
                                // Keep RR timestamps strictly monotonic across BLE packet jitter;
                                // reset cursor cleanly after real gaps (> 5 s) or clock jumps.
                                if let prev = lastRRTimestamp, cursor < prev, (prev - cursor) <= 5.0 {
                                    cursor = prev
                                }
                                intervals.reserveCapacity(sample.rrsMs.count)
                                for rrMs in sample.rrsMs where rrMs > 0 {
                                    let ms = Double(rrMs)
                                    cursor += ms / 1000.0
                                    intervals.append(RRInterval(t: cursor, ms: ms))
                                }
                                if let last = intervals.last {
                                    lastRRTimestamp = last.t
                                }
                            }
                            let contact = sample.contactStatusSupported ? sample.contactStatus : true
                            self.callbacks.onHR(hr, intervals, contact)
                        }
                    }
                } catch {
                    // Stream interrupted (e.g. BLE hiccup or concurrent app subscription)
                }
                if Task.isCancelled || !self.getConnected() { break }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
        setHRTask(task)
    }

    private func startECGAndACCStreams(deviceId: String) {
        let generation = cancelPMDTasks()
        setECGHasReceivedData(false)
        setACCHasReceivedData(false)
        notifyActiveStreamsChanged()

        let wantECG = getECGStreamingEnabled()
        let wantACC = wantECG || getACCStreamingEnabled()

        guard wantACC else {
            callbacks.onECGStatus("Stromsparmodus aktiv (1 Hz HR/RR)")
            return
        }

        if !wantECG {
            // Standalone 25 Hz ACC (e.g. sleep movement & position tracking in 1 Hz HR/RR mode):
            // skips 130 Hz ECG (~1.25 mA saved) and starts only ACC (~0.35 mA).
            callbacks.onECGStatus("Stromsparmodus (1 Hz HR/RR + 25 Hz Bewegung)")
            let setupTask = Task { [weak self] in
                guard let self = self else { return }
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard self.isPMDGenerationValid(generation) else { return }
                await self.startACCStreamSequentially(deviceId: deviceId, generation: generation)
                self.clearPMDSetupTaskIfGenerationMatches(generation)
            }
            setPMDSetupTask(setupTask, generation: generation)
            return
        }

        callbacks.onECGStatus("EKG-Stream wird gestartet…")

        let setupTask = Task { [weak self] in
            guard let self = self else { return }

            // Let GATT discovery and device time sync settle before sending PMD control-point commands.
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard self.isPMDGenerationValid(generation) else { return }

            // Polar H10 shares one PMD control point for ECG and ACC: start ECG first,
            // wait until it is running, and only then request & start ACC.
            let maxAttempts = 4
            var lastErrorText: String?

            for attempt in 1...maxAttempts {
                guard self.isPMDGenerationValid(generation) else { return }
                if attempt > 1 {
                    self.callbacks.onECGStatus("EKG-Stream wird neu gestartet (\(attempt)/\(maxAttempts))…")
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard self.isPMDGenerationValid(generation) else { return }
                }

                do {
                    let available = try await self.api.requestStreamSettings(deviceId, feature: .ecg)
                    let chosen = available.maxSettings()
                    guard self.isPMDGenerationValid(generation) else { return }

                    self.startECGStreamTask(deviceId: deviceId, settings: chosen, generation: generation)

                    // Wait up to 2.5 s for the first ECG packet before starting ACC
                    for _ in 0..<25 {
                        guard self.isPMDGenerationValid(generation) else { return }
                        if self.getECGHasReceivedData() { break }
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }

                    if self.getECGHasReceivedData() {
                        lastErrorText = nil
                        break
                    } else {
                        // Cancel timed-out ECG subscription before retrying on the shared PMD control point
                        self.cancelECGTaskIfGenerationMatches(generation)
                    }
                } catch {
                    lastErrorText = error.localizedDescription
                }
            }

            if !self.getECGHasReceivedData() {
                self.cancelECGTaskIfGenerationMatches(generation)
                if self.isPMDGenerationValid(generation) {
                    if let err = lastErrorText {
                        self.callbacks.onECGStatus("EKG-Fehler: \(err)")
                    } else {
                        self.callbacks.onECGStatus("EKG-Stream: Zeitüberschreitung – bitte Gurt prüfen")
                    }
                }
            } else if self.isPMDGenerationValid(generation) {
                await self.startACCStreamSequentially(deviceId: deviceId, generation: generation)
            }

            self.clearPMDSetupTaskIfGenerationMatches(generation)
        }
        setPMDSetupTask(setupTask, generation: generation)
    }

    private func startECGStreamTask(deviceId: String, settings: PolarSensorSetting, generation: UInt64) {
        let task = Task { [weak self] in
            guard let self = self else { return }
            var endedUnexpectedly = false
            do {
                for try await ecgData in self.api.startEcgStreaming(deviceId, settings: settings) {
                    if Task.isCancelled || !self.isPMDGenerationValid(generation) { break }
                    guard !ecgData.isEmpty else { continue }
                    if !self.getECGHasReceivedData() {
                        self.setECGHasReceivedData(true)
                        self.notifyActiveStreamsChanged()
                        self.callbacks.onECGStatus(nil)
                    }
                    let converted = self.convertECGSamples(ecgData)
                    if !converted.isEmpty {
                        self.callbacks.onECG(converted)
                    }
                }
                if !Task.isCancelled && self.isPMDGenerationValid(generation) {
                    endedUnexpectedly = true
                }
            } catch {
                if !Task.isCancelled && self.isPMDGenerationValid(generation) {
                    endedUnexpectedly = true
                    self.callbacks.onECGStatus("EKG-Stream unterbrochen – wird neu gestartet…")
                }
            }

            if endedUnexpectedly {
                self.setECGHasReceivedData(false)
                self.notifyActiveStreamsChanged()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if !Task.isCancelled && self.isPMDGenerationValid(generation) {
                    self.bleQueue.async { [weak self] in
                        guard let self = self, self.isPMDGenerationValid(generation) else { return }
                        if !self.hasActivePMDSetupTask() {
                            self.startECGAndACCStreams(deviceId: deviceId)
                        }
                    }
                }
            }
        }
        setECGTask(task, generation: generation)
    }

    private func startACCStreamSequentially(deviceId: String, generation: UInt64) async {
        for attempt in 1...2 {
            guard isPMDGenerationValid(generation) else { return }
            if attempt > 1 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard isPMDGenerationValid(generation) else { return }
            }
            do {
                let available = try await api.requestStreamSettings(deviceId, feature: .acc)
                let chosen = Self.selectSettings(from: available, preferredRate: 25, preferredRange: 2)
                guard isPMDGenerationValid(generation) else { return }

                let task = Task { [weak self] in
                    guard let self = self else { return }
                    defer {
                        if self.getACCHasReceivedData() {
                            self.setACCHasReceivedData(false)
                            self.notifyActiveStreamsChanged()
                        }
                    }
                    var endedUnexpectedly = false
                    do {
                        for try await accData in self.api.startAccStreaming(deviceId, settings: chosen) {
                            if Task.isCancelled || !self.isPMDGenerationValid(generation) { break }
                            guard !accData.isEmpty else { continue }
                            if !self.getACCHasReceivedData() {
                                self.setACCHasReceivedData(true)
                                self.notifyActiveStreamsChanged()
                            }
                            let converted = self.convertACCSamples(accData)
                            if !converted.isEmpty {
                                self.callbacks.onACC(converted)
                            }
                        }
                        if !Task.isCancelled && self.isPMDGenerationValid(generation) {
                            endedUnexpectedly = true
                        }
                    } catch {
                        if !Task.isCancelled && self.isPMDGenerationValid(generation) {
                            endedUnexpectedly = true
                        }
                    }

                    // Auto-recover ACC stream in both 1 Hz and 130 Hz modes without disturbing an active ECG stream
                    if endedUnexpectedly && (self.getACCStreamingEnabled() || self.getECGStreamingEnabled()) {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if !Task.isCancelled && self.isPMDGenerationValid(generation) {
                            await self.startACCStreamSequentially(deviceId: deviceId, generation: generation)
                        }
                    }
                }
                setACCTask(task, generation: generation)
                return
            } catch {
                // Retry once if PMD was briefly busy
            }
        }
        if isPMDGenerationValid(generation) {
            callbacks.onECGStatus("Bewegungssensor (ACC) konnte nicht gestartet werden.")
        }
    }

    private func syncDeviceTime(deviceId: String) {
        Task { [weak self] in
            guard let self = self else { return }
            try? await self.api.setLocalTime(deviceId, time: Date(), zone: .current)
        }
    }

    // MARK: - Settings & Timestamp Conversion

    private static func selectSettings(
        from available: PolarSensorSetting,
        preferredRate: UInt32?,
        preferredRange: UInt32?
    ) -> PolarSensorSetting {
        var selected: [PolarSensorSetting.SettingType: UInt32] = [:]

        for (type, values) in available.settings {
            let valid = values.filter { $0 > 0 }
            guard !valid.isEmpty else { continue }

            switch type {
            case .sampleRate:
                if let target = preferredRate {
                    selected[type] = closestValue(in: valid, to: target)
                } else if let maxVal = valid.max() {
                    selected[type] = maxVal
                }
            case .range:
                if let target = preferredRange {
                    selected[type] = closestValue(in: valid, to: target)
                } else if let maxVal = valid.max() {
                    selected[type] = maxVal
                }
            default:
                if let maxVal = valid.max() {
                    selected[type] = maxVal
                }
            }
        }

        if let custom = try? PolarSensorSetting(selected), !selected.isEmpty {
            return custom
        }
        return available.maxSettings()
    }

    private static func closestValue(in values: Set<UInt32>, to target: UInt32) -> UInt32 {
        values.min { a, b in
            let distA = a >= target ? a - target : target - a
            let distB = b >= target ? b - target : target - b
            if distA == distB {
                return a < b
            }
            return distA < distB
        } ?? target
    }

    private func convertECGSamples(_ raw: PolarEcgData) -> [ECGSample] {
        let nowUnix = Date().timeIntervalSince1970
        let lastPolarSec = Double(raw[raw.count - 1].timeStamp) / 1_000_000_000.0 + Self.polarEpochOffsetSeconds
        let offset = resolveClockOffset(isECG: true, polarSec: lastPolarSec, nowUnix: nowUnix)

        var out: [ECGSample] = []
        out.reserveCapacity(raw.count)
        for item in raw {
            let t = Double(item.timeStamp) / 1_000_000_000.0 + Self.polarEpochOffsetSeconds + offset
            out.append(ECGSample(t: t, uV: item.voltage))
        }
        return out
    }

    private func convertACCSamples(_ raw: PolarAccData) -> [ACCSample] {
        let nowUnix = Date().timeIntervalSince1970
        let lastPolarSec = Double(raw[raw.count - 1].timeStamp) / 1_000_000_000.0 + Self.polarEpochOffsetSeconds
        let offset = resolveClockOffset(isECG: false, polarSec: lastPolarSec, nowUnix: nowUnix)

        var out: [ACCSample] = []
        out.reserveCapacity(raw.count)
        for item in raw {
            let t = Double(item.timeStamp) / 1_000_000_000.0 + Self.polarEpochOffsetSeconds + offset
            out.append(ACCSample(t: t, x: item.x, y: item.y, z: item.z))
        }
        return out
    }

    /// Polar PMD timestamps are ns since 2000-01-01. If the H10 clock matches wall-clock time
    /// (within 24 h), offset is 0. Otherwise we anchor the monotonic Polar clock to Unix wall time
    /// on stream start (or after a > 5 s jump) so sample spacing stays hardware-exact while dates are valid.
    private func resolveClockOffset(isECG: Bool, polarSec: Double, nowUnix: Double) -> Double {
        stateLock.lock()
        defer { stateLock.unlock() }

        let diff = abs(nowUnix - polarSec)
        if diff < 5.0 {
            if isECG {
                ecgClockOffset = 0.0
                lastECGPolarSec = polarSec
            } else {
                accClockOffset = 0.0
                lastACCPolarSec = polarSec
            }
            return 0.0
        }

        let existing = isECG ? ecgClockOffset : accClockOffset
        let prev = isECG ? lastECGPolarSec : lastACCPolarSec
        if let existingOffset = existing, let prevPolar = prev {
            let delta = polarSec - prevPolar
            if delta >= 0 && delta < 5.0 {
                if isECG {
                    lastECGPolarSec = polarSec
                } else {
                    lastACCPolarSec = polarSec
                }
                return existingOffset
            }
        }

        let newOffset = nowUnix - polarSec
        if isECG {
            ecgClockOffset = newOffset
            lastECGPolarSec = polarSec
        } else {
            accClockOffset = newOffset
            lastACCPolarSec = polarSec
        }
        return newOffset
    }

    private func convertExerciseToRR(
        exerciseData: PolarExerciseData,
        entryDate: Date,
        sessionStartDate: Date
    ) -> [RRInterval] {
        let baseTimestamp: Timestamp
        if entryDate.timeIntervalSince1970 > 1_600_000_000 {
            baseTimestamp = entryDate.timeIntervalSince1970
        } else {
            baseTimestamp = sessionStartDate.timeIntervalSince1970
        }

        var cursor = baseTimestamp
        var intervals: [RRInterval] = []
        intervals.reserveCapacity(exerciseData.samples.count)

        for rawMs in exerciseData.samples {
            let ms = Double(rawMs)
            if ms >= 200.0 && ms <= 4000.0 {
                cursor += ms / 1000.0
                intervals.append(RRInterval(t: cursor, ms: ms))
            } else if ms > 4000.0 && ms <= 30_000.0 {
                // Preserve wall-clock timeline alignment across brief contact-loss gaps without emitting a fake beat
                cursor += ms / 1000.0
            }
        }
        return intervals
    }

    // MARK: - Helpers

    private func bluetoothBlockedState() -> ConnectionState? {
        let auth = CBManager.authorization
        if auth == .denied || auth == .restricted {
            return .unauthorized
        }
        if !api.isBlePowered {
            return .bluetoothOff
        }
        return nil
    }

    @discardableResult
    private func cancelPMDTasks() -> UInt64 {
        stateLock.lock()
        streamGeneration &+= 1
        let gen = streamGeneration
        let oldSetup = pmdSetupTask
        let oldECG = ecgTask
        let oldACC = accTask
        pmdSetupTask = nil
        ecgTask = nil
        accTask = nil
        stateLock.unlock()
        oldSetup?.cancel()
        oldECG?.cancel()
        oldACC?.cancel()
        return gen
    }

    private func cancelAllTasks() {
        stateLock.lock()
        streamGeneration &+= 1
        let oldScan = scanTask
        let oldWatchdog = connectWatchdogTask
        let oldSetup = pmdSetupTask
        let oldECG = ecgTask
        let oldACC = accTask
        let oldHR = hrTask
        scanTask = nil
        connectWatchdogTask = nil
        pmdSetupTask = nil
        ecgTask = nil
        accTask = nil
        hrTask = nil
        ecgHasReceivedData = false
        accHasReceivedData = false
        stateLock.unlock()

        oldScan?.cancel()
        oldWatchdog?.cancel()
        oldSetup?.cancel()
        oldECG?.cancel()
        oldACC?.cancel()
        oldHR?.cancel()
        notifyActiveStreamsChanged()
    }

    private func startConnectWatchdog(timeoutSeconds: TimeInterval) {
        setConnectWatchdogTask(nil)
        let ns = UInt64(max(1.0, timeoutSeconds) * 1_000_000_000)
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: ns)
            guard !Task.isCancelled, let self = self else { return }
            guard !self.getConnected(), self.getWantsConnection(), !self.getUserInitiatedDisconnect() else { return }
            self.bleQueue.async { [weak self] in
                guard let self = self, !self.getConnected() else { return }
                if let deviceId = self.getCurrentDeviceId() {
                    try? self.api.disconnectFromDevice(deviceId)
                }
                self.setFlags(wantsConnection: false, userInitiatedDisconnect: false)
                self.setPendingInitialConnect(false)
                self.callbacks.onECGStatus("Verbindungs-Zeitüberschreitung (20 s) – bitte erneut versuchen.")
                self.callbacks.onConnectionStateChange(.idle)
            }
        }
        setConnectWatchdogTask(task)
    }

    private func setConnectWatchdogTask(_ task: Task<Void, Never>?) {
        stateLock.lock()
        let old = connectWatchdogTask
        connectWatchdogTask = task
        stateLock.unlock()
        old?.cancel()
    }

    private func setScanTask(_ task: Task<Void, Never>?) {
        stateLock.lock()
        let old = scanTask
        scanTask = task
        stateLock.unlock()
        old?.cancel()
    }

    private func setHRTask(_ task: Task<Void, Never>?) {
        stateLock.lock()
        let old = hrTask
        hrTask = task
        stateLock.unlock()
        old?.cancel()
    }

    private func setPMDSetupTask(_ task: Task<Void, Never>, generation: UInt64) {
        stateLock.lock()
        let valid = (streamGeneration == generation && isConnected && (ecgStreamingEnabled || accStreamingEnabled))
        let old = valid ? pmdSetupTask : nil
        if valid { pmdSetupTask = task }
        stateLock.unlock()
        old?.cancel()
        if !valid { task.cancel() }
    }

    private func clearPMDSetupTaskIfGenerationMatches(_ generation: UInt64) {
        stateLock.lock()
        if streamGeneration == generation {
            pmdSetupTask = nil
        }
        stateLock.unlock()
    }

    private func setECGTask(_ task: Task<Void, Never>, generation: UInt64) {
        stateLock.lock()
        let valid = (streamGeneration == generation && isConnected && ecgStreamingEnabled)
        let old = valid ? ecgTask : nil
        if valid { ecgTask = task }
        stateLock.unlock()
        old?.cancel()
        if !valid { task.cancel() }
    }

    private func cancelECGTaskIfGenerationMatches(_ generation: UInt64) {
        stateLock.lock()
        let old = (streamGeneration == generation) ? ecgTask : nil
        if streamGeneration == generation { ecgTask = nil }
        stateLock.unlock()
        old?.cancel()
    }

    private func setACCTask(_ task: Task<Void, Never>, generation: UInt64) {
        stateLock.lock()
        let valid = (streamGeneration == generation && isConnected && (ecgStreamingEnabled || accStreamingEnabled))
        let old = valid ? accTask : nil
        if valid { accTask = task }
        stateLock.unlock()
        old?.cancel()
        if !valid { task.cancel() }
    }

    private func isPMDGenerationValid(_ generation: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return streamGeneration == generation && isConnected && (ecgStreamingEnabled || accStreamingEnabled)
    }

    private func hasActivePMDTasks() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pmdSetupTask != nil || ecgTask != nil || accTask != nil
    }

    private func hasActivePMDSetupTask() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pmdSetupTask != nil
    }

    private func setECGHasReceivedData(_ value: Bool) {
        stateLock.lock()
        ecgHasReceivedData = value
        stateLock.unlock()
    }

    private func getECGHasReceivedData() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ecgHasReceivedData
    }

    private func setACCHasReceivedData(_ value: Bool) {
        stateLock.lock()
        accHasReceivedData = value
        stateLock.unlock()
    }

    private func getACCHasReceivedData() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return accHasReceivedData
    }

    private func notifyActiveStreamsChanged() {
        callbacks.onActiveStreamsChanged(getECGHasReceivedData(), getACCHasReceivedData())
    }

    private func resetClockOffsets() {
        stateLock.lock()
        ecgClockOffset = nil
        accClockOffset = nil
        lastECGPolarSec = nil
        lastACCPolarSec = nil
        stateLock.unlock()
    }

    private func setCurrentDevice(id: String?, name: String?) {
        stateLock.lock()
        currentDeviceId = id
        currentDeviceName = name
        stateLock.unlock()
    }

    private func getCurrentDeviceId() -> String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return currentDeviceId
    }

    private func getCurrentDeviceName() -> String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return currentDeviceName
    }

    private func setConnected(_ value: Bool) {
        stateLock.lock()
        isConnected = value
        stateLock.unlock()
    }

    private func getConnected() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return isConnected
    }

    private func setFlags(wantsConnection: Bool, userInitiatedDisconnect: Bool) {
        stateLock.lock()
        self.wantsConnection = wantsConnection
        self.userInitiatedDisconnect = userInitiatedDisconnect
        stateLock.unlock()
    }

    private func shouldReconnect() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return wantsConnection && !userInitiatedDisconnect && autoReconnectAllowed
    }

    private func getWantsConnection() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return wantsConnection
    }

    private func getUserInitiatedDisconnect() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return userInitiatedDisconnect
    }

    private func setPendingInitialConnect(_ value: Bool) {
        stateLock.lock()
        pendingInitialConnect = value
        stateLock.unlock()
    }

    private func consumePendingInitialConnect() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        let pending = pendingInitialConnect && wantsConnection && !userInitiatedDisconnect
        pendingInitialConnect = false
        return pending
    }

    private func setAutoReconnectAllowedFlag(_ allowed: Bool) {
        stateLock.lock()
        autoReconnectAllowed = allowed
        stateLock.unlock()
    }

    private func getAutoReconnectAllowed() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return autoReconnectAllowed
    }

    private func setECGStreamingEnabledFlag(_ enabled: Bool) {
        stateLock.lock()
        ecgStreamingEnabled = enabled
        stateLock.unlock()
    }

    private func getECGStreamingEnabled() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ecgStreamingEnabled
    }

    private func setACCStreamingEnabledFlag(_ enabled: Bool) {
        stateLock.lock()
        accStreamingEnabled = enabled
        stateLock.unlock()
    }

    private func getACCStreamingEnabled() -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return accStreamingEnabled
    }
}

// MARK: - PolarBleApiObserver

extension PolarH10Manager: PolarBleApiObserver {
    func deviceConnecting(_ identifier: PolarDeviceInfo) {
        let wasKnownDevice = (getCurrentDeviceId() == identifier.deviceId)
        setCurrentDevice(id: identifier.deviceId, name: identifier.name)
        callbacks.onDeviceIdentified(identifier.deviceId, identifier.name)
        let state: ConnectionState = (shouldReconnect() && wasKnownDevice) ? .reconnecting : .connecting
        callbacks.onConnectionStateChange(state)
    }

    func deviceConnected(_ identifier: PolarDeviceInfo) {
        setScanTask(nil)
        setConnectWatchdogTask(nil)
        setPendingInitialConnect(false)
        setFlags(wantsConnection: true, userInitiatedDisconnect: false)
        api.automaticReconnection = getAutoReconnectAllowed()
        setCurrentDevice(id: identifier.deviceId, name: identifier.name)
        setConnected(true)
        resetClockOffsets()
        callbacks.onDeviceIdentified(identifier.deviceId, identifier.name)
        callbacks.onConnectionStateChange(.connected)

        if api.isFeatureReady(identifier.deviceId, feature: .feature_polar_online_streaming), !hasActivePMDSetupTask() {
            startECGAndACCStreams(deviceId: identifier.deviceId)
        }
    }

    func deviceDisconnected(_ identifier: PolarDeviceInfo, info: PolarBleDisconnectInfo) {
        cancelPMDTasks()
        setHRTask(nil)
        setECGHasReceivedData(false)
        setACCHasReceivedData(false)
        notifyActiveStreamsChanged()
        callbacks.onECGStatus(nil)
        setConnected(false)
        resetClockOffsets()

        if let blocked = bluetoothBlockedState() {
            callbacks.onConnectionStateChange(blocked)
            return
        }

        if info.recoveryAction == .removePairingAndPairAgain {
            callbacks.onConnectionStateChange(.idle)
            return
        }

        if shouldReconnect() {
            callbacks.onConnectionStateChange(.reconnecting)
        } else {
            api.automaticReconnection = false
            setFlags(wantsConnection: false, userInitiatedDisconnect: false)
            callbacks.onConnectionStateChange(.idle)
        }
    }
}

// MARK: - PolarBleApiPowerStateObserver

extension PolarH10Manager: PolarBleApiPowerStateObserver {
    func blePowerOn() {
        let auth = CBManager.authorization
        if auth == .denied || auth == .restricted {
            callbacks.onConnectionStateChange(.unauthorized)
            return
        }
        if shouldReconnect() || consumePendingInitialConnect() {
            if let deviceId = getCurrentDeviceId(), !deviceId.isEmpty {
                callbacks.onConnectionStateChange(shouldReconnect() ? .reconnecting : .connecting)
                do {
                    try api.connectToDevice(deviceId)
                    // Never arm the 20 s abort watchdog during an active night/workout reconnect session
                    if !shouldReconnect() {
                        startConnectWatchdog(timeoutSeconds: 20.0)
                    }
                } catch {
                    startScanningForH10()
                }
            } else {
                startScanningForH10()
            }
        } else if !getConnected() {
            callbacks.onConnectionStateChange(.idle)
        }
    }

    func blePowerOff() {
        cancelAllTasks()
        setConnected(false)
        resetClockOffsets()
        let auth = CBManager.authorization
        if auth == .denied || auth == .restricted {
            callbacks.onConnectionStateChange(.unauthorized)
        } else {
            callbacks.onConnectionStateChange(.bluetoothOff)
        }
    }
}

// MARK: - PolarBleApiDeviceInfoObserver

extension PolarH10Manager: PolarBleApiDeviceInfoObserver {
    func batteryLevelReceived(_ identifier: String, batteryLevel: UInt) {
        callbacks.onBatteryLevel(Int(batteryLevel))
    }

    func batteryChargingStatusReceived(_ identifier: String, chargingStatus: BleBasClient.ChargeState) {
        // Not used for H10 (coin cell CR2025)
    }

    func disInformationReceived(_ identifier: String, uuid: CBUUID, value: String) {
        // Optional DIS metadata
    }

    func disInformationReceivedWithKeysAsStrings(_ identifier: String, key: String, value: String) {
        // Optional DIS metadata
    }
}

// MARK: - PolarBleApiDeviceFeaturesObserver

extension PolarH10Manager: PolarBleApiDeviceFeaturesObserver {
    func bleSdkFeatureReady(_ identifier: String, feature: PolarBleSdkFeature) {
        switch feature {
        case .feature_hr:
            startHRStream(deviceId: identifier)
        case .feature_polar_online_streaming:
            if !hasActivePMDTasks() {
                startECGAndACCStreams(deviceId: identifier)
            }
        case .feature_polar_h10_exercise_recording:
            callbacks.onExerciseRecordingReady()
        case .feature_polar_device_time_setup:
            syncDeviceTime(deviceId: identifier)
        case .feature_battery_info:
            if let level = try? api.getBatteryLevel(identifier: identifier), level >= 0 {
                callbacks.onBatteryLevel(level)
            }
        default:
            break
        }
    }
}
