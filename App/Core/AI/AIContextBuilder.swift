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
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "dd.MM."
        return f
    }()

    // MARK: - 0. Holistic Fitness, Sleep & Memory Context

    static func buildHolisticSnapshot(
        sleepSessions: [SleepSessionRecord],
        activities: [ActivitySessionRecord],
        userAge: Int,
        maxHR: Double,
        maxHRSourceLabel: String,
        memoryPromptBlock: String
    ) -> String {
        var lines: [String] = []
        lines.append("=== GESAMTKONTEXT (PROFIL, FITNESS & SCHLAF) ===")
        lines.append("Alter: \(userAge) Jahre | Aktive Max-HF: \(Int(maxHR.rounded())) bpm (\(maxHRSourceLabel))")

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
                let d = shortDateFormatter.string(from: s.startDate)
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
            let loadSummary = TrainingLoadAnalyzer.analyze(activities: loadInputs)
            lines.append(String(
                format: "Trainingsbelastung: Fitness (CTL) %.0f | Ermüdung (ATL) %.0f | Form (TSB) %+.0f | ACWR %.2f (%@)",
                loadSummary.currentCTL, loadSummary.currentATL, loadSummary.currentTSB, loadSummary.currentACWR, loadSummary.status.displayName
            ))

            let latestActs = recentActs.prefix(5).map { a -> String in
                let d = shortDateFormatter.string(from: a.startDate)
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

        return lines.joined(separator: "\n")
    }

    static func forGeneralCoaching(
        sleepSessions: [SleepSessionRecord],
        activities: [ActivitySessionRecord],
        userAge: Int,
        maxHR: Double,
        maxHRSourceLabel: String,
        memoryPromptBlock: String
    ) -> AIAnalysisContext {
        let holistic = buildHolisticSnapshot(
            sleepSessions: sleepSessions,
            activities: activities,
            userAge: userAge,
            maxHR: maxHR,
            maxHRSourceLabel: maxHRSourceLabel,
            memoryPromptBlock: memoryPromptBlock
        )
        return AIAnalysisContext(
            title: "KI-Coach",
            subtitle: "Gesamt-Überblick (Fitness & Schlaf)",
            dataSummary: holistic,
            initialPrompt: "Gib mir eine kompakte Gesamteinordnung meines aktuellen Fitness- und Erholungszustands auf Basis meiner letzten Trainings, Schlafdaten und meines Profils: 1) Aktuelle Belastung vs. Erholung, 2) Auffälligkeiten im Schlaf/HRV-Trend, 3) Konkrete Empfehlung für heute und die nächsten Tage.",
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
        lines.append("Datum: \(dateFormatter.string(from: record.startDate))")
        lines.append("Benutzeralter: \(userAge) Jahre")
        lines.append("Schlaf-Score: \(result.score) / 100")
        lines.append("Gesamtschlaf: \(fmtDuration(result.totalSleepMinutes)) | Effizienz: \(Int((result.sleepEfficiency * 100).rounded())) %")
        if let onset = result.sleepOnset, let wake = result.wakeTime {
            lines.append("Eingeschlafen: \(timeFormatter.string(from: Date(timeIntervalSince1970: onset))) | Aufgewacht: \(timeFormatter.string(from: Date(timeIntervalSince1970: wake)))")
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
            let minClock = timeFormatter.string(from: Date(timeIntervalSince1970: hammock.minHRTimestamp))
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

        // 15-minute downsampled overnight trajectory (up to ~36 rows)
        if !epochs.isEmpty && epochs.count == result.stages.count {
            lines.append("")
            lines.append("Verlauf in 15-Minuten-Blöcken (Zeit | Phase | HF bpm | RMSSD ms | Atmung /min | Quelle):")
            let bucketSize = max(1, Int(round(900.0 / max(1.0, epochs[0].duration))))
            var idx = 0
            while idx < epochs.count {
                let end = min(epochs.count, idx + bucketSize)
                let slice = epochs[idx..<end]
                let stageSlice = result.stages[idx..<end]

                var stageCounts: [SleepStage: Int] = [:]
                for st in stageSlice { stageCounts[st, default: 0] += 1 }
                let domStage = stageCounts.max(by: { $0.value < $1.value })?.key ?? .light

                let hrs = slice.compactMap(\.meanHR)
                let rmssds = slice.compactMap(\.rmssd).filter { $0 > 0 && $0 <= 180 }
                let resps = slice.compactMap(\.respirationRate)
                let hasBackup = slice.contains { $0.source == .backupRR }

                let tStr = timeFormatter.string(from: Date(timeIntervalSince1970: epochs[idx].start))
                let hrStr = hrs.isEmpty ? "–" : String(format: "%.0f", hrs.reduce(0, +) / Double(hrs.count))
                let rmssdStr = rmssds.isEmpty ? "–" : String(format: "%.0f", rmssds.reduce(0, +) / Double(rmssds.count))
                let respStr = resps.isEmpty ? "–" : String(format: "%.1f", resps.reduce(0, +) / Double(resps.count))
                let srcStr = hasBackup ? "Backup" : "Live"

                lines.append("\(tStr) | \(domStage.displayName) | \(hrStr) | \(rmssdStr) | \(respStr) | \(srcStr)")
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
            initialPrompt: "Analysiere diese Nacht strukturiert: 1) Gesamteindruck & Score, 2) Physiologische Erholung (Pulsverlauf, HRV, Atmung), 3) Plausibilität der Schlafphasen & eventuelle Messartefakte, 4) 2–3 konkrete, alltagstaugliche Empfehlungen.",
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
        lines.append("Zeitpunkt: \(dateFormatter.string(from: record.start))")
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
            initialPrompt: "Ordne dieses Herzrhythmus-Ereignis ein: 1) Was wurde erkannt und was bedeuten die RR-/HF-Werte? 2) Wie plausibel ist das Ereignis im 1-Kanal-EKG (vs. mögliches Bewegungs-/Kontaktartefakt oder Atem-Sinusarrhythmie)? 3) Worauf sollte man achten?\(visualNote)",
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
        lines.append("Datum: \(dateFormatter.string(from: record.startDate))")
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
                    let pTotal = sp.paceSecondsPerKm.isFinite ? max(0, Int(sp.paceSecondsPerKm.rounded())) : 0
                    let gTotal = sp.gapSecondsPerKm.isFinite ? max(0, Int(sp.gapSecondsPerKm.rounded())) : 0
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

        if samples.count >= 4 {
            let step = max(1, samples.count / 16)
            var pts: [String] = []
            for i in stride(from: 0, to: samples.count, by: step) {
                let relMin = max(0, (samples[i].t - record.startDate.timeIntervalSince1970) / 60.0)
                pts.append("\(Int(relMin.rounded()))m:\(samples[i].hr)bpm")
            }
            lines.append("HF-Verlauf (Stichpunkte): \(pts.joined(separator: ", "))")
        }

        return AIAnalysisContext(
            title: "KI-Aktivitätsanalyse",
            subtitle: record.activityType.displayName,
            dataSummary: lines.joined(separator: "\n"),
            initialPrompt: "Analysiere diese Trainingseinheit: 1) Belastungsprofil & Zonenverteilung, 2) Herzfrequenzverlauf & Trainingsreiz, 3) Herzrhythmus/HRV-Eindruck, 4) Empfehlung für Regeneration und die nächste Einheit.",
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
            let dStr = shortDateFormatter.string(from: s.startDate)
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
            subtitle: "\(first.activityType.displayName) (\(shortDateFormatter.string(from: first.startDate))) vs. \(second.activityType.displayName) (\(shortDateFormatter.string(from: second.startDate)))",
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
            subtitle: "\(shortDateFormatter.string(from: first.startDate)) vs. \(shortDateFormatter.string(from: second.startDate))",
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
