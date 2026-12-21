import Foundation
import Observation
import SwiftData
import UIKit
import H10Analysis

@MainActor
@Observable
final class AppEngine {
    static let shared = AppEngine()

    let modelContainer: ModelContainer

    // MARK: - Verbindung
    private(set) var connection: ConnectionState = .idle
    private(set) var deviceName: String?
    private(set) var deviceId: String?
    private(set) var batteryLevel: Int?
    private(set) var preciseBatteryPercent: Double?
    private(set) var sensorCurrentDrawMA: Double = 0.0
    private(set) var estimatedRemainingHours: Double?
    private(set) var isECGStreamActuallyActive: Bool = false
    private(set) var isACCStreamActuallyActive: Bool = false
    private(set) var isOfflineBackupActive: Bool = false

    // MARK: - Live-Daten (Analyse läuft IMMER, sobald verbunden – auch im Hintergrund)
    private(set) var heartRate: Int?
    private(set) var hrv: HRVMetrics?
    private(set) var signalQuality: SignalQuality = .noContact
    private(set) var respirationRate: Double?
    private(set) var rrHistory: [RRInterval] = []
    private(set) var recentBeats: [Beat] = []
    private(set) var ongoingConditions: Set<RhythmEventType> = []
    private(set) var latestEvent: RhythmEvent?
    private(set) var todayCounts: [RhythmEventType: Int] = [:]
    private(set) var ecgStatusMessage: String?

    // MARK: - Nacht & Sanfter Wecker
    private(set) var activeSession: SleepSessionRecord?
    private(set) var isFinishingSession: Bool = false
    private(set) var isSmartAlarmArmed: Bool = false
    private(set) var smartAlarmTargetDate: Date?
    private(set) var isSmartAlarmRinging: Bool = false
    private(set) var isSmartAlarmSnoozing: Bool = false
    private(set) var smartAlarmSnoozeUntil: Date?
    private(set) var smartAlarmTriggerReason: SmartAlarmTriggerReason?
    private(set) var smartAlarmFadeProgress: Double = 0.0
    private(set) var isSmartAlarmDemoActive: Bool = false

    var smartAlarmConfig: SmartAlarmConfig {
        didSet {
            guard smartAlarmConfig != oldValue else { return }
            persistSmartAlarmConfig(smartAlarmConfig)
            if activeSession != nil {
                if smartAlarmConfig.isEnabled {
                    armSmartAlarm(from: Date())
                } else {
                    disarmSmartAlarm()
                }
            }
        }
    }

    // MARK: - Aktivitäts-Modus (kann nicht gleichzeitig mit Schlaf aktiv sein)
    private(set) var activeActivity: ActivitySessionRecord?
    private(set) var activeActivityDuration: TimeInterval = 0
    private(set) var activeActivityAvgHR: Double?
    private(set) var activeActivityMaxHR: Int?
    private(set) var activeActivityMinHR: Int?
    private(set) var activeActivityZone: HeartRateZone?
    private(set) var activeActivityZoneSeconds: [HeartRateZone: Double] = [:]
    private(set) var activeActivityVESCount: Int = 0
    private(set) var activeActivitySVESCount: Int = 0

    // MARK: - Aktuelle Live-Sitzung
    private(set) var activeLiveSession: LiveSessionRecord?

    // MARK: - Benutzerprofil (persisted in UserDefaults)
    var userAge: Int {
        didSet {
            let clamped = min(90, max(15, userAge))
            if userAge != clamped {
                userAge = clamped
                return
            }
            guard userAge != oldValue else { return }
            userDefaults.set(userAge, forKey: DefaultsKey.userAge)
        }
    }

    var estimatedMaxHR: Double {
        HeartRateZone.estimatedMaxHR(age: userAge)
    }

    // MARK: - Einstellungen (persisted in UserDefaults)
    var config: AnalyzerConfig {
        didSet {
            guard config != oldValue else { return }
            persistConfig(config)
            pipeline.updateConfig(config)
        }
    }

    var alertsEnabled: Bool {
        didSet {
            guard alertsEnabled != oldValue else { return }
            userDefaults.set(alertsEnabled, forKey: DefaultsKey.alertsEnabled)
            if alertsEnabled {
                alertNotifier.requestAuthorization()
            }
        }
    }

    var isECGStreamEnabled: Bool {
        didSet {
            guard isECGStreamEnabled != oldValue else { return }
            userDefaults.set(isECGStreamEnabled, forKey: DefaultsKey.ecgStreamEnabled)
            bleManager.setECGStreamingEnabled(isECGStreamEnabled)
            if !isECGStreamEnabled {
                pipeline.clearECGBuffer()
            }
            recomputePowerMetrics()
        }
    }

    // MARK: - Internals (not observed by SwiftUI)

    private enum DefaultsKey {
        static let deviceId = "h10.deviceId"
        static let deviceName = "h10.deviceName"
        static let analyzerConfig = "h10.analyzerConfig"
        static let alertsEnabled = "h10.alertsEnabled"
        static let activeExerciseId = "h10.activeExerciseId"
        static let userAge = "h10.userAge"
        static let ecgStreamEnabled = "h10.ecgStreamEnabled"
        static let lastRawBattery = "h10.lastRawBattery"
        static let consumedSinceRawMAh = "h10.consumedSinceRawMAh"
        static let smartAlarmConfig = "h10.smartAlarmConfig"
        static let smartAlarmTargetTimestamp = "h10.smartAlarmTargetTimestamp"
    }

    @ObservationIgnored private let userDefaults: UserDefaults = .standard
    @ObservationIgnored private let alertNotifier = AlertNotifier()
    @ObservationIgnored private let alarmAudio = SmartAlarmAudioEngine()
    @ObservationIgnored private let alarmScheduler = SmartAlarmScheduler()
    @ObservationIgnored private var alarmTimer: Timer?
    @ObservationIgnored private var alarmRingStartedAt: Date?
    @ObservationIgnored private var alarmSnoozeStartedAt: Date?
    @ObservationIgnored private var pipeline: AnalysisPipeline!
    @ObservationIgnored private var bleManager: PolarH10Manager!

    @ObservationIgnored private var sessionEpochs: [EpochSummary] = []
    @ObservationIgnored private var sessionRawRR: [RawSleepRR] = []
    @ObservationIgnored private let maxSessionRawRR: Int = 60_000
    @ObservationIgnored private var lastEpochPersistDate: Date = .distantPast
    @ObservationIgnored private var currentCalendarDay: Date = Calendar.current.startOfDay(for: Date())
    @ObservationIgnored private var activeExerciseId: String?

    // Activity accumulators (MainActor-only)
    @ObservationIgnored private var activityTimer: Timer?
    @ObservationIgnored private var activityHRSum: Double = 0
    @ObservationIgnored private var activityHRCount: Int = 0
    @ObservationIgnored private var activityRMSSDSum: Double = 0
    @ObservationIgnored private var activityRMSSDCount: Int = 0
    @ObservationIgnored private var activityHRSamples: [ActivityHRSample] = []
    @ObservationIgnored private var lastActivitySampleDate: Date = .distantPast
    @ObservationIgnored private var lastActivityPersistDate: Date = .distantPast
    @ObservationIgnored private let maxActivityHRSamples: Int = 7200
    @ObservationIgnored private var preActivityECGEnabled: Bool? = nil

    // CR2025 Coulomb-interpolated battery & power model (MainActor-only)
    @ObservationIgnored private var lastRawBatteryLevel: Int?
    @ObservationIgnored private var consumedSinceRawMAh: Double = 0.0
    @ObservationIgnored private var powerTimer: Timer?
    @ObservationIgnored private var lastPowerTickDate: Date?
    @ObservationIgnored private var lastBatteryRefreshDate: Date = .distantPast
    @ObservationIgnored private let cr2025NominalCapacityMAh: Double = 165.0

    // MARK: - Init

    private init() {
        let schema = Schema([
            RhythmEventRecord.self,
            SleepSessionRecord.self,
            ActivitySessionRecord.self,
            LiveSessionRecord.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            self.modelContainer = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            self.modelContainer = try! ModelContainer(for: schema, configurations: [fallback])
        }

        let loadedConfig = Self.loadConfig(from: .standard)
        self.config = loadedConfig
        self.smartAlarmConfig = Self.loadSmartAlarmConfig(from: .standard)
        self.alertsEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.alertsEnabled)
        let initialECGEnabled: Bool = UserDefaults.standard.object(forKey: DefaultsKey.ecgStreamEnabled) == nil
            ? true
            : UserDefaults.standard.bool(forKey: DefaultsKey.ecgStreamEnabled)
        self.isECGStreamEnabled = initialECGEnabled
        let savedAge = UserDefaults.standard.object(forKey: DefaultsKey.userAge) as? Int ?? 35
        self.userAge = min(90, max(15, savedAge))
        self.deviceId = UserDefaults.standard.string(forKey: DefaultsKey.deviceId)
        self.deviceName = UserDefaults.standard.string(forKey: DefaultsKey.deviceName)
        self.activeExerciseId = UserDefaults.standard.string(forKey: DefaultsKey.activeExerciseId)
        self.lastRawBatteryLevel = UserDefaults.standard.object(forKey: DefaultsKey.lastRawBattery) as? Int
        self.consumedSinceRawMAh = UserDefaults.standard.double(forKey: DefaultsKey.consumedSinceRawMAh)

        let analysisPipeline = AnalysisPipeline(config: loadedConfig) { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.applySnapshot(snapshot)
            }
        }
        self.pipeline = analysisPipeline

        self.bleManager = PolarH10Manager(callbacks: PolarH10Callbacks(
            onConnectionStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.handleConnectionStateChange(state)
                }
            },
            onDeviceIdentified: { [weak self] id, name in
                Task { @MainActor [weak self] in
                    self?.handleDeviceIdentified(id: id, name: name)
                }
            },
            onBatteryLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    self?.handleBatteryLevel(level)
                }
            },
            onECG: { samples in
                analysisPipeline.enqueueECG(samples)
            },
            onACC: { samples in
                analysisPipeline.enqueueACC(samples)
            },
            onHR: { hr, rrIntervals, contact in
                analysisPipeline.enqueueHR(hr: hr, rrIntervals: rrIntervals, contact: contact)
            },
            onECGStatus: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.ecgStatusMessage = message
                }
            },
            onActiveStreamsChanged: { [weak self] ecgActive, accActive in
                Task { @MainActor [weak self] in
                    self?.handleActiveStreamsChanged(ecgActive: ecgActive, accActive: accActive)
                }
            }
        ))

        loadTodayCounts()
        restoreUnfinishedSessionIfNeeded()
        closeStaleUnfinishedActivities()
        bleManager.setECGStreamingEnabled(initialECGEnabled)
        bleManager.reportInitialBluetoothState()

        if let remembered = deviceId, !remembered.isEmpty {
            bleManager.connect(rememberedDeviceId: remembered)
        }
    }

    // MARK: - Connection API

    func connect() {
        guard !connection.isActiveOrBusy else { return }
        bleManager.connect(rememberedDeviceId: deviceId)
    }

    func disconnect() {
        bleManager.disconnect()
    }

    func forgetDevice() {
        bleManager.forgetDevice()
        deviceId = nil
        deviceName = nil
        batteryLevel = nil
        userDefaults.removeObject(forKey: DefaultsKey.deviceId)
        userDefaults.removeObject(forKey: DefaultsKey.deviceName)
    }

    // MARK: - Live ECG Snapshot

    /// Last `seconds` of ECG for drawing (thread-safe snapshot, cheap; UI polls at ~30 fps).
    func ecgWindow(seconds: Double) -> [ECGSample] {
        pipeline.ecgWindow(seconds: seconds)
    }

    // MARK: - Night Session API

    func startNight() {
        guard activeSession == nil, activeActivity == nil, !isFinishingSession else { return }

        let now = Date()
        let session = SleepSessionRecord(startDate: now)
        let context = modelContainer.mainContext
        context.insert(session)
        try? context.save()

        activeSession = session
        sessionEpochs = []
        sessionRawRR = []
        lastEpochPersistDate = now

        let exerciseId = "H10_\(Int(now.timeIntervalSince1970))"
        activeExerciseId = exerciseId
        userDefaults.set(exerciseId, forKey: DefaultsKey.activeExerciseId)

        pipeline.startNight(discardPriorEpochs: true)

        if smartAlarmConfig.isEnabled {
            armSmartAlarm(from: now)
        } else {
            disarmSmartAlarm()
        }

        Task { [weak self] in
            guard let self = self else { return }
            let started = await self.bleManager.startH10RRRecording(exerciseId: exerciseId)
            self.isOfflineBackupActive = started
            self.recomputePowerMetrics()
        }
    }

    func stopNight() async -> UUID? {
        guard let session = activeSession, !isFinishingSession else { return nil }
        isFinishingSession = true
        defer { isFinishingSession = false }

        disarmSmartAlarm()

        let sessionID = session.id
        let sessionStartDate = session.startDate
        let expectedExerciseId = activeExerciseId

        let flushed = await pipeline.flushAndStopNight()
        sessionEpochs.append(contentsOf: flushed.epochs)
        if !flushed.rawRR.isEmpty && sessionRawRR.count < maxSessionRawRR {
            let remaining = maxSessionRawRR - sessionRawRR.count
            sessionRawRR.append(contentsOf: flushed.rawRR.prefix(remaining))
        }

        // Best-effort stop & fetch H10 internal RR backup recording
        let backupRR = await bleManager.stopAndFetchH10RRRecording(
            expectedExerciseId: expectedExerciseId,
            sessionStartDate: sessionStartDate
        )

        let epochLen = config.epochSeconds
        let baseEpochs: [EpochSummary]
        let usedBackup: Bool

        if !backupRR.isEmpty {
            let backupEpochs = RRBackupAnalyzer.epochs(from: backupRR, epochSeconds: epochLen)
            let merged = RRBackupAnalyzer.merge(stream: sessionEpochs, backup: backupEpochs)
            usedBackup = merged.contains { $0.source == .backupRR }
            baseEpochs = merged
        } else {
            baseEpochs = sessionEpochs.sorted { $0.start < $1.start }
            usedBackup = baseEpochs.contains { $0.source == .backupRR }
        }

        let backupRawRR = backupRR.map { RawSleepRR(t: $0.t, ms: $0.ms, source: .backupRR) }
        let mergedRawRR = RRFiltering.mergeRawRR(stream: sessionRawRR, backup: backupRawRR)
        let finalEpochs = mergedRawRR.isEmpty ? baseEpochs : SleepAnalyzer.enrichEpochs(baseEpochs, rawRR: mergedRawRR)
        let history = historicalNights(before: sessionStartDate)

        let result = SleepAnalyzer.analyze(
            epochs: finalEpochs,
            userAge: userAge,
            history: history
        )
        let afibMinutes = computeAFibMinutes(forSessionID: sessionID)

        session.endDate = Date()
        session.epochs = finalEpochs
        session.rawRR = mergedRawRR
        session.result = result
        session.score = result.score
        session.totalSleepMinutes = result.totalSleepMinutes
        session.vesCount = result.vesCount
        session.svesCount = result.svesCount
        session.afibSuspectedMinutes = afibMinutes
        session.usedBackupRR = usedBackup

        try? modelContainer.mainContext.save()

        activeSession = nil
        sessionEpochs = []
        sessionRawRR = []
        activeExerciseId = nil
        isOfflineBackupActive = false
        userDefaults.removeObject(forKey: DefaultsKey.activeExerciseId)
        recomputePowerMetrics()

        if connection == .connected {
            ensureActiveLiveSession()
        }

        return sessionID
    }

    /// Re-runs the full sleep analysis (raw-RR pair-masked RMSSD, batch filtfilt RSA, two-pass smoothing,
    /// and strictly causal historical baseline) on an existing stored night session.
    func reanalyzeSession(_ session: SleepSessionRecord) {
        let epochs = session.epochs
        guard !epochs.isEmpty else { return }
        let rawRR = session.rawRR
        let enriched = rawRR.isEmpty ? epochs : SleepAnalyzer.enrichEpochs(epochs, rawRR: rawRR)
        let history = historicalNights(before: session.startDate)
        let result = SleepAnalyzer.analyze(
            epochs: enriched,
            userAge: userAge,
            history: history
        )
        session.epochs = enriched
        session.result = result
        session.score = result.score
        session.totalSleepMinutes = result.totalSleepMinutes
        session.vesCount = result.vesCount
        session.svesCount = result.svesCount
        session.afibSuspectedMinutes = computeAFibMinutes(forSessionID: session.id)
        try? modelContainer.mainContext.save()
    }

    /// Fetches up to 30 valid completed nights (>= 4 h) within the 90 days strictly before `date`
    /// (zero future leakage when re-analyzing historical nights).
    private func historicalNights(before date: Date) -> [HistoricalNightMetrics] {
        let earliest = date.addingTimeInterval(-90.0 * 86_400.0)
        var descriptor = FetchDescriptor<SleepSessionRecord>(
            predicate: #Predicate {
                $0.startDate < date &&
                $0.startDate >= earliest &&
                $0.endDate != nil &&
                $0.totalSleepMinutes >= 240.0
            },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = 30
        let records = (try? modelContainer.mainContext.fetch(descriptor)) ?? []
        return records.map { rec in
            let res = rec.result
            return HistoricalNightMetrics(
                date: rec.startDate.timeIntervalSince1970,
                totalSleepMinutes: rec.totalSleepMinutes,
                restingHR: res?.restingHR,
                avgRMSSD: res?.avgRMSSD
            )
        }
    }

    // MARK: - Smart Alarm API

    func previewSmartAlarmSound(_ sound: SmartAlarmSound) {
        alarmAudio.preview(sound: sound)
    }

    func stopSmartAlarmPreview() {
        if !isSmartAlarmRinging {
            alarmAudio.stop()
        }
    }

    /// Runs a fast 8-second demo of sunrise brightness + synthesized fade-in alarm inside Nightstand mode
    /// without affecting any real sleep session.
    func startSmartAlarmDemo() {
        guard activeSession == nil else { return }
        stopSmartAlarmDemo()
        isSmartAlarmDemoActive = true
        isSmartAlarmRinging = true
        smartAlarmTriggerReason = .lightSleepTransition
        smartAlarmFadeProgress = 0.02
        alarmRingStartedAt = Date()
        alarmAudio.startAlarm(sound: smartAlarmConfig.sound, fadeInSeconds: 8)

        alarmTimer?.invalidate()
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isSmartAlarmDemoActive else { return }
                let elapsed = Date().timeIntervalSince(self.alarmRingStartedAt ?? Date())
                self.smartAlarmFadeProgress = min(1.0, max(0.02, elapsed / 8.0))
            }
        }
    }

    func stopSmartAlarmDemo() {
        guard isSmartAlarmDemoActive else { return }
        alarmTimer?.invalidate()
        alarmTimer = nil
        alarmAudio.stop()
        isSmartAlarmDemoActive = false
        isSmartAlarmRinging = false
        smartAlarmTriggerReason = nil
        smartAlarmFadeProgress = 0.0
        alarmRingStartedAt = nil
    }

    func snoozeSmartAlarm() {
        guard isSmartAlarmRinging else { return }
        alarmAudio.stop()
        let now = Date()
        let duration = TimeInterval(max(1, smartAlarmConfig.snoozeMinutes) * 60)
        let until = now.addingTimeInterval(duration)

        isSmartAlarmRinging = false
        isSmartAlarmSnoozing = true
        alarmSnoozeStartedAt = now
        smartAlarmSnoozeUntil = until
        alarmRingStartedAt = nil
        smartAlarmFadeProgress = 0.0

        alarmScheduler.scheduleBackupAlarms(for: until)
    }

    func dismissSmartAlarm(stopNightAndAnalyze: Bool) async -> UUID? {
        disarmSmartAlarm()
        if stopNightAndAnalyze {
            return await stopNight()
        }
        return nil
    }

    private func armSmartAlarm(from referenceDate: Date, restoredTarget: Date? = nil) {
        let target = restoredTarget ?? SmartAlarmEvaluator.nextTargetDate(
            weekdayHour: smartAlarmConfig.targetHour,
            weekdayMinute: smartAlarmConfig.targetMinute,
            weekendHour: smartAlarmConfig.weekendHour,
            weekendMinute: smartAlarmConfig.weekendMinute,
            weekendEnabled: smartAlarmConfig.weekendScheduleEnabled,
            from: referenceDate
        )
        smartAlarmTargetDate = target
        isSmartAlarmArmed = true
        isSmartAlarmRinging = false
        isSmartAlarmSnoozing = false
        smartAlarmSnoozeUntil = nil
        smartAlarmTriggerReason = nil
        smartAlarmFadeProgress = 0.0
        alarmRingStartedAt = nil
        alarmSnoozeStartedAt = nil

        userDefaults.set(target.timeIntervalSince1970, forKey: DefaultsKey.smartAlarmTargetTimestamp)
        alarmScheduler.scheduleBackupAlarms(for: target)

        alarmTimer?.invalidate()
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickSmartAlarm()
            }
        }
    }

    private func disarmSmartAlarm() {
        alarmTimer?.invalidate()
        alarmTimer = nil
        alarmAudio.stop()
        alarmScheduler.cancelBackupAlarms()
        isSmartAlarmArmed = false
        isSmartAlarmRinging = false
        isSmartAlarmSnoozing = false
        smartAlarmSnoozeUntil = nil
        smartAlarmTargetDate = nil
        smartAlarmFadeProgress = 0.0
        alarmRingStartedAt = nil
        alarmSnoozeStartedAt = nil
        userDefaults.removeObject(forKey: DefaultsKey.smartAlarmTargetTimestamp)
    }

    private func tickSmartAlarm() {
        guard activeSession != nil, isSmartAlarmArmed else { return }
        let now = Date()

        if isSmartAlarmRinging {
            let fadeSec = Double(max(5, smartAlarmConfig.fadeInSeconds))
            let elapsed = now.timeIntervalSince(alarmRingStartedAt ?? now)
            smartAlarmFadeProgress = min(1.0, max(0.05, elapsed / fadeSec))
            return
        }

        if isSmartAlarmSnoozing, let snoozeStart = alarmSnoozeStartedAt {
            let snoozeDur = Double(max(1, smartAlarmConfig.snoozeMinutes) * 60)
            let medHR = currentNightMedianHR()
            let currentHRDouble = heartRate.map { Double($0) }
            let elapsed = now.timeIntervalSince(snoozeStart)

            if smartAlarmConfig.smartSnoozeEnabled {
                if SmartAlarmEvaluator.shouldEndSnoozeEarly(
                    now: now.timeIntervalSince1970,
                    snoozeStart: snoozeStart.timeIntervalSince1970,
                    snoozeDurationSeconds: snoozeDur,
                    currentHR: currentHRDouble,
                    nightMedianHR: medHR
                ) {
                    let early = elapsed < snoozeDur - 1.0
                    triggerSmartAlarm(reason: early ? .smartSnoozeRelapse : (smartAlarmTriggerReason ?? .targetTimeFallback))
                }
            } else if elapsed >= snoozeDur {
                triggerSmartAlarm(reason: smartAlarmTriggerReason ?? .targetTimeFallback)
            }
            return
        }

        guard let target = smartAlarmTargetDate else { return }

        // Pre-sunrise warm glow in Nightstand mode during final 3 minutes before target
        if smartAlarmConfig.sunriseEnabled {
            let remaining = target.timeIntervalSince(now)
            if remaining <= 180.0 && remaining > 0 {
                smartAlarmFadeProgress = max(smartAlarmFadeProgress, min(0.35, (180.0 - remaining) / 180.0 * 0.35))
            }
        }

        let decision = SmartAlarmEvaluator.evaluate(
            now: now.timeIntervalSince1970,
            targetTime: target.timeIntervalSince1970,
            windowMinutes: smartAlarmConfig.windowMinutes,
            recentEpochs: sessionEpochs,
            nightMedianHR: currentNightMedianHR(),
            nightMedianRMSSD: currentNightMedianRMSSD()
        )
        if decision.shouldTrigger, let reason = decision.reason {
            triggerSmartAlarm(reason: reason)
        }
    }

    private func triggerSmartAlarm(reason: SmartAlarmTriggerReason) {
        let now = Date()
        isSmartAlarmRinging = true
        isSmartAlarmSnoozing = false
        smartAlarmSnoozeUntil = nil
        alarmSnoozeStartedAt = nil
        alarmRingStartedAt = now
        smartAlarmTriggerReason = reason
        smartAlarmFadeProgress = max(smartAlarmFadeProgress, 0.08)

        alarmScheduler.cancelBackupAlarms()
        alarmAudio.startAlarm(sound: smartAlarmConfig.sound, fadeInSeconds: smartAlarmConfig.fadeInSeconds)
        if UIApplication.shared.applicationState != .active {
            alarmScheduler.fireImmediateWakeNotification(reason: reason)
        }

        if let session = activeSession, session.smartAlarmTriggeredAt == nil {
            session.smartAlarmTriggeredAt = now
            session.smartAlarmReasonRaw = reason.rawValue
            session.smartAlarmTargetTime = smartAlarmTargetDate
            try? modelContainer.mainContext.save()
        }
    }

    private func currentNightMedianHR() -> Double? {
        let hrs = sessionEpochs.compactMap(\.meanHR).filter { $0.isFinite && $0 > 30 && $0 < 180 }.sorted()
        guard !hrs.isEmpty else { return nil }
        return hrs[hrs.count / 2]
    }

    private func currentNightMedianRMSSD() -> Double? {
        let vals = sessionEpochs.compactMap(\.rmssd).filter { $0.isFinite && $0 > 0 && $0 <= 180 }.sorted()
        guard !vals.isEmpty else { return nil }
        return vals[vals.count / 2]
    }

    private func persistSmartAlarmConfig(_ cfg: SmartAlarmConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            userDefaults.set(data, forKey: DefaultsKey.smartAlarmConfig)
        }
    }

    private static func loadSmartAlarmConfig(from defaults: UserDefaults) -> SmartAlarmConfig {
        guard let data = defaults.data(forKey: DefaultsKey.smartAlarmConfig),
              let decoded = try? JSONDecoder().decode(SmartAlarmConfig.self, from: data) else {
            return .default
        }
        return decoded
    }

    // MARK: - Activity Session API

    func startActivity(type: ActivityType, highFrequencyECG: Bool = true) {
        guard activeSession == nil, activeActivity == nil, !isFinishingSession else { return }

        preActivityECGEnabled = isECGStreamEnabled

        let now = Date()
        let record = ActivitySessionRecord(
            activityType: type,
            startDate: now,
            highFrequencyECG: highFrequencyECG
        )
        let context = modelContainer.mainContext
        context.insert(record)
        try? context.save()

        activeActivity = record
        activeActivityDuration = 0
        activeActivityAvgHR = nil
        activeActivityMaxHR = nil
        activeActivityMinHR = nil
        activeActivityZone = nil
        activeActivityZoneSeconds = [:]
        activeActivityVESCount = 0
        activeActivitySVESCount = 0

        activityHRSum = 0
        activityHRCount = 0
        activityRMSSDSum = 0
        activityRMSSDCount = 0
        activityHRSamples = []
        lastActivitySampleDate = .distantPast
        lastActivityPersistDate = now

        isECGStreamEnabled = highFrequencyECG
        pipeline.setActivityActive(true)

        activityTimer?.invalidate()
        activityTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickActivity()
            }
        }
    }

    func stopActivity() -> UUID? {
        guard let activity = activeActivity else { return nil }

        activityTimer?.invalidate()
        activityTimer = nil
        pipeline.setActivityActive(false)

        let now = Date()
        let duration = max(activeActivityDuration, now.timeIntervalSince(activity.startDate))

        activity.endDate = now
        activity.durationSeconds = duration
        activity.avgHR = activeActivityAvgHR
        activity.maxHR = activeActivityMaxHR
        activity.minHR = activeActivityMinHR
        activity.avgRMSSD = activityRMSSDCount > 0 ? (activityRMSSDSum / Double(activityRMSSDCount)) : nil
        activity.vesCount = activeActivityVESCount
        activity.svesCount = activeActivitySVESCount
        activity.zone1Seconds = activeActivityZoneSeconds[.zone1, default: 0]
        activity.zone2Seconds = activeActivityZoneSeconds[.zone2, default: 0]
        activity.zone3Seconds = activeActivityZoneSeconds[.zone3, default: 0]
        activity.zone4Seconds = activeActivityZoneSeconds[.zone4, default: 0]
        activity.zone5Seconds = activeActivityZoneSeconds[.zone5, default: 0]
        activity.hrSamples = activityHRSamples

        try? modelContainer.mainContext.save()

        let finishedID = activity.id
        activeActivity = nil
        activeActivityDuration = 0
        activeActivityAvgHR = nil
        activeActivityMaxHR = nil
        activeActivityMinHR = nil
        activeActivityZone = nil
        activeActivityZoneSeconds = [:]
        activeActivityVESCount = 0
        activeActivitySVESCount = 0
        activityHRSamples = []

        if let previous = preActivityECGEnabled {
            preActivityECGEnabled = nil
            isECGStreamEnabled = previous
        }

        if connection == .connected {
            ensureActiveLiveSession()
        }

        return finishedID
    }

    private func tickActivity() {
        guard let activity = activeActivity else { return }
        let now = Date()
        activeActivityDuration = max(0, now.timeIntervalSince(activity.startDate))

        if let hr = heartRate, hr > 0 {
            activityHRSum += Double(hr)
            activityHRCount += 1
            activeActivityAvgHR = activityHRSum / Double(activityHRCount)
            activeActivityMaxHR = max(activeActivityMaxHR ?? hr, hr)
            activeActivityMinHR = min(activeActivityMinHR ?? hr, hr)

            let zone = HeartRateZone.zone(forHeartRate: Double(hr), maxHR: estimatedMaxHR)
            activeActivityZone = zone
            activeActivityZoneSeconds[zone, default: 0] += 1.0

            if let rmssd = hrv?.rmssd60, rmssd.isFinite, rmssd > 0 {
                activityRMSSDSum += rmssd
                activityRMSSDCount += 1
            }

            if now.timeIntervalSince(lastActivitySampleDate) >= 3.0 {
                if activityHRSamples.count < maxActivityHRSamples {
                    activityHRSamples.append(
                        ActivityHRSample(t: now.timeIntervalSince1970, hr: hr, rmssd: hrv?.rmssd60)
                    )
                }
                lastActivitySampleDate = now
            }
        }

        if now.timeIntervalSince(lastActivityPersistDate) >= 60.0 {
            activity.durationSeconds = activeActivityDuration
            activity.avgHR = activeActivityAvgHR
            activity.maxHR = activeActivityMaxHR
            activity.minHR = activeActivityMinHR
            activity.avgRMSSD = activityRMSSDCount > 0 ? (activityRMSSDSum / Double(activityRMSSDCount)) : nil
            activity.vesCount = activeActivityVESCount
            activity.svesCount = activeActivitySVESCount
            activity.zone1Seconds = activeActivityZoneSeconds[.zone1, default: 0]
            activity.zone2Seconds = activeActivityZoneSeconds[.zone2, default: 0]
            activity.zone3Seconds = activeActivityZoneSeconds[.zone3, default: 0]
            activity.zone4Seconds = activeActivityZoneSeconds[.zone4, default: 0]
            activity.zone5Seconds = activeActivityZoneSeconds[.zone5, default: 0]
            activity.hrSamples = activityHRSamples
            try? modelContainer.mainContext.save()
            lastActivityPersistDate = now
        }
    }

    // MARK: - Live Session Management

    private func ensureActiveLiveSession() {
        if let existing = activeLiveSession, existing.endDate == nil {
            return
        }

        let context = modelContainer.mainContext
        var descriptor = FetchDescriptor<LiveSessionRecord>(
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = 1

        let now = Date()
        if let latest = (try? context.fetch(descriptor))?.first {
            if latest.endDate == nil || now.timeIntervalSince(latest.endDate!) < 900.0 {
                latest.endDate = nil
                if latest.deviceName == nil, let name = deviceName {
                    latest.deviceName = name
                }
                try? context.save()
                activeLiveSession = latest
                return
            }
        }

        let session = LiveSessionRecord(startDate: now, deviceName: deviceName)
        context.insert(session)
        try? context.save()
        activeLiveSession = session
    }

    private func closeActiveLiveSession() {
        guard let live = activeLiveSession else { return }
        live.endDate = Date()
        try? modelContainer.mainContext.save()
        activeLiveSession = nil
    }

    // MARK: - MainActor State Application & Persistence

    private func applySnapshot(_ snapshot: AnalysisSnapshot) {
        resetTodayCountsIfMidnightPassed()

        heartRate = snapshot.heartRate
        hrv = snapshot.hrv
        signalQuality = snapshot.signalQuality
        respirationRate = snapshot.respirationRate
        ongoingConditions = snapshot.ongoingConditions

        let nowTimestamp = Date().timeIntervalSince1970

        if !snapshot.newBeats.isEmpty {
            recentBeats.append(contentsOf: snapshot.newBeats)
            let beatCutoff = (recentBeats.last?.t ?? nowTimestamp) - 35.0
            if let firstValid = recentBeats.firstIndex(where: { $0.t >= beatCutoff }), firstValid > 0 {
                recentBeats.removeFirst(firstValid)
            }
        }

        if !snapshot.newRR.isEmpty {
            rrHistory.append(contentsOf: snapshot.newRR)
            let rrCutoff = (rrHistory.last?.t ?? nowTimestamp) - 300.0
            if let firstValid = rrHistory.firstIndex(where: { $0.t >= rrCutoff }), firstValid > 0 {
                rrHistory.removeFirst(firstValid)
            }
        }

        if !snapshot.newEvents.isEmpty {
            let context = modelContainer.mainContext
            let sessionID: UUID?
            let sessionKind: EventSessionKind

            if let sleep = activeSession {
                sessionID = sleep.id
                sessionKind = .sleep
            } else if let activity = activeActivity {
                sessionID = activity.id
                sessionKind = .activity
            } else {
                ensureActiveLiveSession()
                sessionID = activeLiveSession?.id
                sessionKind = .live
            }

            for event in snapshot.newEvents {
                latestEvent = event
                todayCounts[event.type, default: 0] += 1

                if sessionKind == .activity {
                    if event.type == .ves || event.type == .vesCouplet {
                        activeActivityVESCount += 1
                    } else if event.type == .sves {
                        activeActivitySVESCount += 1
                    }
                }

                let record = RhythmEventRecord(
                    event: event,
                    sessionID: sessionID,
                    sessionKind: sessionKind
                )
                context.insert(record)
                alertNotifier.notifyIfNeeded(for: event, enabled: alertsEnabled)
            }
            try? context.save()
        }

        if let session = activeSession {
            if !snapshot.drainedNightRawRR.isEmpty && sessionRawRR.count < maxSessionRawRR {
                let remaining = maxSessionRawRR - sessionRawRR.count
                sessionRawRR.append(contentsOf: snapshot.drainedNightRawRR.prefix(remaining))
            }
            if !snapshot.drainedEpochs.isEmpty {
                sessionEpochs.append(contentsOf: snapshot.drainedEpochs)
            }
            if !snapshot.drainedEpochs.isEmpty || !snapshot.drainedNightRawRR.isEmpty {
                let now = Date()
                if now.timeIntervalSince(lastEpochPersistDate) >= 300.0 {
                    session.epochs = sessionEpochs
                    if !sessionRawRR.isEmpty {
                        session.rawRR = sessionRawRR
                    }
                    try? modelContainer.mainContext.save()
                    lastEpochPersistDate = now
                }
            }
        }
    }

    private func handleConnectionStateChange(_ state: ConnectionState) {
        connection = state
        if state == .connected {
            if activeSession == nil && activeActivity == nil {
                ensureActiveLiveSession()
            }
            startPowerTimer()
        } else {
            stopPowerTimer()
            heartRate = nil
            signalQuality = .noContact
            respirationRate = nil
            ongoingConditions = []
            ecgStatusMessage = nil
            isECGStreamActuallyActive = false
            isACCStreamActuallyActive = false
            if state == .idle || state == .bluetoothOff || state == .unauthorized {
                batteryLevel = nil
                preciseBatteryPercent = nil
                estimatedRemainingHours = nil
                isOfflineBackupActive = false
                recentBeats = []
                pipeline.clearLiveBuffers()
                closeActiveLiveSession()
            }
        }
        recomputePowerMetrics()
    }

    private func handleBatteryLevel(_ level: Int) {
        batteryLevel = level
        if lastRawBatteryLevel == nil || level != lastRawBatteryLevel {
            lastRawBatteryLevel = level
            consumedSinceRawMAh = 0.0
            userDefaults.set(level, forKey: DefaultsKey.lastRawBattery)
            userDefaults.set(0.0, forKey: DefaultsKey.consumedSinceRawMAh)
        }
        recomputePowerMetrics()
    }

    private func handleActiveStreamsChanged(ecgActive: Bool, accActive: Bool) {
        isECGStreamActuallyActive = ecgActive
        isACCStreamActuallyActive = accActive
        recomputePowerMetrics()
    }

    private func startPowerTimer() {
        powerTimer?.invalidate()
        lastPowerTickDate = Date()
        lastBatteryRefreshDate = Date()
        powerTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPowerModel()
            }
        }
    }

    private func stopPowerTimer() {
        powerTimer?.invalidate()
        powerTimer = nil
        lastPowerTickDate = nil
    }

    private func tickPowerModel() {
        guard connection == .connected else { return }
        let now = Date()
        if let lastTick = lastPowerTickDate {
            let dtSeconds = max(0, min(300.0, now.timeIntervalSince(lastTick)))
            consumedSinceRawMAh += sensorCurrentDrawMA * (dtSeconds / 3600.0)
            userDefaults.set(consumedSinceRawMAh, forKey: DefaultsKey.consumedSinceRawMAh)
        }
        lastPowerTickDate = now

        if now.timeIntervalSince(lastBatteryRefreshDate) >= 300.0 {
            lastBatteryRefreshDate = now
            bleManager.refreshBatteryLevel()
        }

        recomputePowerMetrics()
    }

    private func recomputePowerMetrics() {
        if connection == .connected {
            var ma = 0.42
            if isECGStreamActuallyActive {
                ma += 1.25
            }
            if isACCStreamActuallyActive {
                ma += 0.35
            }
            if isOfflineBackupActive {
                ma += 0.18
            }
            sensorCurrentDrawMA = ma
        } else {
            sensorCurrentDrawMA = 0.0
        }

        if let raw = batteryLevel {
            let dropPercent = (consumedSinceRawMAh / cr2025NominalCapacityMAh) * 100.0
            let floorPercent = max(0.0, Double(raw) - 9.5)
            preciseBatteryPercent = min(Double(raw), max(floorPercent, Double(raw) - dropPercent))
        } else {
            preciseBatteryPercent = nil
        }

        if let pct = preciseBatteryPercent, sensorCurrentDrawMA > 0.05 {
            estimatedRemainingHours = ((pct / 100.0) * cr2025NominalCapacityMAh) / sensorCurrentDrawMA
        } else {
            estimatedRemainingHours = nil
        }
    }

    private func handleDeviceIdentified(id: String, name: String) {
        deviceId = id
        deviceName = name
        userDefaults.set(id, forKey: DefaultsKey.deviceId)
        userDefaults.set(name, forKey: DefaultsKey.deviceName)
    }

    // MARK: - Persistence & Restoration Helpers

    private func loadTodayCounts() {
        let startOfDay = Calendar.current.startOfDay(for: Date())
        currentCalendarDay = startOfDay

        let descriptor = FetchDescriptor<RhythmEventRecord>(
            predicate: #Predicate { $0.start >= startOfDay }
        )
        let records = (try? modelContainer.mainContext.fetch(descriptor)) ?? []
        var counts: [RhythmEventType: Int] = [:]
        for record in records {
            if let type = record.type {
                counts[type, default: 0] += 1
            }
        }
        todayCounts = counts
    }

    private func resetTodayCountsIfMidnightPassed() {
        let startOfToday = Calendar.current.startOfDay(for: Date())
        if startOfToday > currentCalendarDay {
            currentCalendarDay = startOfToday
            todayCounts = [:]
        }
    }

    private func restoreUnfinishedSessionIfNeeded() {
        let descriptor = FetchDescriptor<SleepSessionRecord>(
            predicate: #Predicate { $0.endDate == nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        guard let unfinished = (try? modelContainer.mainContext.fetch(descriptor))?.first else {
            return
        }
        activeSession = unfinished
        sessionEpochs = unfinished.epochs
        sessionRawRR = unfinished.rawRR
        if activeExerciseId != nil {
            isOfflineBackupActive = true
        }
        lastEpochPersistDate = Date()
        pipeline.startNight(discardPriorEpochs: false)

        if smartAlarmConfig.isEnabled {
            let savedTs = userDefaults.double(forKey: DefaultsKey.smartAlarmTargetTimestamp)
            if savedTs > 0 {
                armSmartAlarm(from: Date(), restoredTarget: Date(timeIntervalSince1970: savedTs))
            }
        }
    }

    private func closeStaleUnfinishedActivities() {
        let descriptor = FetchDescriptor<ActivitySessionRecord>(
            predicate: #Predicate { $0.endDate == nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        let unfinished = (try? modelContainer.mainContext.fetch(descriptor)) ?? []
        guard !unfinished.isEmpty else { return }

        for record in unfinished {
            record.endDate = record.startDate.addingTimeInterval(max(record.durationSeconds, 1))
        }
        try? modelContainer.mainContext.save()
    }

    private func computeAFibMinutes(forSessionID sessionID: UUID) -> Double {
        let targetID: UUID? = sessionID
        let descriptor = FetchDescriptor<RhythmEventRecord>(
            predicate: #Predicate { $0.sessionID == targetID }
        )
        let records = (try? modelContainer.mainContext.fetch(descriptor)) ?? []
        let intervals: [(TimeInterval, TimeInterval)] = records
            .filter { $0.type == .afibSuspected }
            .map { ($0.start.timeIntervalSince1970, max($0.start.timeIntervalSince1970, $0.end.timeIntervalSince1970)) }
            .sorted { $0.0 < $1.0 }

        guard !intervals.isEmpty else { return 0 }

        var mergedStart = intervals[0].0
        var mergedEnd = intervals[0].1
        var totalSeconds: Double = 0

        for interval in intervals.dropFirst() {
            if interval.0 <= mergedEnd {
                mergedEnd = max(mergedEnd, interval.1)
            } else {
                totalSeconds += (mergedEnd - mergedStart)
                mergedStart = interval.0
                mergedEnd = interval.1
            }
        }
        totalSeconds += (mergedEnd - mergedStart)
        return totalSeconds / 60.0
    }

    private func persistConfig(_ config: AnalyzerConfig) {
        if let data = try? JSONEncoder().encode(config) {
            userDefaults.set(data, forKey: DefaultsKey.analyzerConfig)
        }
    }

    private static func loadConfig(from defaults: UserDefaults) -> AnalyzerConfig {
        guard let data = defaults.data(forKey: DefaultsKey.analyzerConfig),
              let decoded = try? JSONDecoder().decode(AnalyzerConfig.self, from: data) else {
            return .default
        }
        return decoded
    }
}
