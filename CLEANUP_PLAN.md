# Code Hygiene & Crash Hardening Plan (`CLEANUP_PLAN.md`)

Systematischer Audit- und Bereinigungsplan ohne Änderung an validierter Fachlogik (RR-Grenzen, DFA-α1-Mathematik, Schlafphasen-Formeln bleiben 100 % unverändert).

---

## 1. Crash-Risiken & Unsichere Operationen

### Force-Unwraps (`!`), `URL(string:)!`, IUOs
- [x] `Packages/H10Analysis/Sources/H10Analysis/SleepAnalyzer.swift:162` — `workingEpochs.last!.start + workingEpochs.last!.duration` durch sicheres `workingEpochs.last.map { $0.start + $0.duration }` ersetzen.
- [x] `Packages/H10Analysis/Sources/H10Analysis/RingBuffer.swift:31,55,103` — Sicheren `safe` Subscript (`subscript(safe index: Int) -> Element?`) ergänzen und `toArray()` ohne Force-Unwrap (`if let el = ...`) absichern.
- [x] `App/Core/Activity/StravaAPIClient.swift:86,179,319` — Force-Unwraps `URLComponents(string:)!` und `URL(string:)!` durch `guard let` mit `StravaError` ersetzen.
- [x] `App/Features/AI/AIAnalysisSheet.swift:118` — Force-Unwrap `URL(string: "https://aistudio.google.com/apikey")!` durch zentrale sichere Konstante `AppExternalLinks.geminiAPIKeyURL` ersetzen.
- [x] `App/Features/AI/AICoachHubView.swift:598` — Force-Unwrap `URL(string: "https://aistudio.google.com/apikey")!` durch `AppExternalLinks.geminiAPIKeyURL` ersetzen.
- [x] `App/Features/Settings/SettingsView.swift:545,691` — Force-Unwraps `URL(string:)!` für Gemini & Strava durch `AppExternalLinks` ersetzen.

### Array-Zugriffe & Mathematische Crash-Fallen (`NaN`, `Infinity`, ungültige Chart-Domains)
- [x] `App/UIShared/Formatters.swift` — Sichere Collection-Erweiterung `subscript(safe index: Index) -> Element?` sowie zentrale `AppExternalLinks` und sichere Chart-Domain-Hilfsfunktion (`safeClosedRange`) ergänzen.
- [x] `App/Features/Trends/TrendsHubView.swift:839-841` — `minY...maxY` in `sleepRegularityCard` kann bei extremen Tagesschlaf-Werten (`minOnset >= 24.5`) eine invertierte/Null-Spanne erzeugen → `minY` auf `0...20` klemmen.
- [x] `App/Features/Sessions/ActivityReportView.swift:650-651,780-782,928-929` — HR-, RMSSD- und Kadenz-Chart-Domains gegen `NaN`/invertierte Grenzen absichern (`minHR < maxHR`, `rMin < rMax`, `minCad < maxCad`).
- [x] `App/Features/Sessions/DFAThresholdTestSheet.swift:417` — `minHR...maxHR` X-Domain explizit auf endliche, strikt steigende Grenzen prüfen.

---

## 2. Speicherlecks & Thread-Sicherheit

- [x] `App/Core/Alarm/SmartLightController.swift:201,216,234` — Fehlende `[weak self]`-Capture-Listen in `dimForSnooze()`, `handleAlarmDismiss()` und `turnOff()` `Task`-Closures ergänzen.
- [x] `App/Core/Alarm/SmartAlarmScheduler.swift:26` — `[weak self]` in `scheduleTask = Task { @MainActor [weak self] in` ergänzen, damit `SmartAlarmScheduler` nicht unnötig am Leben gehalten wird.
- [x] `App/Core/Persistence/AppSyncManager.swift:218,241` — `[weak self]` in den `Task { @MainActor in }`-Closures von `syncIfConfigured` und `performSync` ergänzen.
- [x] `App/Core/Activity/StravaAPIClient.swift:115` — Explizites `[weak self]` in `Task { @MainActor [weak self] in` im `ASWebAuthenticationSession`-Callback nutzen.

---

## 3. Code-Müll & Redundanz

- [x] `App/Features/Sessions/SessionsView.swift` — Komplett toter Code (wird seit Einführung der 5 eigenständigen Tabs nirgendwo mehr referenziert) entfernen.
- [x] `App/Features/Sleep/NightstandModeView.swift:22-26` — Doppelten `clockFormatter: DateFormatter` entfernen und zentral `AppFormatters.time(_:)` nutzen.
- [x] `App/Features/Sleep/SleepView.swift:27-31` — Doppelten `alarmTimeFormatter: DateFormatter` entfernen und zentral `AppFormatters.time(_:)` nutzen.
- [x] `App/Core/Persistence/AppBackupManager.swift:224,236,251-253` — Wiederholte `ISO8601DateFormatter()`- und `DateFormatter()`-Allokationen pro Export/Import in wiederverwendbare statische Helper/Formatter überführen.

---

## 4. Layout-Stresstest (375 pt Breite & Dynamic Type)

- [x] `App/Features/Live/LiveView.swift:93-118` — Hero-Herzfrequenz (`56 pt`) und Status-Spalte mit `.lineLimit(1)` + `.minimumScaleFactor(0.7)` absichern, damit auf 375 pt / großer Systemschrift kein Umbruch entsteht.
- [x] `App/Features/Sessions/ActivityView.swift:518-555` — Live-Timer (`36 pt`), Live-HR (`34 pt`) und `Ø`/`Max`/`DFA-α1`-Leiste mit `.lineLimit(1)` und `.minimumScaleFactor(0.75)` gegen Abschneiden/Überlappen auf 375 pt absichern.
- [x] `App/Features/Sleep/SleepView.swift:459-464` — Aktiver Schlaf-Timer (`40 pt`) mit `.lineLimit(1)` und `.minimumScaleFactor(0.75)` absichern.
- [x] `App/Features/Sleep/NightstandModeView.swift:113-116` — Große Nachttischuhr (`92 pt`) mit `.lineLimit(1)` und `.minimumScaleFactor(0.55)` + `.padding(.horizontal, 16)` gegen Überlauf auf schmalen iPhones absichern.
- [x] `App/Features/Sessions/DFAThresholdTestSheet.swift:217-221` — Stufen-Timer (`44 pt`) mit `.lineLimit(1)` und `.minimumScaleFactor(0.75)` absichern.
- [x] `App/UIShared/AppDesignSystem.swift` — `AppMetricTile` prüfen und mit `.lineLimit(1)` + `.minimumScaleFactor(0.75)` auf dem Wert-Label absichern, damit alle 3-Spalten-Metrik-Grids auf 375 pt sauber skalieren.

---

## Bewusst unangetastete Stellen (Dokumentation)
- `App/Features/Root/RootView.swift:268`: `required init?(coder:) { fatalError(...) }` ist der vorgeschriebene UIKit-Boilerplate für programmatische `UIViewController`-Subklassen (wird im Code nie über Storyboard/Nib aufgerufen).
- `App/Core/Engine/AppEngine.swift:314-315,399`: `pipeline`/`bleManager` werden deterministisch direkt im `private init()` von `AppEngine.shared` initialisiert (wegen gegenseitiger Callback-Verdrahtung nach `self`-Init); der In-Memory-Fallback-`fatalError` auf Zeile 399 ist ein absolut letzter Notanker, falls selbst eine RAM-only SwiftData-Instanz nicht erstellt werden kann.
- Validierte Berechnungs-Konstanten (`RRFiltering.minPhysiologicalRRMs/maxPhysiologicalRRMs`, DFA-α1-Skalen `4...16`, Schlafphasen-HMM-Gewichte).
