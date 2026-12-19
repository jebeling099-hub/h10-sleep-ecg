import SwiftUI
import SwiftData
import Charts
import H10Analysis

struct ActivityReportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let record: ActivitySessionRecord

    @State private var decodedSamples: [ActivityHRSample] = []
    @State private var didLoad = false
    @State private var showDeleteConfirmation = false

    private struct HRPoint: Identifiable {
        let id: Int
        let date: Date
        let hr: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                statsGrid
                hrCurveCard
                zonesCard
                rhythmCard
                ActivityEventsSection(sessionID: record.id)

                Text(DisclaimerCopy.shortNotice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(record.activityType.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) {
                    showDeleteConfirmation = true
                } label: {
                    Label("Löschen", systemImage: "trash")
                }
            }
        }
        .alert("Aktivität löschen?", isPresented: $showDeleteConfirmation) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                modelContext.delete(record)
                dismiss()
            }
        } message: {
            Text("Dieser Aktivitätsbericht wird dauerhaft gelöscht.")
        }
        .onAppear {
            if !didLoad {
                decodedSamples = record.hrSamples
                didLoad = true
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image(systemName: record.activityType.iconName)
                .font(.title)
                .foregroundStyle(.orange)
                .frame(width: 52, height: 52)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(record.activityType.displayName)
                        .font(.title3.bold())
                    Text(record.highFrequencyECG ? "130 Hz EKG" : "1 Hz Stromsparmodus")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(record.highFrequencyECG ? .red : .green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((record.highFrequencyECG ? Color.red : Color.green).opacity(0.14), in: Capsule())
                }
                Text(AppFormatters.shortDateTime(record.startDate))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Dauer: \(AppFormatters.timer(seconds: record.durationSeconds))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)], spacing: 10) {
            statTile(title: "Ø HF", value: AppFormatters.value(record.avgHR, decimals: 0, unit: "bpm"), icon: "heart.fill", color: .red)
            statTile(title: "Max HF", value: record.maxHR.map { "\($0) bpm" } ?? "–", icon: "arrow.up.heart.fill", color: .pink)
            statTile(title: "Min HF", value: record.minHR.map { "\($0) bpm" } ?? "–", icon: "arrow.down.heart.fill", color: .blue)
            statTile(title: "Ø RMSSD", value: AppFormatters.value(record.avgRMSSD, decimals: 0, unit: "ms"), icon: "waveform.path.ecg", color: .green)
        }
    }

    private func statTile(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(color)
            Text(value)
                .font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var hrCurveCard: some View {
        let points: [HRPoint] = decodedSamples.enumerated().map { idx, s in
            HRPoint(id: idx, date: Date(timeIntervalSince1970: s.t), hr: s.hr)
        }

        return VStack(alignment: .leading, spacing: 10) {
            Text("Herzfrequenz-Verlauf")
                .font(.headline)

            if points.count < 2 {
                Text("Keine Verlaufsdaten verfügbar.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            } else {
                Chart(points) { pt in
                    LineMark(
                        x: .value("Zeit", pt.date),
                        y: .value("HF (bpm)", pt.hr)
                    )
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }
                .chartYAxisLabel("bpm")
                .frame(height: 160)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var zonesCard: some View {
        let total = max(1.0, HeartRateZone.allCases.reduce(0.0) { $0 + record.seconds(in: $1) })

        return VStack(alignment: .leading, spacing: 12) {
            Text("Herzfrequenzzonen")
                .font(.headline)

            VStack(spacing: 10) {
                ForEach(HeartRateZone.allCases) { zone in
                    let secs = record.seconds(in: zone)
                    let pct = secs / total
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(zone.displayName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(zone.color)
                            Spacer()
                            Text("\(AppFormatters.duration(minutes: secs / 60.0)) (\(AppFormatters.percent(pct)))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: secs, total: total)
                            .tint(zone.color)
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var rhythmCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Herzrhythmus")
                .font(.headline)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("VES")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(record.vesCount)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.orange)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 4) {
                    Text("SVES")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(record.svesCount)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.yellow)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ActivityEventsSection: View {
    @Query private var events: [RhythmEventRecord]

    init(sessionID: UUID) {
        let id: UUID? = sessionID
        _events = Query(
            filter: #Predicate<RhythmEventRecord> { $0.sessionID == id },
            sort: \RhythmEventRecord.start,
            order: .forward
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Ereignisse dieser Aktivität")
                    .font(.headline)
                Spacer()
                Text("\(events.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if events.isEmpty {
                Text("Keine Rhythmus-Ereignisse während dieser Aktivität aufgezeichnet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(events) { event in
                        NavigationLink {
                            EventDetailView(record: event)
                        } label: {
                            EventRowView(record: event)
                                .padding(10)
                                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
