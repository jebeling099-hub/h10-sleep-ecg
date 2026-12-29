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
    private(set) var cadenceSPM: Double?
    private(set) var verticalOscillationCm: Double?
    private(set) var balanceLeftPercent: Double?
    private(set) var activeNegativeSplitPlan: NegativeSplitPlan?
    private(set) var activeNegativeSplitFeedback: String?
    private(set) var activeNegativeSplitDeltaSec: Double?

    var weeklyGoalConfig: WeeklyGoalConfig {
        didSet {
            guard weeklyGoalConfig != oldValue else { return }
            if let data = try? JSONEncoder().encode(weeklyGoalConfig) {
                userDefaults.set(data, forKey: DefaultsKey.weeklyGoalConfig)
            }
        }
    }
    private(set) var rrHistory: [RRInterval] = []
    private(set) var recentBeats: [Beat] = []
    private(set) var ongoingConditions: Set<RhythmEventType> = []
    private(set) var latestEvent: RhythmEvent?
    private(set) var todayCounts: [RhythmEventType: Int] = [:]
    private(set) var ecgStatusMessage: String?

    // MARK: - Nacht & Sanfter Wecker
    private(set) var activeSession: SleepSessionRecord?
    private(set) var isFinishingSession: Bool = false
    private(set) var storageErrorMessage: String?

    func dismissStorageError() {
        storageErrorMessage = nil
    }
    private(set) var isSmartAlarmArmed: Bool = false
    private(set) var smartAlarmTargetDate: Date?
    private(set) var isSmartAlarmRinging: Bool = false
    private(set) var isSmartAlarmSnoozing: Bool = false
    private(set) var smartAlarmSnoozeUntil: Date?
    private(set) var smartAlarmTriggerReason: SmartAlarmTriggerReason?
    private(set) var smartAlarmFadeProgress: Double = 0.0
    private(set) var smartAlarmSoundActive: Bool = false
    private(set) var isSmartAlarmDemoActive: Bool = false
    private(set) var autoDisconnectNotice: String?

    var autoDisconnectOffStrap: Bool {
        didSet {
            guard autoDisconnectOffStrap != oldValue else { return }
            userDefaults.set(autoDisconnectOffStrap, forKey: DefaultsKey.autoDisconnectOffStrap)
        }
    }

    var autoConnectOnLaunch: Bool {
        didSet {
            guard autoConnectOnLaunch != oldValue else { return }
            userDefaults.set(autoConnectOnLaunch, forKey: DefaultsKey.autoConnectOnLaunch)
        }
    }

    var h10OfflineBackupEnabled: Bool {
        didSet {
            guard h10OfflineBackupEnabled != oldValue else { return }
            userDefaults.set(h10OfflineBackupEnabled, forKey: DefaultsKey.h10OfflineBackupEnabled)
        }
    }

    /// Enables standalone 25 Hz accelerometer streaming during 1 Hz sleep sessions (~0.35 mA)
    /// so movement (Bewegung / Unruhe) and sleep position are recorded without turning on 130 Hz ECG.
    var sleepMovementTrackingEnabled: Bool {
        didSet {
            guard sleepMovementTrackingEnabled != oldValue else { return }
            userDefaults.set(sleepMovementTrackingEnabled, forKey: DefaultsKey.sleepMovementTrackingEnabled)
            syncSleepACCStreaming()
        }
    }

    var voiceCoachConfig: VoiceCoachConfig {
        didSet {
            guard voiceCoachConfig != oldValue else { return }
            persistVoiceCoachConfig(voiceCoachConfig)
            activityVoiceCoachEnabled = voiceCoachConfig.isEnabled
        }
    }

    var smartAlarmConfig: SmartAlarmConfig {
        didSet {
            guard smartAlarmConfig != oldValue else { return }
            persistSmartAlarmConfig(smartAlarmConfig)
            if activeSession != nil {
                if smartAlarmConfig.isEnabled {
                    if !isSmartAlarmRinging && !isSmartAlarmSnoozing {
                        armSmartAlarm(from: Date())
                    }
                } else {
                    disarmSmartAlarm()
                }
            }
        }
    }

    // MARK: - Aktivitäts-Modus (kann nicht gleichzeitig mit Schlaf aktiv sein)
    private(set) var activeActivity: ActivitySessionRecord?
    private(set) var activeActivityDuration: TimeInterval = 0
    private(set) var activeActivityMovingSeconds: TimeInterval = 0
    private(set) var activeActivityAvgHR: Double?
    private(set) var activeActivityMaxHR: Int?
    private(set) var activeActivityMinHR: Int?
    private(set) var activeActivityZone: HeartRateZone?
    private(set) var activeActivityZoneSeconds: [HeartRateZone: Double] = [:]
    private(set) var activeActivityVESCount: Int = 0
    private(set) var activeActivitySVESCount: Int = 0
    private(set) var activeActivityGPSEnabled: Bool = false
    private(set) var activeActivityDistanceMeters: Double = 0
    private(set) var activeActivityCurrentPaceSecPerKm: Double?
    private(set) var activeActivityCurrentSpeedKmh: Double = 0
    private(set) var activeActivityElevationGain: Double = 0
    private(set) var activeActivityElevationLoss: Double = 0
    private(set) var activeActivityCurrentGradePercent: Double = 0
    private(set) var activeActivityIsAutoPaused: Bool = false
    private(set) var activeActivityRoutePoints: [RoutePoint] = []
    private(set) var activeActivityLaps: [ActivityLap] = []
    private(set) var activeActivityCurrentDFAAlpha1: Double?
    private(set) var activeActivityDFAIsStale: Bool = false
    private(set) var activeActivityTargetZone: HeartRateZone?
    private(set) var activeActivityTargetPaceSecPerKm: Double?
    private(set) var activeActivityIntervalStatus: String?
    private(set) var activeActivityGuidanceRoute: [RoutePoint] = []
    private(set) var activeActivityIsOffRoute: Bool = false

    // MARK: - 2-Minuten-HRR Cool-Down nach Aktivität
    private(set) var hrrCooldownRemainingSec: Int = 0
    private(set) var hrrCooldownCompleted: Bool = false
    private(set) var hrrBaselineHR: Int?
    private(set) var hrr1MinDropLive: Int?
    private(set) var hrr2MinDropLive: Int?
    private(set) var hrrCooldownRMSSDLive: Double?
    private(set) var hrrTargetActivityID: UUID?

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

    var useCustomMaxHR: Bool {
        didSet {
            guard useCustomMaxHR != oldValue else { return }
            userDefaults.set(useCustomMaxHR, forKey: DefaultsKey.useCustomMaxHR)
        }
    }

    var customMaxHR: Int {
        didSet {
            let clamped = min(230, max(120, customMaxHR))
            if customMaxHR != clamped {
                customMaxHR = clamped
                return
            }
            guard customMaxHR != oldValue else { return }
            userDefaults.set(customMaxHR, forKey: DefaultsKey.customMaxHR)
        }
    }

    var tanakaMaxHR: Double {
        HeartRateZone.estimatedMaxHR(age: userAge)
    }

    var estimatedMaxHR: Double {
        useCustomMaxHR ? Double(customMaxHR) : HeartRateZone.estimatedMaxHR(age: userAge)
    }

    var maxHRSourceLabel: String {
        useCustomMaxHR ? "Persönlich" : "Tanaka-Formel"
    }

    var useKarvonenZones: Bool {
        didSet {
            guard useKarvonenZones != oldValue else { return }
            userDefaults.set(useKarvonenZones, forKey: DefaultsKey.useKarvonenZones)
        }
    }

    var manualRestingHR: Int {
        didSet {
            let clamped = min(100, max(35, manualRestingHR))
            if manualRestingHR != clamped {
                manualRestingHR = clamped
                return
            }
            guard manualRestingHR != oldValue else { return }
            userDefaults.set(manualRestingHR, forKey: DefaultsKey.manualRestingHR)
        }
    }

    private(set) var measuredNocturnalRestingHR: Double?

    var effectiveRestingHR: Double {
        measuredNocturnalRestingHR ?? Double(manualRestingHR)
    }

    /// Passed to `HeartRateZone.zone(...)` and `bpmRange(...)`; `nil` when classic %MaxHR mode is selected.
    var zoneRestingHR: Double? {
        useKarvonenZones ? effectiveRestingHR : nil
    }

    // MARK: - Physiological LT1/LT2 Zone Model (Opt-in & Switchable)

    var hrZoneModelMode: HRZoneModelMode {
        didSet {
            guard hrZoneModelMode != oldValue else { return }
            userDefaults.set(hrZoneModelMode.rawValue, forKey: DefaultsKey.hrZoneModelMode)
        }
    }

    private(set) var activeThresholdAnchors: ThresholdAnchors?

    var manualLT1BPM: Int {
        didSet {
            let clamped = min(220, max(70, manualLT1BPM))
            if manualLT1BPM != clamped {
                manualLT1BPM = clamped
                return
            }
            guard manualLT1BPM != oldValue else { return }
            userDefaults.set(manualLT1BPM, forKey: DefaultsKey.manualLT1BPM)
        }
    }

    var manualLT2BPM: Int {
        didSet {
            let clamped = min(230, max(85, manualLT2BPM))
            if manualLT2BPM != clamped {
                manualLT2BPM = clamped
                return
            }
            guard manualLT2BPM != oldValue else { return }
            userDefaults.set(manualLT2BPM, forKey: DefaultsKey.manualLT2BPM)
        }
    }

    private(set) var pendingThresholdProposal: ThresholdZoneProposal?
    private(set) var thresholdHistory: [ThresholdAnchors] = []

    /// Unified HR zone configuration used across live tracking, recalculation, map coloring, and settings.
    var activeZoneConfiguration: HRZoneConfiguration {
        HRZoneConfiguration(
            mode: hrZoneModelMode,
            maxHR: estimatedMaxHR,
            restingHR: effectiveRestingHR,
            useKarvonenInPercentageMode: useKarvonenZones,
            physiologicalAnchors: activeThresholdAnchors,
            manualLT1BPM: manualLT1BPM,
            manualLT2BPM: manualLT2BPM
        )
    }

    var zoneMethodLabel: String {
        switch hrZoneModelMode {
        case .physiologicalLT:
            if activeZoneConfiguration.isUsingPhysiologicalZones {
                return "Physiologisch (LT1/LT2)"
            }
            return useKarvonenZones ? "Karvonen (Fallback)" : "% der Max-HF (Fallback)"
        case .manualLT:
            if activeZoneConfiguration.isUsingPhysiologicalZones {
                return "Manuell (LT1/LT2)"
            }
            return useKarvonenZones ? "Karvonen (Fallback)" : "% der Max-HF (Fallback)"
        case .percentageMaxHR:
            return useKarvonenZones ? "Karvonen (HF-Reserve)" : "% der Max-HF"
        }
    }

    /// Evaluates a completed DFA-α1 threshold test and stores an opt-in proposal when plausible.
    /// Never overwrites active training zones silently.
    @discardableResult
    func submitThresholdTestForProposal(_ result: WorkoutAnalytics.DFAThresholdTestResult) -> Result<ThresholdZoneProposal, ThresholdValidationError> {
        let eval = WorkoutAnalytics.evaluateZoneProposal(
            from: result,
            restingHR: effectiveRestingHR,
            maxHR: estimatedMaxHR
        )
        if case .success(let proposal) = eval {
            pendingThresholdProposal = proposal
            persistPendingThresholdProposal()
        }
        return eval
    }

    /// Adopts the pending LT1/LT2 proposal into active physiological zones, appends to threshold history,
    /// and optionally recalculates zones & TRIMP for existing activities.
    @discardableResult
    func acceptPendingThresholdProposal(recalculateExistingActivities: Bool = false) -> Int {
        guard let proposal = pendingThresholdProposal else { return 0 }
        activeThresholdAnchors = proposal.anchors
        hrZoneModelMode = .physiologicalLT
        thresholdHistory.removeAll {
            abs($0.testDate.timeIntervalSince(proposal.anchors.testDate)) < 60.0
                && $0.lt1BPM == proposal.anchors.lt1BPM
                && $0.lt2BPM == proposal.anchors.lt2BPM
        }
        thresholdHistory.insert(proposal.anchors, at: 0)
        if thresholdHistory.count > 20 {
            thresholdHistory = Array(thresholdHistory.prefix(20))
        }
        pendingThresholdProposal = nil
        persistThresholdState()
        if recalculateExistingActivities {
            return recalculateAllActivitiesForCurrentMaxHR()
        }
        return 0
    }

    /// Dismisses the pending LT1/LT2 proposal without modifying active zones.
    func declinePendingThresholdProposal() {
        pendingThresholdProposal = nil
        persistPendingThresholdProposal()
    }

    private func persistThresholdState() {
        if let anchors = activeThresholdAnchors, let data = try? JSONEncoder().encode(anchors) {
            userDefaults.set(data, forKey: DefaultsKey.activeThresholdAnchors)
        } else {
            userDefaults.removeObject(forKey: DefaultsKey.activeThresholdAnchors)
        }
        if let histData = try? JSONEncoder().encode(thresholdHistory) {
            userDefaults.set(histData, forKey: DefaultsKey.thresholdHistory)
        }
        persistPendingThresholdProposal()
    }

    private func persistPendingThresholdProposal() {
        if let prop = pendingThresholdProposal, let data = try? JSONEncoder().encode(prop) {
            userDefaults.set(data, forKey: DefaultsKey.pendingThresholdProposal)
        } else {
            userDefaults.removeObject(forKey: DefaultsKey.pendingThresholdProposal)
        }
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
        static let useCustomMaxHR = "h10.useCustomMaxHR"
        static let customMaxHR = "h10.customMaxHR"
        static let useKarvonenZones = "h10.useKarvonenZones"
        static let manualRestingHR = "h10.manualRestingHR"
        static let hrZoneModelMode = "h10.hrZoneModelMode"
        static let activeThresholdAnchors = "h10.activeThresholdAnchors"
        static let manualLT1BPM = "h10.manualLT1BPM"
        static let manualLT2BPM = "h10.manualLT2BPM"
        static let pendingThresholdProposal = "h10.pendingThresholdProposal"
        static let thresholdHistory = "h10.thresholdHistory"
        static let ecgStreamEnabled = "h10.ecgStreamEnabled"
        static let lastRawBattery = "h10.lastRawBattery"
        static let consumedSinceRawMAh = "h10.consumedSinceRawMAh"
        static let smartAlarmConfig = "h10.smartAlarmConfig"
        static let smartAlarmTargetTimestamp = "h10.smartAlarmTargetTimestamp"
        static let smartAlarmSnoozeUntilTimestamp = "h10.smartAlarmSnoozeUntilTimestamp"
        static let autoDisconnectOffStrap = "h10.autoDisconnectOffStrap"
        static let autoConnectOnLaunch = "h10.autoConnectOnLaunch"
        static let h10OfflineBackupEnabled = "h10.h10OfflineBackupEnabled"
        static let sleepMovementTrackingEnabled = "h10.sleepMovementTrackingEnabled"
        static let powerDefaultsMigratedV1 = "h10.powerDefaultsMigratedV1"
        static let weeklyGoalConfig = "h10.weeklyGoalConfig"
        static let voiceCoachConfig = "h10.voiceCoachConfig"
    }

    @ObservationIgnored private let userDefaults: UserDefaults = .standard
    @ObservationIgnored private let alertNotifier = AlertNotifier()
    @ObservationIgnored private let alarmAudio = SmartAlarmAudioEngine()
    @ObservationIgnored private let alarmScheduler = SmartAlarmScheduler()
    @ObservationIgnored private var alarmTimer: Timer?
    @ObservationIgnored private var alarmRingStartedAt: Date?
    @ObservationIgnored private var alarmSnoozeStartedAt: Date?
    @ObservationIgnored private var lastSmartAlarmTickDate: Date = .distantPast
    @ObservationIgnored private var lastActivityTickDate: Date = .distantPast
    @ObservationIgnored private var pipeline: AnalysisPipeline!
    @ObservationIgnored private var bleManager: PolarH10Manager!

    @ObservationIgnored private var sessionEpochs: [EpochSummary] = []
    @ObservationIgnored private let maxSessionEpochs: Int = 4_800
    @ObservationIgnored private var sessionRawRR: [RawSleepRR] = []
    @ObservationIgnored private let maxSessionRawRR: Int = 60_000
    @ObservationIgnored private var lastEpochPersistDate: Date = .distantPast
    @ObservationIgnored private var currentCalendarDay: Date = Calendar.current.startOfDay(for: Date())
    @ObservationIgnored private var activeExerciseId: String?

    // Activity accumulators (MainActor-only)
    @ObservationIgnored private let locationManager = ActivityLocationManager()
    @ObservationIgnored private let voiceCoach = WorkoutVoiceCoach()
    @ObservationIgnored private var activityTimer: Timer?
    @ObservationIgnored private var hrrTimer: Timer?
    @ObservationIgnored private var hrrStartDate: Date?
    @ObservationIgnored private var hrrReadings: [(elapsed: TimeInterval, hr: Int, rmssd: Double?)] = []
    @ObservationIgnored private var activityHRSum: Double = 0
    @ObservationIgnored private var activityHRCount: Int = 0
    @ObservationIgnored private var activityRMSSDSum: Double = 0
    @ObservationIgnored private var activityRMSSDCount: Int = 0
    @ObservationIgnored private var activityDFASum: Double = 0
    @ObservationIgnored private var activityDFACount: Int = 0
    @ObservationIgnored private var activityCadenceSum: Double = 0
    @ObservationIgnored private var activityCadenceCount: Int = 0
    @ObservationIgnored private var activityBounceSum: Double = 0
    @ObservationIgnored private var activityBounceCount: Int = 0
    @ObservationIgnored private var lastDFAComputeDate: Date = .distantPast
    @ObservationIgnored private var lastValidDFADate: Date = .distantPast
    @ObservationIgnored private var activityVoiceCoachEnabled: Bool = false
    @ObservationIgnored private var lastAnnouncedKm: Int = 0
    @ObservationIgnored private var lastKmMovingSeconds: TimeInterval = 0
    @ObservationIgnored private var lastLapStartTime: Date = .distantPast
    @ObservationIgnored private var lastLapStartDist: Double = 0
    @ObservationIgnored private var lastLapHRSum: Double = 0
    @ObservationIgnored private var lastLapHRCount: Int = 0
    @ObservationIgnored private var activeIntervalPlan: WorkoutIntervalPlan?
    @ObservationIgnored private var lastAnnouncedIntervalStage: String = ""
    @ObservationIgnored private var nextTimeAnnouncementSec: Double = 0
    @ObservationIgnored private var nextDistanceAnnouncementMeters: Double = 0
    @ObservationIgnored private var lastDFAThresholdAnnouncedAt: Date = .distantPast
    @ObservationIgnored private var activityHRSamples: [ActivityHRSample] = []
    @ObservationIgnored private var activityRawRR: [RawSleepRR] = []
    @ObservationIgnored private var lastActivitySampleDate: Date = .distantPast
    @ObservationIgnored private var lastActivityPersistDate: Date = .distantPast
    @ObservationIgnored private let maxActivityHRSamples: Int = 7200
    @ObservationIgnored private let maxActivityRawRR: Int = 120_000
    @ObservationIgnored private var preActivityECGEnabled: Bool? = nil

    // Strap-detach auto-disconnect watchdog (MainActor-only)
    @ObservationIgnored private var strapWatchdogTimer: Timer?
    @ObservationIgnored private var connectedAtDate: Date?
    @ObservationIgnored private var lastValidStrapContactDate: Date?
    @ObservationIgnored private var strapDetachedSince: Date?

    // CR2025 Coulomb-interpolated battery & power model (MainActor-only)
    @ObservationIgnored private var lastRawBatteryLevel: Int?
    @ObservationIgnored private var consumedSinceRawMAh: Double = 0.0
    @ObservationIgnored private var powerTimer: Timer?
    @ObservationIgnored private var lastPowerTickDate: Date?
    @ObservationIgnored private var lastPowerPersistDate: Date = .distantPast
    @ObservationIgnored private var lastBatteryRefreshDate: Date = .distantPast
    @ObservationIgnored private var backgroundObserver: NSObjectProtocol?
    @ObservationIgnored private var h10BackupStartTask: Task<Void, Never>?
    @ObservationIgnored private let cr2025NominalCapacityMAh: Double = 165.0

    // MARK: - Init

    private init() {
        let schema = Schema([
            RhythmEventRecord.self,
            SleepSessionRecord.self,
            ActivitySessionRecord.self,
            LiveSessionRecord.self,
            ShoeRecord.self
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        do {
            self.modelContainer = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            self.storageErrorMessage = "Datenbank konnte nicht dauerhaft geöffnet werden (\(error.localizedDescription)). Daten dieser Sitzung werden nur temporär gespeichert."
            let fallback = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            do {
                self.modelContainer = try ModelContainer(for: schema, configurations: [fallback])
            } catch let fallbackError {
                self.storageErrorMessage = "Kritischer Speicherfehler: \(fallbackError.localizedDescription)"
                fatalError("In-memory ModelContainer konnte nicht initialisiert werden: \(fallbackError)")
            }
        }

        let loadedConfig = Self.loadConfig(from: .standard)
        self.config = loadedConfig
        if let goalData = UserDefaults.standard.data(forKey: DefaultsKey.weeklyGoalConfig),
           let decodedGoal = try? JSONDecoder().decode(WeeklyGoalConfig.self, from: goalData) {
            self.weeklyGoalConfig = decodedGoal
        } else {
            self.weeklyGoalConfig = WeeklyGoalConfig(metric: .distanceKm, targetValue: 30.0)
        }
        self.smartAlarmConfig = Self.loadSmartAlarmConfig(from: .standard)
        self.voiceCoachConfig = Self.loadVoiceCoachConfig(from: .standard)
        self.autoDisconnectOffStrap = UserDefaults.standard.object(forKey: DefaultsKey.autoDisconnectOffStrap) == nil
            ? true
            : UserDefaults.standard.bool(forKey: DefaultsKey.autoDisconnectOffStrap)
        self.autoConnectOnLaunch = UserDefaults.standard.bool(forKey: DefaultsKey.autoConnectOnLaunch)
        self.h10OfflineBackupEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.h10OfflineBackupEnabled)
        self.sleepMovementTrackingEnabled = UserDefaults.standard.object(forKey: DefaultsKey.sleepMovementTrackingEnabled) == nil
            ? true
            : UserDefaults.standard.bool(forKey: DefaultsKey.sleepMovementTrackingEnabled)
        self.alertsEnabled = UserDefaults.standard.bool(forKey: DefaultsKey.alertsEnabled)

        // One-time migration for existing installs that still had legacy 130 Hz ECG persisted as `true`
        if !UserDefaults.standard.bool(forKey: DefaultsKey.powerDefaultsMigratedV1) {
            UserDefaults.standard.set(false, forKey: DefaultsKey.ecgStreamEnabled)
            UserDefaults.standard.set(true, forKey: DefaultsKey.powerDefaultsMigratedV1)
        }
        let initialECGEnabled: Bool = UserDefaults.standard.object(forKey: DefaultsKey.ecgStreamEnabled) == nil
            ? false
            : UserDefaults.standard.bool(forKey: DefaultsKey.ecgStreamEnabled)
        self.isECGStreamEnabled = initialECGEnabled
        let savedAge = UserDefaults.standard.object(forKey: DefaultsKey.userAge) as? Int ?? 35
        self.userAge = min(90, max(15, savedAge))
        self.useCustomMaxHR = UserDefaults.standard.bool(forKey: DefaultsKey.useCustomMaxHR)
        let defaultMaxHR = Int(HeartRateZone.estimatedMaxHR(age: min(90, max(15, savedAge))).rounded())
        let savedCustomMaxHR = UserDefaults.standard.object(forKey: DefaultsKey.customMaxHR) as? Int ?? defaultMaxHR
        self.customMaxHR = min(230, max(120, savedCustomMaxHR))
        self.useKarvonenZones = UserDefaults.standard.bool(forKey: DefaultsKey.useKarvonenZones)
        let savedManualRHR = UserDefaults.standard.object(forKey: DefaultsKey.manualRestingHR) as? Int ?? 58
        self.manualRestingHR = min(100, max(35, savedManualRHR))
        if let rawMode = UserDefaults.standard.string(forKey: DefaultsKey.hrZoneModelMode),
           let decodedMode = HRZoneModelMode(rawValue: rawMode) {
            self.hrZoneModelMode = decodedMode
        } else {
            self.hrZoneModelMode = .percentageMaxHR
        }
        let savedLT1 = UserDefaults.standard.object(forKey: DefaultsKey.manualLT1BPM) as? Int ?? 150
        let savedLT2 = UserDefaults.standard.object(forKey: DefaultsKey.manualLT2BPM) as? Int ?? 175
        self.manualLT1BPM = min(220, max(70, savedLT1))
        self.manualLT2BPM = min(230, max(85, savedLT2))
        if let anchorsData = UserDefaults.standard.data(forKey: DefaultsKey.activeThresholdAnchors),
           let decodedAnchors = try? JSONDecoder().decode(ThresholdAnchors.self, from: anchorsData) {
            self.activeThresholdAnchors = decodedAnchors
        }
        if let propData = UserDefaults.standard.data(forKey: DefaultsKey.pendingThresholdProposal),
           let decodedProp = try? JSONDecoder().decode(ThresholdZoneProposal.self, from: propData) {
            self.pendingThresholdProposal = decodedProp
        }
        if let histData = UserDefaults.standard.data(forKey: DefaultsKey.thresholdHistory),
           let decodedHist = try? JSONDecoder().decode([ThresholdAnchors].self, from: histData) {
            self.thresholdHistory = decodedHist
        }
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
            onHR: { [weak self] hr, rrIntervals, contact in
                analysisPipeline.enqueueHR(hr: hr, rrIntervals: rrIntervals, contact: contact)
                Task { @MainActor [weak self] in
                    self?.noteHeartRateContact(hr: hr, contact: contact)
                }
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
            },
            onExerciseRecordingReady: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleExerciseRecordingFeatureReady()
                }
            }
        ))

        loadTodayCounts()
        refreshMeasuredRestingHR()
        restoreUnfinishedSessionIfNeeded()
        closeStaleUnfinishedActivities()
        closeStaleLiveSessions()
        setupLocationCallbacks()
        bleManager.setAutoReconnectAllowed(activeSession != nil)
        bleManager.setECGStreamingEnabled(initialECGEnabled)
        syncSleepACCStreaming()
        bleManager.reportInitialBluetoothState()

        alarmAudio.onAudioFailure = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.isSmartAlarmRinging else { return }
                self.alarmScheduler.scheduleBackupAlarms(for: Date().addingTimeInterval(30.0))
                if let reason = self.smartAlarmTriggerReason {
                    self.alarmScheduler.fireImmediateWakeNotification(reason: reason)
                }
            }
        }
        if autoConnectOnLaunch || activeSession != nil,
           let remembered = deviceId, !remembered.isEmpty {
            bleManager.connect(rememberedDeviceId: remembered)
        }
    }

    // MARK: - Connection API

    func connect() {
        guard !connection.isActiveOrBusy else { return }
        bleManager.connect(rememberedDeviceId: deviceId)
    }

    func disconnect() {
        bleManager.setAutoReconnectAllowed(false)
        bleManager.disconnect()
    }

    func forgetDevice() {
        bleManager.setAutoReconnectAllowed(false)
        bleManager.forgetDevice()
        deviceId = nil
        deviceName = nil
        batteryLevel = nil
        preciseBatteryPercent = nil
        estimatedRemainingHours = nil
        lastRawBatteryLevel = nil
        consumedSinceRawMAh = 0.0
        userDefaults.removeObject(forKey: DefaultsKey.deviceId)
        userDefaults.removeObject(forKey: DefaultsKey.deviceName)
        userDefaults.removeObject(forKey: DefaultsKey.lastRawBattery)
        userDefaults.removeObject(forKey: DefaultsKey.consumedSinceRawMAh)
    }

    // MARK: - Live ECG Snapshot

    /// Last `seconds` of ECG for drawing (thread-safe snapshot, cheap; UI polls at ~30 fps).
    func ecgWindow(seconds: Double) -> [ECGSample] {
        pipeline.ecgWindow(seconds: seconds)
    }

    // MARK: - Night Session API

    func startNight() {
        guard activeSession == nil, activeActivity == nil, !isFinishingSession else { return }
        if isSmartAlarmDemoActive {
            stopSmartAlarmDemo()
        }
        closeActiveLiveSession()

        let now = Date()
        let session = SleepSessionRecord(startDate: now)
        let context = modelContainer.mainContext
        context.insert(session)
        try? context.save()

        activeSession = session
        sessionEpochs = []
        sessionRawRR = []
        lastEpochPersistDate = now

        // Enforce 1 Hz HR/RR power-saving mode for sleep (disables 130 Hz ECG),
        // enable standalone 25 Hz ACC for movement & sleep position if enabled,
        // and allow automatic reconnects while this sleep session is active.
        isECGStreamEnabled = false
        bleManager.setAutoReconnectAllowed(true)
        syncSleepACCStreaming()

        let exerciseId = "H10_\(Int(now.timeIntervalSince1970))"
        activeExerciseId = exerciseId
        userDefaults.set(exerciseId, forKey: DefaultsKey.activeExerciseId)

        pipeline.startNight(discardPriorEpochs: true)

        if smartAlarmConfig.isEnabled {
            armSmartAlarm(from: now)
        } else {
            disarmSmartAlarm()
        }

        if h10OfflineBackupEnabled {
            h10BackupStartTask?.cancel()
            let taskExerciseId = exerciseId
            h10BackupStartTask = Task { [weak self] in
                guard let self = self else { return }
                let started = await self.bleManager.startH10RRRecording(exerciseId: taskExerciseId)
                // Guard against fast startNight -> stopNight races so no orphaned H10 recording remains active.
                guard !Task.isCancelled,
                      self.activeSession != nil,
                      self.activeExerciseId == taskExerciseId else {
                    if started {
                        await self.bleManager.stopAndDiscardH10RRRecording(expectedExerciseId: taskExerciseId)
                    }
                    return
                }
                self.isOfflineBackupActive = started
                self.recomputePowerMetrics()
            }
        } else {
            isOfflineBackupActive = false
            recomputePowerMetrics()
        }
    }

    func stopNight() async -> UUID? {
        guard let session = activeSession, !isFinishingSession else { return nil }
        isFinishingSession = true
        defer { isFinishingSession = false }

        h10BackupStartTask?.cancel()
        h10BackupStartTask = nil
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

        // Only block on the slow 20–40 s BLE download of H10 backup RR when live stream actually has gaps
        // (< 95% coverage of elapsed night duration or any gap > 3 min).
        let elapsedNightSec = max(0.0, Date().timeIntervalSince(sessionStartDate))
        let hasCompleteLiveCoverage = Self.hasCompleteLiveCoverage(
            epochs: sessionEpochs,
            elapsedSeconds: elapsedNightSec
        )

        let backupRR: [RRInterval]
        if !h10OfflineBackupEnabled && !isOfflineBackupActive {
            backupRR = []
            // Still ensure no orphaned H10 internal recording is left running on the pod
            _ = await bleManager.stopOrphanedH10RecordingIfAny()
        } else if hasCompleteLiveCoverage {
            backupRR = []
            // Await the fast (~0.3 s) stop+remove command BEFORE finishing so the H10 never stays stuck recording!
            await bleManager.stopAndDiscardH10RRRecording(expectedExerciseId: expectedExerciseId)
        } else {
            backupRR = await bleManager.stopAndFetchH10RRRecording(
                expectedExerciseId: expectedExerciseId,
                sessionStartDate: sessionStartDate
            )
        }

        let epochLen = config.epochSeconds
        let capturedEpochs = sessionEpochs
        let capturedRawRR = sessionRawRR
        let capturedAge = userAge
        let history = historicalNights(before: sessionStartDate)

        // Offload CPU analysis off MainActor so UI stays responsive
        let analyzed = await Task.detached(priority: .userInitiated) { () -> (finalEpochs: [EpochSummary], mergedRawRR: [RawSleepRR], usedBackup: Bool, result: SleepAnalysisResult) in
            let baseEpochs: [EpochSummary]
            let usedBackup: Bool
            if !backupRR.isEmpty {
                let backupEpochs = RRBackupAnalyzer.epochs(from: backupRR, epochSeconds: epochLen)
                let merged = RRBackupAnalyzer.merge(stream: capturedEpochs, backup: backupEpochs)
                usedBackup = merged.contains { $0.source == .backupRR }
                baseEpochs = merged
            } else {
                baseEpochs = capturedEpochs.sorted { $0.start < $1.start }
                usedBackup = baseEpochs.contains { $0.source == .backupRR }
            }

            let backupRawRR = backupRR.map { RawSleepRR(t: $0.t, ms: $0.ms, source: .backupRR) }
            let mergedRawRR = RRFiltering.mergeRawRR(stream: capturedRawRR, backup: backupRawRR)
            let finalEpochs = mergedRawRR.isEmpty ? baseEpochs : SleepAnalyzer.enrichEpochs(baseEpochs, rawRR: mergedRawRR)
            let result = SleepAnalyzer.analyze(
                epochs: finalEpochs,
                rawRR: mergedRawRR,
                userAge: capturedAge,
                history: history
            )
            return (finalEpochs, mergedRawRR, usedBackup, result)
        }.value

        let finalEpochs = analyzed.finalEpochs
        let mergedRawRR = analyzed.mergedRawRR
        let usedBackup = analyzed.usedBackup
        let result = analyzed.result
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

        do {
            try modelContainer.mainContext.save()
        } catch {
            storageErrorMessage = "Schlafsession konnte nicht gespeichert werden: \(error.localizedDescription)"
            return nil
        }
        refreshMeasuredRestingHR()

        activeSession = nil
        sessionEpochs = []
        sessionRawRR = []
        activeExerciseId = nil
        isOfflineBackupActive = false
        userDefaults.removeObject(forKey: DefaultsKey.activeExerciseId)
        bleManager.setAutoReconnectAllowed(false)
        syncSleepACCStreaming()
        recomputePowerMetrics()

        // Automatically disconnect H10 after sleep ends so the pod enters deep sleep immediately
        if connection.isActiveOrBusy {
            bleManager.disconnect()
            autoDisconnectNotice = "Schlaf beendet – Polar H10 automatisch getrennt (Batterieschutz)."
        }

        AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
        return sessionID
    }

    private func syncSleepACCStreaming() {
        bleManager?.setACCStreamingEnabled(activeSession != nil && sleepMovementTrackingEnabled)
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
            rawRR: rawRR,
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
        AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
    }

    /// Non-blocking variant of `reanalyzeSession(_:)` that runs CPU-heavy SleepAnalyzer work off the MainActor.
    func reanalyzeSessionAsync(_ session: SleepSessionRecord) async {
        let epochs = session.epochs
        guard !epochs.isEmpty else { return }
        let rawRR = session.rawRR
        let capturedAge = userAge
        let history = historicalNights(before: session.startDate)
        let sessionID = session.id

        let analyzed = await Task.detached(priority: .userInitiated) { () -> ([EpochSummary], SleepAnalysisResult) in
            let enriched = rawRR.isEmpty ? epochs : SleepAnalyzer.enrichEpochs(epochs, rawRR: rawRR)
            let result = SleepAnalyzer.analyze(
                epochs: enriched,
                rawRR: rawRR,
                userAge: capturedAge,
                history: history
            )
            return (enriched, result)
        }.value

        session.epochs = analyzed.0
        session.result = analyzed.1
        session.score = analyzed.1.score
        session.totalSleepMinutes = analyzed.1.totalSleepMinutes
        session.vesCount = analyzed.1.vesCount
        session.svesCount = analyzed.1.svesCount
        session.afibSuspectedMinutes = computeAFibMinutes(forSessionID: sessionID)
        do {
            try modelContainer.mainContext.save()
        } catch {
            storageErrorMessage = "Schlafsession konnte nicht gespeichert werden: \(error.localizedDescription)"
            return nil
        }
        refreshMeasuredRestingHR()
        AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
    }

    private static func hasCompleteLiveCoverage(epochs: [EpochSummary], elapsedSeconds: Double) -> Bool {
        guard elapsedSeconds >= 60.0, !epochs.isEmpty else { return false }
        let sorted = epochs.sorted { $0.start < $1.start }
        var coveredSec = 0.0
        var prevEnd: Double? = nil
        for ep in sorted {
            let dur = max(0.0, ep.duration)
            if let pe = prevEnd {
                if (ep.start - pe) > 180.0 {
                    return false
                }
                let overlap = max(0.0, pe - ep.start)
                coveredSec += max(0.0, dur - overlap)
            } else {
                coveredSec += dur
            }
            prevEnd = max(prevEnd ?? ep.start, ep.start + dur)
        }
        return (coveredSec / elapsedSeconds) >= 0.95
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

    /// Runs a fast 12-second demo of sunrise brightness (screen + Hue/Innr lamp) + synthesized fade-in alarm
    /// inside Nightstand mode without affecting any real sleep session.
    func startSmartAlarmDemo() {
        guard activeSession == nil else { return }
        stopSmartAlarmDemo()
        isSmartAlarmDemoActive = true
        isSmartAlarmRinging = true
        smartAlarmSoundActive = false
        smartAlarmTriggerReason = .lightSleepTransition
        smartAlarmFadeProgress = 0.02
        alarmRingStartedAt = Date()
        SmartLightController.shared.resetRampTracking()
        if smartAlarmConfig.sunriseEnabled {
            SmartLightController.shared.applySunriseProgress(0.02, force: true)
        }

        let soundDelayFrac = smartAlarmConfig.sunriseEnabled
            ? min(0.60, Double(smartAlarmConfig.soundDelayPercent) / 100.0)
            : 0.0
        if soundDelayFrac <= 0.01 {
            smartAlarmSoundActive = true
            alarmAudio.startAlarm(
                sound: smartAlarmConfig.sound,
                fadeInSeconds: 8,
                maxVolume: smartAlarmConfig.maxAlarmVolume
            )
        }

        alarmTimer?.invalidate()
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isSmartAlarmDemoActive else { return }
                let elapsed = Date().timeIntervalSince(self.alarmRingStartedAt ?? Date())
                let p = min(1.0, max(0.02, elapsed / 12.0))
                self.smartAlarmFadeProgress = p
                if self.smartAlarmConfig.sunriseEnabled {
                    SmartLightController.shared.applySunriseProgress(p)
                }
                if !self.smartAlarmSoundActive && p >= soundDelayFrac {
                    self.smartAlarmSoundActive = true
                    self.alarmAudio.startAlarm(
                        sound: self.smartAlarmConfig.sound,
                        fadeInSeconds: 6,
                        maxVolume: self.smartAlarmConfig.maxAlarmVolume
                    )
                }
            }
        }
    }

    func stopSmartAlarmDemo() {
        guard isSmartAlarmDemoActive else { return }
        alarmTimer?.invalidate()
        alarmTimer = nil
        alarmAudio.stop()
        SmartLightController.shared.handleAlarmDismiss()
        isSmartAlarmDemoActive = false
        isSmartAlarmRinging = false
        smartAlarmSoundActive = false
        smartAlarmTriggerReason = nil
        smartAlarmFadeProgress = 0.0
        alarmRingStartedAt = nil
    }

    func snoozeSmartAlarm() {
        guard isSmartAlarmRinging, !isSmartAlarmDemoActive, activeSession != nil else { return }
        alarmAudio.stop()
        let now = Date()
        let duration = TimeInterval(max(1, smartAlarmConfig.snoozeMinutes) * 60)
        let until = now.addingTimeInterval(duration)

        isSmartAlarmRinging = false
        smartAlarmSoundActive = false
        isSmartAlarmSnoozing = true
        alarmSnoozeStartedAt = now
        smartAlarmSnoozeUntil = until
        alarmRingStartedAt = nil
        smartAlarmFadeProgress = 0.0

        userDefaults.set(until.timeIntervalSince1970, forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)
        alarmScheduler.scheduleBackupAlarms(for: until)
        SmartLightController.shared.dimForSnooze()
    }

    func resumeSmartAlarmAudioIfNeededOnForeground() {
        guard isSmartAlarmRinging, !isSmartAlarmDemoActive, smartAlarmSoundActive, !alarmAudio.isPlaying else { return }
        if alarmAudio.startAlarm(
            sound: smartAlarmConfig.sound,
            fadeInSeconds: smartAlarmConfig.fadeInSeconds,
            maxVolume: smartAlarmConfig.maxAlarmVolume
        ) {
            alarmScheduler.cancelBackupAlarms()
        }
    }

    func dismissSmartAlarm(stopNightAndAnalyze: Bool) async -> UUID? {
        disarmSmartAlarm()
        if stopNightAndAnalyze {
            return await stopNight()
        }
        return nil
    }

    private func armSmartAlarm(
        from referenceDate: Date,
        restoredTarget: Date? = nil,
        restoredSnoozeUntil: Date? = nil
    ) {
        alarmAudio.stop()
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
        smartAlarmSoundActive = false
        smartAlarmTriggerReason = nil
        smartAlarmFadeProgress = 0.0
        alarmRingStartedAt = nil

        userDefaults.set(target.timeIntervalSince1970, forKey: DefaultsKey.smartAlarmTargetTimestamp)

        if let snoozeUntil = restoredSnoozeUntil, snoozeUntil > referenceDate {
            isSmartAlarmSnoozing = true
            smartAlarmSnoozeUntil = snoozeUntil
            let snoozeDur = TimeInterval(max(1, smartAlarmConfig.snoozeMinutes) * 60)
            alarmSnoozeStartedAt = snoozeUntil.addingTimeInterval(-snoozeDur)
            userDefaults.set(snoozeUntil.timeIntervalSince1970, forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)
            alarmScheduler.scheduleBackupAlarms(for: snoozeUntil)
        } else {
            isSmartAlarmSnoozing = false
            smartAlarmSnoozeUntil = nil
            alarmSnoozeStartedAt = nil
            userDefaults.removeObject(forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)
            alarmScheduler.scheduleBackupAlarms(for: target)
        }

        SmartLightController.shared.resetRampTracking()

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
        isSmartAlarmDemoActive = false
        smartAlarmSoundActive = false
        isSmartAlarmSnoozing = false
        smartAlarmSnoozeUntil = nil
        smartAlarmTargetDate = nil
        smartAlarmTriggerReason = nil
        smartAlarmFadeProgress = 0.0
        alarmRingStartedAt = nil
        alarmSnoozeStartedAt = nil
        userDefaults.removeObject(forKey: DefaultsKey.smartAlarmTargetTimestamp)
        userDefaults.removeObject(forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)
        SmartLightController.shared.handleAlarmDismiss()
    }

    private func tickSmartAlarm() {
        guard activeSession != nil, isSmartAlarmArmed else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSmartAlarmTickDate) >= 0.8 else { return }
        lastSmartAlarmTickDate = now

        if isSmartAlarmRinging {
            let lightDuration = Double(max(1, smartAlarmConfig.lightRampMinutes) * 60)
            let elapsed = now.timeIntervalSince(alarmRingStartedAt ?? now)
            smartAlarmFadeProgress = min(1.0, max(0.02, elapsed / lightDuration))
            if smartAlarmConfig.sunriseEnabled {
                SmartLightController.shared.applySunriseProgress(smartAlarmFadeProgress)
            }
            let soundThreshold = smartAlarmConfig.sunriseEnabled
                ? min(1.0, max(0.0, Double(smartAlarmConfig.soundDelayPercent) / 100.0))
                : 0.0
            if !smartAlarmSoundActive && smartAlarmFadeProgress >= soundThreshold {
                smartAlarmSoundActive = true
                let audioStarted = alarmAudio.startAlarm(
                    sound: smartAlarmConfig.sound,
                    fadeInSeconds: smartAlarmConfig.fadeInSeconds,
                    maxVolume: smartAlarmConfig.maxAlarmVolume
                )
                if audioStarted {
                    alarmScheduler.cancelBackupAlarms()
                } else {
                    alarmScheduler.scheduleBackupAlarms(for: now.addingTimeInterval(30.0))
                }
                if !audioStarted || UIApplication.shared.applicationState != .active {
                    if let reason = smartAlarmTriggerReason {
                        alarmScheduler.fireImmediateWakeNotification(reason: reason)
                    }
                }
            }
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

        // Pre-sunrise warm glow in Nightstand mode & optional external lamp during final 3 minutes before target
        if smartAlarmConfig.sunriseEnabled {
            let remaining = target.timeIntervalSince(now)
            if remaining <= 180.0 && remaining > 0 {
                smartAlarmFadeProgress = max(smartAlarmFadeProgress, min(0.35, (180.0 - remaining) / 180.0 * 0.35))
                SmartLightController.shared.applySunriseProgress(smartAlarmFadeProgress)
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
        let wasSnoozeRelapse = isSmartAlarmSnoozing
        let existingFade = smartAlarmFadeProgress
        let lightDuration = Double(max(1, smartAlarmConfig.lightRampMinutes) * 60)
        isSmartAlarmRinging = true
        smartAlarmSoundActive = false
        isSmartAlarmSnoozing = false
        smartAlarmSnoozeUntil = nil
        alarmSnoozeStartedAt = nil
        // Backdate alarmRingStartedAt by any pre-sunrise progress already reached so lamp/screen never drop from 35% -> 2%
        alarmRingStartedAt = now.addingTimeInterval(-existingFade * lightDuration)
        smartAlarmTriggerReason = reason
        smartAlarmFadeProgress = max(existingFade, 0.02)
        if smartAlarmConfig.sunriseEnabled {
            SmartLightController.shared.applySunriseProgress(smartAlarmFadeProgress, force: true)
        }

        userDefaults.removeObject(forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)

        let soundThreshold = (smartAlarmConfig.sunriseEnabled && !wasSnoozeRelapse)
            ? min(1.0, max(0.0, Double(smartAlarmConfig.soundDelayPercent) / 100.0))
            : 0.0
        if smartAlarmFadeProgress >= soundThreshold {
            smartAlarmSoundActive = true
            let audioStarted = alarmAudio.startAlarm(
                sound: smartAlarmConfig.sound,
                fadeInSeconds: smartAlarmConfig.fadeInSeconds,
                maxVolume: smartAlarmConfig.maxAlarmVolume
            )
            if audioStarted {
                alarmScheduler.cancelBackupAlarms()
            } else {
                alarmScheduler.scheduleBackupAlarms(for: now.addingTimeInterval(60.0))
            }
            if !audioStarted || UIApplication.shared.applicationState != .active {
                alarmScheduler.fireImmediateWakeNotification(reason: reason)
            }
        } else {
            // Keep backup notification armed while silent sunrise light lead runs
            let lightDuration = Double(max(1, smartAlarmConfig.lightRampMinutes) * 60)
            let soundEta = lightDuration * max(0.1, soundThreshold - smartAlarmFadeProgress) + 60.0
            alarmScheduler.scheduleBackupAlarms(for: now.addingTimeInterval(soundEta))
        }

        if let session = activeSession, session.smartAlarmTriggeredAt == nil {
            session.smartAlarmTriggeredAt = now
            session.smartAlarmReasonRaw = reason.rawValue
            session.smartAlarmTargetTime = smartAlarmTargetDate
            session.smartAlarmDetailText = buildSmartAlarmDetailText(reason: reason)
            try? modelContainer.mainContext.save()
        }
    }

    private func buildSmartAlarmDetailText(reason: SmartAlarmTriggerReason) -> String {
        let medHR = currentNightMedianHR()
        let latest = sessionEpochs.last
        let latestHR = latest?.meanHR ?? heartRate.map { Double($0) }
        let latestAct = latest?.activity

        switch reason {
        case .microArousal:
            var parts: [String] = []
            if let hr = latestHR, let med = medHR {
                let delta = Int((hr - med).rounded())
                parts.append("Puls \(Int(hr.rounded())) bpm (\(delta >= 0 ? "+" : "")\(delta) bpm zum Nacht-Median \(Int(med.rounded())) bpm)")
            }
            if let act = latestAct, act >= 15 {
                parts.append("Bewegung \(Int(act.rounded())) mg")
            }
            return parts.isEmpty
                ? reason.explanation
                : "Mikro-Arousal im Weckfenster erkannt: \(parts.joined(separator: ", "))."

        case .lightSleepTransition:
            if let hr = latestHR, let med = medHR {
                return "Ruhiger Leichtschlaf-Übergang im Weckfenster: Puls \(Int(hr.rounded())) bpm (Median \(Int(med.rounded())) bpm), kein Tiefschlaf mehr."
            }
            return reason.explanation

        case .targetTimeFallback:
            if let target = smartAlarmTargetDate {
                return "Späteste Zielzeit (\(AppFormatters.time(target)) Uhr) erreicht – Wecker sicherheitshalber gestartet."
            }
            return reason.explanation

        case .smartSnoozeRelapse:
            if let hr = latestHR, let med = medHR {
                return "Smart-Snooze vorzeitig beendet: Puls auf \(Int(hr.rounded())) bpm unter den Nacht-Median (\(Int(med.rounded())) bpm) abgefallen."
            }
            return reason.explanation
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

    private func persistVoiceCoachConfig(_ cfg: VoiceCoachConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            userDefaults.set(data, forKey: DefaultsKey.voiceCoachConfig)
        }
    }

    private static func loadVoiceCoachConfig(from defaults: UserDefaults) -> VoiceCoachConfig {
        guard let data = defaults.data(forKey: DefaultsKey.voiceCoachConfig),
              let decoded = try? JSONDecoder().decode(VoiceCoachConfig.self, from: data) else {
            return .default
        }
        return decoded
    }

    func previewVoiceCoach() async {
        await voiceCoach.preview(config: voiceCoachConfig)
    }

    func speakCoachAnnouncement(_ text: String) {
        voiceCoach.speak(text, config: voiceCoachConfig)
    }

    func availableVoiceCoachVoices() -> [VoiceOption] {
        WorkoutVoiceCoach.availableVoices()
    }

    // MARK: - Activity Session API

    func startActivity(
        type: ActivityType,
        highFrequencyECG: Bool = true,
        gpsEnabled: Bool = false,
        autoPause: Bool = true,
        voiceCoachEnabled: Bool = true,
        targetZone: HeartRateZone? = nil,
        targetPaceSecPerKm: Double? = nil,
        intervalPlan: WorkoutIntervalPlan? = nil,
        negativeSplitPlan: NegativeSplitPlan? = nil
    ) {
        guard activeSession == nil, activeActivity == nil, !isFinishingSession else { return }
        cancelHRRCooldown()
        closeActiveLiveSession()

        preActivityECGEnabled = isECGStreamEnabled

        let now = Date()
        let record = ActivitySessionRecord(
            activityType: type,
            startDate: now,
            highFrequencyECG: highFrequencyECG,
            gpsEnabled: gpsEnabled
        )
        let context = modelContainer.mainContext
        context.insert(record)
        try? context.save()

        activeActivity = record
        activeActivityDuration = 0
        activeActivityMovingSeconds = 0
        activeActivityAvgHR = nil
        activeActivityMaxHR = nil
        activeActivityMinHR = nil
        activeActivityZone = nil
        activeActivityZoneSeconds = [:]
        activeActivityVESCount = 0
        activeActivitySVESCount = 0
        activeActivityGPSEnabled = gpsEnabled
        activeActivityDistanceMeters = 0
        activeActivityCurrentPaceSecPerKm = nil
        activeActivityCurrentSpeedKmh = 0
        activeActivityElevationGain = 0
        activeActivityElevationLoss = 0
        activeActivityCurrentGradePercent = 0
        activeActivityIsAutoPaused = false
        activeActivityRoutePoints = []
        activeActivityLaps = []
        activeActivityCurrentDFAAlpha1 = nil
        activeActivityDFAIsStale = false
        activeActivityTargetZone = targetZone
        activeActivityTargetPaceSecPerKm = targetPaceSecPerKm
        activeActivityIntervalStatus = nil
        activeActivityIsOffRoute = false

        activityHRSum = 0
        activityHRCount = 0
        activityRMSSDSum = 0
        activityRMSSDCount = 0
        activityDFASum = 0
        activityDFACount = 0
        activityCadenceSum = 0
        activityCadenceCount = 0
        activityBounceSum = 0
        activityBounceCount = 0
        lastDFAComputeDate = .distantPast
        lastValidDFADate = .distantPast
        activityVoiceCoachEnabled = voiceCoachEnabled
        lastAnnouncedKm = 0
        lastKmMovingSeconds = 0
        lastLapStartTime = now
        lastLapStartDist = 0
        lastLapHRSum = 0
        lastLapHRCount = 0
        activeIntervalPlan = intervalPlan
        activeNegativeSplitPlan = negativeSplitPlan
        activeNegativeSplitFeedback = nil
        activeNegativeSplitDeltaSec = nil
        lastAnnouncedIntervalStage = ""
        let effectiveVoiceEnabled = voiceCoachEnabled && voiceCoachConfig.isEnabled
        activityVoiceCoachEnabled = effectiveVoiceEnabled
        nextTimeAnnouncementSec = voiceCoachConfig.timeIntervalMinutes > 0
            ? Double(voiceCoachConfig.timeIntervalMinutes * 60)
            : .infinity
        nextDistanceAnnouncementMeters = voiceCoachConfig.distanceIntervalMeters > 0
            ? Double(voiceCoachConfig.distanceIntervalMeters)
            : .infinity
        lastDFAThresholdAnnouncedAt = .distantPast
        activityHRSamples = []
        activityRawRR = []
        lastActivitySampleDate = .distantPast
        lastActivityPersistDate = now
        lastActivityTickDate = now

        bleManager.setAutoReconnectAllowed(true)
        isECGStreamEnabled = highFrequencyECG
        pipeline.setActivityActive(true)

        if gpsEnabled {
            locationManager.start(activityType: type, autoPause: autoPause)
        }
        if effectiveVoiceEnabled {
            voiceCoach.speak("\(type.displayName) gestartet.", config: voiceCoachConfig)
        }

        activityTimer?.invalidate()
        activityTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickActivity()
            }
        }
    }

    func recordManualLap() {
        guard activeActivity != nil else { return }
        let now = Date()
        let lapDist = max(0, activeActivityDistanceMeters - lastLapStartDist)
        let lapHR = lastLapHRCount > 0 ? (lastLapHRSum / Double(lastLapHRCount)) : nil
        let lap = ActivityLap(
            index: activeActivityLaps.count + 1,
            start: lastLapStartTime.timeIntervalSince1970,
            end: now.timeIntervalSince1970,
            distanceMeters: lapDist,
            avgHR: lapHR
        )
        activeActivityLaps.append(lap)
        lastLapStartTime = now
        lastLapStartDist = activeActivityDistanceMeters
        lastLapHRSum = 0
        lastLapHRCount = 0
        if activityVoiceCoachEnabled {
            voiceCoach.speak("Runde \(lap.index) gespeichert.", config: voiceCoachConfig)
        }
    }

    func importGuidanceGPX(from data: Data) -> Int {
        let pts = WorkoutAnalytics.parseGPXRoute(from: data)
        activeActivityGuidanceRoute = pts
        activeActivityIsOffRoute = false
        return pts.count
    }

    func clearGuidanceRoute() {
        activeActivityGuidanceRoute = []
        activeActivityIsOffRoute = false
    }

    func adjustIndoorDistance(deltaKm: Double) {
        guard activeActivity != nil, !activeActivityGPSEnabled else { return }
        activeActivityDistanceMeters = max(0, activeActivityDistanceMeters + deltaKm * 1000.0)
        checkDistanceAnnouncementIfNeeded()
    }

    func setIndoorDistance(km: Double) {
        guard activeActivity != nil, !activeActivityGPSEnabled else { return }
        activeActivityDistanceMeters = max(0, km * 1000.0)
        checkDistanceAnnouncementIfNeeded()
    }

    func stopActivity(startHRRCooldown: Bool = false, finalManualDistanceKm: Double? = nil) -> UUID? {
        guard let activity = activeActivity else { return nil }
        if let manualKm = finalManualDistanceKm, manualKm >= 0, !activeActivityGPSEnabled {
            activeActivityDistanceMeters = manualKm * 1000.0
        }

        activityTimer?.invalidate()
        activityTimer = nil
        locationManager.stop()
        voiceCoach.stop()
        pipeline.setActivityActive(false)

        let now = Date()
        let duration = max(activeActivityDuration, now.timeIntervalSince(activity.startDate))
        let z1 = activeActivityZoneSeconds[.zone1, default: 0]
        let z2 = activeActivityZoneSeconds[.zone2, default: 0]
        let z3 = activeActivityZoneSeconds[.zone3, default: 0]
        let z4 = activeActivityZoneSeconds[.zone4, default: 0]
        let z5 = activeActivityZoneSeconds[.zone5, default: 0]

        let drift = WorkoutAnalytics.computeCardiacDriftPercent(points: activeActivityRoutePoints)
        let trimp = WorkoutAnalytics.computeEdwardsTRIMP(
            zone1Sec: z1, zone2Sec: z2, zone3Sec: z3, zone4Sec: z4, zone5Sec: z5
        )
        let avgDFA = activityDFACount > 0 ? (activityDFASum / Double(activityDFACount)) : nil
        let avgCad = activityCadenceCount > 0 ? (activityCadenceSum / Double(activityCadenceCount)) : nil
        let avgBounce = activityBounceCount > 0 ? (activityBounceSum / Double(activityBounceCount)) : nil

        activity.endDate = now
        activity.durationSeconds = duration
        activity.movingSeconds = activeActivityGPSEnabled ? max(1, activeActivityMovingSeconds) : duration
        activity.distanceMeters = activeActivityDistanceMeters
        activity.elevationGainMeters = activeActivityElevationGain
        activity.elevationLossMeters = activeActivityElevationLoss
        activity.cardiacDriftPercent = drift
        activity.avgDFAAlpha1 = avgDFA
        activity.avgCadenceSPM = avgCad
        activity.avgVerticalOscillationCm = avgBounce
        activity.trimpScore = trimp
        activity.avgHR = activeActivityAvgHR
        activity.maxHR = activeActivityMaxHR
        activity.minHR = activeActivityMinHR
        activity.avgRMSSD = activityRMSSDCount > 0 ? (activityRMSSDSum / Double(activityRMSSDCount)) : nil
        activity.vesCount = activeActivityVESCount
        activity.svesCount = activeActivitySVESCount
        activity.zone1Seconds = z1
        activity.zone2Seconds = z2
        activity.zone3Seconds = z3
        activity.zone4Seconds = z4
        activity.zone5Seconds = z5
        activity.hrSamples = activityHRSamples
        activity.rawRR = activityRawRR
        activity.routePoints = activeActivityRoutePoints
        activity.laps = activeActivityLaps

        // Assign default shoe if running/walking and a default shoe exists
        if activity.activityType == .running || activity.activityType == .walking {
            let shoeDesc = FetchDescriptor<ShoeRecord>(predicate: #Predicate { $0.isDefault == true })
            if let defShoe = (try? modelContainer.mainContext.fetch(shoeDesc))?.first {
                activity.shoeName = defShoe.name
            }
        }

        do {
            try modelContainer.mainContext.save()
        } catch {
            storageErrorMessage = "Aktivität konnte nicht gespeichert werden: \(error.localizedDescription)"
            return nil
        }

        let finishedID = activity.id
        let latestFreshSampleHR: Int? = activityHRSamples.last.flatMap { sample in
            (now.timeIntervalSince1970 - sample.t) <= 15.0 ? sample.hr : nil
        }
        let endHRForCooldown = heartRate ?? latestFreshSampleHR
        let shouldAutoUpload = StravaAPIClient.shared.autoUploadEnabled
            && StravaAPIClient.shared.isConnected
            && activeActivityGPSEnabled
            && activeActivityRoutePoints.count >= 5

        activeActivity = nil
        activeActivityDuration = 0
        activeActivityMovingSeconds = 0
        activeActivityAvgHR = nil
        activeActivityMaxHR = nil
        activeActivityMinHR = nil
        activeActivityZone = nil
        activeActivityZoneSeconds = [:]
        activeActivityVESCount = 0
        activeActivitySVESCount = 0
        activeActivityGPSEnabled = false
        activeActivityDistanceMeters = 0
        activeActivityCurrentPaceSecPerKm = nil
        activeActivityCurrentSpeedKmh = 0
        activeActivityElevationGain = 0
        activeActivityElevationLoss = 0
        activeActivityCurrentGradePercent = 0
        activeActivityIsAutoPaused = false
        activeActivityRoutePoints = []
        activeActivityLaps = []
        activeActivityCurrentDFAAlpha1 = nil
        activeActivityDFAIsStale = false
        activeActivityTargetZone = nil
        activeActivityTargetPaceSecPerKm = nil
        activeActivityIntervalStatus = nil
        activeActivityIsOffRoute = false
        activeIntervalPlan = nil
        activeNegativeSplitPlan = nil
        activeNegativeSplitFeedback = nil
        activeNegativeSplitDeltaSec = nil
        activityHRSamples = []
        activityRawRR = []

        bleManager.setAutoReconnectAllowed(false)
        if let previous = preActivityECGEnabled {
            preActivityECGEnabled = nil
            isECGStreamEnabled = previous
        }

        if startHRRCooldown, let baseHR = endHRForCooldown, baseHR > 40 {
            beginHRRCooldown(for: finishedID, baselineHR: baseHR)
        }

        if shouldAutoUpload {
            Task { [weak self] in
                guard let self = self else { return }
                do {
                    _ = try await self.uploadActivityToStrava(activity)
                } catch {
                    self.autoDisconnectNotice = "Auto-Strava-Upload fehlgeschlagen: \(error.localizedDescription)"
                }
            }
        }

        if connection == .connected {
            ensureActiveLiveSession()
        }

        AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
        return finishedID
    }

    // MARK: - 2-Minute Heart Rate Recovery (HRR) Cool-Down

    func beginHRRCooldown(for activityID: UUID, baselineHR: Int) {
        cancelHRRCooldown()
        hrrTargetActivityID = activityID
        hrrBaselineHR = baselineHR
        hrr1MinDropLive = nil
        hrr2MinDropLive = nil
        hrrCooldownRMSSDLive = hrv?.rmssd60
        hrrCooldownCompleted = false
        hrrReadings = [(elapsed: 0.0, hr: baselineHR, rmssd: hrv?.rmssd60)]
        hrrStartDate = Date()
        hrrCooldownRemainingSec = 120

        hrrTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickHRRCooldown()
            }
        }
    }

    func cancelHRRCooldown() {
        hrrTimer?.invalidate()
        hrrTimer = nil
        hrrStartDate = nil
        hrrReadings = []
        hrrCooldownRemainingSec = 0
        hrrCooldownCompleted = false
        hrrBaselineHR = nil
        hrr1MinDropLive = nil
        hrr2MinDropLive = nil
        hrrCooldownRMSSDLive = nil
        hrrTargetActivityID = nil
    }

    func dismissCompletedHRRCooldown() {
        if hrrCooldownCompleted {
            cancelHRRCooldown()
        }
    }

    private func tickHRRCooldown() {
        guard let start = hrrStartDate, let baseHR = hrrBaselineHR, let targetID = hrrTargetActivityID else {
            return
        }
        let elapsed = Date().timeIntervalSince(start)
        let elapsedInt = Int(elapsed)
        hrrCooldownRemainingSec = max(0, 120 - elapsedInt)

        if let hr = heartRate, hr > 30 {
            let rmssd = hrv?.rmssd60
            hrrCooldownRMSSDLive = rmssd
            if let last = hrrReadings.last, elapsed - last.elapsed < 0.8 {
                hrrReadings[hrrReadings.count - 1] = (elapsed: elapsed, hr: hr, rmssd: rmssd)
            } else {
                hrrReadings.append((elapsed: elapsed, hr: hr, rmssd: rmssd))
            }
        }

        // 1-Minute HRR capture (uses closest valid HR within 60 ± 15 s; never falls back to stale late HR)
        if elapsed >= 60.0 && hrr1MinDropLive == nil {
            let liveFallback = (elapsed <= 75.0 && (heartRate ?? 0) > 30) ? heartRate : nil
            if let hrAt1Min = closestHRRReading(around: 60.0, tolerance: 15.0) ?? liveFallback {
                let drop1 = max(0, baseHR - hrAt1Min)
                hrr1MinDropLive = drop1
                updateActivityHRR(id: targetID, drop1: drop1, drop2: nil)
            }
        }

        // 2-Minute HRR capture (waits up to 15 s grace period if HR was briefly nil at t=120 s)
        if elapsed >= 120.0 {
            let liveFallback2 = (elapsed <= 135.0 && (heartRate ?? 0) > 30) ? heartRate : nil
            let hrAt2Min = closestHRRReading(around: 120.0, tolerance: 15.0)
                ?? liveFallback2
                ?? (elapsed >= 135.0 ? hrrReadings.last(where: { $0.elapsed >= 90.0 && $0.elapsed <= 135.0 })?.hr : nil)

            if let hr2 = hrAt2Min {
                let drop2 = max(0, baseHR - hr2)
                hrr2MinDropLive = drop2
                if hrr1MinDropLive == nil, let hr1 = closestHRRReading(around: 60.0, tolerance: 25.0) {
                    hrr1MinDropLive = max(0, baseHR - hr1)
                }
                updateActivityHRR(id: targetID, drop1: hrr1MinDropLive, drop2: drop2)
                finishHRRCooldownKeepingSummary()
            } else if elapsed >= 135.0 {
                // Grace period exhausted with no HR samples in minute 2
                finishHRRCooldownKeepingSummary()
            }
        }
    }

    private func closestHRRReading(around targetSec: TimeInterval, tolerance: TimeInterval) -> Int? {
        let candidates = hrrReadings.filter { abs($0.elapsed - targetSec) <= tolerance }
        return candidates.min(by: { abs($0.elapsed - targetSec) < abs($1.elapsed - targetSec) })?.hr
    }

    private func finishHRRCooldownKeepingSummary() {
        hrrTimer?.invalidate()
        hrrTimer = nil
        hrrStartDate = nil
        hrrReadings = []
        hrrCooldownRemainingSec = 0
        hrrCooldownCompleted = true
    }

    private func updateActivityHRR(id: UUID, drop1: Int?, drop2: Int?) {
        let desc = FetchDescriptor<ActivitySessionRecord>(predicate: #Predicate { $0.id == id })
        guard let rec = (try? modelContainer.mainContext.fetch(desc))?.first else { return }
        if let d1 = drop1 { rec.hrr1MinDrop = d1 }
        if let d2 = drop2 { rec.hrr2MinDrop = d2 }
        try? modelContainer.mainContext.save()
        AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
    }

    // MARK: - Max HR Recalculation for Stored Activities

    @discardableResult
    func recalculateActivityZonesAndTRIMP(for record: ActivitySessionRecord) -> Bool {
        let samples = record.hrSamples
        guard let breakdown = WorkoutAnalytics.recomputeZonesAndTRIMP(
            samples: samples,
            totalDurationSeconds: record.durationSeconds,
            configuration: activeZoneConfiguration
        ) else {
            return false
        }
        record.zone1Seconds = breakdown.zone1Seconds
        record.zone2Seconds = breakdown.zone2Seconds
        record.zone3Seconds = breakdown.zone3Seconds
        record.zone4Seconds = breakdown.zone4Seconds
        record.zone5Seconds = breakdown.zone5Seconds
        record.trimpScore = breakdown.trimpScore
        try? modelContainer.mainContext.save()
        return true
    }

    @discardableResult
    func recalculateAllActivitiesForCurrentMaxHR() -> Int {
        let desc = FetchDescriptor<ActivitySessionRecord>()
        guard let all = try? modelContainer.mainContext.fetch(desc) else { return 0 }
        var updated = 0
        for rec in all where rec.endDate != nil {
            if recalculateActivityZonesAndTRIMP(for: rec) {
                updated += 1
            }
        }
        if updated > 0 {
            AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
        }
        return updated
    }

    /// Computes short-term RMSSD (ms) from raw activity RR intervals, allowing down to 245 ms
    /// (~245 bpm) for maximal efforts and filtering ectopic/artifact beats via a local median gate.
    nonisolated static func computeActivityRMSSD60(rrMs: [Double]) -> Double? {
        let n = rrMs.count
        guard n >= 12 else { return nil }
        var valid = Array(repeating: true, count: n)
        var scratch: [Double] = []
        scratch.reserveCapacity(12)
        for i in 0..<n {
            let v = rrMs[i]
            if !v.isFinite || v < RRFiltering.minPhysiologicalRRMs || v > RRFiltering.maxPhysiologicalRRMs {
                valid[i] = false
            }
        }
        for i in 0..<n where valid[i] {
            scratch.removeAll(keepingCapacity: true)
            let lo = max(0, i - 5)
            let hi = min(n - 1, i + 5)
            for j in lo...hi where j != i && valid[j] {
                scratch.append(rrMs[j])
            }
            guard scratch.count >= 3 else { continue }
            scratch.sort()
            let med = scratch[scratch.count / 2]
            if abs(rrMs[i] - med) > max(60.0, 0.22 * med) {
                valid[i] = false
            }
        }
        var sumSq = 0.0
        var pairCount = 0
        for i in 1..<n where valid[i - 1] && valid[i] {
            let diff = rrMs[i] - rrMs[i - 1]
            sumSq += diff * diff
            pairCount += 1
        }
        guard pairCount >= 10 else { return nil }
        let rmssd = (sumSq / Double(pairCount)).squareRoot()
        guard rmssd.isFinite, rmssd > 0, rmssd <= 180.0 else { return nil }
        return rmssd
    }

    /// Recalculates HR zones, TRIMP, and — when raw RR intervals were saved — both DFA-α1 (120 s window)
    /// and HRV/RMSSD (60 s window) curves plus their session averages off the MainActor.
    func recalculateActivityMetrics(for record: ActivitySessionRecord) async -> (updated: Bool, hasRawRR: Bool, message: String) {
        let zonesUpdated = recalculateActivityZonesAndTRIMP(for: record)
        let rawRR = record.rawRR
        let samples = record.hrSamples

        guard !rawRR.isEmpty, !samples.isEmpty else {
            if zonesUpdated {
                AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)
                return (true, false, "HR-Zonen & TRIMP neu berechnet. Für DFA-α1 & HRV fehlen rohe RR-Intervalle (ältere Aktivität).")
            }
            return (false, false, "Keine rohen RR-Intervalle gespeichert (ältere Aktivität) – DFA-α1 & HRV können erst ab neuen Läufen neu berechnet werden.")
        }

        let sortedRR = rawRR.sorted(by: { $0.t < $1.t })
        let computed = await Task.detached(priority: .userInitiated) { () -> (samples: [ActivityHRSample], avgDFA: Double?, avgRMSSD: Double?, dfaCount: Int, rmssdCount: Int) in
            var updatedSamples = samples
            var dfaSum = 0.0
            var dfaCount = 0
            var rmssdSum = 0.0
            var rmssdCount = 0

            var leftDFA = 0
            var leftRMSSD = 0
            var right = 0
            let totalRR = sortedRR.count

            var dfaBuf: [Double] = []
            var rmssdBuf: [Double] = []

            for i in 0..<updatedSamples.count {
                let targetT = updatedSamples[i].t
                while right < totalRR && sortedRR[right].t <= targetT {
                    right += 1
                }
                let cutDFA = targetT - 120.0
                while leftDFA < right && sortedRR[leftDFA].t < cutDFA {
                    leftDFA += 1
                }
                let cutRMSSD = targetT - 60.0
                while leftRMSSD < right && sortedRR[leftRMSSD].t < cutRMSSD {
                    leftRMSSD += 1
                }

                // Recompute DFA-α1 from the 120 s window using latest spline-interpolated algorithm
                let dfaLen = right - leftDFA
                if dfaLen >= 100 {
                    dfaBuf.removeAll(keepingCapacity: true)
                    for j in leftDFA..<right { dfaBuf.append(sortedRR[j].ms) }
                    if let res = WorkoutAnalytics.computeDFAResult(rrMs: dfaBuf) {
                        updatedSamples[i].dfaAlpha1 = res.alpha1
                        dfaSum += res.alpha1
                        dfaCount += 1
                    } else {
                        updatedSamples[i].dfaAlpha1 = nil
                    }
                } else {
                    updatedSamples[i].dfaAlpha1 = nil
                }

                // Recompute RMSSD (60 s) directly from raw RR intervals
                let rmssdLen = right - leftRMSSD
                if rmssdLen >= 12 {
                    rmssdBuf.removeAll(keepingCapacity: true)
                    for j in leftRMSSD..<right { rmssdBuf.append(sortedRR[j].ms) }
                    if let r = AppEngine.computeActivityRMSSD60(rrMs: rmssdBuf) {
                        updatedSamples[i].rmssd = r
                        rmssdSum += r
                        rmssdCount += 1
                    }
                }
            }

            return (
                samples: updatedSamples,
                avgDFA: dfaCount > 0 ? (dfaSum / Double(dfaCount)) : nil,
                avgRMSSD: rmssdCount > 0 ? (rmssdSum / Double(rmssdCount)) : nil,
                dfaCount: dfaCount,
                rmssdCount: rmssdCount
            )
        }.value

        guard !record.isDeleted, record.modelContext != nil else {
            return (false, true, "Aktivität wurde gelöscht.")
        }

        record.hrSamples = computed.samples
        record.avgDFAAlpha1 = computed.avgDFA
        record.avgRMSSD = computed.avgRMSSD
        try? modelContainer.mainContext.save()
        AppSyncManager.shared.syncIfConfigured(context: modelContainer.mainContext, silent: true)

        let msg = "Neu berechnet: \(computed.dfaCount) DFA-α1- & \(computed.rmssdCount) HRV-Punkte + Zonen/TRIMP aktualisiert."
        return (true, true, msg)
    }

    func refreshMeasuredRestingHR() {
        var desc = FetchDescriptor<SleepSessionRecord>(
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        desc.fetchLimit = 20
        guard let recent = try? modelContainer.mainContext.fetch(desc) else { return }
        let rhrs = recent
            .filter { $0.endDate != nil && $0.totalSleepMinutes >= 180.0 }
            .prefix(14)
            .compactMap { $0.result?.restingHR }
            .filter { $0.isFinite && $0 >= 32.0 && $0 <= 105.0 }
            .sorted()
        guard !rhrs.isEmpty else {
            measuredNocturnalRestingHR = nil
            return
        }
        measuredNocturnalRestingHR = rhrs[rhrs.count / 2]
    }

    // MARK: - Strava Upload

    func uploadActivityToStrava(_ record: ActivitySessionRecord) async throws -> String {
        if let existing = record.stravaUploadID, !existing.isEmpty {
            return existing
        }
        let targetID = record.id
        let pts = record.routePoints
        guard !pts.isEmpty else {
            throw StravaError.uploadFailed("Keine GPS-Route gespeichert (Indoor-Aktivität).")
        }
        let gpx = WorkoutAnalytics.generateGPX(
            name: "\(record.activityType.displayName) · H10 Sleep & ECG",
            activityType: record.activityType,
            startDate: record.startDate,
            points: pts
        )
        var descParts: [String] = []
        if let dfa = record.avgDFAAlpha1 {
            descParts.append(String(format: "DFA-α1 Ø %.2f", dfa))
        }
        if let drift = record.cardiacDriftPercent {
            descParts.append(String(format: "Cardiac Drift %.1f %%", drift))
        }
        if let hrr1 = record.hrr1MinDrop {
            descParts.append("HRR 1m: -\(hrr1) bpm")
        }
        if let trimp = record.trimpScore {
            descParts.append("TRIMP \(Int(trimp.rounded()))")
        }
        descParts.append("Polar H10 (\(record.highFrequencyECG ? "130 Hz EKG" : "1 Hz"))")

        let uploadID = try await StravaAPIClient.shared.uploadGPX(
            gpxString: gpx,
            name: record.activityType.displayName,
            description: descParts.joined(separator: " · "),
            activityType: record.activityType
        )
        // Re-fetch by UUID after await so deleting the activity mid-upload never mutates a detached model
        let desc = FetchDescriptor<ActivitySessionRecord>(predicate: #Predicate { $0.id == targetID })
        if let liveRecord = (try? modelContainer.mainContext.fetch(desc))?.first {
            liveRecord.stravaUploadID = uploadID
            try? modelContainer.mainContext.save()
        }
        return uploadID
    }

    private func setupLocationCallbacks() {
        locationManager.onUpdate = { [weak self] update in
            guard let self = self, self.activeActivity != nil else { return }
            var pt = update.point
            pt.hr = self.heartRate
            pt.cadence = self.cadenceSPM
            pt.dfaAlpha1 = self.activeActivityCurrentDFAAlpha1

            self.activeActivityDistanceMeters = update.totalDistanceMeters
            self.activeActivityCurrentSpeedKmh = update.currentSpeedMps * 3.6
            self.activeActivityCurrentPaceSecPerKm = update.currentSpeedMps > 0.35
                ? (1000.0 / update.currentSpeedMps)
                : nil
            self.activeActivityElevationGain = update.elevationGainMeters
            self.activeActivityElevationLoss = update.elevationLossMeters
            self.activeActivityCurrentGradePercent = update.currentGradePercent
            self.activeActivityIsAutoPaused = update.isAutoPaused

            if self.activeActivityRoutePoints.count < 14_400 {
                self.activeActivityRoutePoints.append(pt)
            }

            // Distance-based voice coach announcement (respects configurable interval)
            self.checkDistanceAnnouncementIfNeeded()

            // Off-route check for GPX breadcrumb guidance (check all points with early exit to avoid skipping turns)
            if !self.activeActivityGuidanceRoute.isEmpty {
                var onRoute = false
                for gp in self.activeActivityGuidanceRoute {
                    let d = WorkoutAnalytics.haversineMeters(lat1: pt.lat, lon1: pt.lon, lat2: gp.lat, lon2: gp.lon)
                    if d <= 45.0 {
                        onRoute = true
                        break
                    }
                }
                let off = !onRoute
                self.activeActivityIsOffRoute = off
                if off && self.activityVoiceCoachEnabled {
                    self.voiceCoach.announceOffRouteIfNeeded(config: self.voiceCoachConfig)
                }
            }

            // Keep activity metrics ticking reliably even when backgrounded
            self.tickActivity()
        }

        locationManager.onAutoPauseChanged = { [weak self] paused in
            guard let self = self, self.activeActivity != nil else { return }
            self.activeActivityIsAutoPaused = paused
            if self.activityVoiceCoachEnabled {
                self.voiceCoach.announceAutoPause(paused, config: self.voiceCoachConfig)
            }
        }
    }

    private func buildVoiceCoachSnapshot() -> VoiceCoachSnapshot {
        let activeType = activeActivity?.activityType ?? .other
        let moving = activeActivityGPSEnabled ? activeActivityMovingSeconds : activeActivityDuration
        let avgPace: Double? = (activeActivityDistanceMeters >= 50 && moving > 10)
            ? (moving / (activeActivityDistanceMeters / 1000.0))
            : nil
        let avgSpeed: Double? = (activeActivityDistanceMeters >= 50 && moving > 10)
            ? ((activeActivityDistanceMeters / 1000.0) / (moving / 3600.0))
            : nil

        return VoiceCoachSnapshot(
            activityType: activeType,
            durationSeconds: moving,
            distanceMeters: activeActivityDistanceMeters,
            currentHR: heartRate,
            avgHR: activeActivityAvgHR,
            zone: activeActivityZone,
            dfaAlpha1: activeActivityCurrentDFAAlpha1,
            rmssd: hrv?.rmssd60,
            currentPaceSecPerKm: activeActivityCurrentPaceSecPerKm,
            currentSpeedKmh: activeActivityCurrentSpeedKmh,
            avgPaceSecPerKm: avgPace,
            avgSpeedKmh: avgSpeed,
            cadenceSPM: cadenceSPM,
            elevationGainMeters: activeActivityElevationGain
        )
    }

    private func checkDistanceAnnouncementIfNeeded() {
        guard activeActivity != nil else { return }
        let distStep = Double(voiceCoachConfig.distanceIntervalMeters)
        guard distStep > 0, activeActivityDistanceMeters >= nextDistanceAnnouncementMeters else { return }

        let reachedMeters = floor(activeActivityDistanceMeters / distStep) * distStep
        nextDistanceAnnouncementMeters = reachedMeters + distStep
        guard activityVoiceCoachEnabled && voiceCoachConfig.isEnabled else { return }

        let header: String
        if Int(reachedMeters) % 1000 == 0 {
            header = "\(Int(reachedMeters) / 1000) Kilometer erreicht."
        } else {
            let kmStr = String(format: "%.1f", reachedMeters / 1000.0).replacingOccurrences(of: ".", with: ",")
            header = "\(kmStr) Kilometer erreicht."
        }
        voiceCoach.announcePeriodicUpdate(
            header: header,
            snapshot: buildVoiceCoachSnapshot(),
            config: voiceCoachConfig
        )
    }

    private func tickActivity() {
        guard let activity = activeActivity else { return }
        let now = Date()
        let rawDt = now.timeIntervalSince(lastActivityTickDate)
        guard rawDt >= 0.8 else { return }
        let dt = min(10.0, max(0.0, rawDt))
        lastActivityTickDate = now

        activeActivityDuration = max(0, now.timeIntervalSince(activity.startDate))
        if !activeActivityIsAutoPaused {
            activeActivityMovingSeconds += dt
        }

        // Interval assistant progression
        if let plan = activeIntervalPlan {
            updateIntervalAssistant(plan: plan, elapsedSec: Int(activeActivityMovingSeconds))
        }

        // Compute DFA-alpha1 every 15 s from the latest 120 s of RR intervals (anchored to latest RR timestamp
        // so brief BLE buffering never cuts off the window); hold last valid value for up to 90 s during artifacts.
        if now.timeIntervalSince(lastDFAComputeDate) >= 15.0 {
            lastDFAComputeDate = now
            let anchorT = rrHistory.last?.t ?? now.timeIntervalSince1970
            let cutoff = anchorT - 120.0
            let windowRRs = rrHistory.filter { $0.t >= cutoff }.map(\.ms)
            if let dfaResult = WorkoutAnalytics.computeDFAResult(rrMs: windowRRs) {
                let alpha1 = dfaResult.alpha1
                activeActivityCurrentDFAAlpha1 = alpha1
                activeActivityDFAIsStale = false
                lastValidDFADate = now
                activityDFASum += alpha1
                activityDFACount += 1
                if activityVoiceCoachEnabled && voiceCoachConfig.isEnabled {
                    voiceCoach.announceDFAThresholdIfNeeded(dfa: alpha1, config: voiceCoachConfig)
                }
            } else if activeActivityCurrentDFAAlpha1 != nil && now.timeIntervalSince(lastValidDFADate) <= 90.0 {
                activeActivityDFAIsStale = true
            } else {
                activeActivityCurrentDFAAlpha1 = nil
                activeActivityDFAIsStale = false
            }
        }

        if let hr = heartRate, hr > 0 {
            let zone = HeartRateZone.zone(forHeartRate: Double(hr), configuration: activeZoneConfiguration)
            activeActivityZone = zone

            if !activeActivityIsAutoPaused {
                activityHRSum += Double(hr)
                activityHRCount += 1
                lastLapHRSum += Double(hr)
                lastLapHRCount += 1
                activeActivityAvgHR = activityHRSum / Double(activityHRCount)
                activeActivityMaxHR = max(activeActivityMaxHR ?? hr, hr)
                activeActivityMinHR = min(activeActivityMinHR ?? hr, hr)
                activeActivityZoneSeconds[zone, default: 0] += dt

                if activityVoiceCoachEnabled && voiceCoachConfig.isEnabled, let targetZ = activeActivityTargetZone {
                    voiceCoach.announceZoneAlertIfNeeded(currentZone: zone, targetZone: targetZ, config: voiceCoachConfig)
                }
            }

            let anchorT = rrHistory.last?.t ?? now.timeIntervalSince1970
            let cutoff60 = anchorT - 60.0
            let fallbackRMSSD = hrv?.rmssd60 ?? {
                let window60 = rrHistory.filter { $0.t >= cutoff60 }.map(\.ms)
                return Self.computeActivityRMSSD60(rrMs: window60)
            }()

            if let rmssd = fallbackRMSSD, rmssd.isFinite, rmssd > 0, !activeActivityIsAutoPaused {
                activityRMSSDSum += rmssd
                activityRMSSDCount += 1
            }

            if !activeActivityIsAutoPaused,
               (activity.activityType == .running || activity.activityType == .walking) {
                if let cad = cadenceSPM, cad.isFinite, cad >= 88 && cad <= 225 {
                    activityCadenceSum += cad
                    activityCadenceCount += 1
                }
                if let bounce = verticalOscillationCm, bounce.isFinite, bounce >= 2 && bounce <= 18 {
                    activityBounceSum += bounce
                    activityBounceCount += 1
                }
            }

            if now.timeIntervalSince(lastActivitySampleDate) >= 3.0 {
                if activityHRSamples.count < maxActivityHRSamples {
                    let isFootActivity = (activity.activityType == .running || activity.activityType == .walking)
                    activityHRSamples.append(
                        ActivityHRSample(
                            t: now.timeIntervalSince1970,
                            hr: hr,
                            rmssd: fallbackRMSSD,
                            dfaAlpha1: activeActivityCurrentDFAAlpha1,
                            cadenceSPM: isFootActivity ? cadenceSPM : nil,
                            verticalOscillationCm: isFootActivity ? verticalOscillationCm : nil,
                            balanceLeftPercent: isFootActivity ? balanceLeftPercent : nil,
                            respirationBPM: respirationRate
                        )
                    )
                }
                lastActivitySampleDate = now
            }
        }

        // Update live Negative-Split Pacer feedback when active
        if let nsPlan = activeNegativeSplitPlan, activeActivityGPSEnabled {
            if let fb = nsPlan.liveFeedback(
                currentDistanceKm: activeActivityDistanceMeters / 1000.0,
                currentPaceSecPerKm: activeActivityCurrentPaceSecPerKm
            ) {
                activeNegativeSplitFeedback = fb.label
                activeNegativeSplitDeltaSec = fb.deltaSecPerKm
            } else {
                activeNegativeSplitFeedback = nil
                activeNegativeSplitDeltaSec = nil
            }
        }

        // Time-based periodic voice coach announcement
        let timeStepSec = Double(voiceCoachConfig.timeIntervalMinutes * 60)
        let activeTime = activeActivityGPSEnabled ? activeActivityMovingSeconds : activeActivityDuration
        if timeStepSec > 0 && !activeActivityIsAutoPaused && activeTime >= nextTimeAnnouncementSec {
            let reachedSec = floor(activeTime / timeStepSec) * timeStepSec
            nextTimeAnnouncementSec = reachedSec + timeStepSec
            if activityVoiceCoachEnabled && voiceCoachConfig.isEnabled {
                let mins = Int(reachedSec / 60.0)
                voiceCoach.announcePeriodicUpdate(
                    header: "\(mins) Minuten.",
                    snapshot: buildVoiceCoachSnapshot(),
                    config: voiceCoachConfig
                )
            }
        }

        if now.timeIntervalSince(lastActivityPersistDate) >= 60.0 {
            activity.durationSeconds = activeActivityDuration
            activity.movingSeconds = activeActivityMovingSeconds
            activity.distanceMeters = activeActivityDistanceMeters
            activity.elevationGainMeters = activeActivityElevationGain
            activity.elevationLossMeters = activeActivityElevationLoss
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
            activity.avgDFAAlpha1 = activityDFACount > 0 ? (activityDFASum / Double(activityDFACount)) : nil
            activity.avgCadenceSPM = activityCadenceCount > 0 ? (activityCadenceSum / Double(activityCadenceCount)) : nil
            activity.avgVerticalOscillationCm = activityBounceCount > 0 ? (activityBounceSum / Double(activityBounceCount)) : nil
            activity.trimpScore = WorkoutAnalytics.computeEdwardsTRIMP(
                zone1Sec: activity.zone1Seconds,
                zone2Sec: activity.zone2Seconds,
                zone3Sec: activity.zone3Seconds,
                zone4Sec: activity.zone4Seconds,
                zone5Sec: activity.zone5Seconds
            )
            activity.hrSamples = activityHRSamples
            activity.rawRR = activityRawRR
            activity.routePoints = activeActivityRoutePoints
            activity.laps = activeActivityLaps
            try? modelContainer.mainContext.save()
            lastActivityPersistDate = now
        }
    }

    private func updateIntervalAssistant(plan: WorkoutIntervalPlan, elapsedSec: Int) {
        let warmupSec = plan.warmupMinutes * 60
        let cycleSec = plan.workSeconds + plan.restSeconds
        let totalWorkBlock = plan.repeats * cycleSec
        let stageKey: String
        let statusText: String
        let spoken: String

        if elapsedSec < warmupSec {
            let rem = warmupSec - elapsedSec
            stageKey = "warmup"
            statusText = "Einlaufen · noch \(AppFormatters.timer(seconds: Double(rem)))"
            spoken = "Einlaufen für \(plan.warmupMinutes) Minuten."
        } else if elapsedSec < warmupSec + totalWorkBlock {
            let inBlock = elapsedSec - warmupSec
            let rep = (inBlock / max(1, cycleSec)) + 1
            let inCycle = inBlock % max(1, cycleSec)
            if inCycle < plan.workSeconds {
                let rem = plan.workSeconds - inCycle
                stageKey = "work-\(rep)"
                statusText = "Intervall \(rep)/\(plan.repeats) (\(plan.targetWorkZone.shortName)) · \(AppFormatters.timer(seconds: Double(rem)))"
                spoken = "Intervall \(rep) von \(plan.repeats). Ziel \(plan.targetWorkZone.shortName)."
            } else {
                let rem = cycleSec - inCycle
                stageKey = "rest-\(rep)"
                statusText = "Erholung \(rep)/\(plan.repeats) · \(AppFormatters.timer(seconds: Double(rem)))"
                spoken = "Erholung \(rep). Locker weiterlaufen."
            }
        } else {
            stageKey = "cooldown"
            statusText = "Auslaufen · Cool-Down"
            spoken = "Alle Intervalle geschafft. Jetzt locker auslaufen."
        }

        activeActivityIntervalStatus = statusText
        if stageKey != lastAnnouncedIntervalStage {
            lastAnnouncedIntervalStage = stageKey
            if activityVoiceCoachEnabled && voiceCoachConfig.isEnabled {
                voiceCoach.announceInterval(spoken, config: voiceCoachConfig)
            }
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
            let isRecent = latest.endDate.map { now.timeIntervalSince($0) < 900.0 }
                ?? (now.timeIntervalSince(latest.startDate) < 12 * 3600.0)
            if isRecent {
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

        // Always persist drained sleep epochs/RR even if an in-flight snapshot arrives right after disconnect
        if let session = activeSession {
            if !snapshot.drainedNightRawRR.isEmpty && sessionRawRR.count < maxSessionRawRR {
                let remaining = maxSessionRawRR - sessionRawRR.count
                sessionRawRR.append(contentsOf: snapshot.drainedNightRawRR.prefix(remaining))
            }
            if !snapshot.drainedEpochs.isEmpty && sessionEpochs.count < maxSessionEpochs {
                let remaining = maxSessionEpochs - sessionEpochs.count
                sessionEpochs.append(contentsOf: snapshot.drainedEpochs.prefix(remaining))
            }
            if !snapshot.drainedEpochs.isEmpty || !snapshot.drainedNightRawRR.isEmpty {
                let now = Date()
                if now.timeIntervalSince(lastEpochPersistDate) >= 180.0 {
                    session.epochs = sessionEpochs
                    if !sessionRawRR.isEmpty {
                        session.rawRR = sessionRawRR
                    }
                    try? modelContainer.mainContext.save()
                    lastEpochPersistDate = now
                }
            }
        }

        // Drop stale in-flight live telemetry after disconnect so cleared UI & closed LiveSessionRecord aren't resurrected
        guard connection == .connected else { return }

        if heartRate != snapshot.heartRate { heartRate = snapshot.heartRate }
        if hrv != snapshot.hrv { hrv = snapshot.hrv }
        if signalQuality != snapshot.signalQuality { signalQuality = snapshot.signalQuality }
        if respirationRate != snapshot.respirationRate { respirationRate = snapshot.respirationRate }
        if cadenceSPM != snapshot.cadenceSPM { cadenceSPM = snapshot.cadenceSPM }
        if verticalOscillationCm != snapshot.verticalOscillationCm { verticalOscillationCm = snapshot.verticalOscillationCm }
        if balanceLeftPercent != snapshot.balanceLeftPercent { balanceLeftPercent = snapshot.balanceLeftPercent }
        if ongoingConditions != snapshot.ongoingConditions { ongoingConditions = snapshot.ongoingConditions }

        if hrrStartDate != nil {
            tickHRRCooldown()
        }
        if activeSession != nil && isSmartAlarmArmed {
            tickSmartAlarm()
        }
        if activeActivity != nil {
            tickActivity()
        }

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
            if activeActivity != nil && activityRawRR.count < maxActivityRawRR {
                let remaining = maxActivityRawRR - activityRawRR.count
                activityRawRR.append(contentsOf: snapshot.newRR.prefix(remaining).map {
                    RawSleepRR(t: $0.t, ms: $0.ms, source: .stream)
                })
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
                    if event.type == .ves {
                        activeActivityVESCount += 1
                    } else if event.type == .vesCouplet {
                        activeActivityVESCount += 2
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
    }

    private func handleExerciseRecordingFeatureReady() {
        guard connection == .connected else { return }
        if activeSession != nil {
            if h10OfflineBackupEnabled {
                startH10RRRecordingIfNeeded()
            }
        } else {
            // Immediately kill any orphaned H10 internal flash recording so it cannot drain the CR2025 in ~30 h!
            Task { [weak self] in
                guard let self = self else { return }
                let stoppedOrphan = await self.bleManager.stopOrphanedH10RecordingIfAny()
                self.isOfflineBackupActive = false
                if stoppedOrphan {
                    self.autoDisconnectNotice = "Verwaiste interne H10-Aufnahme automatisch gestoppt (Stromfresser behoben)."
                }
                self.recomputePowerMetrics()
            }
        }
    }

    func stopStuckH10RecordingNow() async -> Bool {
        let stopped = await bleManager.stopOrphanedH10RecordingIfAny()
        isOfflineBackupActive = false
        recomputePowerMetrics()
        return stopped
    }

    private func startH10RRRecordingIfNeeded() {
        guard connection == .connected,
              activeSession != nil,
              h10OfflineBackupEnabled,
              !isOfflineBackupActive,
              let exId = activeExerciseId else { return }
        Task { [weak self] in
            guard let self = self else { return }
            let started = await self.bleManager.startH10RRRecording(exerciseId: exId)
            self.isOfflineBackupActive = started
            self.recomputePowerMetrics()
        }
    }

    private func handleConnectionStateChange(_ state: ConnectionState) {
        connection = state
        if state == .connected {
            let now = Date()
            connectedAtDate = now
            lastValidStrapContactDate = now
            strapDetachedSince = nil
            autoDisconnectNotice = nil
            if activeSession == nil && activeActivity == nil {
                ensureActiveLiveSession()
            } else {
                startH10RRRecordingIfNeeded()
            }
            startPowerTimer()
            startStrapWatchdog()
        } else {
            stopPowerTimer()
            stopStrapWatchdog()
            connectedAtDate = nil
            lastValidStrapContactDate = nil
            strapDetachedSince = nil
            heartRate = nil
            signalQuality = .noContact
            respirationRate = nil
            cadenceSPM = nil
            verticalOscillationCm = nil
            balanceLeftPercent = nil
            ongoingConditions = []
            ecgStatusMessage = nil
            isECGStreamActuallyActive = false
            isACCStreamActuallyActive = false
            if state == .idle || state == .bluetoothOff || state == .unauthorized {
                batteryLevel = nil
                preciseBatteryPercent = nil
                estimatedRemainingHours = nil
                if activeSession == nil {
                    isOfflineBackupActive = false
                }
                hrv = nil
                rrHistory = []
                recentBeats = []
                pipeline.clearLiveBuffers()
                closeActiveLiveSession()
            }
        }
        recomputePowerMetrics()
    }

    private func handleBatteryLevel(_ level: Int) {
        let previousRaw = lastRawBatteryLevel
        batteryLevel = level
        if previousRaw == nil || level != previousRaw {
            if let prev = previousRaw, level - prev >= 35 {
                BatteryHistoryStore.shared.autoSwapPromptVisible = true
            }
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
        let now = Date()
        lastPowerTickDate = now
        lastPowerPersistDate = now
        lastBatteryRefreshDate = now
        if backgroundObserver == nil {
            backgroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.flushPowerModelPersistence()
                    self?.flushActiveSessionStateForBackground()
                }
            }
        }
        powerTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tickPowerModel()
            }
        }
    }

    private func stopPowerTimer() {
        powerTimer?.invalidate()
        powerTimer = nil
        flushPowerModelPersistence()
        lastPowerTickDate = nil
    }

    private func flushPowerModelPersistence() {
        userDefaults.set(consumedSinceRawMAh, forKey: DefaultsKey.consumedSinceRawMAh)
        BatteryHistoryStore.shared.flush()
        lastPowerPersistDate = Date()
    }

    /// Immediately checkpoints in-progress sleep or activity telemetry when entering background
    /// so an iOS suspension/kill cannot lose unsaved epochs, samples, or raw RR intervals.
    private func flushActiveSessionStateForBackground() {
        var didMutate = false
        if let session = activeSession {
            if !sessionEpochs.isEmpty {
                session.epochs = sessionEpochs
                didMutate = true
            }
            if !sessionRawRR.isEmpty {
                session.rawRR = sessionRawRR
                didMutate = true
            }
            lastEpochPersistDate = Date()
        }
        if let activity = activeActivity {
            activity.durationSeconds = activeActivityDuration
            activity.movingSeconds = activeActivityMovingSeconds
            activity.distanceMeters = activeActivityDistanceMeters
            activity.elevationGainMeters = activeActivityElevationGain
            activity.elevationLossMeters = activeActivityElevationLoss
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
            activity.avgDFAAlpha1 = activityDFACount > 0 ? (activityDFASum / Double(activityDFACount)) : nil
            activity.avgCadenceSPM = activityCadenceCount > 0 ? (activityCadenceSum / Double(activityCadenceCount)) : nil
            activity.avgVerticalOscillationCm = activityBounceCount > 0 ? (activityBounceSum / Double(activityBounceCount)) : nil
            activity.trimpScore = WorkoutAnalytics.computeEdwardsTRIMP(
                zone1Sec: activity.zone1Seconds,
                zone2Sec: activity.zone2Seconds,
                zone3Sec: activity.zone3Seconds,
                zone4Sec: activity.zone4Seconds,
                zone5Sec: activity.zone5Seconds
            )
            activity.hrSamples = activityHRSamples
            if !activityRawRR.isEmpty {
                activity.rawRR = activityRawRR
            }
            activity.routePoints = activeActivityRoutePoints
            activity.laps = activeActivityLaps
            lastActivityPersistDate = Date()
            didMutate = true
        }
        if didMutate {
            let bgTask = UIApplication.shared.beginBackgroundTask(withName: "h10.flushSessionState")
            defer {
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                }
            }
            do {
                try modelContainer.mainContext.save()
            } catch {
                storageErrorMessage = "Hintergrund-Zwischenspeicherung fehlgeschlagen: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Strap-Detach Auto-Disconnect Watchdog

    private func noteHeartRateContact(hr: Int, contact: Bool) {
        guard connection == .connected else { return }
        let now = Date()
        if contact && hr > 0 {
            lastValidStrapContactDate = now
            strapDetachedSince = nil
        } else if strapDetachedSince == nil {
            strapDetachedSince = now
        }
    }

    private func startStrapWatchdog() {
        strapWatchdogTimer?.invalidate()
        strapWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkStrapDetachedAutoDisconnect()
            }
        }
    }

    private func stopStrapWatchdog() {
        strapWatchdogTimer?.invalidate()
        strapWatchdogTimer = nil
    }

    private func checkStrapDetachedAutoDisconnect() {
        guard connection == .connected else { return }
        let now = Date()

        // Signal-dropout guard (> 60 s without valid HR/contact): clear frozen live HR without aborting active sessions
        if let lastValid = lastValidStrapContactDate,
           now.timeIntervalSince(lastValid) > 60.0 {
            if heartRate != nil { heartRate = nil }
            if signalQuality != .noContact { signalQuality = .noContact }
        }

        guard autoDisconnectOffStrap,
              activeActivity == nil,
              hrrStartDate == nil else {
            return
        }
        guard let connectedAt = connectedAtDate,
              now.timeIntervalSince(connectedAt) >= 15.0 else {
            return
        }

        // Idle/Live mode: disconnect after 20 s off-strap.
        // Active sleep session: disconnect after 10 min continuous off-strap (e.g. unclipped in morning before tapping Wake).
        let thresholdSec: TimeInterval = (activeSession == nil) ? 20.0 : 600.0
        let silentThresholdSec: TimeInterval = (activeSession == nil) ? 25.0 : 600.0

        let detachedTooLong: Bool = {
            if let detached = strapDetachedSince, now.timeIntervalSince(detached) >= thresholdSec {
                return true
            }
            if let lastValid = lastValidStrapContactDate, now.timeIntervalSince(lastValid) >= silentThresholdSec {
                return true
            }
            return false
        }()

        guard detachedTooLong else { return }
        autoDisconnectNotice = activeSession == nil
            ? "Polar H10 automatisch getrennt (vom Gurt gelöst) – schont die Batterie."
            : "Polar H10 nach 10 Min. ohne Gurtkontakt automatisch getrennt (Batterieschutz)."
        bleManager.disconnect()
    }

    private func tickPowerModel() {
        guard connection == .connected else { return }
        let now = Date()
        if let lastTick = lastPowerTickDate {
            let dtSeconds = max(0, min(300.0, now.timeIntervalSince(lastTick)))
            let dtHours = dtSeconds / 3600.0
            consumedSinceRawMAh += sensorCurrentDrawMA * dtHours
            let shouldPersist = now.timeIntervalSince(lastPowerPersistDate) >= 300.0
            BatteryHistoryStore.shared.recordRuntime(
                dtHours: dtHours,
                isHighFreqECG: isECGStreamActuallyActive,
                persistNow: shouldPersist
            )
            if shouldPersist {
                userDefaults.set(consumedSinceRawMAh, forKey: DefaultsKey.consumedSinceRawMAh)
                lastPowerPersistDate = now
            }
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
        let allUnfinished = (try? modelContainer.mainContext.fetch(descriptor)) ?? []
        guard let unfinished = allUnfinished.first else {
            return
        }
        // Close any stale older unfinished sleep sessions so they don't remain permanently open
        if allUnfinished.count > 1 {
            for older in allUnfinished.dropFirst() {
                if older.epochs.isEmpty {
                    let oldID: UUID? = older.id
                    let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == oldID })
                    if let evs = try? modelContainer.mainContext.fetch(evDesc) {
                        for ev in evs { modelContainer.mainContext.delete(ev) }
                    }
                    modelContainer.mainContext.delete(older)
                } else {
                    let lastEpochEnd = older.epochs.map { $0.start + $0.duration }.max()
                    older.endDate = lastEpochEnd.map { Date(timeIntervalSince1970: $0) } ?? older.startDate
                }
            }
            try? modelContainer.mainContext.save()
        }

        activeSession = unfinished
        sessionEpochs = unfinished.epochs
        sessionRawRR = unfinished.rawRR
        // Do not assume offline backup is active until confirmed by H10 recording status
        isOfflineBackupActive = false
        lastEpochPersistDate = Date()
        pipeline.startNight(discardPriorEpochs: false)

        if smartAlarmConfig.isEnabled {
            let savedSnoozeTs = userDefaults.double(forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)
            let savedTs = userDefaults.double(forKey: DefaultsKey.smartAlarmTargetTimestamp)
            let now = Date()
            if savedSnoozeTs > now.timeIntervalSince1970 {
                let snoozeUntil = Date(timeIntervalSince1970: savedSnoozeTs)
                let restoredTarget = savedTs > 0 ? Date(timeIntervalSince1970: savedTs) : snoozeUntil
                armSmartAlarm(from: now, restoredTarget: restoredTarget, restoredSnoozeUntil: snoozeUntil)
            } else if savedTs > 0 {
                userDefaults.removeObject(forKey: DefaultsKey.smartAlarmSnoozeUntilTimestamp)
                let targetDate = Date(timeIntervalSince1970: savedTs)
                if targetDate > now.addingTimeInterval(-900.0) {
                    armSmartAlarm(from: now, restoredTarget: targetDate)
                } else {
                    userDefaults.removeObject(forKey: DefaultsKey.smartAlarmTargetTimestamp)
                }
            }
        }
    }

    private func closeStaleLiveSessions() {
        let descriptor = FetchDescriptor<LiveSessionRecord>(
            predicate: #Predicate { $0.endDate == nil }
        )
        guard let openLive = try? modelContainer.mainContext.fetch(descriptor), !openLive.isEmpty else { return }
        let now = Date()
        var didChange = false
        for live in openLive {
            if now.timeIntervalSince(live.startDate) >= 900.0 {
                let liveID: UUID? = live.id
                let evDesc = FetchDescriptor<RhythmEventRecord>(
                    predicate: #Predicate { $0.sessionID == liveID },
                    sortBy: [SortDescriptor(\.end, order: .reverse)]
                )
                let lastEventEnd = (try? modelContainer.mainContext.fetch(evDesc))?.first?.end
                let minimumEnd = live.startDate.addingTimeInterval(60.0)
                live.endDate = max(minimumEnd, lastEventEnd ?? minimumEnd)
                didChange = true
            }
        }
        if didChange {
            try? modelContainer.mainContext.save()
        }
    }

    func refreshAfterBackupRestore() {
        refreshMeasuredRestingHR()
        loadTodayCounts()
    }

    func restoreThresholdState(anchors: ThresholdAnchors?, history: [ThresholdAnchors]?) {
        if let anchors {
            activeThresholdAnchors = anchors
            if let data = try? JSONEncoder().encode(anchors) {
                userDefaults.set(data, forKey: DefaultsKey.activeThresholdAnchors)
            }
        }
        if let history, !history.isEmpty {
            var merged = thresholdHistory
            let existingDates = Set(merged.map { $0.measuredAt })
            for item in history where !existingDates.contains(item.measuredAt) {
                merged.append(item)
            }
            merged.sort { $0.measuredAt > $1.measuredAt }
            thresholdHistory = merged
            if let data = try? JSONEncoder().encode(merged) {
                userDefaults.set(data, forKey: DefaultsKey.thresholdHistory)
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
            let hasData = !record.hrSamples.isEmpty || !record.routePoints.isEmpty || record.durationSeconds >= 5.0
            if !hasData {
                let targetID: UUID? = record.id
                let evDesc = FetchDescriptor<RhythmEventRecord>(predicate: #Predicate { $0.sessionID == targetID })
                if let linkedEvents = try? modelContainer.mainContext.fetch(evDesc) {
                    for ev in linkedEvents { modelContainer.mainContext.delete(ev) }
                }
                modelContainer.mainContext.delete(record)
                continue
            }
            record.endDate = record.startDate.addingTimeInterval(max(record.durationSeconds, 1))
            let validHRs = record.hrSamples.map(\.hr).filter { $0 > 30 && $0 <= 255 }
            if !validHRs.isEmpty {
                if record.avgHR == nil {
                    record.avgHR = Double(validHRs.reduce(0, +)) / Double(validHRs.count)
                }
                if record.maxHR == nil {
                    record.maxHR = validHRs.max()
                }
                if record.minHR == nil {
                    record.minHR = validHRs.min()
                }
            }
            if record.cardiacDriftPercent == nil && record.hrSamples.count >= 10 {
                let hrSeries = record.hrSamples.map { (t: $0.t, hr: Double($0.hr)) }
                let spdSeries = record.routePoints.map { (t: $0.t, speed: $0.speed) }
                record.cardiacDriftPercent = WorkoutAnalytics.computeCardiacDrift(hrSamples: hrSeries, speedSamples: spdSeries)
            }
            if record.trimpScore == nil {
                let zTotal = record.zone1Seconds + record.zone2Seconds + record.zone3Seconds + record.zone4Seconds + record.zone5Seconds
                if zTotal > 0 {
                    record.trimpScore = WorkoutAnalytics.computeEdwardsTRIMP(
                        zone1Sec: record.zone1Seconds,
                        zone2Sec: record.zone2Seconds,
                        zone3Sec: record.zone3Seconds,
                        zone4Sec: record.zone4Seconds,
                        zone5Sec: record.zone5Seconds
                    )
                } else {
                    _ = recalculateActivityZonesAndTRIMP(for: record)
                }
            }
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
