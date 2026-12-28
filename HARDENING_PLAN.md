# Deep Polish & Hardening Plan (`HARDENING_PLAN.md`)

Staff-Engineering & Principal-Interaction-Design Audit (ohne neue Fachfeatures und ohne Änderung validierter Berechnungsformeln/Konstanten).

---

## Batch 1: Langzeit-, Crash- & Persistenz-Härtung (8-Stunden-Nacht-Test)
- [x] **1.1 Compile-Fix `NightstandModeView.swift:303,315`** — Restliche `Self.clockFormatter.string(from:)`-Aufrufe nach Cleanup auf `AppFormatters.time(_:)` umstellen.
- [x] **1.2 8h-Speicherbegrenzung `AppEngine.swift:318`** — `sessionEpochs` gegen unbegrenztes Wachstum bei extrem langen Aufzeichnungen mit `maxSessionEpochs = 4_800` (40 h bei 30 s) absichern.
- [x] **1.3 Häufigeres Zwischenspeichern laufender Schlafsessions `AppEngine.swift:2261`** — Periodisches Speichern von `600 s` (10 min) auf `180 s` (3 min) verkürzen, sodass bei App-Abbruch maximal 3 min Epochen/RR verloren gehen.
- [x] **1.4 Sofort-Flush beim App-Hintergrundwechsel `AppEngine.swift:2560`** — Beim `willResignActive`/`didEnterBackground`-Event laufende Schlaf- und Aktivitätsdaten (`sessionEpochs`, `sessionRawRR`, `activityHRSamples`, `activityRawRR`) sofort atomar in SwiftData sichern.
- [x] **1.5 Redundante SwiftUI-Re-Renders eliminieren `AppEngine.swift:2275-2285`** — In `applySnapshot(_:)` `@Observable`-Properties (`heartRate`, `hrv`, `signalQuality`, `respirationRate`, `cadenceSPM`, `verticalOscillationCm`, `balanceLeftPercent`, `ongoingConditions`) nur noch bei echter Wertänderung zuweisen.

---

## Batch 2: Zeit-/DST-, BLE- & Sensor-Resilienz
- [x] **2.1 Monotone BLE-RR-Zeitstempel `PolarH10Manager.swift:452-463`** — In `startHRStream` überlappende/rückwärts springende RR-Zeitstempel bei BLE-Paket-Jitter per monotonem `lastHRStreamRRTimestamp`-Floor (mit Reset bei Reconnect oder Lücke `> 5 s`) verhindern.
- [x] **2.2 Signal-Dropout-Erkennung > 60 s `AppEngine.swift:2590-2620`** — Im bestehenden 5-s-Watchdog prüfen, ob trotz aktiver BLE-Verbindung seit `> 60 s` kein gültiges HR-/EKG-Paket ankam; in diesem Fall veralteten Live-Puls auf `nil` und `signalQuality = .noContact` setzen, ohne die laufende Session abzubrechen.
- [x] **2.3 Mehrfach-Sessions am selben Tag in `SleepDeepMetrics.swift:664-666`** — In `computeLoadEcho` verhindert eine Priorisierung, dass ein kurzer Mittagsschlaf am selben Kalendertag die Hauptnacht im `nightByDay`-Dictionary überschreibt.
- [x] **2.4 DST- & Mitternachts-Grenzfälle verifizieren (`H10AnalysisTests.swift`)** — Unit-Test `testDeepHardeningEdgeCases()` für 23h/25h-Zeitumstellungs-Nächte, Einschlafen nach 00:00 Uhr, Mehrfach-Sessions am selben Tag sowie extrem kurze (5 min) und extrem lange (14 h) Nächte ergänzen.

---

## Batch 3: Chart- & Rendering-Performance (25.000+ Schläge / lange Workouts)
- [x] **3.1 Deterministisches Downsampling-Helper `App/UIShared/Formatters.swift`** — Generisches `downsampleChartPoints(_:maxCount:)` (erhält ersten, letzten und gleichmäßig verteilte Stützpunkte), damit Swift Charts niemals > 240 Marks rendern muss.
- [x] **3.2 Aktivitäts-Charts downsamplen `ActivityReportView.swift:646,730-750`** — `hrCurveCard` und `hrvAndDFACurvesCard` auf max. 240 Plot-Punkte für flüssiges 60-fps-Scrubbing auch bei 5–6-Stunden-Einheiten (6.000+ Samples) optimieren; Scrub-Lookup bleibt exakt.
- [x] **3.3 Schlaf-Verlaufs-Charts downsamplen `SleepReportView.swift:960-1015`** — `metricChart` (Puls, HRV, Atmung, Bewegung) bei langen Nächten (`> 300` Epochen) sauber auf max. 240 Plot-Punkte downsamplen.
- [x] **3.4 Hypnogramm-Segment-Rendering `SleepReportView.swift:850-870`** — Statt 1.000+ einzelner `LineMark`-Punkte nur das kompakte Segment-Overlay + downsampled Stützlinie rendern, was die Frame-Zeit im Schlafbericht drastisch reduziert.

---

## Batch 4: Interaktions-, Haptik-, Design-Token- & Layout-Feinschliff
- [x] **4.1 Chart-Scrubbing-Haptik `SleepReportView.swift`** — Subtiles `.sensoryFeedback(.selection, trigger: ...)` beim Scrubben über Hypnogramm und Nachtverläufe (auf diskrete 5-Minuten-Buckets bzw. Epochenwechsel gedrosselt).
- [x] **4.2 Chart-Scrubbing-Haptik `ActivityReportView.swift`** — Subtiles `.sensoryFeedback(.selection, trigger: ...)` beim Scrubben über Puls-, HRV-, DFA-α1- und Höhen-/Tempo-Diagramme.
- [x] **4.3 Sanfter Übergang beim Metrik-Wechsel `SleepReportView.swift:988-1002`** — `.animation(.snappy(duration: 0.22), value: selectedCurveMetric)` am Segment-Picker für flüssige Chart-Übergänge.
- [x] **4.4 Design-Token-Konsolidierung (`SleepReportView.swift`, `ActivityReportView.swift`, `SleepView.swift`, `ActivityView.swift`)** — Verstreute harte `RoundedRectangle(cornerRadius: 10/12)` auf `AppTheme.tileRadius` mit `style: .continuous` vereinheitlichen.
- [x] **4.5 Layout-Stresstest 375 pt `SleepReportView.swift:815-845,1045-1065`** — Hypnogramm- und Verlaufs-Header (`Titel + Konfidenz-Badge + Scrub-Pill`) mit `.lineLimit(1)` + `.minimumScaleFactor(0.75)` gegen Abschneiden auf 375 pt absichern.
- [x] **4.6 Layout-Stresstest 375 pt `ActivityReportView.swift:660-675,755-770,835-850`** — Chart-Header mit aktivem Scrub-Badge gegen Überlaufen bei großer Systemschrift absichern.
- [x] **4.7 Layout-Stresstest 375 pt `TrendsHubView.swift:805-825` & `SleepView.swift:469-477`** — Schlaf-Regelmäßigkeits-Ring (`%`) + mehrzeilige Beschreibung sowie die aktive Verbindungs-/Pulszeile für Dynamic Type und schmale Displays absichern.
- [x] **4.8 Abschluss-Verifikation in GitHub Actions** — Vollständigen Commit pushen, alle Swift-Package-Tests (inkl. neuer Hardening-Tests) und iOS-Release-Build (`H10Sleep.ipa`) grün verifizieren.
