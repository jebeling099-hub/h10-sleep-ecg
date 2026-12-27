import Foundation
import CoreLocation
import CoreMotion
import H10Analysis

struct LocationTrackerUpdate: Sendable {
    let point: RoutePoint
    let totalDistanceMeters: Double
    let currentSpeedMps: Double
    let elevationGainMeters: Double
    let elevationLossMeters: Double
    let currentGradePercent: Double
    let isAutoPaused: Bool
}

/// Manages background-capable GPS (`CoreLocation`) + fused Barometer (`CMAltimeter`) altitude
/// with accuracy filtering, teleport rejection, 10-s smoothed speed/pace, and auto-pause detection.
@MainActor
final class ActivityLocationManager: NSObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    private let altimeter = CMAltimeter()

    private var isTracking = false
    private var maxPlausibleSpeedMps: Double = 12.0
    private var autoPauseEnabled: Bool = true
    private var autoPauseThresholdMps: Double = 0.6

    private struct RecentSample {
        let location: CLLocation
        let fusedAlt: Double
    }

    private var lastValidLocation: CLLocation?
    private var lastLocationReceivedAt: Date?
    private var recentSamples: [RecentSample] = []
    private var autoPauseWatchdog: Timer?
    private var totalDistance: Double = 0.0
    private var elevationGain: Double = 0.0
    private var elevationLoss: Double = 0.0
    private var lastAltRef: Double?
    private var currentGradePct: Double = 0.0

    // Barometer relative altitude fusion
    private var barometerBaseGPSAlt: Double?
    private var barometerBaseSum: Double = 0.0
    private var barometerBaseCount: Int = 0
    private let maxBarometerBaseFixes: Int = 6
    private var latestBarometerRelAlt: Double?

    // Auto-pause state
    private var slowSince: Date?
    private var isAutoPaused: Bool = false

    var onUpdate: ((LocationTrackerUpdate) -> Void)?
    var onAutoPauseChanged: ((Bool) -> Void)?
    var onAuthorizationChanged: ((CLAuthorizationStatus) -> Void)?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 4.0
        locationManager.activityType = .fitness
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    var authorizationStatus: CLAuthorizationStatus {
        locationManager.authorizationStatus
    }

    func requestAuthorization() {
        let status = locationManager.authorizationStatus
        if status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        } else if status == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
        }
    }

    func start(activityType: ActivityType, autoPause: Bool) {
        stop()
        requestAuthorization()

        self.autoPauseEnabled = autoPause
        switch activityType {
        case .cycling, .indoorCycling:
            maxPlausibleSpeedMps = 30.0
            autoPauseThresholdMps = 1.4
        case .walking:
            maxPlausibleSpeedMps = 5.0
            autoPauseThresholdMps = 0.4
        default:
            maxPlausibleSpeedMps = 12.0
            autoPauseThresholdMps = 0.6
        }

        isTracking = true
        lastValidLocation = nil
        lastLocationReceivedAt = nil
        recentSamples = []
        totalDistance = 0.0
        elevationGain = 0.0
        elevationLoss = 0.0
        lastAltRef = nil
        currentGradePct = 0.0
        barometerBaseGPSAlt = nil
        barometerBaseSum = 0.0
        barometerBaseCount = 0
        latestBarometerRelAlt = nil
        slowSince = nil
        isAutoPaused = false

        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.startUpdatingLocation()

        autoPauseWatchdog?.invalidate()
        if autoPause {
            autoPauseWatchdog = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.checkStationaryAutoPause()
                }
            }
        }

        if CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self = self, self.isTracking, let rel = data?.relativeAltitude.doubleValue else { return }
                self.latestBarometerRelAlt = rel
            }
        }
    }

    func stop() {
        isTracking = false
        autoPauseWatchdog?.invalidate()
        autoPauseWatchdog = nil
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.showsBackgroundLocationIndicator = false
        altimeter.stopRelativeAltitudeUpdates()
    }

    /// Triggers auto-pause when the user comes to a full stop and CoreLocation stops firing
    /// callbacks because movement is below `distanceFilter` (e.g. waiting at a red light).
    private func checkStationaryAutoPause() {
        guard isTracking, autoPauseEnabled, !isAutoPaused,
              lastValidLocation != nil,
              let lastAt = lastLocationReceivedAt else { return }
        if Date().timeIntervalSince(lastAt) >= 5.0 {
            isAutoPaused = true
            recentSamples.removeAll(keepingCapacity: true)
            slowSince = Date()
            onAutoPauseChanged?(true)
        }
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            self?.onAuthorizationChanged?(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor [weak self] in
            guard let self = self, self.isTracking else { return }
            for loc in locations {
                self.processLocation(loc)
            }
        }
    }

    private func processLocation(_ loc: CLLocation) {
        // 1. Accuracy & freshness filter
        guard loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy <= 25.0 else { return }
        guard abs(loc.timestamp.timeIntervalSinceNow) < 12.0 else { return }

        // 2. Teleport / speed plausibility check
        var stepDist = 0.0
        if let prev = lastValidLocation {
            let dt = loc.timestamp.timeIntervalSince(prev.timestamp)
            guard dt > 0.3 else { return }
            let d = loc.distance(from: prev)
            let impliedSpeed = d / dt
            if impliedSpeed > maxPlausibleSpeedMps && d > 25.0 {
                return
            }
            if d >= 2.0 {
                stepDist = d
            }
        }

        // 3. Fused Barometer + GPS altitude (only add baroRel once anchored; ignore invalid GPS altitude verticalAccuracy < 0)
        let hasValidGPSAlt = loc.verticalAccuracy >= 0 && loc.verticalAccuracy <= 25.0
        let fusedAlt: Double
        if let baroRel = latestBarometerRelAlt {
            if hasValidGPSAlt && barometerBaseCount < maxBarometerBaseFixes {
                barometerBaseSum += (loc.altitude - baroRel)
                barometerBaseCount += 1
                barometerBaseGPSAlt = barometerBaseSum / Double(barometerBaseCount)
            }
            if let base = barometerBaseGPSAlt {
                fusedAlt = base + baroRel
            } else {
                fusedAlt = hasValidGPSAlt ? loc.altitude : (lastAltRef ?? loc.altitude)
            }
        } else {
            fusedAlt = hasValidGPSAlt ? loc.altitude : (lastAltRef ?? loc.altitude)
        }
        let hasValidAltitude = (barometerBaseGPSAlt != nil) || hasValidGPSAlt

        // 4. Smoothed 10-second speed window
        lastLocationReceivedAt = Date()
        recentSamples.append(RecentSample(location: loc, fusedAlt: fusedAlt))
        let cutoff = loc.timestamp.addingTimeInterval(-10.0)
        recentSamples.removeAll { $0.location.timestamp < cutoff }

        let smoothedSpeed: Double
        if let first = recentSamples.first, recentSamples.count >= 2 {
            let dt = loc.timestamp.timeIntervalSince(first.location.timestamp)
            var windowDist = 0.0
            for i in 1..<recentSamples.count {
                windowDist += recentSamples[i].location.distance(from: recentSamples[i - 1].location)
            }
            smoothedSpeed = dt >= 1.5 ? max(0.0, windowDist / dt) : max(0.0, loc.speed)
        } else {
            smoothedSpeed = max(0.0, loc.speed)
        }

        // 5. Auto-pause state machine
        if autoPauseEnabled {
            if isAutoPaused {
                // Require genuine fresh movement (not stale pre-stop window speed) to resume
                let freshMove = (loc.speed >= autoPauseThresholdMps)
                    || (recentSamples.count >= 2 && smoothedSpeed >= autoPauseThresholdMps)
                if freshMove {
                    slowSince = nil
                    isAutoPaused = false
                    onAutoPauseChanged?(false)
                }
            } else if smoothedSpeed < autoPauseThresholdMps {
                if slowSince == nil { slowSince = loc.timestamp }
                if let s = slowSince, loc.timestamp.timeIntervalSince(s) >= 4.0 {
                    isAutoPaused = true
                    recentSamples.removeAll(keepingCapacity: true)
                    onAutoPauseChanged?(true)
                }
            } else {
                slowSince = nil
            }
        }

        if !isAutoPaused {
            totalDistance += stepDist
        }

        // Hysteresis elevation gain/loss (barometer threshold 1.5 m only when anchored, GPS-only 3.0 m)
        if hasValidAltitude {
            let altStepThreshold = barometerBaseGPSAlt != nil ? 1.5 : 3.0
            if let ref = lastAltRef {
                let dAlt = fusedAlt - ref
                if dAlt >= altStepThreshold {
                    if !isAutoPaused { elevationGain += dAlt }
                    lastAltRef = fusedAlt
                } else if dAlt <= -altStepThreshold {
                    if !isAutoPaused { elevationLoss += abs(dAlt) }
                    lastAltRef = fusedAlt
                }
            } else {
                lastAltRef = fusedAlt
            }

            // Smoothed grade (%) using fused barometer/GPS altitudes and summed segment distances
            if let oldest = recentSamples.first, recentSamples.count >= 3 {
                var segmentDist = 0.0
                for i in 1..<recentSamples.count {
                    segmentDist += recentSamples[i].location.distance(from: recentSamples[i - 1].location)
                }
                if segmentDist >= 15.0 {
                    let dH = fusedAlt - oldest.fusedAlt
                    let rawGrade = (dH / segmentDist) * 100.0
                    currentGradePct = min(30.0, max(-30.0, rawGrade))
                }
            }
        }

        lastValidLocation = loc

        let point = RoutePoint(
            t: loc.timestamp.timeIntervalSince1970,
            lat: loc.coordinate.latitude,
            lon: loc.coordinate.longitude,
            alt: fusedAlt,
            speed: isAutoPaused ? 0.0 : smoothedSpeed
        )

        onUpdate?(LocationTrackerUpdate(
            point: point,
            totalDistanceMeters: totalDistance,
            currentSpeedMps: isAutoPaused ? 0.0 : smoothedSpeed,
            elevationGainMeters: elevationGain,
            elevationLossMeters: elevationLoss,
            currentGradePercent: currentGradePct,
            isAutoPaused: isAutoPaused
        ))
    }
}
