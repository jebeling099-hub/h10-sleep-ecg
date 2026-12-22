import Foundation

public struct SleepInsightItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let detail: String

    public init(id: String, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

public struct SleepNightInsights: Sendable, Equatable {
    public let strengths: [SleepInsightItem]
    public let improvements: [SleepInsightItem]
    /// Sleep onset latency in minutes (`sleepOnset - recordingStart`), if available.
    public let onsetLatencyMinutes: Double?
    /// Wake after sleep onset (WASO) in minutes, strictly inside `[sleepOnset, wakeTime]`.
    public let wasoMinutes: Double
    /// Rounded whole-minute display breakdown guaranteed to satisfy `deep + rem + light == totalSleep`.
    public let displayTotalSleepMinutes: Int
    public let displayDeepMinutes: Int
    public let displayRemMinutes: Int
    public let displayLightMinutes: Int
    public let displayWasoMinutes: Int

    public init(
        strengths: [SleepInsightItem],
        improvements: [SleepInsightItem],
        onsetLatencyMinutes: Double?,
        wasoMinutes: Double,
        displayTotalSleepMinutes: Int,
        displayDeepMinutes: Int,
        displayRemMinutes: Int,
        displayLightMinutes: Int,
        displayWasoMinutes: Int
    ) {
        self.strengths = strengths
        self.improvements = improvements
        self.onsetLatencyMinutes = onsetLatencyMinutes
        self.wasoMinutes = wasoMinutes
        self.displayTotalSleepMinutes = displayTotalSleepMinutes
        self.displayDeepMinutes = displayDeepMinutes
        self.displayRemMinutes = displayRemMinutes
        self.displayLightMinutes = displayLightMinutes
        self.displayWasoMinutes = displayWasoMinutes
    }
}

/// Deterministic, offline German sleep-night evaluation ("Was war gut" / "Was war verbesserbar")
/// grounded strictly in the measured sleep metrics, onset latency, stages, HRV, HR, and history.
public enum SleepInsightsGenerator {
    public static func generate(
        recordingStart: Timestamp,
        result: SleepAnalysisResult,
        epochs: [EpochSummary],
        history: [HistoricalNightMetrics] = [],
        subjectiveRecovery: Int? = nil,
        contextTags: Set<SleepContextTag> = []
    ) -> SleepNightInsights {
        // 1. Exact onset latency & WASO separation
        let latencyMin: Double?
        if let onset = result.sleepOnset {
            latencyMin = max(0.0, (onset - recordingStart) / 60.0)
        } else {
            latencyMin = nil
        }

        var wasoMin = 0.0
        if let onset = result.sleepOnset, let wake = result.wakeTime, epochs.count == result.stages.count {
            for i in 0..<epochs.count {
                if result.stages[i] == .awake && epochs[i].start >= onset && epochs[i].start < wake {
                    wasoMin += max(0.0, epochs[i].duration) / 60.0
                }
            }
        } else {
            wasoMin = max(0.0, result.awakeMinutes - (latencyMin ?? 0.0))
        }

        // 2. Reconcile rounded display minutes so deep + rem + light ALWAYS equals totalSleep exactly
        let safeTotalMin = result.totalSleepMinutes.isFinite ? max(0.0, result.totalSleepMinutes) : 0.0
        let safeDeepMin = result.deepMinutes.isFinite ? max(0.0, result.deepMinutes) : 0.0
        let safeRemMin = result.remMinutes.isFinite ? max(0.0, result.remMinutes) : 0.0
        let safeWasoMin = wasoMin.isFinite ? max(0.0, wasoMin) : 0.0
        let safeEfficiency = result.sleepEfficiency.isFinite ? min(1.0, max(0.0, result.sleepEfficiency)) : 0.0

        let totalRounded = Int(safeTotalMin.rounded())
        let deepRounded = min(totalRounded, Int(safeDeepMin.rounded()))
        let remRounded = min(totalRounded - deepRounded, Int(safeRemMin.rounded()))
        let lightRounded = max(0, totalRounded - deepRounded - remRounded)
        let wasoRounded = Int(safeWasoMin.rounded())

        var strengths: [SleepInsightItem] = []
        var improvements: [SleepInsightItem] = []

        let totalSleep = safeTotalMin
        let effPct = Int((safeEfficiency * 100.0).rounded())

        // Duration
        if totalSleep >= 420.0 && totalSleep <= 540.0 {
            strengths.append(SleepInsightItem(
                id: "dur_good",
                title: "Schlafdauer im Optimalbereich",
                detail: "\(fmtDur(totalRounded)) liegen genau im empfohlenen Bereich von 7–9 Stunden."
            ))
        } else if totalSleep < 360.0 {
            improvements.append(SleepInsightItem(
                id: "dur_short",
                title: "Schlafdauer deutlich zu kurz",
                detail: "Nur \(fmtDur(totalRounded)) Schlaf (Ziel: 7–9 Std.) – das begrenzt die körperliche und kognitive Erholung."
            ))
        } else if totalSleep < 420.0 {
            improvements.append(SleepInsightItem(
                id: "dur_mild_short",
                title: "Etwas wenig Gesamtschlaf",
                detail: "\(fmtDur(totalRounded)) liegen knapp unter dem Zielbereich von 7–9 Stunden."
            ))
        } else {
            improvements.append(SleepInsightItem(
                id: "dur_long",
                title: "Sehr lange Schlafdauer",
                detail: "\(fmtDur(totalRounded)) liegen über 9 Stunden – kann auf Nachholbedarf oder erhöhte Ermüdung hindeuten."
            ))
        }

        // Onset latency
        if let lat = latencyMin {
            let latInt = Int(lat.rounded())
            if lat >= 5.0 && lat <= 20.0 {
                strengths.append(SleepInsightItem(
                    id: "lat_good",
                    title: "Schnelles, natürliches Einschlafen",
                    detail: "Einschlaflatenz von \(latInt) min nach dem Start der Aufzeichnung."
                ))
            } else if lat > 30.0 {
                improvements.append(SleepInsightItem(
                    id: "lat_high",
                    title: "Verlängerte Einschlaflatenz (\(latInt) min)",
                    detail: "Du hast über 30 Minuten zum Einschlafen gebraucht – abendliches Runterfahren oder frühere Mahlzeiten können helfen."
                ))
            }
        }

        // Efficiency & WASO
        if safeEfficiency >= 0.90 && safeWasoMin <= 20.0 {
            strengths.append(SleepInsightItem(
                id: "eff_good",
                title: "Sehr hohe Schlafeffizienz (\(effPct) %)",
                detail: "Ruhiger Schlaf mit nur \(wasoRounded) min Wachzeit während der Nacht (WASO)."
            ))
        } else if safeWasoMin > 30.0 || safeEfficiency < 0.82 {
            improvements.append(SleepInsightItem(
                id: "eff_low",
                title: "Unruhiger Schlaf / häufige Wachphasen",
                detail: "Effizienz bei \(effPct) % mit \(wasoRounded) min Wachzeit nach dem Einschlafen (WASO)."
            ))
        }

        // Deep & REM fractions
        if totalSleep > 60.0 {
            let deepFrac = safeDeepMin / totalSleep
            let remFrac = safeRemMin / totalSleep
            let deepPct = Int((deepFrac * 100.0).rounded())
            let remPct = Int((remFrac * 100.0).rounded())

            if deepFrac >= 0.14 && deepFrac <= 0.26 {
                strengths.append(SleepInsightItem(
                    id: "deep_good",
                    title: "Ausgewogener Tiefschlaf (\(deepPct) %)",
                    detail: "\(fmtDur(deepRounded)) Tiefschlaf im physiologischen Zielbereich (15–25 %)."
                ))
            } else if deepFrac < 0.14 {
                improvements.append(SleepInsightItem(
                    id: "deep_low",
                    title: "Wenig Tiefschlaf (\(deepPct) %)",
                    detail: "Nur \(fmtDur(deepRounded)) (Ziel: 15–25 %). Später Alkohol, späte Mahlzeiten oder Stress drücken oft den Tiefschlaf."
                ))
            } else if deepFrac > 0.32 {
                improvements.append(SleepInsightItem(
                    id: "deep_high",
                    title: "Auffällig hoher Tiefschlaf-Anteil (\(deepPct) %)",
                    detail: "\(fmtDur(deepRounded)) liegen über dem typischen Bereich (15–25 %) – prüfe im Hypnogramm, ob morgendliche HRV-Anstiege oder Backup-Lücken mitgespielt haben."
                ))
            }

            if remFrac >= 0.18 && remFrac <= 0.28 {
                strengths.append(SleepInsightItem(
                    id: "rem_good",
                    title: "Starker REM-Anteil (\(remPct) %)",
                    detail: "\(fmtDur(remRounded)) REM-Schlaf unterstützen Gedächtnis und mentale Erholung (Ziel: 20–25 %)."
                ))
            } else if remFrac < 0.15 {
                improvements.append(SleepInsightItem(
                    id: "rem_low",
                    title: "Niedriger REM-Anteil (\(remPct) %)",
                    detail: "Nur \(fmtDur(remRounded)) (Ziel: 20–25 %). Zu frühes Aufwachen oder späte Belastung verkürzen oft die morgendlichen REM-Zyklen."
                ))
            }
        }

        // Resting HR & HRV vs. strictly causal prior history (or absolute guidance)
        let causalValid = history.filter { $0.date < recordingStart && $0.totalSleepMinutes >= 240.0 }
        let histRHRs = causalValid.compactMap(\.restingHR).filter { $0.isFinite && $0 > 20.0 && $0 < 150.0 }.sorted()
        let histRMSSDs = causalValid.compactMap(\.avgRMSSD).filter { $0.isFinite && $0 > 1.0 && $0 <= 180.0 }.sorted()

        if let rhr = result.restingHR, rhr.isFinite, rhr > 20.0 && rhr < 180.0 {
            if histRHRs.count >= 4 {
                let medRHR = histRHRs[histRHRs.count / 2]
                let delta = rhr - medRHR
                if delta <= -1.5 {
                    strengths.append(SleepInsightItem(
                        id: "rhr_good",
                        title: "Niedriger Ruhepuls (\(Int(rhr.rounded())) bpm)",
                        detail: String(format: "%.1f bpm unter deinem persönlichen Schnitt (%.0f bpm) – Zeichen guter Regeneration.", abs(delta), medRHR)
                    ))
                } else if delta >= 3.0 {
                    improvements.append(SleepInsightItem(
                        id: "rhr_high",
                        title: "Erhöhter Ruhepuls (\(Int(rhr.rounded())) bpm)",
                        detail: String(format: "+%.1f bpm über deinem Schnitt (%.0f bpm) – deutet oft auf Belastung, spätes Essen, Stress oder Infekt hin.", delta, medRHR)
                    ))
                }
            } else if rhr <= 58.0 {
                strengths.append(SleepInsightItem(
                    id: "rhr_abs_good",
                    title: "Ruhiger Nachtpuls (\(Int(rhr.rounded())) bpm)",
                    detail: "Niedriger nächtlicher Ruhepuls spricht für ein entspanntes Herz-Kreislauf-System."
                ))
            } else if rhr >= 72.0 {
                improvements.append(SleepInsightItem(
                    id: "rhr_abs_high",
                    title: "Relativ hoher Ruhepuls (\(Int(rhr.rounded())) bpm)",
                    detail: "Der Nachtpuls blieb erhöht; beobachte den Trend über die nächsten Nächte."
                ))
            }
        }

        if let rmssd = result.avgRMSSD, rmssd.isFinite, rmssd > 0 && rmssd < 1000.0 {
            if histRMSSDs.count >= 4 {
                let medR = histRMSSDs[histRMSSDs.count / 2]
                let ratio = rmssd / max(1.0, medR)
                if ratio >= 1.10 {
                    strengths.append(SleepInsightItem(
                        id: "hrv_good",
                        title: "Starke HRV-Erholung (Ø \(Int(rmssd.rounded())) ms)",
                        detail: "+\(Int(((ratio - 1.0) * 100.0).rounded())) % über deiner persönlichen Baseline (\(Int(medR.rounded())) ms)."
                    ))
                } else if ratio <= 0.85 {
                    improvements.append(SleepInsightItem(
                        id: "hrv_low",
                        title: "Gedämpfte HRV (Ø \(Int(rmssd.rounded())) ms)",
                        detail: "\(Int(((1.0 - ratio) * 100.0).rounded())) % unter deiner persönlichen Baseline (\(Int(medR.rounded())) ms) – heute eher moderat belasten."
                    ))
                }
            } else if rmssd >= 45.0 {
                strengths.append(SleepInsightItem(
                    id: "hrv_abs_good",
                    title: "Gute parasympathische Erholung (Ø \(Int(rmssd.rounded())) ms)",
                    detail: "Solide nächtliche RMSSD; ab 4+ Nächten wird sie automatisch gegen deine persönliche Baseline bewertet."
                ))
            } else if rmssd < 28.0 {
                improvements.append(SleepInsightItem(
                    id: "hrv_abs_low",
                    title: "Niedrige nächtliche RMSSD (Ø \(Int(rmssd.rounded())) ms)",
                    detail: "Eher gedämpfte vegetative Erholung – prüfe im 7-Tage-Trend, ob das dein persönlicher Normalbereich ist."
                ))
            }
        }

        // Rhythm events
        if result.vesCount == 0 && result.svesCount == 0 {
            strengths.append(SleepInsightItem(
                id: "rhythm_clean",
                title: "Unauffälliger Herzrhythmus",
                detail: "Keine VES oder SVES während dieser Nacht erkannt."
            ))
        } else if (result.vesCount + result.svesCount) >= 10 {
            improvements.append(SleepInsightItem(
                id: "rhythm_events",
                title: "Mehrere Extrasystolen (\(result.vesCount) VES, \(result.svesCount) SVES)",
                detail: "Prüfe die gespeicherten EKG-Streifen unter „Ereignisse dieser Nacht“ auf Plausibilität."
            ))
        }

        // Context tags correlation note
        if contextTags.contains(.lateMeal) || contextTags.contains(.alcohol) || contextTags.contains(.stress) {
            let names = contextTags.filter { $0 == .lateMeal || $0 == .alcohol || $0 == .stress }
                .map(\.displayName).sorted().joined(separator: ", ")
            if result.score < 80 {
                improvements.append(SleepInsightItem(
                    id: "context_note",
                    title: "Mögliche Einflussfaktoren vermerkt",
                    detail: "Im Check-in hinterlegt: \(names) – häufige Ursachen für höheren Nachtpuls oder geringere HRV."
                ))
            }
        }

        if let subj = subjectiveRecovery, subj >= 4 && strengths.count < 2 {
            strengths.append(SleepInsightItem(
                id: "subj_good",
                title: "Gutes subjektives Gefühl (\(subj)/5)",
                detail: "Du fühlst dich heute Morgen gut erholt."
            ))
        }

        return SleepNightInsights(
            strengths: strengths,
            improvements: improvements,
            onsetLatencyMinutes: latencyMin,
            wasoMinutes: wasoMin,
            displayTotalSleepMinutes: totalRounded,
            displayDeepMinutes: deepRounded,
            displayRemMinutes: remRounded,
            displayLightMinutes: lightRounded,
            displayWasoMinutes: wasoRounded
        )
    }

    private static func fmtDur(_ totalMin: Int) -> String {
        let h = totalMin / 60
        let m = totalMin % 60
        if h > 0 { return "\(h) h \(m) min" }
        return "\(m) min"
    }
}
