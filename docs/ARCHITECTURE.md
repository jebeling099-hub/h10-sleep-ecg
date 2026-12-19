# H10 Sleep & ECG – Architektur & Verträge

Verbindliche Schnittstellen für alle Mitwirkenden. **Es gibt auf dem Entwicklungsrechner keinen Swift-Compiler** – der Code wird erst in GitHub Actions (macOS, Xcode 16) gebaut. Darum: exakt diese Signaturen verwenden, konservatives Swift schreiben, keine exotischen APIs.

## Konventionen

- iOS Deployment Target **17.0**, Universal (iPhone + iPad), SwiftUI, SwiftData, Observation (`@Observable`).
- **Swift-Sprachmodus 5** (`SWIFT_VERSION = 5.0`), keine Strict-Concurrency-Fehler provozieren. Trotzdem sauber: UI-State nur auf dem `@MainActor`.
- Alle UI-Texte **Deutsch**. Keine `#Preview`-Blöcke (vermeidet Build-Probleme ohne Mock-Daten).
- Keine Dritt-Abhängigkeiten außer **PolarBleSdk** (SPM, `https://github.com/polarofficial/polar-ble-sdk`). Nur `App/Core/BLE/*` darf `import PolarBleSdk` (und dessen RxSwift) verwenden.
- `H10Analysis` ist plattformneutral (nur `Foundation`, optional `Accelerate` hinter `#if canImport(Accelerate)`), damit `swift test` auf macOS läuft.
- Zeitstempel überall: `Timestamp` = Sekunden seit 1970 (`Double`).

## Verzeichnisse & Besitzer

| Pfad | Besitzer |
|---|---|
| `project.yml`, `.github/workflows/*`, `README.md`, `App/Resources/*`, `sidestore-source.json` | build |
| `Packages/H10Analysis/**` (außer `Types.swift`) | dsp |
| `Packages/H10Analysis/Sources/H10Analysis/Types.swift` | coordinator (nur additive Änderungen) |
| `App/Core/BLE/**`, `App/Core/Engine/**` | core |
| `App/Core/Models/Records.swift` | coordinator (nur additive Änderungen) |
| `App/H10App.swift`, `App/Features/**`, `App/UIShared/**` | ui |

Xcode-Projekt wird per **XcodeGen** aus `project.yml` erzeugt; Target `H10Sleep`, alle Dateien unter `App/` sind Quellen, lokales Package `Packages/H10Analysis`.

## Paket `H10Analysis` (dsp)

Datentypen: siehe `Types.swift`. Zusätzlich implementiert dsp diese **öffentlichen** APIs:

```swift
/// Not thread-safe. The app calls it from ONE serial queue.
public final class RealtimeAnalyzer {
    public init(config: AnalyzerConfig = .default)
    public var config: AnalyzerConfig { get set }

    /// Feed ECG in arrival order (130 Hz). Returns newly detected/classified beats and
    /// newly COMPLETED events. Events carry a snippet (pre/post seconds) and are therefore
    /// emitted with a delay of about `snippetPostSeconds`.
    public func process(ecg: [ECGSample]) -> AnalyzerOutput
    /// Accelerometer (25 Hz, milli-g) – used for movement, respiration, artifact detection.
    public func process(acc: [ACCSample])
    /// RR from the standard HR service. Used only as fallback when no ECG is flowing
    /// (e.g. ECG stream not started yet). May return events (e.g. pause, brady/tachy).
    public func process(rr: [RRInterval]) -> AnalyzerOutput

    public var currentHeartRate: Double? { get }
    public var currentHRV: HRVMetrics? { get }          // updated after every beat
    public var signalQuality: SignalQuality { get }
    public var currentRespirationRate: Double? { get }
    /// Conditions currently active (e.g. .afibSuspected, .tachycardia) for live display.
    public var ongoingConditions: Set<RhythmEventType> { get }

    /// Completed 30-s epochs since the last call (always produced while data flows).
    public func drainEpochs() -> [EpochSummary]
    /// Discard internal buffers (e.g. after reconnect gap > 5 s).
    public func reset()
}

public struct AnalyzerOutput: Sendable {
    public var beats: [Beat]
    public var events: [RhythmEvent]
    public init(beats: [Beat] = [], events: [RhythmEvent] = [])
}

public enum SleepAnalyzer {
    /// Epochs sorted by time, may contain gaps. Returns stages aligned 1:1 with `epochs`.
    public static func analyze(epochs: [EpochSummary]) -> SleepAnalysisResult
}

public enum RRBackupAnalyzer {
    /// Build epochs from the H10 internal RR recording (used to fill gaps of the stream).
    public static func epochs(from rr: [RRInterval], epochSeconds: Double = 30) -> [EpochSummary]
    /// Merge: stream epochs win; backup epochs fill time ranges without stream epochs.
    public static func merge(stream: [EpochSummary], backup: [EpochSummary]) -> [EpochSummary]
}

public enum HRVCalculator {
    public static func rmssd(_ nnMs: [Double]) -> Double?
    public static func sdnn(_ nnMs: [Double]) -> Double?
    public static func pnn50(_ nnMs: [Double]) -> Double?
}
```

Algorithmen (Kurzfassung): Pan-Tompkins-R-Zacken (130 Hz), adaptiver QRS-Template-Vergleich (Korrelation + QRS-Breite) → VES/SVES; VES-Couplet/Bigeminus/Trigeminus aus Schlagfolge; AF-Verdacht aus RR-Unregelmäßigkeit (normierte RMSSD, Shannon-Entropie, Turning-Point-Ratio) über `afibWindowSeconds` ohne Ektopien; Brady/Tachy über `rateEventMinSeconds`; Pause > `pauseSeconds`; Artefakterkennung (Amplitudensättigung, Flatline, ACC-Bewegung, unplausible RR) – Artefakte erzeugen **keine** Rhythmus-Ereignisse. ACC → Aktivität pro Epoche + Atemfrequenz (Bandpass 0,1–0,5 Hz, Peak-Zählung/FFT). Schlaf: Schlaf/Wach aus Aktivität + HF (Cole-Kripke-artig), Phasen heuristisch (Tief: niedrige HF, hohe/stabile HRV, regelmäßige Atmung; REM: höhere HF-Variabilität, unregelmäßige Atmung, keine Bewegung; Leicht: Rest), Score 0–100 aus Komponenten: Schlafdauer (30), Effizienz (20), Tiefschlaf (15), REM (15), Erholung/Ruhepuls+HRV (10), Unruhe/Wachphasen (10).

## App-Kern (core)

```swift
enum ConnectionState: Equatable {
    case bluetoothOff, unauthorized, idle, scanning, connecting, connected, reconnecting
    var displayName: String { get }   // Deutsch
}

@MainActor @Observable
final class AppEngine {
    static let shared: AppEngine
    let modelContainer: ModelContainer       // RhythmEventRecord + SleepSessionRecord

    // Verbindung
    private(set) var connection: ConnectionState
    private(set) var deviceName: String?
    private(set) var deviceId: String?        // remembered in UserDefaults, auto-reconnect
    private(set) var batteryLevel: Int?
    func connect()                            // scan + connect to remembered or first H10 found
    func disconnect()
    func forgetDevice()

    // Live-Daten (Analyse läuft IMMER, sobald verbunden – auch im Hintergrund)
    private(set) var heartRate: Int?
    private(set) var hrv: HRVMetrics?
    private(set) var signalQuality: SignalQuality
    private(set) var respirationRate: Double?
    private(set) var rrHistory: [RRInterval]           // last 5 min
    private(set) var recentBeats: [Beat]               // last 15 s (for ECG markers)
    private(set) var ongoingConditions: Set<RhythmEventType>
    private(set) var latestEvent: RhythmEvent?
    private(set) var todayCounts: [RhythmEventType: Int]
    /// Last `seconds` of ECG for drawing (thread-safe snapshot, cheap; UI polls at ~30 fps).
    func ecgWindow(seconds: Double) -> [ECGSample]

    // Nacht
    private(set) var activeSession: SleepSessionRecord?
    private(set) var isFinishingSession: Bool
    func startNight()                                  // also starts H10 internal RR backup recording
    func stopNight() async -> UUID?                    // stops, fetches backup, merges, analyzes, saves; returns session id

    // Einstellungen (persisted in UserDefaults)
    var config: AnalyzerConfig
    var alertsEnabled: Bool                            // local notification on AF suspicion / long pause
}
```

Pipeline: PolarBleSdk-Callbacks → serielle Queue → `RealtimeAnalyzer` → Ereignisse als `RhythmEventRecord` speichern (mit `sessionID`, falls Nacht aktiv) → gedrosselte Updates (max. ~10 Hz) der `@Observable`-Properties auf dem MainActor. Epochen werden nur während einer Nacht gesammelt und regelmäßig (alle ~5 min) in `SleepSessionRecord.epochs` gesichert (Absturzsicherheit). Streams: HR (mit RR), ECG 130 Hz, ACC 25 Hz/2 G. Auto-Reconnect, Hintergrund-Modus `bluetooth-central`, State Restoration.

## Phase 2 – Erweiterungen & Verträge (verbindlich)

### `H10Analysis` (dsp)
- `AnalyzerConfig.detectionStrictness: Double` (`0.0...1.0`, Standard `0.65` = Konservativ; `1.0` = Maximal streng).
- `RealtimeAnalyzer`:
  - `public var isActivityActive: Bool` (Standard `false`): wenn `true`, werden Tachykardie-Alarme unterdrückt (normale Belastungs-HF), während VES/SVES/AFib/Pause weiterlaufen.
  - **1-Schlag-Lookahead** in `BeatClassifier` (Klassifikation eines Kandidaten-Schlags erfolgt erst nach dem Folgeschlag `RR_next`, damit kompensatorische/nicht-kompensatorische Pause sowie RSA-Trend/Steigung geprüft werden können).
  - **SVES**: verlangt plötzlichen Sprung ggü. unmittelbar vorherigem RR (`RR_i / RR_prev`) **und** ggü. lokaler Baseline, **keinen** sanften RSA-Trend, deutliche nachfolgende Pause (`RR_next / RR_i`), schmalen QRS mit hoher Template-Korrelation, sauberes lokales EMG-Signal (kein Muskelzittern). Mehrere konstante schnelle Schläge hintereinander (Sinusbeschleunigung) werden **nie** als SVES-Kette markiert.
  - **VES**: verlangt abweichende QRS-Morphologie (Korrelation und/oder QRS-Breite) **und** Vorzeitigkeit + Pause (oder bei spätdiastolischer VES sehr deutliche Morphologie-Abweichung bei guter Signalqualität und geringer ACC-Bewegung).
  - **AFib-Verdacht**: kombiniert `nRMSSD`, `Shannon-Entropie`, `Turning-Point-Ratio`, **Lag-1-Autokorrelation** (schließt sinusförmige RSA aus!), **P-Wellen-Konsistenz** (PR-Segment-Korrelation über das Fenster) und **2 aufeinanderfolgende Bestätigungsfenster** bei ≥ 80 % sauberem Signal.
  - **Pause**: prüft das Roh-EKG innerhalb der Lücke auf übersehene kleinere R-Zacken (`> 35 %` Median-Amplitude) und Artefakte/Bewegung – verhindert Fehlalarme durch verpasste Schläge.
  - **Jedes EKG-Ereignis erhält ein `ECGSnippet`** (kein 30-s-Snippet-Cooldown mehr, da Fehlalarme abgefangen sind).

### `AppEngine` (core)
Zusätzliche Properties & Methoden auf `AppEngine`:
```swift
// ModelContainer Schema: RhythmEventRecord, SleepSessionRecord, ActivitySessionRecord, LiveSessionRecord
private(set) var ecgStatusMessage: String?

// Benutzerprofil (UserDefaults)
var userAge: Int                                    // 15...90, default 35 -> für HRV-Skala & HF-Zonen
var estimatedMaxHR: Double { get }                  // HeartRateZone.estimatedMaxHR(age: userAge)

// Stromsparmodus (130 Hz EKG an/aus; wenn aus, wird der BLE-EKG-Stream am H10 gestoppt, HR/RR 1 Hz läuft weiter)
var isECGStreamEnabled: Bool                        // persisted in UserDefaults, default true

// Sensor-Energie & genauere Akku-Anzeige (CR2025 = 165 mAh Modell + BLE-BAS-Anker)
private(set) var preciseBatteryPercent: Double?     // 0.0...100.0 (BAS-Anker minus integrierter mAh-Verbrauch im Korridor [raw-9.5, raw])
private(set) var sensorCurrentDrawMA: Double        // geschätzter aktueller Stromverbrauch des H10 in mA (0.0 wenn getrennt)
private(set) var estimatedRemainingHours: Double?   // geschätzte Restlaufzeit in Stunden bei aktuellem Modus
private(set) var isECGStreamActuallyActive: Bool    // true sobald ECG-Stream läuft
private(set) var isACCStreamActuallyActive: Bool    // true sobald ACC-Stream läuft
private(set) var isOfflineBackupActive: Bool        // true während Nacht-Backup-Aufzeichnung im H10

// Aktivitäts-Modus (kann nicht gleichzeitig mit Schlaf aktiv sein)
private(set) var activeActivity: ActivitySessionRecord?
private(set) var activeActivityDuration: TimeInterval
private(set) var activeActivityAvgHR: Double?
private(set) var activeActivityMaxHR: Int?
private(set) var activeActivityMinHR: Int?
private(set) var activeActivityZone: HeartRateZone?
private(set) var activeActivityZoneSeconds: [HeartRateZone: Double]
private(set) var activeActivityVESCount: Int
private(set) var activeActivitySVESCount: Int
func startActivity(type: ActivityType, highFrequencyECG: Bool = true)
func stopActivity() -> UUID?

// Aktuelle Live-Sitzung (automatisch verwaltet bei Verbindung außerhalb Schlaf/Aktivität)
private(set) var activeLiveSession: LiveSessionRecord?
```
- Alle neu gespeicherten `RhythmEventRecord` erhalten `sessionID` und `sessionKind` (`.sleep` wenn Nacht aktiv, `.activity` wenn Aktivität aktiv, sonst `.live` mit `activeLiveSession?.id`).
- `ecgWindow(seconds:)` unterstützt bis zu **30 s** (Ringpuffer-Kapazität mindestens 4500 Samples).

### UI (ui)
- **4 Tabs**: **Live**, **Sessions** (Segment-Umschalter: *Schlaf* & *Aktivität* inkl. Start/Stopp, Live-Anzeige & Berichte), **Ereignisse** (nach **Sessions** gruppiert: Schlaf / Aktivität / Live-Sitzung, Klick öffnet die Ereignisse der Session; **jede Ereignis-Zeile zeigt ein Mini-EKG-Vorschaubild** aus `record.snippet`), **Einstellungen** (Gerät, **Erkennungs-Strenge-Slider** `0...1`, **Alter**-Stepper mit geschätzter Max-HF, Grenzwerte, Hinweise, Haftungsausschluss).
- **Live-EKG**:
  - **Pause / Fortsetzen**-Button: friert Snapshot (~30 s EKG + `recentBeats` + aktuelle Overlay-Werte) ein; im Pause-Modus horizontal durch die ~30 s scrollen. Hintergrund-Analyse läuft weiter.
  - **Touch-Zoom (Pinch-to-Zoom)**: `MagnificationGesture` (0,5× … 3,0× horizontaler Zoom, Doppeltipp = 1,0×) im Live-EKG **und** im `EventDetailView`.
  - **Werte direkt im Diagramm**: RR-Abstand in ms direkt zwischen den Schlägen im Raster (wenn genug Platz), kompaktes Overlay oben links (HF, letztes RR, RMSSD) und unten rechts (Maßstab `mm/s · mm/mV`, Zoom-Faktor, ggf. `PAUSIERT`).
- **HRV-Untermenüs**: Jede Kachel in `HRVPanelView` (RMSSD 60 s, RMSSD 5 min, SDNN, pNN50, Mittlere HF) ist antippbar und öffnet ein Detail-Sheet mit **altersabhängiger Farbskala** (Voss et al. 2015, eigener Wert als Marker) und verständlicher deutscher Erklärung.

