import SwiftUI
import SwiftData
import H10Analysis

struct ActivityView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activities: [ActivitySessionRecord]

    private let engine = AppEngine.shared
    @State private var selectedType: ActivityType = .running
    @State private var highFrequencyECG: Bool = true
    @State private var openedActivity: ActivitySessionRecord?

    var body: some View {
        List {
            Section {
                activityControlCard
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

            Section("Aufgezeichnete Aktivitäten") {
                let completed = activities.filter { $0.id != engine.activeActivity?.id }
                if completed.isEmpty {
                    Text("Noch keine abgeschlossenen Aktivitäten vorhanden.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(completed) { activity in
                        NavigationLink {
                            ActivityReportView(record: activity)
                        } label: {
                            ActivitySessionRow(record: activity)
                        }
                    }
                    .onDelete { offsets in
                        deleteActivities(completed, at: offsets)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationDestination(item: $openedActivity) { record in
            ActivityReportView(record: record)
        }
    }

    // MARK: - Control / Live Workout Card

    @ViewBuilder
    private var activityControlCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let active = engine.activeActivity {
                HStack {
                    Label(active.activityType.displayName, systemImage: active.activityType.iconName)
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Spacer()
                    Text(active.highFrequencyECG ? "130 Hz EKG" : "1 Hz Stromsparmodus")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(active.highFrequencyECG ? .red : .green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((active.highFrequencyECG ? Color.red : Color.green).opacity(0.14), in: Capsule())
                    if let zone = engine.activeActivityZone {
                        Text(zone.shortName)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(zone.color, in: Capsule())
                    }
                }

                Text(AppFormatters.timer(seconds: engine.activeActivityDuration))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .center)

                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.red)
                        Text(engine.heartRate.map { "\($0)" } ?? "–")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("bpm")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    HStack(spacing: 12) {
                        miniStat(label: "Ø", value: engine.activeActivityAvgHR.map { "\(Int($0.rounded()))" } ?? "–")
                        miniStat(label: "Max", value: engine.activeActivityMaxHR.map { "\($0)" } ?? "–")
                        miniStat(label: "Min", value: engine.activeActivityMinHR.map { "\($0)" } ?? "–")
                    }
                }

                liveZoneBars

                HStack(spacing: 12) {
                    Text("VES: \(engine.activeActivityVESCount)")
                        .foregroundStyle(.orange)
                    Text("SVES: \(engine.activeActivitySVESCount)")
                        .foregroundStyle(.yellow)
                    Spacer()
                    Text("Tachykardie-Alarm pausiert")
                        .foregroundStyle(.secondary)
                }
                .font(.caption.monospacedDigit())

                Button {
                    if let finishedID = engine.stopActivity() {
                        openActivity(withID: finishedID)
                    }
                } label: {
                    Label("Aktivität beenden", systemImage: "stop.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            } else {
                HStack {
                    Label("Aktivität starten", systemImage: "figure.run")
                        .font(.headline)
                    Spacer()
                    Text("Max-HF \(Int(engine.estimatedMaxHR.rounded())) bpm")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if engine.activeSession != nil || engine.isFinishingSession {
                    HStack(spacing: 8) {
                        Image(systemName: "moon.zzz.fill")
                            .foregroundStyle(.indigo)
                        Text("Bitte zuerst die laufende Schlafaufzeichnung beenden.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if engine.connection != .connected {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Polar H10 ist noch nicht verbunden. Bitte Gurt anlegen und befeuchten.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ActivityType.allCases) { type in
                            Button {
                                selectedType = type
                            } label: {
                                Label(type.displayName, systemImage: type.iconName)
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .foregroundStyle(selectedType == type ? .white : .primary)
                                    .background(
                                        selectedType == type ? Color.orange : Color(.tertiarySystemGroupedBackground),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Messmodus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Picker("Messmodus", selection: $highFrequencyECG) {
                        Text("130 Hz (EKG)").tag(true)
                        Text("1 Hz (Stromsparend)").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Text("130 Hz: Live-EKG & VES/SVES-Erkennung · 1 Hz: Nur HF/RR (deutlich längerer H10-Akku)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Text("Während einer Aktivität werden HF-Zonen (1–5) erfasst und normale Belastungs-Tachykardien ausgeblendet. VES, SVES, Pausen und AF-Verdacht bleiben aktiv.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    engine.startActivity(type: selectedType, highFrequencyECG: highFrequencyECG)
                } label: {
                    Label("\(selectedType.displayName) starten", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(engine.activeSession != nil || engine.isFinishingSession)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func miniStat(label: String, value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.bold().monospacedDigit())
        }
    }

    private var liveZoneBars: some View {
        let total = max(1.0, HeartRateZone.allCases.reduce(0.0) { $0 + (engine.activeActivityZoneSeconds[$1] ?? 0) })

        return VStack(spacing: 6) {
            ForEach(HeartRateZone.allCases) { zone in
                let secs = engine.activeActivityZoneSeconds[zone] ?? 0
                HStack(spacing: 8) {
                    Text(zone.shortName)
                        .font(.caption2.weight(.semibold))
                        .frame(width: 44, alignment: .leading)
                        .foregroundStyle(zone.color)
                    ProgressView(value: secs, total: total)
                        .tint(zone.color)
                    Text(AppFormatters.timer(seconds: secs))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 54, alignment: .trailing)
                }
            }
        }
    }

    // MARK: - Helpers

    private func openActivity(withID id: UUID) {
        if let found = activities.first(where: { $0.id == id }) {
            openedActivity = found
            return
        }
        let descriptor = FetchDescriptor<ActivitySessionRecord>(
            predicate: #Predicate<ActivitySessionRecord> { $0.id == id }
        )
        if let fetched = try? modelContext.fetch(descriptor).first {
            openedActivity = fetched
        }
    }

    private func deleteActivities(_ list: [ActivitySessionRecord], at offsets: IndexSet) {
        for idx in offsets {
            modelContext.delete(list[idx])
        }
    }
}

private struct ActivitySessionRow: View {
    let record: ActivitySessionRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: record.activityType.iconName)
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 40, height: 40)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(record.activityType.displayName)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(AppFormatters.shortDateTime(record.startDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Label(AppFormatters.duration(minutes: record.durationSeconds / 60.0), systemImage: "clock")
                    if let avg = record.avgHR {
                        Label("Ø \(Int(avg.rounded())) bpm", systemImage: "heart.fill")
                    }
                    Text(record.highFrequencyECG ? "130 Hz" : "1 Hz")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(record.highFrequencyECG ? .red : .green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((record.highFrequencyECG ? Color.red : Color.green).opacity(0.14), in: Capsule())
                    if record.vesCount > 0 || record.svesCount > 0 {
                        Text("VES \(record.vesCount) · SVES \(record.svesCount)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
