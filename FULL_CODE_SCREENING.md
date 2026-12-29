# Vollständiges Code-, Edge-Case- & Design-Screening (`FULL_CODE_SCREENING.md`)

**Umfang:** Lückenloses, reines Lese-Screening **aller 72 Swift-Quelldateien** (`49` in `App/`, `23` in `Packages/H10Analysis/Sources/H10Analysis/`).  
**Modus:** Reiner Analyse-Modus (kein Produktivcode verändert, alle Befunde direkt aus dem Quellcode abgeleitet).

---

## 1. Abdeckungs-Nachweis (72 / 72 Dateien vollständig geprüft)

### `Packages/H10Analysis/Sources/H10Analysis/` (23 Dateien)
| # | Datei | Status |
|---|---|---|
| 1 | `ArrhythmiaDetector.swift` | 2 Funde |
| 2 | `ArtifactDetector.swift` | 2 Funde |
| 3 | `BeatClassifier.swift` | 3 Funde |
| 4 | `EpochAggregator.swift` | 3 Funde |
| 5 | `Filters.swift` | Unauffällig |
| 6 | `HRV.swift` | 1 Fund |
| 7 | `LongTermAnalytics.swift` | 5 Funde |
| 8 | `RPeakDetector.swift` | 4 Funde |
| 9 | `RRBackupAnalyzer.swift` | 3 Funde |
| 10 | `RRFiltering.swift` | 3 Funde |
| 11 | `ReadinessCalculator.swift` | 1 Fund |
| 12 | `RealtimeAnalyzer.swift` | 2 Funde |
| 13 | `RespirationActivity.swift` | 1 Fund |
| 14 | `RingBuffer.swift` | Unauffällig |
| 15 | `RunningDynamicsAnalyzer.swift` | 2 Funde |
| 16 | `RunningPerformanceMetrics.swift` | 2 Funde |
| 17 | `SleepAnalyzer.swift` | 3 Funde |
| 18 | `SleepDeepMetrics.swift` | 3 Funde |
| 19 | `SleepInsightsGenerator.swift` | 2 Funde |
| 20 | `SmartAlarmEvaluator.swift` | 1 Fund |
| 21 | `Types.swift` | 3 Funde |
| 22 | `WahooFitnessAnalyzer.swift` | 2 Funde |
| 23 | `WorkoutAnalytics.swift` | 4 Funde |

### `App/Core/` (21 Dateien)
| # | Datei | Status |
|---|---|---|
| 24 | `App/Core/AI/AIContextBuilder.swift` | 1 Fund |
| 25 | `App/Core/AI/AIMemoryStore.swift` | Unauffällig |
| 26 | `App/Core/AI/ECGSnippetRenderer.swift` | Unauffällig |
| 27 | `App/Core/AI/GeminiAPIClient.swift` | 1 Fund |
| 28 | `App/Core/AI/KeychainHelper.swift` | Unauffällig |
| 29 | `App/Core/Activity/ActivityLocationManager.swift` | 2 Funde |
| 30 | `App/Core/Activity/StravaAPIClient.swift` | 3 Funde |
| 31 | `App/Core/Activity/WorkoutVoiceCoach.swift` | 3 Funde |
| 32 | `App/Core/Alarm/SmartAlarmAudioEngine.swift` | 2 Funde |
| 33 | `App/Core/Alarm/SmartAlarmScheduler.swift` | Unauffällig |
| 34 | `App/Core/Alarm/SmartLightController.swift` | 2 Funde |
| 35 | `App/Core/BLE/ConnectionState.swift` | Unauffällig |
| 36 | `App/Core/BLE/PolarH10Manager.swift` | 5 Funde |
| 37 | `App/Core/Engine/AlertNotifier.swift` | Unauffällig |
| 38 | `App/Core/Engine/AnalysisPipeline.swift` | 2 Funde |
| 39 | `App/Core/Engine/AppEngine.swift` | 11 Funde |
| 40 | `App/Core/Engine/ECGRingBuffer.swift` | Unauffällig |
| 41 | `App/Core/Models/Records.swift` | 2 Funde |
| 42 | `App/Core/Persistence/AppBackupManager.swift` | 5 Funde |
| 43 | `App/Core/Persistence/AppSyncManager.swift` | 2 Funde |
| 44 | `App/Core/Persistence/BatteryHistoryStore.swift` | Unauffällig |

### `App/Features/`, `App/UIShared/` & `App/H10App.swift` (28 Dateien)
| # | Datei | Status |
|---|---|---|
| 45 | `App/Features/AI/AIAnalysisSheet.swift` | 4 Funde |
| 46 | `App/Features/AI/AICoachHubView.swift` | 6 Funde |
| 47 | `App/Features/Events/EventDetailView.swift` | 3 Funde |
| 48 | `App/Features/Events/EventsView.swift` | 4 Funde |
| 49 | `App/Features/Events/SessionEventsView.swift` | 4 Funde |
| 50 | `App/Features/Live/ECGQuickCheckSheet.swift` | 6 Funde |
| 51 | `App/Features/Live/HRVMetricDetailView.swift` | 4 Funde |
| 52 | `App/Features/Live/HRVPanelView.swift` | 3 Funde |
| 53 | `App/Features/Live/LiveView.swift` | 4 Funde |
| 54 | `App/Features/Live/ReadinessCardView.swift` | 3 Funde |
| 55 | `App/Features/Live/SensorPowerSheet.swift` | 5 Funde |
| 56 | `App/Features/Root/RootView.swift` | 5 Funde |
| 57 | `App/Features/Sessions/ActivityReportView.swift` | 7 Funde |
| 58 | `App/Features/Sessions/ActivityRouteMapView.swift` | 3 Funde |
| 59 | `App/Features/Sessions/ActivityView.swift` | 7 Funde |
| 60 | `App/Features/Sessions/DFAThresholdTestSheet.swift` | 5 Funde |
| 61 | `App/Features/Settings/SettingsView.swift` | 5 Funde |
| 62 | `App/Features/Settings/ThresholdZoneProposalCard.swift` | 2 Funde |
| 63 | `App/Features/Sleep/NightstandModeView.swift` | 3 Funde |
| 64 | `App/Features/Sleep/SleepReportView.swift` | 4 Funde |
| 65 | `App/Features/Sleep/SleepView.swift` | 5 Funde |
| 66 | `App/Features/Trends/TrendsHubView.swift` | 5 Funde |
| 67 | `App/Features/Trends/WahooFitnessScoreCard.swift` | 4 Funde |
| 68 | `App/H10App.swift` | 1 Fund |
| 69 | `App/UIShared/AppDesignSystem.swift` | 3 Funde |
| 70 | `App/UIShared/ECGPaperView.swift` | 3 Funde |
| 71 | `App/UIShared/EventStyling.swift` | 1 Fund |
| 72 | `App/UIShared/Formatters.swift` | 2 Funde |

*(10 Dateien komplett unauffällig; 62 Dateien mit mindestens einem konkreten Fund.)*

---

## 2. Executive Summary

Nach Deduplizierung über alle 72 Dateien ergeben sich **105 konkrete, umsetzbare Funde** in **24 Umsetzungs-Batches**:

| Schweregrad | Anzahl | Kern-Risiken |
|---|---|---|
| **Kritisch** | **10** | 130-Hz-EKG-Ausfall beim Laufen durch 250-mg-ACC-Gate, Range-Crash in `physiologicalRanges`, abgebrochener Nacht-Reconnect, ignorierte `.icloud`-Sync-Dateien, fehlende `rawRRData` im Backup/Sync, abgeschnittenes Live-EKG im 30s-Check, ungeschützter Rampentest-Dismiss, VoiceOver-Falle im Nachttisch-Modus, Main-Thread-JSON-Decode-Stürme |
| **Hoch** | **38** | T-Wellen-Verwerfung ab 187,5 bpm (bis 223 bpm), deaktiviertes Search-Back < 45,3 bpm, `NaN`-Sort-/Integer-Overflow-Crashes, `HR <= 220`-Cap in `ThresholdAndVO2Analyzer`, falsche L/R-Symmetrie-Achse, Smart-Alarm-Recovery/Pre-Sunrise/Snooze-Bugs, stiller `customMaxHR = 223`-Sync-Overwrite, fehlende `manualRestingHR`-Einstellung bei LT1/LT2, doppelte CTL-Skalen, unlesbare Kontraste |
| **Mittel** | **42** | BLE-Clock-Drift/Hysterese, GPS-Teleport-Lockout, Auto-Pause-Speed-Freeze, Strava/VoiceCoach/Hue-Edge-Cases, Cross-Modul-Baselines, 375-pt-Layout-Umbrüche & zu kleine Tap-Targets (< 44×44 pt) |
| **Feinschliff** | **15** | Restliche Force-Unwraps (`.data(using: .utf8)!`, `best!`, `medianRR!`), `NegativeSplitPlan`-Integral-Drift, Theme-Radien, fehlende `monospacedDigit`/Einheiten, fehlende Lösch-Bestätigungen |

---

## 3. Detaillierte Fund-Liste (Checkliste, sortiert von Kritisch → Feinschliff)

---

### Batch 1 — Kritische Signal-, Crash- & Sync-Blocker (Kritisch)

- [x] **K1 · `Packages/H10Analysis/Sources/H10Analysis/ArtifactDetector.swift` · `processSample` / `evaluateBeat` (Z. 104–108, 121, 140–145) [+ `RealtimeAnalyzer.swift` Z. 23–27, 324]**
  - **Kategorie & Schweregrad:** Bug (Cross-Module) · **Kritisch**
  - **Auslöser:** Laufen/Sport mit aktivem 130-Hz-EKG + H10-ACC (400–1000+ mg > `250 mg`). `recentStrongMove` bleibt dauerhaft `true`, `evaluateBeat` verwirft 100 % der sauberen EKG-Schläge als `.artifact` → Live-HR/HRV fallen nach 6 s auf `nil`, Epochen haben `artifactFraction = 1.0`.
  - **Fix:** `isActivityActive` an `ArtifactDetector` weiterreichen; im Aktivitätsmodus ACC-Schwelle deutlich anheben bzw. ACC-Bewegung nie isoliert ohne EKG-Rausch-/Amplitudenmerkmal als hartes Beat-`.artifact` werten.

- [x] **K2 · `Packages/H10Analysis/Sources/H10Analysis/Types.swift` · `HeartRateZone.physiologicalRanges` (Z. 486–512)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** `lt1 - 0.5 <= restingHR < lt1` (z. B. `restingHR = 89.6`, `lt1 = 90`, `lt2 = 110`). `isPlausibleThresholdPair` akzeptiert `90 > 89.6`, aber `z1Floor = Int(89.6.rounded()) = 90` erzeugt `z2Range = 91...90` → sofortiger `Fatal error: Range requires lowerBound <= upperBound`.
  - **Fix:** In `isPlausibleThresholdPair` `Int(rhr.rounded()) + 2 <= lt1` verlangen und in `physiologicalRanges` `z1Floor = min(lt1 - 1, ...)` sowie `z1High = min(lt1 - 1, max(z1Floor, z2Low - 1))` hart klemmen.

- [x] **K3 · `App/Core/BLE/PolarH10Manager.swift` · `blePowerOn` & `startConnectWatchdog` (Z. 910–928, 1212–1231)**
  - **Kategorie & Schweregrad:** Edge Case · **Kritisch**
  - **Auslöser:** Kurzer BT-Reset mitten in einer laufenden Schlafnacht (`shouldReconnect() == true`), während der Nutzer > 20 s außer Reichweite ist. `blePowerOn()` startet den 20-s-Watchdog, der danach `disconnectFromDevice` auslöst und Reconnect dauerhaft beendet.
  - **Fix:** `startConnectWatchdog` nur starten, wenn `!shouldReconnect()` (manuelles Erstverbinden), niemals während laufender Schlaf-/Aktivitäts-Session; beim manuellen Timeout `wantsConnection = false` sauber zurücksetzen.

- [x] **K4 · `App/Core/Persistence/AppSyncManager.swift` · `performSync` (Z. 279–307)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** Noch nicht lokal geladene iCloud-Drive-Dateien anderer Geräte liegen als versteckte Platzhalter `.h10_sync_<deviceID>.json.icloud` im Sync-Ordner. `.skipsHiddenFiles` überspringt sie komplett und `startDownloadingUbiquitousItem` wird nie aufgerufen → Peer-Daten werden still ignoriert.
  - **Fix:** `.skipsHiddenFiles` entfernen, `.h10_sync_*.json.icloud`-Platzhalter erkennen, auf den Zielpfad abbilden, `startDownloadingUbiquitousItem(at:)` anstoßen und über `NSFileCoordinator` laden.

- [x] **K5 · `App/Core/Persistence/AppBackupManager.swift` · `ActivityDTO`, `exportBackupData`, `importBackup` (Z. 59–100, 181–204, 381–446)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** `ActivitySessionRecord.rawRRData` fehlt vollständig in `ActivityDTO`, Export und Import. Nach jedem Backup-Restore oder iPhone↔iPad-Sync fehlen alle rohen Workout-RR-Intervalle → nachträgliche DFA-α1-/HRV-Neuberechnung schlägt dauerhaft fehl.
  - **Fix:** Optionales `rawRRData: Data?` abwärtskompatibel in `ActivityDTO`, Export, Import und Existing-Record-Backfill ergänzen.

---

### Batch 2 — Kritische UI-, Main-Thread- & Accessibility-Fehler (Kritisch)

- [x] **K6 · `App/Features/Live/ECGQuickCheckSheet.swift` · `recordingView` (Z. 206–219)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** `ECGPaperCanvas` zeichnet ohne `GeometryReader` fix `durationSeconds: 6.0` × `4 pt/mm` = `600 pt` Breite. Auf 375-pt-iPhones (~311 pt Kartenbreite) werden die neuesten ~2,9 s des Live-EKGs rechts abgeschnitten.
  - **Fix:** Analog `LiveView` `GeometryReader` um `TimelineView` legen und `windowSeconds = max(1.5, Double(geo.size.width / 4.0) / ECGPaperCanvas.mmPerSecond)` dynamisch berechnen.

- [x] **K7 · `App/Features/Sessions/DFAThresholdTestSheet.swift` · `body` / `startTest` / `stopTimer` (Z. 62–79, 456–490)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** Während des 12–21-Minuten-Rampentests (`phase == .running`) fehlen `.interactiveDismissDisabled(true)`, ein Bestätigungs-Alert bei „Abbrechen“ und `UIApplication.shared.isIdleTimerDisabled = true` → ein versehentlicher Swipe oder die iOS-Bildschirmsperre vernichtet alle Messpunkte.
  - **Fix:** `.interactiveDismissDisabled(phase == .running)`, Abbruch-Bestätigung im `.running`-Zustand und sauberes `isIdleTimerDisabled` (an beim Start, aus bei Stop/`onDisappear`) ergänzen.

- [x] **K8 · `App/Features/Sleep/NightstandModeView.swift` · `body` (Z. 16, 48–92, 240)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** Der Beenden-Button hat eine leere Action `{}` und reagiert nur auf `.onLongPressGesture`. VoiceOver-/Switch-Control-Nutzer können den Vollbildmodus nicht verlassen (zudem ungenutzter State `exitHoldTask`).
  - **Fix:** Normale View mit `.onLongPressGesture` + `.accessibilityAddTraits(.isButton)` + `.accessibilityAction(named: "Nachttisch-Modus beenden") { dismiss() }`, kurzen Tipp-Hinweis („1 Sek. gedrückt halten“) einblenden und totes `exitHoldTask` entfernen.

- [x] **K9 · `App/Features/Sleep/SleepView.swift` (Z. 113–171, 945–952) & `SleepReportView.swift` (Z. 77–80, 198–219)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** `SleepSessionRecord.result` (`JSONDecoder` auf `resultData`) und `epochs` werden bei jedem 1-Hz-Pulsupdate, 60-Hz-Scrubbing und Slider-Drag für 20–30 Nächte synchron im `body` dekodiert (100+ volle JSON-Decodes/s auf `@MainActor`).
  - **Fix:** Historische Metriken (`cycleInputs`, `priorHistory`, `insights`, `hammock`, `positionMatrix`) per `.task(id:)` einmalig vorab extrahieren/cachen (jedes `rec.result` max. 1× dekodieren) und idealerweise `restingHR`/`avgRMSSD` direkt als leichte Spalten auf `SleepSessionRecord` speichern.

- [x] **K10 · `App/Features/AI/AICoachHubView.swift` (Z. 76–78, 1048) & `App/Features/Trends/TrendsHubView.swift` (Z. 89–108, 166–179, 581–627)**
  - **Kategorie & Schweregrad:** Bug · **Kritisch**
  - **Auslöser:** `AICoachHubView.completedSleeps` prüft `$0.result != nil` bei jedem Tastendruck im Composer (dekodiert alle Schlaf-JSONs synchron); `TrendsHubView` ruft bei `cached... == nil` synchrone Heavy-Fallbacks im `body` auf und dekodiert in `loadEchoCard` & `sleepTabContent` alle Nächte mehrfach synchron auf `@MainActor`.
  - **Fix:** In `completedSleeps` `$0.endDate != nil && $0.resultData != nil` prüfen; in `TrendsHubView` alle schweren Auswertungen (inkl. `loadEcho`, `sleepTabContent`, `buildActivitySummaryInputs`) in `Task.detached` ausführen und während `cached... == nil` einen leichten Placeholder anzeigen.

---

### Batch 3 — DSP- & Extrempuls-Härtung (223 bpm & < 45 bpm) (Hoch)

- [x] **H1 · `Packages/H10Analysis/Sources/H10Analysis/RPeakDetector.swift` · `evaluateCandidatePeak` (Z. 191–194)**
  - **Kategorie & Schweregrad:** Edge Case · **Hoch**
  - **Auslöser:** Bei `188–223 bpm` (`dt ≈ 0.269 s < 0.320 s`) greift die statische T-Wellen-Unterdrückung `mwiVal < 0.35 * spki` auf jeden Schlag, verwirft gültige Schläge ohne Search-Back und kann die HF halbieren (~111 bpm).
  - **Fix:** T-Wellen-Fenster adaptiv an `rrAvg` koppeln (`min(0.320, 0.65 * rrAvg)`) bzw. bei `rrAvg < 0.40 s` deaktivieren; verworfene Kandidaten bei `dt >= 0.240` für Search-Back aufheben.

- [x] **H2 · `Packages/H10Analysis/Sources/H10Analysis/RPeakDetector.swift` · `process` / `init` (Z. 68–71, 138–146, 159) [+ `RealtimeAnalyzer.swift` Z. 81]**
  - **Kategorie & Schweregrad:** Edge Case · **Hoch**
  - **Auslöser:** Bei sportlicher Schlaf-Bradykardie `< 45,3 bpm` (`rrAvg > 1.325 s`) ist `1.66 * rrAvg > 2.2`, sodass `elapsed > max(1.66 * rrAvg, 0.8) && elapsed < 2.2` niemals `true` wird → Search-Back ist unter 45 bpm tot (falsch-positive Pausen).
  - **Fix:** Obergrenze auf `min(3.6, max(2.2, 2.0 * rrAvg))` skalieren und `rawBuffer`/`emgBuffer`/`maxAgeSamples` auf `4.0 s` erweitern.

- [x] **H3 · `Packages/H10Analysis/Sources/H10Analysis/RPeakDetector.swift` · `evaluateCandidatePeak` & `process` (Z. 148–156, 185–190)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Rückwärts-Zeitsprung (`refined.t < lastBeatTime`) erzeugt negatives `dt < refractorySeconds` und negatives `sample.t - lastTime` → kompletter Detektor-Deadlock ohne Threshold-Decay.
  - **Fix:** Refraktärzeit über monotonen `sampleIndex` prüfen; bei `refined.t < lastTime` Clock-Jump sauber behandeln (`rrMs = nil`, `lastBeatTime = refined.t`).

- [x] **H4 · `Packages/H10Analysis/Sources/H10Analysis/ArtifactDetector.swift` · `updateMovement` / `processSample` / `evaluateBeat` (Z. 51–56, 104–105, 140)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** ACC-Stream pausiert, während `currentMovementMG > 250.0` → `(currentMovementMG > 250.0)` bleibt ohne neue ACC-Samples dauerhaft `true` und blockiert alle künftigen EKG-Schläge.
  - **Fix:** `lastMovementUpdateTime` speichern und `currentMovementMG` nach `> 1.5 s` ohne Update als `0` behandeln.

---

### Batch 4 — Numerische Crash-, Sort- & Buffer-Fallen in `H10Analysis` (Hoch)

- [x] **H5 · `Packages/H10Analysis/Sources/H10Analysis/RRBackupAnalyzer.swift` · `epochs` (Z. 54)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Korrupte/weit auseinanderliegende Timestamps oder kleines `epochSeconds` → `Int(floor((interval.t - baseTime) / epochSeconds))` erzeugt Integer-Overflow-Crash.
  - **Fix:** `epochSeconds >= 1.0` erzwingen und `rawIdx.isFinite && rawIdx >= 0 && rawIdx < Double(Int.max)` vor `Int(...)` prüfen.

- [x] **H6 · `Packages/H10Analysis/Sources/H10Analysis/RRFiltering.swift` · `RSARespirationEstimator.estimatePerEpoch` (Z. 195, 306)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Ein einzelnes `NaN` in `rawRR.t` oder `epochs.start` verletzt Strict Weak Ordering beim `.sorted { ... }` → potenzieller Sort-Crash.
  - **Fix:** `rawRR` und `epochs` vor dem Sortieren konsequent nach `.isFinite` (und `duration > 0`) filtern.

- [x] **H7 · `Packages/H10Analysis/Sources/H10Analysis/SleepAnalyzer.swift` · `analyze` & `localStdDev` (Z. 62–72, 644–650, 995–1027)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `cleanHRs`/`allHRs` werden ohne `.isFinite` sortiert; `rawCleanRMSSDs` lässt `<= 0` und `-Infinity` durch; `avgResp` und `localStdDev` prüfen nicht `.isFinite`.
  - **Fix:** Überall `.isFinite` sowie `hr > 20 && hr < 250` bzw. `r > 0 && r <= 180.0` filtern.

- [x] **H8 · `Packages/H10Analysis/Sources/H10Analysis/Types.swift` · `SleepRRCodec.decode` (Z. 823–838)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Übergabe eines `Data`-Slices mit `startIndex != 0` crasht an `raw[4] == version` (`Index out of range`).
  - **Fix:** `raw.dropFirst(4).first == version` (relativ zu `startIndex`) verwenden.

- [x] **H9 · `Packages/H10Analysis/Sources/H10Analysis/WahooFitnessAnalyzer.swift` · `analyze` (Z. 361–371)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `timeline.reserveCapacity(approxDays)` läuft *vor* dem 10-Jahres-Clamp `earliestAllowed` → ein korruptes altes Datum (`Date.distantPast`) löst riesige RAM-Allokation/OOM aus.
  - **Fix:** `let effectiveStart = max(startDay, earliestAllowed)` vor `approxDays` und `reserveCapacity` berechnen.

---

### Batch 5 — Physiologie-, Zonen- & Zeit-Logik-Bugs (Hoch)

- [x] **H10 · `Packages/H10Analysis/Sources/H10Analysis/LongTermAnalytics.swift` · `ThresholdAndVO2Analyzer.analyze` (Z. 538–578)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `s.hr <= 220` schneidet valide Schläge bei `HRmax = 223 bpm` ab; unabhängige Mediane können `lt1 >= lt2` liefern; `+Infinity`-`avgHR` passiert Z. 569.
  - **Fix:** Obergrenze auf `s.hr <= 245` anheben, `lt1 < lt2 < maxHR` prüfen und `avgHR.isFinite && avgHR <= 250.0` ergänzen.

- [x] **H11 · `Packages/H10Analysis/Sources/H10Analysis/WorkoutAnalytics.swift` · `recomputeZonesAndTRIMP` (Z. 657–690)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Kein `.isFinite`-Filter vor `.sorted`, Dropout-HR (`hr <= 30`) wird als Zone 1 + TRIMP gezählt, und bei genau 2 Samples wird `dt` doppelt gezählt (`scale = 0.5` scheitert an `> 0.5` → doppelter TRIMP).
  - **Fix:** `.filter { $0.t.isFinite && $0.hr > 30 && $0.hr <= 255 }`, Intervall-Integration analog `WahooFitnessAnalyzer` (`0..<(count-1)`) und `scale >= 0.5 && scale <= 2.0`.

- [x] **H12 · `Packages/H10Analysis/Sources/H10Analysis/LongTermAnalytics.swift` · `SleepRegularityAnalyzer.analyze` (Z. 834–883)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Hoch**
  - **Auslöser:** 18:00-Uhr-Schnittkante macht aus 17:45 vs. 18:15 eine 23,5-h-Abweichung; `< 1 min`-Aufnahmen mit gleicher Minute (`oMin == wMin`) werden durch `+1440` zu 24-h-Nächten; Naps verzerren den Score.
  - **Fix:** Mindestdauer `>= 180 min` (primäre Nacht pro Tag), echte Zeitdifferenz `wake.timeIntervalSince(onset)` und zirkulären Mittelwert/SD (`sin`/`cos`) verwenden.

- [x] **H13 · `Packages/H10Analysis/Sources/H10Analysis/SleepDeepMetrics.swift` · `predictEveningOutcome` (Z. 837–841, 900–917)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Spätes Zubettgehen `< 60 min` vor `wakeTime` wrapped `bedtime + 1 h` via `+= 1440` auf 12 h Schlaf → behauptet, 1 h später schlafen bringe +78 Readiness; zusätzlich 4 Force-Unwraps (`expRHR!`, `laterRHR!`, `expRMSSD!`, `laterRMSSD!`).
  - **Fix:** `laterSleep` ohne erneuten 24h-Wrap direkt aus der normierten Hauptschlafdauer (`max(0, rawDiffMin - 60 - onsetBuffer)`) ableiten und alle 4 `!` durch `if let` ersetzen.

- [x] **H14 · `Packages/H10Analysis/Sources/H10Analysis/RunningDynamicsAnalyzer.swift` · `process` (Z. 65–70)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Beim Polar H10 liegt Gravitation im Stand/Lauf auf `X`, Vor/Zurück auf `Z`, Links/Rechts auf `Y`. `(-gz, 0, gx)` projiziert fälschlich auf `±dynZ` (Längs- statt Lateralachse) und verfälscht `currentBalanceLeftPercent`.
  - **Fix:** Y-Achse orthogonal zu `ĝ` projizieren (`e_lat = normalize((0,1,0) - ((0,1,0)·ĝ)ĝ)`) mit Fallback auf `ĝ × (1,0,0)` nur wenn `ĝ` nahe `±Y` liegt.

---

### Batch 6 — Smart Alarm, Hue-Lampe & BLE-Nacht-Stabilität (Hoch)

- [x] **H15 · `App/Core/Alarm/SmartAlarmAudioEngine.swift` · `recoverAlarmAudioAfterInterruption` & `installAudioObservers` (Z. 193–226, 236–263)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Backup-Notifications wurden beim Alarmstart gelöscht; bricht Audio nach Anruf/BT-Wechsel ab und scheitern die 3 Recovery-Versuche, verstummt der Wecker still → Nutzer verschläft. Zudem lauscht `.AVAudioEngineConfigurationChange` mit `object: nil`.
  - **Fix:** Observer an `object: audioEngine` binden und `onAudioFailure`-Callback an `AppEngine` melden, damit sofort Backup-Notifications neu geplant werden.

- [x] **H16 · `App/Core/Alarm/SmartLightController.swift` · `sendExplicitState` (Z. 508–513)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `((resp as? HTTPURLResponse)?.statusCode ?? -1) < 400` wertet fehlende Response als Erfolg, und Hue v1 liefert selbst bei `[{"error":...}]` HTTP 200 → falscher Erfolg bei Test/Rampe.
  - **Fix:** `(200...299).contains(status)` prüfen und Response-JSON auf `"error"`-Objekte prüfen.

- [x] **H17 · `App/Core/Engine/AppEngine.swift` · `tickSmartAlarm` / `triggerSmartAlarm` / `snoozeSmartAlarm` (Z. 1126–1143, 1222–1231, 1268–1335)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Pre-Sunrise (35 % Licht) fällt beim Auslösen plötzlich auf 2 % zurück; nach Snooze greift `soundDelayPercent` erneut über die volle Rampenzeit (bis zu 6 Min. Stille nach Snooze-Ende).
  - **Fix:** `alarmRingStartedAt` beim Übergang um den bereits erreichten `smartAlarmFadeProgress` vorverlegen und `soundDelayPercent` bei Post-Snooze-Trigger auf `0` setzen.

- [x] **H18 · `App/Core/Engine/AppEngine.swift` · `smartAlarmConfig.didSet`, `startNight`, `disarmSmartAlarm` (Z. 124–137, 715–765, 1197–1215)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Ändern einer Wecker-Option während Snooze löscht aktiven Snooze; Starten einer Nacht bei aktiver Demo lässt `isSmartAlarmDemoActive = true` stehen und blockiert Snooze/Audio-Resume.
  - **Fix:** In `didSet` aktiven Snooze/Target erhalten; in `startNight()` `stopSmartAlarmDemo()` aufrufen und `isSmartAlarmDemoActive = false` in `disarmSmartAlarm()` garantieren.

- [x] **H19 · `App/Core/BLE/PolarH10Manager.swift` · `deviceConnected` & `setAutoReconnectAllowed` (Z. 171–177, 1152–1166)**
  - **Kategorie & Schweregrad:** Edge Case · **Hoch**
  - **Auslöser:** Nach CoreBluetooth State Restoration im Hintergrund bleibt `wantsConnection == false` → `automaticReconnection` bleibt aus, ein weiterer Nacht-Abbruch wird nicht wiederhergestellt.
  - **Fix:** In `deviceConnected(_:)` `setFlags(wantsConnection: true, userInitiatedDisconnect: false)` setzen und `api.automaticReconnection = getAutoReconnectAllowed()` synchronisieren.

---

### Batch 7 — Datensicherheit, Persistenz & Multi-Device-Sync (Hoch)

- [x] **H20 · `App/Core/Engine/AppEngine.swift` · `startNight` & `startH10RRRecordingIfNeeded` (Z. 753–760, 2536–2548)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Schnelles `startNight()` → `stopNight()`: Der unstrukturierte `Task` prüft nach `await startH10RRRecording` nicht, ob die Nacht noch aktiv ist → verwaiste H10-Flash-Aufnahme leert Batterie in ~30 h.
  - **Fix:** Task-Handle speichern/canceln und nach `await` gegen `activeSession != nil && activeExerciseId == exId` prüfen (sonst sofort `stopAndDiscardH10RRRecording`).

- [x] **H21 · `App/Core/Engine/AppEngine.swift` · `stopNight` & `stopActivity` (Z. 846–865, 1589–1660)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `try? modelContainer.mainContext.save()` verschluckt Speicherfehler und leert unmittelbar danach RAM-Puffer → stiller Totalverlust ganzer Aufzeichnungen.
  - **Fix:** `do/catch` mit `storageErrorMessage` und Notfall-JSON-Backup/RAM-Erhalt bei Save-Fehler.

- [x] **H22 · `App/Core/Engine/AppEngine.swift` · `tickActivity` / `applySnapshot` / `flushActiveSessionStateForBackground` / `recalculateAllActivitiesForCurrentMaxHR` (Z. 1699–1713, 2150–2177, 2424–2433, 2682–2709, 2929–2967)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Hoch**
  - **Auslöser:** (a) Synchrones JSON-/LZFSE-Encoding großer RR-/Route-Blobs auf `@MainActor` + fehlendes `beginBackgroundTask` bei Background-Flush. (b) `flushActiveSessionStateForBackground` sichert bei Aktivitäten keine HR-Summen/Zonen/Höhenmeter/TRIMP → nach App-Kill dauerhaft leer.
  - **Fix:** Encoding/Kompression off-main-thread auslagern, `beginBackgroundTask` nutzen, gemeinsames `checkpointActiveActivity(_:)` verwenden und `closeStaleUnfinishedActivities` fehlende Summen aus `hrSamples`/`routePoints` nachrechnen lassen.

- [x] **H23 · `App/Core/Models/Records.swift` · Setter für `result`, `epochs`, `hrSamples`, `laps`, `snippet` (Z. 48, 108–116, 242–255)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Ein einzelner `NaN`/`Infinity`-Float lässt `try? jsonEncoder.encode(...)` scheitern und überschreibt das gesamte bestehende `Data`-Feld still mit `nil`.
  - **Fix:** In `do/catch` encoden (alte Daten bei Fehler bewahren) und nicht-finite Werte vor dem Encoding bereinigen.

- [x] **H24 · `App/Core/Persistence/AppBackupManager.swift` · Settings, Merge & Tombstones (Z. 11–26, 331–478, 488–501)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** (a) LT1/LT2-Zonen/Historie, `weeklyGoalConfig`, `smartAlarmConfig`, `voiceCoachConfig`, `BatteryHistoryStore` fehlen im Backup/Sync. (b) Merge aktualisiert geänderte/abgeschlossene Sessions und `AIMemory`-Löschungen nicht. (c) `exportedAt > lastImportDate` kann ein frisch auf dem iPhone eingestelltes `customMaxHR = 223` mit einem älteren iPad-Wert `190` überschreiben.
  - **Fix:** Alle neuen Configs optional in `AppBackupPayload` ergänzen, `settingsModifiedAt`-Zeitstempel für LWW-Settings-Sync einführen, `updatedAt`/Abschluss-Merge und `deletedAIMemoryIDs`-Tombstones ergänzen.

---

### Batch 8 — UI-Concurrency, Thread-Safety & Veralteter Cache-State (Hoch)

- [x] **H25 · `App/UIShared/Formatters.swift` · Statische `DateFormatter` (Z. 4–51)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Nicht-thread-sichere globale `DateFormatter`-Instanzen ohne `@MainActor`-Isolation können bei parallelem Aufruf aus Background-Tasks crashen.
  - **Fix:** Auf thread-sichere `Date.FormatStyle`-Werttypen umstellen oder `AppFormatters` an `@MainActor` binden.

- [x] **H26 · `App/Features/AI/AIAnalysisSheet.swift` (Z. 371–406) & `App/Features/AI/AICoachHubView.swift` (Z. 350–362, 789–817)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `isLoading = true` wird erst im asynchronen `Task` gesetzt („Analyse jetzt starten“ hat zudem kein `.disabled(isLoading)`) → Doppeltipp erzeugt doppelte User-Nachrichten und parallele API-Requests.
  - **Fix:** `isLoading = true` synchron vor `Task { ... }` setzen und alle Sende-/Schnellfrage-/Start-Buttons mit `.disabled(isLoading)` sperren.

- [x] **H27 · `App/Features/Sessions/ActivityReportView.swift` (Z. 136–143, 982–1000) & `App/Features/Sleep/SleepReportView.swift` (Z. 120–145)**
  - **Kategorie & Schweregrad:** Edge Case · **Hoch**
  - **Auslöser:** Löschen-Button ist während `isRecalculating` / `isReanalyzing` aktiv → laufender Async-Task greift auf gelöschten SwiftData-Record zu; nach Aktivitäts-Recalc werden CSV-Export und Routenkarte nicht aktualisiert.
  - **Fix:** Löschen während laufender Berechnung sperren, nach `await` `!isDeleting && !record.isDeleted && record.modelContext != nil` prüfen, und in `ActivityReportView` CSV + Karte nach Recalc & bei Zonenwechsel aktualisieren.

- [x] **H28 · `App/Features/Live/ReadinessCardView.swift` (Z. 16–36) & `App/Features/Trends/TrendsHubView.swift` (Z. 42–48)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Unvollständige `cacheKey`s (ignorieren `endDate`, Zone-4/5-Sekunden, geänderte Indoor-km, TRIMP-Recalc, `lt1`, Reanalyse) lassen Readiness & Trends veraltet; `ReadinessCardView` dekodiert zudem alle Nächte 3× synchron auf `@MainActor`.
  - **Fix:** Revisions-Counter (oder Prüfsumme über `endDate`/TRIMP/Distanz/Scores/`lt1`) in beide `cacheKey`s aufnehmen und `ReadinessCardView` auf `$0.resultData != nil` + 1× Decode per `.prefix(30)` umstellen.

---

### Batch 9 — Feature-Inkonsistenzen, Charts & Bedien-Bugs (Hoch)

- [x] **H29 · `App/Features/Sessions/ActivityReportView.swift` · `body` / `indoorExportAndDistanceCard` (Z. 90–95, 373–421)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Jede Aktivität ohne GPS-Route außer Radfahren/Indoor-Rad (z. B. Laufband, Krafttraining) zeigt unter dem Header eine komplett leere `.appCard()`-Box.
  - **Fix:** `indoorExportAndDistanceCard` nur für `.cycling`/`.indoorCycling` rendern.

- [x] **H30 · `App/Features/Sessions/ActivityReportView.swift` · `elevationAndSpeedCard` & `body`-Neuberechnungen (Z. 68–72, 322–326, 487–495, 1030–1155)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Hoch**
  - **Auslöser:** (a) Ungefilterte `NaN`/negative Speed-Werte gelangen direkt in `AreaMark`/`LineMark`. (b) Bei 60-Hz-Scrubbing werden `computeWorkoutLoad`, `findOptimalCadence`, `computeLRC`, `computeEconomyPerKm` und `highlightedRoutePoint` jedes Frame auf `@MainActor` neu gerechnet.
  - **Fix:** `chartPts` per `compactMap` auf `.isFinite` + `max(0, speed * 3.6)` filtern; Analyse-Kennzahlen & Downsampling-Arrays beim Laden/Recalc in `@State` cachen und `highlightedRoutePoint` per binärer Suche ermitteln.

- [x] **H31 · `App/Features/Sessions/ActivityRouteMapView.swift` · `activeSegments` / `RouteSegmentBuilder.build` (Z. 18–25, 171–182)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Ohne `precomputedSegments` übergibt `activeSegments` weder `zoneConfiguration` (ignoriert LT1/LT2) noch `nil` für `restingHR` (`?? 58.0` erzwingt Karvonen im `%HRmax`-Modus).
  - **Fix:** `zoneConfiguration: AppEngine.shared.activeZoneConfiguration` durchreichen und `restingHR: Double?` optional machen.

- [x] **H32 · `App/Features/Settings/SettingsView.swift` · `profileSection` (Z. 869–935)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Hat der Nutzer noch keine Nächte (`measuredNocturnalRestingHR == nil`), ist der `manualRestingHR`-Stepper in den Modi `Physiologisch (LT1/LT2)` und `Manuell (LT1/LT2)` unsichtbar, obwohl Plausibilitätsprüfung und Wahoo-hrTSS den Ruhepuls verwenden.
  - **Fix:** „Aktiver Ruhepuls“ + `manualRestingHR`-Stepper auch in `.physiologicalLT` und `.manualLT` anzeigen.

- [x] **H33 · `App/Features/Sleep/SleepView.swift` · `personalCycleCard` (Z. 131–141, 195–218)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** Bei aktivem `weekendScheduleEnabled` (Freitag-/Samstagabend) rechnet der Abend-Simulator mit der Werktags-Weckzeit und überschreibt beim Tippen auf einen Zyklus-Vorschlag `targetHour`/`targetMinute` statt `weekendHour`/`weekendMinute`.
  - **Fix:** Wochentag des nächsten Aufwachtages berücksichtigen und konsistent Werktags- oder Wochenendzeit lesen und setzen.

---

### Batch 10 — Hohe Performance-, Kontrast- & Layout-Mängel (Hoch)

- [x] **H34 · `App/Features/Trends/TrendsHubView.swift` · `synergyTabContent`, `acwrTrafficLightCard`, `lt1AndVO2Card` (Z. 120–139, 270–292, 367–387)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** (a) Synergie-Hero zeigt `WahooFitnessAnalyzer`-CTL (hrTSS), direkt darunter zeigt `acwrTrafficLightCard` `TrainingLoadAnalyzer`-CTL/ATL/TSB (Edwards-TRIMP) ohne Skalen-Hinweis → widersprüchliche Zahlen. (b) LT1-Kachel ignoriert aktiv übernommene LT1/LT2-Schwellen aus dem Schwellentest.
  - **Fix:** Skala klar kennzeichnen (oder ACWR-Details ebenfalls klar als TRIMP ausweisen) und `engine.activeZoneConfiguration.validatedActiveAnchors` in der LT1/LT2-Kachel priorisieren/anzeigen.

- [x] **H35 · `App/Features/Events/EventsView.swift` (Z. 312) & `App/UIShared/ECGPaperView.swift` (Z. 410–431, 458–476)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `EventRowView.body` dekodiert `record.snippet` (bis 3.900 Samples) synchron pro Listenzeile auf `@MainActor`; `ZoomableECGSnippetView.tiles` sortiert/allokiert alle Tiles bei 60–120 Hz Pinch-to-Zoom neu.
  - **Fix:** `EventRowView` per `.task(id: record.id)` + `Task.detached` dekodieren; `tiles` in `ZoomableECGSnippetView.init` einmalig vorberechnen.

- [x] **H36 · `App/Features/Root/RootView.swift` · `TabPagerViewController.viewDidLoad` & `AppBottomTabBar` (Z. 142–222, 326)**
  - **Kategorie & Schweregrad:** Bug · **Hoch**
  - **Auslöser:** `additionalSafeAreaInsets.bottom = 64` unterschreitet die reale Höhe der schwebenden Tab-Bar (~77 pt + Dynamic Type) → auf 0-pt-Safe-Area-Geräten (iPhone SE) wird der untere Inhalt (inkl. KI-Composer) abgeschnitten.
  - **Fix:** Reale Tab-Bar-Höhe messen (oder mindestens `84 pt` auf 0-pt-Safe-Area-Geräten dynamisch setzen).

- [x] **H37 · `App/Features/Live/HRVMetricDetailView.swift` (Z. 116, 168–176) & `App/Features/Sleep/NightstandModeView.swift` (Z. 26, 322–343)**
  - **Kategorie & Schweregrad:** Design · **Hoch**
  - **Auslöser:** (a) Weißer Text auf `.yellow`-Badge („Unterdurchschnittlich“) ergibt ~1,1:1 Kontrast. (b) Im Nachttisch-Modus schaltet `isBright = fade > 0.55` auf schwarze Schrift um, obwohl der obere Gradient bei `fade = 0.56` noch dunkelrotbraun ist (~1,8:1 Kontrast).
  - **Fix:** In `HRVMetricDetailView` `accessibleAmber` oder `.black` Text bei `.yellow` nutzen; in `NightstandModeView` `isBright = fade > 0.78` setzen.

- [x] **H38 · `App/Features/Sessions/ActivityView.swift` (Z. 906–924) & `App/Features/Live/SensorPowerSheet.swift` (Z. 387–394)**
  - **Kategorie & Schweregrad:** Design · **Hoch**
  - **Auslöser:** `liveZoneBars`-Timer (`"00:12:34"`) bricht in fixer `frame(width: 46)` schon bei Standard-Schrift zweizeilig um; der Löschen-Button in der Batterie-Historie ist nur ~14×14 pt groß.
  - **Fix:** `minWidth: 58` + `.lineLimit(1).minimumScaleFactor(0.8)` für die Zonen-Timer; `minWidth: 44, minHeight: 44` + `.contentShape(Rectangle())` für den Papierkorb-Button.

---

### Batch 11 — Arrhythmie-, Beat-, HRV- & Backup-Edge-Cases (Mittel)

- [ ] **M1 · `Packages/H10Analysis/Sources/H10Analysis/ArrhythmiaDetector.swift` · `processBeat` & `updateRateConditions` (Z. 107–119, 428–489)**
  - **Kategorie & Schweregrad:** Bug · **Mittel**
  - **Auslöser:** Bei anhaltendem Kontaktverlust frieren aktive `.bradycardia`/`.tachycardia` in `ongoingConditions` ein; das 2-bpm-Totband zählt schon *vor* Bestätigung zur 30-s-Mindestdauer mit (falsch-positive Episoden).
  - **Fix:** Im `!isCleanBeat`-Pfad Rate-Timer nach `> 5 s` zurücksetzen und 2-bpm-Totband nur bei bereits bestätigten Episoden (`bradyEmitted`/`tachyEmitted`) anwenden.

- [ ] **M2 · `Packages/H10Analysis/Sources/H10Analysis/BeatClassifier.swift` · `finalize` (Z. 204–211, 254–284)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Mittel**
  - **Auslöser:** (a) Nach Signal-Dropout (5–60 s) liefert `rNext` ohne Obergrenze falsch-positive kompensatorische Pausen (VES/SVES). (b) Achsenwechsel im Schlaf friert das QRS-Template für die restliche Nacht ein (`correlation < 0.82`).
  - **Fix:** Für Pausenbestätigung `!nextCandidate.isArtifact && rNext <= min(maxPhysiologicalRRMs, 2.5 * med)` fordern; kontrolliertes Re-Learning nach ≥ 12 konsistent ruhigen, untereinander hoch korrelierten Sinusschlägen ergänzen.

- [ ] **M3 · `Packages/H10Analysis/Sources/H10Analysis/EpochAggregator.swift` · `buildSummary` & `flush` (Z. 29–35, 130–184)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** `RRFiltering.validityFlags` läuft vor dem Ausmaskieren von `!beatIsNormal` (Extrasystolen verzerren den Median); fehlende `flush()`-Methode verwirft bis zu 33 s am Session-Ende (kurze Sessions `< 33 s` liefern `[]`).
  - **Fix:** Nicht-normale Schläge vor `validityFlags` ausmaskieren (`Double.nan` als Platzhalter für Index-Adjazenz) und `flush()` bei Session-Ende ergänzen.

- [ ] **M4 · `Packages/H10Analysis/Sources/H10Analysis/HRV.swift` · `HRVTracker.processBeat` (Z. 61–74, 109–136)**
  - **Kategorie & Schweregrad:** Bug · **Mittel**
  - **Auslöser:** Ein einzelner verpasster Schlag (`2× RR <= 2200 ms`) wird nicht über Median-/Sprung-Filter abgefangen und treibt `rmssd60`/`rmssd300` 1–5 min extrem hoch; `NaN`-`beat.t` umgeht die 300-s-Eviction.
  - **Fix:** `guard beat.t.isFinite else { return }` und lokale Median-/Sprung-Filterung analog `RRFiltering.validityFlags` vor RMSSD/pNN50/SDNN.

- [ ] **M5 · `Packages/H10Analysis/Sources/H10Analysis/RRBackupAnalyzer.swift` (Z. 8, 53–64, 80–107) & `RRFiltering.swift` (Z. 90–92, 257, 339–341)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** Fehlende `< 0.15 s`-Deduplizierung in `RRBackupAnalyzer.epochs` und fehlender `.isFinite`-Filter in `RRBackupAnalyzer.merge`; `pairMaskedRMSSD` overflows bei riesigem `epochSeconds` und blockiert kurze/niedrigfrequente Epochen (`minPairs = 10`); RSA-Nyquist nutzt segmentweiten statt lokalen `meanRR`.
  - **Fix:** Deduplizierung + `.isFinite`-Filter ergänzen, `epochSeconds <= 3600` & dynamisches `minPairs` bei kleinem `expectedPairs`, lokale Epochen-HR für Nyquist-Cap nutzen.

---

### Batch 12 — Analyse-Pipeline, Atmung & Langzeit-Analytik (Mittel)

- [ ] **M6 · `Packages/H10Analysis/Sources/H10Analysis/RealtimeAnalyzer.swift` (Z. 92–167, 190–221) & `RespirationActivity.swift` (Z. 51–183)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** (a) Bei ECG → Fallback-RR → ECG-Wechsel emittiert `beatClassifier.pendingCandidate` einen alten Out-of-Order-Schlag. (b) Nach einer 15–30-s-ACC-Lücke mischt `respBuffer` Samples über die Lücke und halbiert die Atemfrequenz.
  - **Fix:** Beim Wechsel auf Fallback-RR `beatClassifier.clearPending()`/`pendingPeaks.removeAll()` aufrufen; in `RespirationActivity` bei Gap `> 2 s` oder Rücksprung Buffer + Bandpässe resetten.

- [ ] **M7 · `Packages/H10Analysis/Sources/H10Analysis/LongTermAnalytics.swift` (Z. 289–366, 700–725, 779–801) & `ReadinessCalculator.swift` (Z. 65–145)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** (a) `TrainingLoadAnalyzer` mittelt Kurznächte/Naps 50/50 in `recoveryByDay` und mischt sie in `validRMSSDs`/`validRHRs`. (b) `NaN`-TRIMP/HRV vergiftet `TrainingSleepSynergyAnalyzer`. (c) 0-Minuten-Abbruchnacht erhält Readiness 36–61 („Mäßig“).
  - **Fix:** Primäre Nacht (`>= 180 min`) pro Tag wählen, `.filter(\.isFinite)` in `TrainingSleepSynergyAnalyzer` ergänzen, und Readiness bei `< 60 min` Schlaf skalieren/deckeln.

- [ ] **M8 · `Packages/H10Analysis/Sources/H10Analysis/SleepAnalyzer.swift` (Z. 133–160, 653–680, 951–963) & `SleepInsightsGenerator.swift` (Z. 186–224)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Mittel**
  - **Auslöser:** (a) 30-Sekunden-Aufnahme bekommt Sleep Score 35–40/100 (20/20 Effizienz + 10/10 Unruhe). (b) `computePoincareSD1OverSD2` sortiert nach `start` statt Epochenmitte. (c) `SleepInsightsGenerator` nutzt unbegrenzte statt 90-Tage-/30-Nächte-Baseline wie `SleepAnalyzer.scoreRecovery`.
  - **Fix:** Mindestschlafdauer/Skalierung unter 60 min einführen, nach `start + duration * 0.5` sortieren, und 90-Tage-/30-Nächte-Fenster in `SleepInsightsGenerator` angleichen.

- [ ] **M9 · `Packages/H10Analysis/Sources/H10Analysis/SleepDeepMetrics.swift` (Z. 320–342, 727–734) & `SmartAlarmEvaluator.swift` (Z. 133–145, 178–186)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** (a) 4 Force-Unwraps (`stages!`) + tote `sleepHRs`-Allokation in `computeMicroArousalIndex`; fehlende `r > 5`/`hr > 30`/`.isFinite`-Guards in `computeLoadEcho`-Lag-Schleife. (b) `SmartAlarmEvaluator` prüft `artifactFraction` nicht in den frühen HR-Triggern (Z. 135/143/178) → einzelner Gurtrutscher weckt zu früh.
  - **Fix:** `stages!` + `sleepHRs` bereinigen, Lag-Guards angleichen, und `artifactFraction < 0.5` für frühe Smart-Alarm-HR-Trigger verlangen.

- [ ] **M10 · `Packages/H10Analysis/Sources/H10Analysis/Types.swift` (Z. 426–459), `WahooFitnessAnalyzer.swift` (Z. 416–429), `WorkoutAnalytics.swift` (Z. 380–408, 467–495) & `RunningDynamicsAnalyzer.swift` (Z. 133–173) / `RunningPerformanceMetrics.swift` (Z. 142–178)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Mittel**
  - **Auslöser:** (a) `HeartRateZone.zone(maxHR:)` klassifiziert `hr = .nan` als `.zone5`, Prozent-`bpmRange` überlappen an Grenzen. (b) 1 einzelnes hartes Workout an Tag 1 überspringt `.calibrating` und triggert `isHighRampRate`. (c) `evaluateZoneProposal` prüft `maxHR <= 250` und `!sampleArtifacts.isEmpty` nicht; `gradeAdjustedPace` macht `NaN`-Steigung zu `-30 %`; `+Infinity`-Speed gibt 100 % Drift. (d) `currentBalanceLeftPercent` bleibt bei unregelmäßiger Bewegung hängen; `findOptimalCadence` ist bei Gleichstand hash-reihenfolgeabhängig.
  - **Fix:** Alle `.isFinite`/Bounds-Guards ergänzen, Kalibrierung + Ramp-Rate an `timeline.count >= 7` koppeln, `currentBalanceLeftPercent = nil` setzen und `stats.sort` vor `.max` ausführen.

---

### Batch 13 — BLE-Drift, Pipeline & GPS/Activity-Core (Mittel)

- [ ] **M11 · `App/Core/BLE/PolarH10Manager.swift` · `startHRStream`, `resolveClockOffset`, `convertExerciseToRR` (Z. 364–413, 483–526, 782–847)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** (a) Quarzdrift über 8 h schiebt `lastRRTimestamp` > 5 s vor `now` → plötzlicher 5-s-Rücksprung resettet `RealtimeAnalyzer`. (b) Fehlende Hysterese bei `abs(nowUnix - polarSec) ≈ 5 s` lässt Offset hin- und herspringen. (c) `removeExercise` löscht H10-Backup vor `context.save()`; Kontaktverlust-Lücken verschieben Backup-RR zeitlich.
  - **Fix:** Sanfte Drift-Regelung (`prev <= now + 1.5`), Offset-Hysterese einführen, und `removeExercise` erst nach erfolgreichem `context.save()` auslösen.

- [ ] **M12 · `App/Core/Engine/AnalysisPipeline.swift` · `enqueueECG` & `appendNightRawRRIfUnique` (Z. 124–137, 216–222)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** `ecgBuffer.append` läuft vor dem Monotonie-Check (verspätete Pakete korrumpieren Live-EKG); `abs(t - lastT) < 0.005` lässt rückwärts datierte RR-Intervalle beim ECG↔HR-Fallback-Wechsel durch.
  - **Fix:** `ecgBuffer.append` erst nach bestandenem Gap-Check und strikt monotones `t <= lastT + 0.005` prüfen.

- [ ] **M13 · `App/Core/Activity/ActivityLocationManager.swift` (Z. 142–151, 178–186) & `App/Core/Engine/AppEngine.swift` (Z. 1831–1837)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Mittel**
  - **Auslöser:** Ein einzelner GPS-Teleport-Fix sperrt echte Folge-Fixes 40–90 s aus („Teleport-Lockout“); bei stationärer Auto-Pause frieren `activeActivityCurrentSpeedKmh` und Pace auf dem letzten Wert ein.
  - **Fix:** Nach 2–3 konsistenten Folge-Fixes re-anchoren (`stepDist = 0`); in `onAutoPauseChanged(true)` Speed auf `0` und Pace auf `nil` setzen.

- [ ] **M14 · `App/Core/Activity/StravaAPIClient.swift` (Z. 66–77, 242–289, 296–367) & `App/Core/Activity/WorkoutVoiceCoach.swift` (Z. 265–315, 407–419, 641–651)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** (a) Strava-Poll-Timeout > 20 s speichert keine vorläufige Upload-ID (Doppel-Upload-Risiko); `disconnect()` bricht laufenden Token-Refresh nicht ab (stilles Reconnect). (b) VoiceCoach: `preview` ohne Cancel/Serialisierung, parallele Ansagen überschreiben sich statt FIFO-Queue, fehlendes `audioPlayerDecodeErrorDidOccur` lässt Musik dauerhaft geduckt.
  - **Fix:** Vorläufige Upload-ID / gestaffeltes Polling + Generation-ID beim Strava-Disconnect; VoiceCoach-Queue (max. 3), `preview` über `activeTTSTask` und `audioPlayerDecodeErrorDidOccur` implementieren.

---

### Batch 14 — AppEngine-Randfälle, SmartLight, Sync & AI-Core (Mittel)

- [ ] **M15 · `App/Core/Engine/AppEngine.swift` · `restoreUnfinishedSessionIfNeeded`, `reanalyzeSessionAsync`, `resetTodayCountsIfMidnightPassed`, `checkStrapDetachedAutoDisconnect` (Z. 881–933, 2796–2849, 2882–2900)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Mittel**
  - **Auslöser:** (a) App-Neustart kurz nach abgelaufenem Snooze verwirft Wecker, wenn ursprüngliche Zielzeit > 15 min her ist. (b) `reanalyzeSessionAsync` prüft nach `await` nicht `session.isDeleted`. (c) `todayCounts` resettet ohne H10-Verbindung und bei West-Zeitzonenwechsel nicht. (d) 10-Min.-Off-Strap-Auto-Disconnect während Schlaf deaktiviert `automaticReconnection` für die gesamte restliche Nacht.
  - **Fix:** Abgelaufenen Snooze (`savedSnoozeTs > now - 900`) wiederherstellen; `!session.isDeleted`-Guard ergänzen; auf `NSCalendarDayChanged` / `willEnterForeground` reagieren (`!=`); Schlaf-Auto-Disconnect konservativer (30–45 Min. oder eigener Schalter).

- [ ] **M16 · `App/Core/Alarm/SmartAlarmAudioEngine.swift` (Z. 251, 301) & `App/Core/Alarm/SmartLightController.swift` (Z. 417–452)**
  - **Kategorie & Schweregrad:** Bug · **Mittel**
  - **Auslöser:** Data Race beim Lesen von `synthState?.sampleIndex` vor `engine.stop()`; `fetchHueLights()` ohne Timeout (hängt bis 60 s) und lautloser Abbruch bei Hue-Fehler-Array.
  - **Fix:** `sampleIndex` erst nach `engine.stop()` lesen; `URLRequest(timeoutInterval: 8)` + explizite Hue-Fehlerbehandlung in `fetchHueLights()`.

- [ ] **M17 · `App/Core/Persistence/AppBackupManager.swift` (Z. 150–270) & `App/Core/Persistence/AppSyncManager.swift` (Z. 296–325)**
  - **Kategorie & Schweregrad:** Design / Edge Case · **Mittel**
  - **Auslöser:** `JSONEncoder`/`JSONDecoder` über große Backup-Payloads blockieren `@MainActor`; eine einzelne korrupte/neuere Peer-Datei bricht die gesamte Sync-Schleife ab und verhindert den eigenen Upload.
  - **Fix:** JSON-Encoding/Decoding in `Task.detached` auslagern und jeden Peer isoliert in eigenem `do/catch` verarbeiten.

- [ ] **M18 · `App/Core/AI/AIContextBuilder.swift` (Z. 171–199) & `App/Core/AI/GeminiAPIClient.swift` (Z. 18–24, 76–97)**
  - **Kategorie & Schweregrad:** Design / Bug · **Mittel**
  - **Auslöser:** `forGeneralCoaching` reicht `zoneConfiguration` nicht an `buildHolisticSnapshot` durch (Wahoo-Fitnessscore im allgemeinen Coach nutzt immer `%HRmax`); `fallbackCandidates` schneidet per `.prefix(4)` stabile `gemini-2.5-*`-Fallbacks ab.
  - **Fix:** `zoneConfiguration` in `forGeneralCoaching` durchreichen; nur real existierende Standard-Modelle führen und mindestens einen stabilen 2.5-Fallback garantieren.

- [ ] **M19 · `App/H10App.swift` · `userNotificationCenter(_:didReceive:withCompletionHandler:)` (Z. 21–35) & `App/UIShared/EventStyling.swift` (Z. 160–168) / `Formatters.swift` (Z. 56–106)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** Notification-`completionHandler()` wird vor dem asynchronen `Task` aufgerufen und schließt `activeSheet` nicht; `batteryIconName` liefert bei `> 100` `"battery.0"`; `AppFormatters.time(timestamp:)`/`duration`/`timer` fehlen `.isFinite`- bzw. `Int.max`-Schutz.
  - **Fix:** `async`-Delegate nutzen + `activeSheet = nil`; `case 88...:` verwenden; `isFinite` & Obergrenzen-Clamp in `AppFormatters` ergänzen.

---

### Batch 15 — KI- & Events-Views: Caching, Fehler-Feedback & Navigation (Mittel)

- [ ] **M20 · `App/Features/AI/AIAnalysisSheet.swift` (Z. 139–156, 262–267, 299–307) & `App/Features/AI/AICoachHubView.swift` (Z. 306, 554–563, 932–940, 1255–1261)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** Bei jedem Tastendruck werden EKG-`UIImage` und `AttributedString(markdown:)` für alle Chat-Nachrichten synchron neu gebaut; schlägt `KeychainHelper.saveGeminiAPIKey` oder `memoryStore.add` fehl (`false`), gibt es kein Fehler-Feedback.
  - **Fix:** `UIImage` + geparste Markdown-Strings in `@State` cachen und sichtbare Fehlerhinweise für Keychain-/Memory-Fehlschläge ergänzen.

- [ ] **M21 · `App/Features/AI/AICoachHubView.swift` · `AIDataPickerSheet` (Z. 1020–1060, 1147–1208) & `App/Features/Events/EventDetailView.swift` (Z. 60–69, 142–151)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** In `AIDataPickerSheet` fehlt `.contentShape(Rectangle())` auf `pickerRow`/`compareRow` (Leerraum nicht antippbar) und `.prefix(25)` verschweigt abgeschnittene Einträge; in `EventDetailView` blitzt beim Dekodieren „kein EKG-Ausschnitt“ auf und `guard decodedSnippet == nil` blockiert ID-Wechsel.
  - **Fix:** `.contentShape(Rectangle())` + expliziter Hinweis bei > 25 Einträgen; in `EventDetailView` `isDecodingSnippet`-Ladezustand mit `ProgressView()` führen.

- [ ] **M22 · `App/Features/Events/EventsView.swift` (Z. 31–176, 268–285) & `SessionEventsView.swift` (Z. 96–114, 135–146)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** `sessionGroups` wird 2× in `contentView` berechnet; horizontaler `ScrollView` im `NavigationLink` verschluckt Taps und kollidiert mit Tab-Pager; `deleteItems` nutzt ungeschütztes `filteredEvents[$0]`; Löschen des letzten gefilterten Events lässt aktiven Filter unsichtbar stehen.
  - **Fix:** `let groups = sessionGroups` einmalig berechnen, statische Wrapping-Badges nutzen, `filteredEvents[safe: $0]` verwenden und `selectedFilter` nach Löschen bereinigen.

- [ ] **M23 · `App/Features/Root/RootView.swift` · `TabPagerViewController` & Disclaimer-Sheet (Z. 105, 273–316)**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Mittel**
  - **Auslöser:** Horizontales Tab-Paging bleibt aktiv, wenn Detail-Views gepusht sind (Wischgeste kollidiert mit Back-Swipe/EKG-Scroll); `.sheet(isPresented: .constant(!hasAcceptedDisclaimer))` nutzt konstantes Binding ohne Setter.
  - **Fix:** Paging bei NavigationStack-Tiefe > 0 deaktivieren; echtes `Binding(get:set:)` für das Disclaimer-Sheet verwenden.

---

### Batch 16 — Live-, Sensor-, Aktivitäts- & Test-Randfälle (Mittel)

- [ ] **M24 · `App/Features/Live/ECGQuickCheckSheet.swift` (Z. 147–166, 233–241, 299–307, 372–391) & `LiveView.swift` (Z. 379–396, 499–518)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** (a) Doppeltipp auf Quick-Check-Start startet BLE-ECG neu; kein Abbrechen/Verbindungs-Check im Countdown; bei `samples.isEmpty` erscheint grünes Häkchen + leeres Raster. (b) Im LiveView-Pause-Modus fehlt `.allowsHitTesting(false)` auf `ecgValuesOverlay` (blockiert Zoom oben links).
  - **Fix:** Phase synchron im `startCheck` sperren, Abbrechen-Button + Status-Icon/Leer-Hinweis ergänzen; `.allowsHitTesting(false)` im Pause-Overlay setzen.

- [ ] **M25 · `App/Features/Live/SensorPowerSheet.swift` (Z. 68–89) & `App/UIShared/ECGPaperView.swift` (Z. 53–57, 318, 418)**
  - **Kategorie & Schweregrad:** Edge Case · **Mittel**
  - **Auslöser:** Auto-Swap-Banner („+35 % Sprung“) hat keinen „Ignorieren“-Button und klebt bei Fehltrigger bis App-Neustart; `ECGPaperCanvas`/`ZoomableECGSnippetView` prüfen `startTime.isFinite` und `sampleRate.isFinite` nicht.
  - **Fix:** „Ignorieren“-Button ergänzen (`autoSwapPromptVisible = false`) und `.isFinite`-Guards in `ECGPaperView` hinzufügen.

- [ ] **M26 · `App/Features/Sessions/ActivityView.swift` (Z. 73–86, 136–157, 183–195, 710–718) & `ActivityReportView.swift` (Z. 1480–1492) & `ActivityRouteMapView.swift` (Z. 111–125)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** (a) `ActivityView` und `ActivityReportView.zonesCard` zeigen hartcodiert `Karvonen`/`%Max` statt LT1/LT2. (b) GPX-Import schluckt Fehler stumm; ungültige Indoor-km beenden still ohne Distanz. (c) `weeklyGoalCard` rechnet jede Sekunde im `body` neu; `LiveActivityMapView` mappt > 7.000 Koordinaten pro Sekunde neu.
  - **Fix:** `engine.zoneMethodLabel` anzeigen, GPX-Fehler & Indoor-km-Validierung einbauen, `weeklyGoalCard` isolieren und Live-Polyline downsamplen.

- [ ] **M27 · `App/Features/Sessions/DFAThresholdTestSheet.swift` (Z. 106–114, 162, 185–190, 405–452) & `App/Features/Settings/SettingsView.swift` (Z. 394–405, 443–458, 739–806, 958–965)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** (a) `thresholdScatterChart` ohne `.clipped()` malt `DFA-α1 > 1.5` über den Titel; alte Proposal-Meldungen bleiben beim Wiederöffnen stehen; fehlende Hinweise bei blockiertem Start / Verbindungsabbruch. (b) `SettingsView.shoesSection` ohne `rollback()` bei Save-Fehler, ohne Sync bei Standard-Wechsel und scannt alle Aktivitäten bei 1 Hz im `body`; Backup/Import/Recalc blockieren `@MainActor` ohne Spinner.
  - **Fix:** `.clipped()`, State-Reset und Hinweise im Rampentest; `rollback()` + Sync + Schuh-km-Cache + Async-Progress für Backup/Recalc in `SettingsView`.

- [ ] **M28 · `App/Features/Trends/TrendsHubView.swift` (Z. 389–410, 619–626, 782–831) & `WahooFitnessScoreCard.swift` (Z. 46–51, 152–160)**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Mittel**
  - **Auslöser:** `sleepRegularityCard`-Horizontal-Scroll kollidiert mit Tab-Pager; fehlendes `.clipped()` und `.isFinite`-Filter in Trend-Charts; `WahooFitnessScoreCard` setzt `scrubbedDate` beim Wechsel 90 T → 30 T nicht zurück.
  - **Fix:** `.clipped()` + `.isFinite`-Filter ergänzen, Horizontal-Scroll im Pager entfernen und `.onChange(of: selectedWindow) { _, _ in scrubbedDate = nil }` hinzufügen.

---

### Batch 17 — Design-System, Theme-Konsistenz & Tap-Targets (Mittel)

- [ ] **M29 · `App/UIShared/AppDesignSystem.swift` (Z. 310–341, 453–595) & `App/Features/Root/RootView.swift` (Z. 62–70)**
  - **Kategorie & Schweregrad:** Bug / Design · **Mittel**
  - **Auslöser:** Im Light Mode umgehen `AppCardModifier`/`AppHeroCardModifier` `themeManager.cardStroke(accent:)` (bricht `nordicCalm`); Header-Buttons (36×36 pt) und Storage-Banner-Close (28×28 pt) sind `< 44×44 pt`; H10-Status-Button überschreibt VoiceOver-Kind-Labels.
  - **Fix:** `cardStroke` in Light & Dark nutzen, alle Header-/Banner-Buttons auf mind. `44×44 pt` vergrößern und dynamisches VoiceOver-Label (Status + bpm + Akku-%) bauen.

- [ ] **M30 · `App/Features/AI/AIAnalysisSheet.swift` (Z. 318–360), `AICoachHubView.swift` (Z. 232–261, 318–338, 386–399, 509–525), `EventsView.swift` (Z. 198–236) & `SessionEventsView.swift` (Z. 116–133)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** Hardcodiertes `Color(.systemBackground)` / `Color(.secondarySystemBackground)` bricht `clinicalOLED` und `nordicCalm`; zahlreiche Tap-Targets (Senden ~36 pt, Filter-Chips ~28 pt, Kopieren ~14 pt, Memory-Capsule ~26 pt) unterschreiten 44×44 pt; fehlende `.accessibilityLabel`s auf Senden-Buttons.
  - **Fix:** Auf `AppTheme.screenBackground`/`tileBackground` umstellen, interaktive Elemente auf `minHeight: 40–44 pt` / `minWidth: 44 pt` erweitern und Accessibility-Labels ergänzen.

- [ ] **M31 · `App/Features/Live/LiveView.swift` (Z. 78–84, 169–214, 286–295, 483–493, 550–558) & `SensorPowerSheet.swift` (Z. 65, 88, 177–181, 320–321, 419–420)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** `powerStatusPill` (~25 pt) und 130-Hz-Toggle (~28 pt) < 44 pt; weißes „V“ auf `.orange` in `LiveView.markerLegend` weicht von schwarzem „V“ in `ECGPaperCanvas` ab (~2,1:1 Kontrast); inkonsistente manuelle `cornerRadius: 16`-Karten in `SensorPowerSheet`.
  - **Fix:** Größere Hitboxen, schwarzes „V“ in der Legende angleichen und alle Karten in `SensorPowerSheet` auf `.appCard()` umstellen.

- [ ] **M32 · `App/Features/Sleep/SleepView.swift` (Z. 195–218, 251–258, 547, 597, 735–743), `SleepReportView.swift` (Z. 518–532, 824–841, 1052–1069) & `WahooFitnessScoreCard.swift` (Z. 164–210)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** Zu kleine Tap-Targets (< 44 pt) bei „Klang testen“ (~22 pt), „Jetzt“-Reset (~14 pt), Check-in-Tags (~32 pt), Scrub-Reset-Pills (~22 pt) und „Ermüdung“-Toggle (~24 pt); Zyklus-Buttons in `SleepView` geben kein visuelles Feedback wenn der Wecker aus ist; `.sensoryFeedback` fehlt beim klingelnden Wecker.
  - **Fix:** Hitboxen per `.frame(minHeight: 44).contentShape(Rectangle())` vergrößern, Bestätigung/Highlight für Zyklus-Auswahl ergänzen und `.sensoryFeedback` an die äußere View heften.

- [ ] **M33 · `App/Features/Settings/SettingsView.swift` (Z. 849–861 vs. 967) & `App/Features/Sessions/ActivityView.swift` (Z. 456–465, 838–845)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** Zonen-Vorschlag-Bestätigung erscheint 100 Zeilen unterhalb der Karte außerhalb des Viewports; Sprachansager-Icon (~27 pt) und GPX-Löschen (`xmark`, ~17 pt ohne Accessibility-Label) sind deutlich < 44 pt.
  - **Fix:** Separaten `proposalStatusMessage` direkt an der Vorschlagskarte anzeigen und beide Icon-Buttons in `ActivityView` auf `44×44 pt` + Accessibility-Label bringen.

---

### Batch 18 — 375-pt- & Dynamic-Type-Layout-Stresstest (Mittel)

- [ ] **M34 · `App/Features/Sessions/ActivityReportView.swift` (Z. 274–318, 375–412, 1188–1220), `ActivityRouteMapView.swift` (Z. 247–281) & `ActivityView.swift` (Z. 409–435, 949–957)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** Auf 375 pt überlaufende/umbrechende Zeilen in `indoorExportAndDistanceCard`, `hrrLiveReportCard`, `splitsCard`, `routeColorLegend` (5 Zonen), `hrrCooldownCard` und `ActivitySessionRow`.
  - **Fix:** Eingabe-Labels über Felder stapeln, Buttons in Kopfzeilen verschieben, `.lineLimit(1).minimumScaleFactor(0.75)` und adaptive Grids/kompakte Labels nutzen.

- [ ] **M35 · `App/Features/Trends/TrendsHubView.swift` (Z. 191, 329–335, 367–387, 454–462, 607) & `WahooFitnessScoreCard.swift` (Z. 101–125, 285–297)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** Wochen/Monats-Picker quetscht Section-Header auf ~91 pt; 5 `miniKV`-Spalten und 3-Spalten-Metrik-Grids lassen nur ~47–74 pt Textbreite auf 375 pt; Chart-Legende in `WahooFitnessScoreCard` überläuft 311 pt Innenbreite.
  - **Fix:** Picker unter Header, `GridItem(.adaptive(minimum: 135))` für Kacheln, `adaptive(minimum: 68)` für `miniKV` und kompakte einzeilige Chart-Legende.

- [ ] **M36 · `App/Features/Sleep/SleepReportView.swift` (Z. 345–352, 686–705), `NightstandModeView.swift` (Z. 31–218) & `App/Features/Settings/ThresholdZoneProposalCard.swift` (Z. 50–97)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** 4 Positions-Badges überlaufen 291 pt Kachelbreite; „Hängematten-Erholungszeitpunkt“ kollidiert mit Badge; `NightstandModeView` ohne `ScrollView` clippt im Querformat (375 pt Höhe); feste Spalten + wiederholtes „bpm“ in `ThresholdZoneProposalCard` brechen auf 375 pt um.
  - **Fix:** 2×2-Grid für Position-Metriken, `ScrollView(.vertical)` mit `scrollBounceBehavior(.basedOnSize)` im Nachttisch-Modus, Einheit „(bpm)“ in Tabellen-Header von `ThresholdZoneProposalCard` verschieben.

- [ ] **M37 · `App/Features/Events/EventDetailView.swift` (Z. 124–140), `App/Features/Live/ECGQuickCheckSheet.swift` (Z. 176–188, 292–304), `HRVMetricDetailView.swift` (Z. 160–180, 253–287), `HRVPanelView.swift` (Z. 72–97) & `SensorPowerSheet.swift` (Z. 273–294, 335–352)**
  - **Kategorie & Schweregrad:** Design · **Mittel**
  - **Auslöser:** Segmented-Picker neben langen Überschriften (EKG-Ausschnitt, 30s-Streifen); Countdown-Ring `68×68` ohne Skalierung; `HRVMetricDetailView` 40-pt-Wert neben langem Badge + fixe Tick-Breite `34` + Punkt statt Komma (`"0.5"`); `HRVPanelView`-Kacheln ohne `.minimumScaleFactor`; `SensorPowerSheet` fixe Status-Breite `58` + enges 3-Spalten-Grid.
  - **Fix:** Picker auf eigene Zeile, `@ScaledMetric`/`.minimumScaleFactor(0.75)` überall ergänzen, `ViewThatFits` für Wert+Badge, deutsche Dezimalkommas für Ticks und `GridItem(.adaptive(minimum: 95))`.

---

### Batch 19 — Feinschliff: Code-Hygiene & Mathematik (Feinschliff)

- [ ] **F1 · Restliche Force-Unwraps entfernen: `BeatClassifier.swift:167-170`, `RPeakDetector.swift:229`, `LongTermAnalytics.swift:1004`, `StravaAPIClient.swift:193-208`**
  - **Kategorie & Schweregrad:** Bug · **Feinschliff**
  - **Auslöser:** Unnötige `!`-Operatoren (`medianRR!`, `peak.rrMs!`, `bestCandidate!`, `best!`, `.data(using: .utf8)!`) sowie fehlende `durationSeconds > 0`-Prüfung bei `personalBests`.
  - **Fix:** Durch `if let`, `map(...) ?? true` und `Data("...".utf8)` ersetzen; `durationSeconds.isFinite && durationSeconds > 0` in `personalBests` prüfen.

- [ ] **F2 · `EpochAggregator.swift:26`, `RealtimeAnalyzer.swift:129-146`, `RunningPerformanceMetrics.swift:62-71`, `SleepInsightsGenerator.swift:129-134,227-233`, `WorkoutAnalytics.swift:875-905`**
  - **Kategorie & Schweregrad:** Edge Case / Bug · **Feinschliff**
  - **Auslöser:** (a) `epochDuration`-didSet ohne `>= 1.0`-Guard; (b) Search-Back nutzt aktuellen statt historischen Signal-/ACC-Status; (c) `NegativeSplitPlan` hat Gesamtintegral `+0.27 * f` (Zielzeit wird um ~65 s verfehlt); (d) Effizienz-/Rhythmus-Lob schon bei 3-min-Nacht; (e) CSV-GPS-Matching prüft `routeIdx + 1` nicht und schreibt `"nan"`/`"inf"` in Zellen.
  - **Fix:** `didSet`-Clamp, 3-s-Qualitäts-Ringpuffer, Integral-0-Korrektur im Split-Planer, `>= 60 min`/`>= 30 min`-Guards bei Insights und Nächster-Nachbar-GPS-Match + `.isFinite`-CSV-Helper.

- [ ] **F3 · `App/Core/Models/Records.swift:8-9`, `App/Core/Engine/AppEngine.swift:116-122`, `App/Features/Events/SessionEventsView.swift:28-35`, `App/Features/Sleep/SleepReportView.swift:483,513` & `SensorPowerSheet.swift:26-28`**
  - **Kategorie & Schweregrad:** Bug / Edge Case · **Feinschliff**
  - **Auslöser:** Globale `jsonEncoder`/`jsonDecoder` nicht thread-safe; `voiceCoachConfig.didSet` überschreibt stumm gestartetes Training; Legacy-`SessionEventsView` fragt unnötig `sessionID == nil` ab; `morningCheckInCard` schluckt Save-Fehler mit `try?`; `effectiveBatteryPercent` ohne `.isFinite`-Check.
  - **Fix:** Lokale Encoder/Decoder, Session-Voice-Flag trennen, leere Legacy-Query, `do/catch` + `rollback()` beim Check-in und `.isFinite`-Guard ergänzen.

---

### Batch 20 — Feinschliff: Visuelle Politur, Typografie & Sicherheits-Dialoge (Feinschliff)

- [ ] **F4 · Theme-Karten & Radien vereinheitlichen: `EventDetailView.swift:165-175`, `ECGQuickCheckSheet.swift:113-326`, `HRVMetricDetailView.swift:142-315`, `ActivityReportView.swift:313,532,1581`, `ECGPaperView.swift:552-555`**
  - **Kategorie & Schweregrad:** Design · **Feinschliff**
  - **Auslöser:** Manuelle `.background(..., cornerRadius: 10/12/14/16)` statt `.appCard()` / `AppTheme.tileRadius` brechen `OLED Studio` und `Nordic Calm`.
  - **Fix:** Einheitlich `.appCard()`, `AppTheme.tileRadius` und `.ipadReadableContainer()` (in `HRVMetricDetailView`) verwenden.

- [ ] **F5 · Typografie, Einheiten, Kontrast & Empty-States: `HRVPanelView.swift:29-33,208-211`, `LiveView.swift:589-605`, `ReadinessCardView.swift:67-90`, `SleepView.swift:446,942-955`, `WahooFitnessScoreCard.swift:35-42,111-116`, `AppDesignSystem.swift:426-443`, `RootView.swift:147,192`**
  - **Kategorie & Schweregrad:** Design · **Feinschliff**
  - **Auslöser:** Fehlende `.monospacedDigit()` (Live-HR im Schlaf, `NN-Intervalle`, `AppBadgePill`), fehlende Einheit `bpm` bei `RHR` in `SleepSessionRow`, `.tertiary`-Placeholder-Kontrast, `+0 Ausgeglichen` bei 0 Workouts, ungerundeter Score-Ring-Clamp, inaktive Tab-Farben im Light Mode.
  - **Fix:** `.monospacedDigit()`, `bpm`-Einheit, `.secondary`-Kontrast, neutraler 0-Workout-State, `0...1`-Clamp und kontrastreichere inaktive Tab-Farben ergänzen.

- [ ] **F6 · Fehlende Bestätigungen & Kleinst-Layouts: `SettingsView.swift:369,532,1164`, `DFAThresholdTestSheet.swift:134-143`, `ThresholdZoneProposalCard.swift:101-127`**
  - **Kategorie & Schweregrad:** Design · **Feinschliff**
  - **Auslöser:** „API-Key löschen“, „Hue-Kopplung entfernen“ und „Sync trennen“ löschen sofort ohne Rückfrage; „3 Min. (Empf.)“ und „Ablehnen“ brechen auf 375 pt / Dynamic Type um.
  - **Fix:** Bestätigungs-Alerts für destruktive Aktionen ergänzen und Picker/Buttons auf 375 pt skalieren bzw. bei Accessibility-Schrift vertikal stapeln.
