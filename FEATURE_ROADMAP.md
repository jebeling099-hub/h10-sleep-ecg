# FEATURE_ROADMAP.md – 11 Neue H10-Features (Autonomer Durchlauf)

## Phase 1: Architektur-Check & Fundament

### Schritt 0 (Fundament)
- **Zentrale Pure-Swift-Analysemodule** in `Packages/H10Analysis/Sources/H10Analysis/`:
  - `SleepDeepMetrics.swift`: reine, unit-testbare Berechnungen für:
    - Schlafzyklus-Takt (persönliche Zykluslänge + optimale Aufwach-Fenster)
    - Schlafposition × Physiologie-Matrix (aus `EpochSummary.sleepPosition`)
    - Drehfrequenz pro Stunde (`Turns/h`)
    - Mikro-Arousal-Index (autonome HR-/Unruhe-Spitzen innerhalb von Schlafepochen)
    - Persönlicher Belastungs-Echo-Rechner (Lag-Analyse über Nacht 1, 2 und 3)
  - `RunningPerformanceMetrics.swift`: reine, unit-testbare Berechnungen für:
    - Links-Rechts-Laufsymmetrie (aus 25-Hz-ACC-Lateralkomponente in `RunningDynamicsAnalyzer`)
    - Optimal-Schrittfrequenz-Finder (ACC-Bounce + Puls kombiniert)
    - Atem-Schritt-Kopplung (`Locomotor-Respiratory Coupling`, z. B. `2:2`, `3:2`)
    - Laufökonomie-Index pro Kilometer (Tempo + Puls + Kadenz + Bounce)
    - Intelligenter Negative-Split-Pacer (Ziel-Distanz/Zeit + Höhenprofil-Anpassung + Live-Status)
    - Wochen-Zielring (km oder Zone-2-Stunden für Laufen & Indoor Rad)
- **Abwärtskompatible Erweiterungen** (nur additive optionale Properties / default-Werte):
  - `RunningDynamicsAnalyzer.swift`: zusätzlich `currentSymmetryPercent` (`Double?`, 50 = perfekt symmetrisch; Differenz `|L-R|`) und `currentBalanceLeftPercent` (`Double?`, 0...100).
  - `Types.swift`: `ActivityHRSample` bleibt kompatibel; `balanceLeftPercent: Double?` optional ergänzt (`decodeIfPresent`).
  - `AnalysisPipeline.swift` & `AppEngine.swift`: Weiterreichen der Live-Symmetrie & optionalen Negative-Split-Pacer-Konfiguration + Persistenz des Wochen-Ziels in `UserDefaults`.
  - **Null brüchige SwiftData-Migrationen!**

---

## Checkliste der 11 Features (sortiert nach Abhängigkeiten)

- [x] **0. Fundament (`SleepDeepMetrics.swift`, `RunningPerformanceMetrics.swift`, `RunningDynamicsAnalyzer`, `ActivityHRSample`)**
- [x] **1. Drehfrequenz pro Stunde (`Turns/h`)** – `SleepDeepMetrics.computeTurnsPerHour`, Anzeige in `SleepReportView` (`sleepPositionsCard`)
- [x] **2. Schlafposition × Physiologie-Matrix** – `SleepDeepMetrics.computePositionPhysiologyMatrix`, Anzeige in `SleepReportView` (`sleepPositionsCard`)
- [x] **3. Mikro-Arousal-Index** – `SleepDeepMetrics.computeMicroArousalIndex`, Anzeige in `SleepReportView` (`overviewStatsCard` / `nightInsightsCard`)
- [x] **4. Persönlicher „Schlafzyklus-Takt“** – `SleepDeepMetrics.computePersonalCycleLength`, Anzeige in `SleepView` (optimale Aufwach-Fenster) & `TrendsHubView` (Schlaf-Tab)
- [x] **5. Persönlicher „Belastungs-Echo“-Rechner (Lag 1–3 Nächte)** – `SleepDeepMetrics.computeLoadEcho`, Anzeige in `TrendsHubView` (Synergie-Tab)
- [x] **6. Links-Rechts-Laufsymmetrie (3D-ACC Brustbein)** – `RunningDynamicsAnalyzer` (laterale ACC-Asymmetrie), Live-Anzeige in `ActivityView`, Verlauf/Ø in `ActivityReportView`
- [x] **7. Optimal-Schrittfrequenz-Finder (ACC + Puls)** – `RunningPerformanceMetrics.findOptimalCadence`, Anzeige in `ActivityReportView`
- [x] **8. Atem-Schritt-Kopplung (Locomotor-Respiratory Coupling)** – `RunningPerformanceMetrics.computeLRC`, Anzeige in `ActivityReportView` (mit Live-Bestimmung aus `ActivityHRSample` / `RespirationActivity`)
- [x] **9. Laufökonomie-Index pro Kilometer** – `RunningPerformanceMetrics.computeEconomyPerKm`, Anzeige in `ActivityReportView` (`splitsCard`)
- [x] **10. Intelligenter Negative-Split-Pacer** – `RunningPerformanceMetrics.NegativeSplitPlan`, Setup in `ActivityView` & Live-Status beim Laufen (inkl. Voice-Coach-Hinweis)
- [x] **11. Wochen-Zielring (km / Zone-2-Stunden)** – `WeeklyGoalProgress`, konfigurierbar & sichtbar oben in `ActivityView`

---

## Offene Details & pragmatische Standard-Entscheidungen
- **Wochen-Zielring Standard:** `30 km` pro Woche (Kalenderwoche Mo–So), umschaltbar auf `Zone-2-Stunden` (Standard `3,0 h`) direkt über ein kompaktes Sheet.
- **Mikro-Arousal-Definition:** Schlafepoche (nicht `awake`), deren `meanHR` um `>= 8 bpm` über dem lokalen 5-Epochen-Median liegt oder bei der eine abrupte Bewegungs-Spitze (`> 25 mg` bei `>= 5 bpm` Anstieg) auftritt.
- **Laufsymmetrie:** Aus dem auf die Querachse (orthogonal zu Gravitation und typischer Vorwärts-Achse) projizierten 25-Hz-ACC wird die RMS-Amplitude der geraden vs. ungeraden Halb-Schrittperioden (`T` vs. `2T`) verglichen → `50,0 %` = perfekt ausgeglichen (`45–55 %` = normal).
- **Belastungs-Echo:** Vergleicht Ruhetage (`TRIMP < 20`) vs. harte Tage (`TRIMP >= 80`, Fallback `>= Median` bei wenigen harten Tagen) jeweils mit Lag **+1**, **+2** und **+3** Nächten für `ΔRMSSD` und `ΔRuhepuls`.
- **Schlafzyklus-Takt:** Misst die zeitlichen Abstände zwischen aufeinanderfolgenden REM-/Tiefschlaf-Blöcken (`55...135 min`), bildet den robusten Median und zeigt bei `< 3` Zyklen den Standard `90 min` mit Hinweis.
