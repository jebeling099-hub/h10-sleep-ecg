import Foundation
import H10Analysis

struct AIAnalysisContext: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let subtitle: String
    let dataSummary: String
    let initialPrompt: String
    let quickQuestions: [String]
    let imagePNGData: Data?
    let savedAnalysis: String?
    let savedAnalysisDate: Date?

    init(
        title: String,
        subtitle: String,
        dataSummary: String,
        initialPrompt: String,
        quickQuestions: [String],
        imagePNGData: Data? = nil,
        savedAnalysis: String? = nil,
        savedAnalysisDate: Date? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.dataSummary = dataSummary
        self.initialPrompt = initialPrompt
        self.quickQuestions = quickQuestions
        self.imagePNGData = imagePNGData
        self.savedAnalysis = savedAnalysis
        self.savedAnalysisDate = savedAnalysisDate
    }
}

/// Builds structured, compact German data summaries for Gemini analysis across all app scopes.
enum AIContextBuilder {
    private static let deLocale = Locale(identifier: "de_DE")

    private static let dateTimeStyle = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: deLocale)
    private static let timeStyle = Date.FormatStyle(locale: deLocale)
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)
    private static let shortDateStyle = Date.FormatStyle(locale: deLocale)
        .day(.twoDigits)
        .month(.twoDigits)

    private static func fmtDateTime(_ date: Date) -> String {
        date.formatted(dateTimeStyle)
    }

    private static func fmtTime(_ date: Date) -> String {
        date.formatted(timeStyle)
    }

    private static func fmtShortDate(_ date: Date) -> String {
        date.formatted(shortDateStyle)
    }

    // MARK: - 0. Holistic Fitness, Sleep & Memory Context

    static func buildHolisticSnapshot(
        sleepSessions: [SleepSessionRecord],
        activities: [ActivitySessionRecord],
        rhythmEvents: [RhythmEventRecord] = [],
        shoes: [ShoeRecord] = [],
        userAge: Int,
        maxHR: Double,
        maxHRSourceLabel: String,
        zoneConfiguration: HRZoneConfiguration? = nil,
        thresholdHistory: [ThresholdAnchors] = [],
        latestDFATest: WorkoutAnalytics.DFAThresholdTestResult? = nil,
        batterySummary: String? = nil,
        smartAlarmSummary: String? = nil,
        memoryPromptBlock: String
    ) -> String {
        var lines: [String] = []
        lines.append("=== GESAMTKONTEXT (ALLE APP-DATEN: PROFIL, SCHLAF, TRAINING, EKG, BATTERIE, AUSRÜSTUNG) ===")
        lines.append("Alter: \(userAge) Jahre | Aktive Max-HF: \(Int(maxHR.rounded())) bpm (\(maxHRSourceLabel))")
        if let cfg = zoneConfiguration {
            let zLines = HeartRateZone.allCases.map { z in
                let r = z.bpmRange(configuration: cfg)
                return "\(z.shortName): \(r.lowerBound)–\(r.upperBound)"
            }.joined(separator: " | ")
            lines.append("Aktive Zonen (\(cfg.mode.displayName)): \(zLines) bpm")
            if let a = cfg.validatedActiveAnchors {
                let extra: String
                if cfg.mode == .physiologicalLT, let p = cfg.physiologicalAnchors {
                    extra = " (Testdatum: \(fmtShortDate(p.testDate)), Quelle: \(p.sourceLabel))"
                } else {
                    extra = " (\(cfg.mode.shortName))"
                }
                lines.append("Aktive Schwellen: LT1 \(a.lt1) bpm / LT2 \(a.lt2) bpm\(extra)")
            }
        }
        if !thresholdHistory.isEmpty {
            let histStr = thresholdHistory.prefix(5).map {
                "\(fmtShortDate($0.testDate)): LT1 \($0.lt1BPM) / LT2 \($0.lt2BPM)"
            }.joined(separator: " | ")
            lines.append("Schwellen-Historie: \(histStr)")
        }
        if let dfaTest = latestDFATest {
            let lt1 = dfaTest.lt1HeartRateBPM.map { "\($0) bpm" } ?? "–"
            let lt2 = dfaTest.lt2HeartRateBPM.map { "\($0) bpm" } ?? "–"
            lines.append(String(
                format: "Letzter DFA-α1-Schwellentest (%@, %@): LT1 %@ | LT2 %@ | R² %.2f | %d Punkte",
                fmtShortDate(dfaTest.date), dfaTest.activityType.displayName, lt1, lt2, dfaTest.rSquared, dfaTest.sampleCount
            ))
        }
        if let smartAlarmSummary, !smartAlarmSummary.isEmpty {
            lines.append("Smart-Wecker: \(smartAlarmSummary)")
        }
        if let batterySummary, !batterySummary.isEmpty {
            lines.append("Sensor-Batterie (H10 CR2025): \(batterySummary)")
        }

        let now = Date()
        let cutoff14d = now.addingTimeInterval(-14 * 86_400)
        let cutoff7d = now.addingTimeInterval(-7 * 86_400)

        // Sleep context (last 14 days)
        let recentSleep = sleepSessions
            .filter { $0.endDate != nil && $0.result != nil && $0.startDate >= cutoff14d }
            .sorted { $0.startDate > $1.startDate }

        if !recentSleep.isEmpty {
            let last7Sleep = recentSleep.filter { $0.startDate >= cutoff7d }
            if !last7Sleep.isEmpty {
                lines.append("Schlaf (letzte 7 Tage, \(last7Sleep.count) Nächte): \(summarizeGroup(last7Sleep))")
            }
            lines.append("Schlaf (letzte 14 Tage, \(recentSleep.count) Nächte): \(summarizeGroup(recentSleep))")

            let latest3 = recentSleep.prefix(3).compactMap { s -> String? in
                guard let r = s.result else { return nil }
                let d = fmtShortDate(s.startDate)
                let rhr = r.restingHR.map { "\(Int($0.rounded()))bpm" } ?? "–"
                let rmssd = r.avgRMSSD.map { "\(Int($0.rounded()))ms" } ?? "–"
                let tags = s.contextTags.isEmpty ? "" : " [\(s.contextTags.map(\.displayName).joined(separator: ","))]"
                return "\(d): Score \(r.score), \(fmtDuration(r.totalSleepMinutes)), RHR \(rhr), RMSSD \(rmssd)\(tags)"
            }
            if !latest3.isEmpty {
                lines.append("Letzte Nächte: " + latest3.joined(separator: " | "))
            }
        } else {
            lines.append("Schlaf (letzte 14 Tage): Keine abgeschlossenen Nächte vorhanden.")
        }

        // Fitness / Activity context (last 14 days)
        let recentActs = activities
            .filter { $0.endDate != nil && $0.startDate >= cutoff14d }
            .sorted { $0.startDate > $1.startDate }

        if !recentActs.isEmpty {
            let acts7d = recentActs.filter { $0.startDate >= cutoff7d }
            let trimp7d = acts7d.compactMap(\.trimpScore).reduce(0, +)
            let trimp14d = recentActs.compactMap(\.trimpScore).reduce(0, +)
            let km7d = acts7d.reduce(0.0) { $0 + $1.distanceMeters / 1000.0 }
            let km14d = recentActs.reduce(0.0) { $0 + $1.distanceMeters / 1000.0 }
            lines.append(String(
                format: "Training (7 Tage): %d Einheiten, %.1f km, TRIMP %.0f | (14 Tage): %d Einheiten, %.1f km, TRIMP %.0f",
                acts7d.count, km7d, trimp7d, recentActs.count, km14d, trimp14d
            ))

            let loadInputs = activities.filter { $0.endDate != nil }.map {
                TrainingLoadAnalyzer.ActivityLoadInput(date: $0.startDate, trimp: $0.trimpScore ?? 0)
            }
            let nightInputs = sleepSessions.filter { $0.endDate != nil && $0.result != nil }.map {
                TrainingLoadAnalyzer.NightRecoveryInput(
                    date: $0.endDate ?? $0.startDate,
                    sleepScore: $0.score,
                    totalSleepMinutes: $0.totalSleepMinutes,
                    rmssd: $0.result?.avgRMSSD,
                    restingHR: $0.result?.restingHR
                )
            }
            let loadSummary = TrainingLoadAnalyzer.analyze(activities: loadInputs, nights: nightInputs)
            let recPart = loadSummary.recentRecoveryScore.map {
                String(format: " | Schlaf-gew. ACWR %.2f (%@, Erholung %.0f/100)", loadSummary.currentRecoveryAdjustedACWR, loadSummary.recoveryLoadStatus.displayName, $0)
            } ?? ""
            let calPart = loadSummary.isCalibrating ? " [Kalibrierung Tag \(loadSummary.trackedDays)/28]" : ""
            lines.append(String(
                format: "Trainingsbelastung: Fitness (CTL 42T) %.0f | Ermüdung (ATL 7T) %.0f | Form (TSB) %+.0f | ACWR %.2f (%@)%@%@",
                loadSummary.currentCTL, loadSummary.currentATL, loadSummary.currentTSB, loadSummary.currentACWR, loadSummary.status.displayName, recPart, calPart
            ))

            let fitnessInputs = activities.filter { $0.endDate != nil }.map { act in
                WahooFitnessAnalyzer.WorkoutInput(
                    date: act.startDate,
                    durationSeconds: act.movingSeconds > 0 ? act.movingSeconds : act.durationSeconds,
                    avgHR: act.avgHR,
                    samples: act.hrSamples
                )
            }
            let effectiveZoneCfg = zoneConfiguration ?? HRZoneConfiguration(maxHR: maxHR)
            let wahooFitness = WahooFitnessAnalyzer.analyze(
                workouts: fitnessInputs,
                configuration: effectiveZoneCfg
            )
            lines.append(String(
                format: "Wahoo-Fitnessscore (hrTSS-kalibriert auf %@): %.1f (%@, 7T-Trend %+.1f) | Ermüdung %.1f | Form %+.1f",
                wahooFitness.lt2SourceLabel,
                wahooFitness.currentFitness,
                wahooFitness.status.displayName,
                wahooFitness.delta7Days,
                wahooFitness.currentFatigue,
                wahooFitness.currentForm
            ))

            let latestActs = recentActs.prefix(5).map { a -> String in
                let d = fmtShortDate(a.startDate)
                let kmStr = a.distanceMeters >= 50 ? String(format: "%.1fkm, ", a.distanceMeters / 1000.0) : ""
                let hrStr = a.avgHR.map { "Ø\(Int($0.rounded()))bpm" } ?? "–"
                let tStr = a.trimpScore.map { "TRIMP \(Int($0.rounded()))" } ?? ""
                let hrrStr = a.hrr1MinDrop.map { "HRR -\($0)" + (a.hrr2MinDrop.map { "/-\($0)" } ?? "") } ?? ""
                let extras = [tStr, hrrStr].filter { !$0.isEmpty }.joined(separator: ", ")
                return "\(d) \(a.activityType.displayName) (\(kmStr)\(fmtDuration(a.durationSeconds / 60.0)), \(hrStr)\(extras.isEmpty ? "" : ", \(extras)"))"
            }
            lines.append("Letzte Aktivitäten: " + latestActs.joined(separator: " | "))
        } else {
            lines.append("Training (letzte 14 Tage): Keine abgeschlossenen Aktivitäten vorhanden.")
        }

        if !memoryPromptBlock.isEmpty {
            lines.append("")
            lines.append(memoryPromptBlock)
        }

        // All-time overview + rhythm events + shoes so Gemini can answer ANY question about stored app data
        let completedAllSleeps = sleepSessions.filter { $0.endDate != nil && $0.resultData != nil }
        if completedAllSleeps.count > 14 {
            let avgScoreAll = Double(completedAllSleeps.compactMap(\.score).reduce(0, +)) / Double(max(1, completedAllSleeps.compactMap(\.score).count))
            let avgSleepAll = completedAllSleeps.reduce(0.0) { $0 + $1.totalSleepMinutes } / Double(completedAllSleeps.count)
            lines.append(String(format: "Schlaf Gesamtarchiv (%d Nächte): Ø Score %.0f | Ø Dauer %@", completedAllSleeps.count, avgScoreAll, fmtDuration(avgSleepAll)))
        }
        let completedAllActs = activities.filter { $0.endDate != nil }
        if !completedAllActs.isEmpty {
            let totalKmAll = completedAllActs.reduce(0.0) { $0 + $1.distanceMeters / 1000.0 }
            let totalHoursAll = completedAllActs.reduce(0.0) { $0 + $1.durationSeconds / 3600.0 }
            lines.append(String(format: "Training Gesamtarchiv: %d Einheiten | %.1f km | %.1f Std.", completedAllActs.count, totalKmAll, totalHoursAll))
        }
        if !rhythmEvents.isEmpty {
            let counts = Dictionary(grouping: rhythmEvents, by: \.typeRaw).mapValues(\.count)
            let summary = counts.sorted { $0.value > $1.value }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
            let latestEvents = rhythmEvents.prefix(5).map { ev in
                let hrStr = ev.heartRate.map { " \(Int($0.rounded()))bpm" } ?? ""
                return "\(fmtShortDate(ev.start)) \(ev.typeRaw)\(hrStr)"
            }.joined(separator: " | ")
            lines.append("Rhythmus-/EKG-Ereignisse (Gesamt \(rhythmEvents.count)): \(summary)")
            lines.append("Letzte Ereignisse: \(latestEvents)")
        } else {
            lines.append("Rhythmus-/EKG-Ereignisse: Keine auffälligen Ereignisse gespeichert.")
        }
        if !shoes.isEmpty {
            let kmByShoe = Dictionary(grouping: completedAllActs.compactMap { act -> (String, Double)? in
                guard let name = act.shoeName, !name.isEmpty else { return nil }
                return (name, act.distanceMeters / 1000.0)
            }, by: \.0).mapValues { $0.reduce(0.0) { $0 + $1.1 } }
            let shoeLines = shoes.map { sh in
                let totalKm = sh.initialKm + (kmByShoe[sh.name] ?? 0.0)
                let defTag = sh.isDefault ? " (Standard)" : ""
                return String(format: "%@%@: %.0f / %.0f km", sh.name, defTag, totalKm, sh.maxKm)
            }.joined(separator: " | ")
            lines.append("Laufschuhe: \(shoeLines)")
        }

        return lines.joined(separator: "\n")
    }

    static func forGeneralCoaching(
        sleepSessions: [SleepSessionRecord],
        activities: [ActivitySessionRecord],
        rhythmEvents: [RhythmEventRecord] = [],
        shoes: [ShoeRecord] = [],
        userAge: Int,
        maxHR: Double,
        maxHRSourceLabel: String,
        zoneConfiguration: HRZoneConfiguration? = nil,
        thresholdHistory: [ThresholdAnchors] = [],
        latestDFATest: WorkoutAnalytics.DFAThresholdTestResult? = nil,
        batterySummary: String? = nil,
        smartAlarmSummary: String? = nil,
        memoryPromptBlock: String
    ) -> AIAnalysisContext {
        let holistic = buildHolisticSnapshot(
            sleepSessions: sleepSessions,
            activities: activities,
            rhythmEvents: rhythmEvents,
            shoes: shoes,
            userAge: userAge,
            maxHR: maxHR,
            maxHRSourceLabel: maxHRSourceLabel,
            zoneConfiguration: zoneConfiguration,
            thresholdHistory: thresholdHistory,
            latestDFATest: latestDFATest,
            batterySummary: batterySummary,
            smartAlarmSummary: smartAlarmSummary,
            memoryPromptBlock: memoryPromptBlock
        )
        return AIAnalysisContext(
            title: "KI-Coach",
            subtitle: "Gesamt-Überblick (Fitness & Schlaf)",
            dataSummary: holistic,
            initialPrompt: "Wie schätzt du meinen aktuellen Fitness- und Erholungsstand auf Basis meiner letzten Trainings und Schlafnächte ein? Worauf sollte ich heute und die nächsten Tage achten?",
            quickQuestions: [
                "Wie intensiv sollte ich heute trainieren?",
                "Passt meine Trainingsbelastung zu meinem Schlaf?",
                "Was sind meine größten Fortschritte?"
            ]
        )
    }

    // MARK: - 1. Single Sleep Night

    static func forSleep(
        record: SleepSessionRecord,
        result: SleepAnalysisResult,
        epochs: [EpochSummary],
        recentSessions: [SleepSessionRecord],
        userAge: Int,
        holisticContext: String? = nil
    ) -> AIAnalysisContext {
        var lines: [String] = []
        if let holistic = holisticContext, !holistic.isEmpty {
            lines.append(holistic)
            lines.append("")
        }
        lines.append("=== SCHLAFBERICHT ===")
        lines.append("Datum: \(fmtDateTime(record.startDate))")
        lines.append("Benutzeralter: \(userAge) Jahre")
        lines.append("Schlaf-Score: \(result.score) / 100")
        lines.append("Gesamtschlaf: \(fmtDuration(result.totalSleepMinutes)) | Effizienz: \(Int((result.sleepEfficiency * 100).rounded())) %")
        if let onset = result.sleepOnset, let wake = result.wakeTime {
            lines.append("Eingeschlafen: \(fmtTime(Date(timeIntervalSince1970: onset))) | Aufgewacht: \(fmtTime(Date(timeIntervalSince1970: wake)))")
        }

        let totalSleep = max(1.0, result.totalSleepMinutes)
        lines.append(String(
            format: "Phasen: Tief %@ (%.1f %%), REM %@ (%.1f %%), Leicht %@ (%.1f %%), Wach %@",
            fmtDuration(result.deepMinutes), (result.deepMinutes / totalSleep) * 100,
            fmtDuration(result.remMinutes), (result.remMinutes / totalSleep) * 100,
            fmtDuration(result.lightMinutes), (result.lightMinutes / totalSleep) * 100,
            fmtDuration(result.awakeMinutes)
        ))

        let compStr = result.scoreComponents.map { "\($0.name) \($0.points)/\($0.maxPoints)" }.joined(separator: ", ")
        lines.append("Teilpunkte: \(compStr)")
        lines.append("Ruhepuls (10. Perzentil): \(fmtOpt(result.restingHR, 0, "bpm")) | Ø RMSSD (Median): \(fmtOpt(result.avgRMSSD, 0, "ms")) | Ø Atmung: \(fmtOpt(result.avgRespirationRate, 1, "/min"))")
        if let hammock = SleepHammockAnalyzer.analyze(result: result, epochs: epochs) {
            let minClock = fmtTime(Date(timeIntervalSince1970: hammock.minHRTimestamp))
            lines.append(String(
                format: "Hängematten-Tiefpunkt: %@ Uhr (nach %.1f Std. / %.0f %% der Nacht, Minimum %.0f bpm, Abfall -%.1f bpm -> %@)",
                minClock, hammock.hoursAfterOnset, hammock.percentOfNight * 100, hammock.minSmoothedHR, hammock.initialDropBPM, hammock.classification.displayName
            ))
        }
        lines.append("Herzrhythmus: VES=\(result.vesCount), SVES=\(result.svesCount), AF-Verdacht=\(fmtDuration(record.afibSuspectedMinutes))")
        lines.append("Backup-RR ergänzt: \(record.usedBackupRR ? "Ja" : "Nein") | Epochen: \(epochs.count)")

        if let subj = record.subjectiveRecovery {
            lines.append("Morgen-Check-in (subjektive Erholung): \(subj) / 5")
        }
        let tags = record.contextTags
        if !tags.isEmpty {
            let tagNames = tags.map(\.displayName).sorted().joined(separator: ", ")
            lines.append("Kontext-Tags: \(tagNames)")
        }

        // Detailed 5-minute overnight trajectory (automatically widens to 10 min for > 10 h nights)
        if !epochs.isEmpty && epochs.count == result.stages.count {
            let epDur = max(1.0, epochs[0].duration)
            let totalHours = (Double(epochs.count) * epDur) / 3600.0
            let blockSeconds: Double = totalHours > 9.5 ? 600.0 : 300.0
            let blockMinutes = Int((blockSeconds / 60.0).rounded())
            let bucketSize = max(1, Int(round(blockSeconds / epDur)))

            // Key exact timestamps (HR min/max, RMSSD min/max)
            let validHREpochs = epochs.compactMap { ep -> (Date, Double)? in
                guard let hr = ep.meanHR, hr.isFinite else { return nil }
                return (Date(timeIntervalSince1970: ep.start), hr)
            }
            if let minHRPt = validHREpochs.min(by: { $0.1 < $1.1 }),
               let maxHRPt = validHREpochs.max(by: { $0.1 < $1.1 }) {
                lines.append(String(
                    format: "Extremwerte HF: Tiefstwert %.0f bpm um %@ Uhr | Höchstwert %.0f bpm um %@ Uhr",
                    minHRPt.1, fmtTime(minHRPt.0),
                    maxHRPt.1, fmtTime(maxHRPt.0)
                ))
            }
            let validRMSSDEpochs = epochs.compactMap { ep -> (Date, Double)? in
                guard let r = ep.rmssd, r.isFinite, r > 0, r <= 180.0 else { return nil }
                return (Date(timeIntervalSince1970: ep.start), r)
            }
            if let minRPt = validRMSSDEpochs.min(by: { $0.1 < $1.1 }),
               let maxRPt = validRMSSDEpochs.max(by: { $0.1 < $1.1 }) {
                lines.append(String(
                    format: "Extremwerte RMSSD: Minimum %.0f ms um %@ Uhr | Maximum %.0f ms um %@ Uhr",
                    minRPt.1, fmtTime(minRPt.0),
                    maxRPt.1, fmtTime(maxRPt.0)
                ))
            }

            lines.append("")
            lines.append("Detaillierter Verlauf in \(blockMinutes)-Minuten-Blöcken (Zeit | Phase | HF Ø (min–max) | RMSSD ms | Atmung /min | Bew. mg | Artefakt% | Quelle):")
            var idx = 0
            while idx < epochs.count {
                let end = min(epochs.count, idx + bucketSize)
                let slice = epochs[idx..<end]
                let stageSlice = result.stages[idx..<end]

                var stageCounts: [SleepStage: Int] = [:]
                for st in stageSlice { stageCounts[st, default: 0] += 1 }
                let domStage = stageCounts.max(by: { $0.value < $1.value })?.key ?? .light

                let hrs = slice.compactMap(\.meanHR).filter(\.isFinite)
                let rmssds = slice.compactMap(\.rmssd).filter { $0.isFinite && $0 > 0 && $0 <= 180 }
                let resps = slice.compactMap(\.respirationRate).filter(\.isFinite)
                let acts = slice.compactMap(\.activity).filter(\.isFinite)
                let artAvg = slice.reduce(0.0) { $0 + $1.artifactFraction } / Double(max(1, slice.count))
                let hasBackup = slice.contains { $0.source == .backupRR }

                let tStr = fmtTime(Date(timeIntervalSince1970: epochs[idx].start))
                let hrStr: String
                if hrs.isEmpty {
                    hrStr = "–"
                } else {
                    let avg = hrs.reduce(0, +) / Double(hrs.count)
                    let lo = hrs.min() ?? avg
                    let hi = hrs.max() ?? avg
                    hrStr = String(format: "%.0f(%.0f-%.0f)", avg, lo, hi)
                }
                let rmssdStr = rmssds.isEmpty ? "–" : String(format: "%.0f", rmssds.reduce(0, +) / Double(rmssds.count))
                let respStr = resps.isEmpty ? "–" : String(format: "%.1f", resps.reduce(0, +) / Double(resps.count))
                let actStr = acts.isEmpty ? "–" : String(format: "%.0f", acts.reduce(0, +) / Double(acts.count))
                let artStr = String(format: "%.0f%%", artAvg * 100.0)
                let srcStr = hasBackup ? "Backup" : "Live"

                lines.append("\(tStr) | \(domStage.displayName) | \(hrStr) | \(rmssdStr) | \(respStr) | \(actStr) | \(artStr) | \(srcStr)")
                idx = end
            }
        }

        // Personal historical comparison (strictly prior nights)
        let prior = recentSessions
            .filter { $0.id != record.id && $0.startDate < record.startDate && $0.endDate != nil && $0.totalSleepMinutes >= 240 }
            .prefix(14)
        if !prior.isEmpty {
            let pRHRs = prior.compactMap { $0.result?.restingHR }
            let pRMSSDs = prior.compactMap { $0.result?.avgRMSSD }
            let pScores = prior.compactMap { $0.score }
            lines.append("")
            lines.append("Persönlicher Vergleich (letzte \(prior.count) gültige Nächte davor):")
            if !pScores.isEmpty {
                let avgScore = Double(pScores.reduce(0, +)) / Double(pScores.count)
                lines.append("- Ø Schlaf-Score: \(String(format: "%.0f", avgScore))")
            }
            if !pRHRs.isEmpty {
                let avgRHR = pRHRs.reduce(0, +) / Double(pRHRs.count)
                lines.append("- Ø Ruhepuls: \(String(format: "%.1f bpm", avgRHR))")
            }
            if !pRMSSDs.isEmpty {
                let avgR = pRMSSDs.reduce(0, +) / Double(pRMSSDs.count)
                lines.append("- Ø RMSSD: \(String(format: "%.0f ms", avgR))")
            }
        }

        return AIAnalysisContext(
            title: "KI-Schlafanalyse",
            subtitle: AppFormatters.nightRowDate(record.startDate),
            dataSummary: lines.joined(separator: "\n"),
            initialPrompt: "Wie bewertest du diese Nacht insgesamt? Schau dir auch den Verlauf von Puls, HRV und Schlafphasen genau an und sag mir ehrlich, ob die Daten plausibel wirken.",
            quickQuestions: [
                "Gibt es Hinweise auf Messartefakte?",
                "Wie war mein erster Tiefschlafzyklus?",
                "Was sollte ich heute Abend optimieren?"
            ],
            savedAnalysis: record.savedAIAnalysis,
            savedAnalysisDate: record.savedAIAnalysisDate
        )
    }

    // MARK: - 2. Rhythm Event

    static func forRhythmEvent(
        record: RhythmEventRecord,
        snippet: ECGSnippet?,
        userAge: Int,
        holisticContext: String? = nil
    ) -> AIAnalysisContext {
        var lines: [String] = []
        if let holistic = holisticContext, !holistic.isEmpty {
            lines.append(holistic)
            lines.append("")
        }
        lines.append("=== HERZRHYTHMUS-EREIGNIS (Polar H10, 1-Kanal-EKG) ===")
        lines.append("Typ: \(record.type?.displayName ?? record.typeRaw)")
        lines.append("Zeitpunkt: \(fmtDateTime(record.start))")
        lines.append("Dauer: \(String(format: "%.1f s", max(0, record.end.timeIntervalSince(record.start))))")
        lines.append("Sitzungsart: \(record.sessionKind.displayName)")
        lines.append("Benutzeralter: \(userAge) Jahre")
        if let hr = record.heartRate {
            lines.append("Herzfrequenz: \(Int(hr.rounded())) bpm")
        }
        lines.append("Detektor-Detail: \(record.detail)")

        if let s = snippet, !s.samplesUV.isEmpty {
            let dur = Double(s.samplesUV.count) / max(1.0, s.sampleRate)
            let minUV = Double(s.samplesUV.min() ?? 0)
            let maxUV = Double(s.samplesUV.max() ?? 0)
            lines.append("EKG-Ausschnitt: \(String(format: "%.1f s", dur)) bei \(Int(s.sampleRate)) Hz | Amplitude \(String(format: "%.2f", minUV / 1000.0)) bis \(String(format: "%.2f", maxUV / 1000.0)) mV")
            if !s.beats.isEmpty {
                let beatList = s.beats.prefix(20).map { b -> String in
                    let rrStr = b.rrMs.map { "\(Int($0.rounded()))ms" } ?? "–"
                    return "\(b.cls.rawValue)(\(rrStr))"
                }.joined(separator: ", ")
                lines.append("Schläge im Ausschnitt (\(s.beats.count)): \(beatList)")
            }
        } else {
            lines.append("EKG-Ausschnitt: nicht gespeichert (nur RR/HR-Daten)")
        }

        let renderedPNG = snippet.flatMap { ECGSnippetRenderer.renderPNG(snippet: $0) }
        let visualNote = renderedPNG != nil
            ? " Ein gerendertes Bild des 1-Kanal-EKG-Streifens (25 mm/s, 10 mm/mV) liegt bei — beurteile bitte auch visuell P-Wellen, QRS-Breite, T-Wellen und Grundlinien-Stabilität."
            : ""

        return AIAnalysisContext(
            title: "KI-Rhythmusanalyse",
            subtitle: record.type?.displayName ?? "Ereignis",
            dataSummary: lines.joined(separator: "\n"),
            initialPrompt: "Was hältst du von diesem Herzrhythmus-Ereignis? Wirkt es im 1-Kanal-EKG echt oder eher wie ein Fehlalarm bzw. Artefakt?\(visualNote)",
            quickQuestions: [
                "Könnte das ein Fehlalarm sein?",
                "Siehst du P-Wellen oder breite QRS?",
                "Wann sollte man sowas ärztlich abklären?"
            ],
            imagePNGData: renderedPNG,
            savedAnalysis: record.savedAIAnalysis,
            savedAnalysisDate: record.savedAIAnalysisDate
        )
    }

    // MARK: - 3. Activity Session

    static func forActivity(
        record: ActivitySessionRecord,
        samples: [ActivityHRSample],
        userAge: Int,
        maxHR: Double,
        maxHRSourceLabel: String = "Tanaka-Formel",
        holisticContext: String? = nil
    ) -> AIAnalysisContext {
        var lines: [String] = []
        if let holistic = holisticContext, !holistic.isEmpty {
            lines.append(holistic)
            lines.append("")
        }
        lines.append("=== AKTIVITÄTSBERICHT ===")
        lines.append("Aktivität: \(record.activityType.displayName)")
        lines.append("Datum: \(fmtDateTime(record.startDate))")
        lines.append("Dauer: \(AppFormatters.timer(seconds: record.durationSeconds))")
        lines.append("Messmodus: \(record.highFrequencyECG ? "130 Hz EKG" : "1 Hz Stromsparmodus")")
        lines.append("Benutzeralter: \(userAge) Jahre | Max-HF (\(maxHRSourceLabel)): \(Int(maxHR.rounded())) bpm")
        lines.append("Ø HF: \(fmtOpt(record.avgHR, 0, "bpm")) | Max HF: \(record.maxHR.map { "\($0) bpm" } ?? "–") | Min HF: \(record.minHR.map { "\($0) bpm" } ?? "–") | Ø RMSSD: \(fmtOpt(record.avgRMSSD, 0, "ms"))")
        lines.append("Herzrhythmus: VES=\(record.vesCount), SVES=\(record.svesCount)")

        if record.distanceMeters >= 50.0 {
            let km = record.distanceMeters / 1000.0
            let moveSec = record.movingSeconds > 0 ? record.movingSeconds : record.durationSeconds
            let avgPaceSec = km > 0.05 ? (moveSec / km) : 0
            let pMin = Int(avgPaceSec) / 60
            let pSec = Int(avgPaceSec) % 60
            let avgKmh = moveSec > 0 ? (km / (moveSec / 3600.0)) : 0
            lines.append(String(format: "GPS-Distanz: %.2f km | Ø Pace: %d:%02d /km (%.1f km/h) | Höhenmeter: +%.0f m / -%.0f m", km, pMin, pSec, avgKmh, record.elevationGainMeters, record.elevationLossMeters))
        }
        if let drift = record.cardiacDriftPercent {
            lines.append(String(format: "Aerobe Entkopplung (Cardiac Drift): %.1f %% (< 5 %% = sehr stabil)", drift))
        }
        if let dfa = record.avgDFAAlpha1 {
            lines.append(String(format: "Ø DFA-α1: %.2f (~0,75 = aerobe Schwelle LT1, ~0,50 = LT2)", dfa))
        }
        if let cad = record.avgCadenceSPM {
            let bouncePart = record.avgVerticalOscillationCm.map { String(format: " | Vertikale Oszillation (Bounce): %.1f cm", $0) } ?? ""
            lines.append(String(format: "Laufdynamik (H10-ACC): Ø Kadenz %.0f spm%@", cad, bouncePart))
        }
        if let hrr1 = record.hrr1MinDrop {
            let hrr2 = record.hrr2MinDrop.map { ", 2 Min: -\($0) bpm" } ?? ""
            lines.append("Herzfrequenz-Erholung (HRR): 1 Min: -\(hrr1) bpm\(hrr2)")
        }
        if let trimp = record.trimpScore {
            lines.append("Trainingsbelastung (Edwards TRIMP): \(Int(trimp.rounded()))")
        }
        if let rpe = record.rpeRating {
            lines.append("Subjektive Anstrengung (RPE): \(rpe) / 10")
        }
        if let shoe = record.shoeName, !shoe.isEmpty {
            lines.append("Laufschuh: \(shoe)")
        }

        let route = record.routePoints
        if route.count >= 10 {
            let splits = WorkoutAnalytics.computeKilometerSplits(points: route)
            if !splits.isEmpty {
                lines.append("Kilometer-Splits (km | Pace | GAP | Ø HF | +m):")
                for sp in splits.prefix(30) {
                    let pTotal = sp.paceSecondsPerKm.isFinite ? Int(min(36_000.0, max(0.0, sp.paceSecondsPerKm)).rounded()) : 0
                    let gTotal = sp.gapSecondsPerKm.isFinite ? Int(min(36_000.0, max(0.0, sp.gapSecondsPerKm)).rounded()) : 0
                    let pm = pTotal / 60
                    let ps = pTotal % 60
                    let gm = gTotal / 60
                    let gs = gTotal % 60
                    let hrS = sp.avgHR.flatMap { $0.isFinite ? "\(Int($0.rounded()))" : nil } ?? "–"
                    lines.append(String(format: "km %d | %d:%02d | GAP %d:%02d | %@ bpm | +%.0fm", sp.kmIndex, pm, ps, gm, gs, hrS, sp.elevationGain))
                }
            }
        }

        let totalZoneSec = max(1.0, HeartRateZone.allCases.reduce(0.0) { $0 + record.seconds(in: $1) })
        lines.append("Herzfrequenzzonen:")
        for z in HeartRateZone.allCases {
            let s = record.seconds(in: z)
            let pct = (s / totalZoneSec) * 100.0
            lines.append("- \(z.displayName): \(fmtDuration(s / 60.0)) (\(String(format: "%.0f %%", pct)))")
        }

        // Detailed time-series table (up to ~40 compact rows with clock time, HR, RMSSD, DFA-α1, cadence, speed/altitude)
        if samples.count >= 4 {
            let sortedSamples = samples.sorted { $0.t < $1.t }
            let sortedRoute = route.sorted { $0.t < $1.t }
            let hasRoute = !sortedRoute.isEmpty

            if let peak = sortedSamples.max(by: { $0.hr < $1.hr }),
               let low = sortedSamples.min(by: { $0.hr < $1.hr }) {
                let pTime = fmtTime(Date(timeIntervalSince1970: peak.t))
                let lTime = fmtTime(Date(timeIntervalSince1970: low.t))
                lines.append("HF-Extremwerte: Min \(low.hr) bpm (\(lTime) Uhr) | Max \(peak.hr) bpm (\(pTime) Uhr)")
            }
            let dfaSamples = sortedSamples.compactMap { s -> (Timestamp, Double)? in
                guard let d = s.dfaAlpha1, d.isFinite, d > 0.1, d <= 2.5 else { return nil }
                return (s.t, d)
            }
            if let minDFA = dfaSamples.min(by: { $0.1 < $1.1 }) {
                lines.append(String(
                    format: "Niedrigster DFA-α1: %.2f um %@ Uhr",
                    minDFA.1, fmtTime(Date(timeIntervalSince1970: minDFA.0))
                ))
            }

            lines.append("")
            lines.append(hasRoute
                ? "Zeitreihe (Min | Uhr | HF bpm | RMSSD ms | DFA-α1 | Kadenz spm | km/h | Höhe m):"
                : "Zeitreihe (Min | Uhr | HF bpm | RMSSD ms | DFA-α1 | Kadenz spm):")
            let bucketCount = min(40, sortedSamples.count)
            let chunkSize = max(1, Int(ceil(Double(sortedSamples.count) / Double(bucketCount))))
            var routeIdx = 0
            var idx = 0
            while idx < sortedSamples.count {
                let end = min(sortedSamples.count, idx + chunkSize)
                let slice = sortedSamples[idx..<end]
                let mid = slice[slice.index(slice.startIndex, offsetBy: slice.count / 2)]
                let relMin = max(0.0, (mid.t - record.startDate.timeIntervalSince1970) / 60.0)
                let clockStr = fmtTime(Date(timeIntervalSince1970: mid.t))

                let avgHR = Double(slice.reduce(0) { $0 + $1.hr }) / Double(max(1, slice.count))
                let rmssds = slice.compactMap(\.rmssd).filter { $0.isFinite && $0 > 0 && $0 <= 180.0 }
                let dfas = slice.compactMap(\.dfaAlpha1).filter { $0.isFinite && $0 > 0.1 && $0 <= 2.5 }
                let cads = slice.compactMap(\.cadenceSPM).filter { $0.isFinite && $0 >= 60.0 && $0 <= 240.0 }

                let hrStr = String(format: "%.0f", avgHR)
                let rmssdStr = rmssds.isEmpty ? "–" : String(format: "%.0f", rmssds.reduce(0, +) / Double(rmssds.count))
                let dfaStr = dfas.isEmpty ? "–" : String(format: "%.2f", dfas.reduce(0, +) / Double(dfas.count))
                let cadStr = cads.isEmpty ? "–" : String(format: "%.0f", cads.reduce(0, +) / Double(cads.count))

                if hasRoute {
                    while routeIdx + 1 < sortedRoute.count && sortedRoute[routeIdx].t < mid.t {
                        routeIdx += 1
                    }
                    let rp = sortedRoute[routeIdx]
                    let kmh = rp.speed.isFinite ? String(format: "%.1f", max(0, rp.speed * 3.6)) : "–"
                    let alt = rp.alt.isFinite ? String(format: "%.0f", rp.alt) : "–"
                    lines.append(String(format: "%.0fm | %@ | %@ | %@ | %@ | %@ | %@ | %@", relMin, clockStr, hrStr, rmssdStr, dfaStr, cadStr, kmh, alt))
                } else {
                    lines.append(String(format: "%.0fm | %@ | %@ | %@ | %@ | %@", relMin, clockStr, hrStr, rmssdStr, dfaStr, cadStr))
                }
                idx = end
            }
        }

        return AIAnalysisContext(
            title: "KI-Aktivitätsanalyse",
            subtitle: record.activityType.displayName,
            dataSummary: lines.joined(separator: "\n"),
            initialPrompt: "Wie lief diese Einheit? Schau dir gerne auch den genauen Verlauf von Puls, HRV, DFA-α1 und Tempo an und gib mir eine ehrliche Einschätzung.",
            quickQuestions: [
                "War die Intensität gut verteilt?",
                "Wie viel Regeneration empfiehlst du?",
                "Wie ordnest du die VES/SVES beim Sport ein?"
            ],
            savedAnalysis: record.savedAIAnalysis,
            savedAnalysisDate: record.savedAIAnalysisDate
        )
    }

    // MARK: - 4. Multi-Night Trend (7–30 Nights)

    static func forMultiNightTrend(
        sessions: [SleepSessionRecord],
        userAge: Int,
        holisticContext: String? = nil
    ) -> AIAnalysisContext {
        let completed = sessions
            .filter { $0.endDate != nil && $0.result != nil }
            .sorted { $0.startDate > $1.startDate }
            .prefix(30)

        var lines: [String] = []
        if let holistic = holisticContext, !holistic.isEmpty {
            lines.append(holistic)
            lines.append("")
        }
        lines.append("=== MEHR-TAGE-SCHLAFTREND (\(completed.count) Nächte) ===")
        lines.append("Benutzeralter: \(userAge) Jahre")

        let last7 = Array(completed.prefix(7))
        if !last7.isEmpty {
            lines.append("7-Tage-Schnitt: \(summarizeGroup(last7))")
        }
        if completed.count > 7 {
            lines.append("\(completed.count)-Tage-Schnitt: \(summarizeGroup(Array(completed)))")
        }

        lines.append("")
        lines.append("Einzelne Nächte (Datum | Score | Dauer | Eff. | Tief% | REM% | RHR | RMSSD | Atmung | Check-in | Tags):")
        for s in completed {
            guard let r = s.result else { continue }
            let dStr = fmtShortDate(s.startDate)
            let tot = max(1.0, r.totalSleepMinutes)
            let deepPct = Int(((r.deepMinutes / tot) * 100.0).rounded())
            let remPct = Int(((r.remMinutes / tot) * 100.0).rounded())
            let effPct = Int((r.sleepEfficiency * 100.0).rounded())
            let rhrStr = r.restingHR.map { "\(Int($0.rounded()))" } ?? "–"
            let rmssdStr = r.avgRMSSD.map { "\(Int($0.rounded()))" } ?? "–"
            let respStr = r.avgRespirationRate.map { String(format: "%.1f", $0) } ?? "–"
            let subjStr = s.subjectiveRecovery.map { "\($0)/5" } ?? "–"
            let tagStr = s.contextTags.isEmpty ? "–" : s.contextTags.map(\.displayName).sorted().joined(separator: ",")
            lines.append("\(dStr) | \(r.score) | \(fmtDuration(r.totalSleepMinutes)) | \(effPct)% | \(deepPct)% | \(remPct)% | \(rhrStr) | \(rmssdStr) | \(respStr) | \(subjStr) | \(tagStr)")
        }

        return AIAnalysisContext(
            title: "KI-Trendanalyse",
            subtitle: "Letzte \(completed.count) Nächte",
            dataSummary: lines.joined(separator: "\n"),
            initialPrompt: "Analysiere meinen Mehr-Tage-Schlaftrend: 1) Entwicklung von Schlafdauer, Effizienz, Ruhepuls und HRV/RMSSD, 2) Muster zwischen Kontext-Tags (z. B. Training, spätes Essen) und objektiver/subjektiver Erholung, 3) Konkrete Hebel für die kommende Woche.",
            quickQuestions: [
                "Geht meine Erholung hoch oder runter?",
                "Welche Faktoren stören meinen Schlaf am meisten?",
                "Wie konstant ist mein Schlafrhythmus?"
            ]
        )
    }

    // MARK: - 5. Side-by-Side Comparison (Two Activities or Two Sleep Nights)

    static func forActivityComparison(
        first: ActivitySessionRecord,
        second: ActivitySessionRecord,
        userAge: Int,
        maxHR: Double,
        maxHRSourceLabel: String,
        holisticContext: String? = nil
    ) -> AIAnalysisContext {
        let ctxA = forActivity(
            record: first,
            samples: first.hrSamples,
            userAge: userAge,
            maxHR: maxHR,
            maxHRSourceLabel: maxHRSourceLabel,
            holisticContext: nil
        )
        let ctxB = forActivity(
            record: second,
            samples: second.hrSamples,
            userAge: userAge,
            maxHR: maxHR,
            maxHRSourceLabel: maxHRSourceLabel,
            holisticContext: nil
        )
        var blocks: [String] = []
        if let h = holisticContext, !h.isEmpty {
            blocks.append(h)
        }
        blocks.append("=== VERGLEICH: AKTIVITÄT A ===")
        blocks.append(ctxA.dataSummary)
        blocks.append("=== VERGLEICH: AKTIVITÄT B ===")
        blocks.append(ctxB.dataSummary)

        return AIAnalysisContext(
            title: "KI-Aktivitätsvergleich",
            subtitle: "\(first.activityType.displayName) (\(fmtShortDate(first.startDate))) vs. \(second.activityType.displayName) (\(fmtShortDate(second.startDate)))",
            dataSummary: blocks.joined(separator: "\n\n"),
            initialPrompt: "Vergleiche Aktivität A und Aktivität B direkt miteinander: 1) Effizienz (Pace/Tempo vs. Puls, Cardiac Drift, DFA-α1, Laufdynamik), 2) Zonenverteilung & TRIMP-Belastung, 3) Mögliche Ursachen für Unterschiede (inkl. Schlaf- und Trainingskontext), 4) Fazit & konkrete Empfehlung.",
            quickQuestions: [
                "Bei welcher Einheit war meine Laufökonomie besser?",
                "Warum war mein Puls unterschiedlich hoch?",
                "Welche Schlüsse ziehst du für die nächste Woche?"
            ]
        )
    }

    static func forSleepComparison(
        first: SleepSessionRecord,
        second: SleepSessionRecord,
        allSessions: [SleepSessionRecord],
        userAge: Int,
        holisticContext: String? = nil
    ) -> AIAnalysisContext {
        var blocks: [String] = []
        if let h = holisticContext, !h.isEmpty {
            blocks.append(h)
        }
        if let r1 = first.result {
            let ctxA = forSleep(record: first, result: r1, epochs: first.epochs, recentSessions: allSessions, userAge: userAge, holisticContext: nil)
            blocks.append("=== VERGLEICH: NACHT A ===")
            blocks.append(ctxA.dataSummary)
        }
        if let r2 = second.result {
            let ctxB = forSleep(record: second, result: r2, epochs: second.epochs, recentSessions: allSessions, userAge: userAge, holisticContext: nil)
            blocks.append("=== VERGLEICH: NACHT B ===")
            blocks.append(ctxB.dataSummary)
        }

        return AIAnalysisContext(
            title: "KI-Schlafvergleich",
            subtitle: "\(fmtShortDate(first.startDate)) vs. \(fmtShortDate(second.startDate))",
            dataSummary: blocks.joined(separator: "\n\n"),
            initialPrompt: "Vergleiche Nacht A und Nacht B direkt miteinander: 1) Unterschiede bei Score, Dauer, Tief-/REM-Schlaf und Hängematten-Erholungszeitpunkt, 2) Vegetative Erholung (Ruhepuls, RMSSD, Atmung), 3) Einfluss von Training/Tags, 4) Was hat die bessere Nacht ausgemacht?",
            quickQuestions: [
                "Warum war eine Nacht erholsamer?",
                "Hat das Training davor den Unterschied gemacht?",
                "Was kann ich von der besseren Nacht wiederholen?"
            ]
        )
    }

    // MARK: - Formatting Helpers

    private static func summarizeGroup(_ group: [SleepSessionRecord]) -> String {
        let scores = group.compactMap(\.score)
        let durations = group.map(\.totalSleepMinutes)
        let rhrs = group.compactMap { $0.result?.restingHR }
        let rmssds = group.compactMap { $0.result?.avgRMSSD }

        let avgScore = scores.isEmpty ? "–" : String(format: "%.0f", Double(scores.reduce(0, +)) / Double(scores.count))
        let avgDur = durations.isEmpty ? "–" : fmtDuration(durations.reduce(0, +) / Double(durations.count))
        let avgRHR = rhrs.isEmpty ? "–" : String(format: "%.1f bpm", rhrs.reduce(0, +) / Double(rhrs.count))
        let avgRMSSD = rmssds.isEmpty ? "–" : String(format: "%.0f ms", rmssds.reduce(0, +) / Double(rmssds.count))
        return "Score \(avgScore), Dauer \(avgDur), RHR \(avgRHR), RMSSD \(avgRMSSD)"
    }

    private static func fmtDuration(_ minutes: Double) -> String {
        guard minutes.isFinite else { return "0m" }
        let total = max(0, Int(minutes.rounded()))
        let h = total / 60
        let m = total % 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    private static func fmtOpt(_ value: Double?, _ decimals: Int, _ unit: String) -> String {
        guard let v = value, v.isFinite else { return "–" }
        return String(format: "%.\(decimals)f %@", v, unit)
    }
}
