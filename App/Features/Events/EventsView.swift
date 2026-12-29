import SwiftUI
import SwiftData
import H10Analysis

struct EventsView: View {
    @Query(sort: \RhythmEventRecord.start, order: .reverse) private var events: [RhythmEventRecord]
    @Query(sort: \SleepSessionRecord.startDate, order: .reverse) private var sleepSessions: [SleepSessionRecord]
    @Query(sort: \ActivitySessionRecord.startDate, order: .reverse) private var activitySessions: [ActivitySessionRecord]
    @Query(sort: \LiveSessionRecord.startDate, order: .reverse) private var liveSessions: [LiveSessionRecord]

    var embedded: Bool = false

    @State private var selectedKind: EventSessionKind? = nil

    private struct EventSessionGroup: Identifiable {
        let id: String
        let kind: EventSessionKind
        let title: String
        let subtitle: String
        let iconName: String
        let color: Color
        let sortDate: Date
        let events: [RhythmEventRecord]
        let typeCounts: [TypeCount]
    }

    private struct TypeCount: Identifiable {
        var id: RhythmEventType { type }
        let type: RhythmEventType
        let count: Int
    }

    private var sessionGroups: [EventSessionGroup] {
        let sleepMap = Dictionary(sleepSessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let activityMap = Dictionary(activitySessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let liveMap = Dictionary(liveSessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let filtered = selectedKind == nil ? events : events.filter { $0.sessionKind == selectedKind }
        let cal = Calendar.current

        var buckets: [String: [RhythmEventRecord]] = [:]
        for record in filtered {
            let key: String
            if let sid = record.sessionID {
                key = "\(record.sessionKind.rawValue)-\(sid.uuidString)"
            } else {
                let dayTs = Int(cal.startOfDay(for: record.start).timeIntervalSince1970)
                key = "legacy-\(record.sessionKind.rawValue)-\(dayTs)"
            }
            buckets[key, default: []].append(record)
        }

        var groups: [EventSessionGroup] = []
        groups.reserveCapacity(buckets.count)

        for (key, bucketEvents) in buckets {
            let sortedEvents = bucketEvents.sorted { $0.start > $1.start }
            guard let newest = sortedEvents.first, let oldest = sortedEvents.last else { continue }
            let kind = newest.sessionKind

            let title: String
            let subtitle: String
            let iconName: String
            let color: Color
            let sortDate: Date

            if let sid = newest.sessionID {
                switch kind {
                case .sleep:
                    if let s = sleepMap[sid] {
                        title = "Nacht · \(AppFormatters.nightRowDate(s.startDate))"
                        subtitle = formatTimeRange(start: s.startDate, end: s.endDate ?? newest.start)
                        sortDate = s.startDate
                    } else {
                        title = "Nacht · \(AppFormatters.nightRowDate(oldest.start))"
                        subtitle = formatTimeRange(start: oldest.start, end: newest.start)
                        sortDate = newest.start
                    }
                    iconName = EventSessionKind.sleep.iconName
                    color = EventSessionKind.sleep.color

                case .activity:
                    if let a = activityMap[sid] {
                        title = "\(a.activityType.displayName) · \(AppFormatters.nightRowDate(a.startDate))"
                        subtitle = formatTimeRange(start: a.startDate, end: a.endDate ?? newest.start)
                        iconName = a.activityType.iconName
                        sortDate = a.startDate
                    } else {
                        title = "Aktivität · \(AppFormatters.nightRowDate(oldest.start))"
                        subtitle = formatTimeRange(start: oldest.start, end: newest.start)
                        iconName = EventSessionKind.activity.iconName
                        sortDate = newest.start
                    }
                    color = EventSessionKind.activity.color

                case .live:
                    if let l = liveMap[sid] {
                        title = "Live-Sitzung · \(AppFormatters.shortDateTime(l.startDate))"
                        subtitle = formatTimeRange(start: l.startDate, end: l.endDate ?? newest.start)
                        sortDate = l.startDate
                    } else {
                        title = "Live-Sitzung · \(AppFormatters.shortDateTime(oldest.start))"
                        subtitle = formatTimeRange(start: oldest.start, end: newest.start)
                        sortDate = newest.start
                    }
                    iconName = EventSessionKind.live.iconName
                    color = EventSessionKind.live.color
                }
            } else {
                title = "Weitere Ereignisse · \(AppFormatters.dayHeader(oldest.start))"
                subtitle = formatTimeRange(start: oldest.start, end: newest.start)
                iconName = kind.iconName
                color = kind.color
                sortDate = newest.start
            }

            var countsDict: [RhythmEventType: Int] = [:]
            for ev in sortedEvents {
                if let t = ev.type {
                    countsDict[t, default: 0] += 1
                }
            }
            let typeCounts = RhythmEventType.allCases.compactMap { type -> TypeCount? in
                guard let c = countsDict[type], c > 0 else { return nil }
                return TypeCount(type: type, count: c)
            }

            groups.append(
                EventSessionGroup(
                    id: key,
                    kind: kind,
                    title: title,
                    subtitle: subtitle,
                    iconName: iconName,
                    color: color,
                    sortDate: sortDate,
                    events: sortedEvents,
                    typeCounts: typeCounts
                )
            )
        }

        return groups.sorted { $0.sortDate > $1.sortDate }
    }

    private func formatTimeRange(start: Date, end: Date) -> String {
        let startStr = AppFormatters.time(start)
        let endStr = AppFormatters.time(end)
        return startStr == endStr ? startStr : "\(startStr) – \(endStr)"
    }

    var body: some View {
        if embedded {
            contentView
                .navigationTitle("Herzrhythmus-Ereignisse")
                .navigationBarTitleDisplayMode(.inline)
        } else {
            NavigationStack {
                contentView
                    .navigationTitle("Ereignisse")
            }
        }
    }

    private var contentView: some View {
        VStack(spacing: 0) {
            kindFilterBar
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)

            if sessionGroups.isEmpty {
                ContentUnavailableView {
                    Label("Keine Ereignisse", systemImage: "heart.text.square")
                } description: {
                    Text(selectedKind == nil
                         ? "Sobald der Polar H10 verbunden ist, werden erkannte Rhythmus-Ereignisse hier nach Sitzungen gruppiert."
                         : "Keine Ereignisse in der Kategorie „\(selectedKind?.displayName ?? "")“ vorhanden.")
                }
                .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(sessionGroups) { group in
                        NavigationLink {
                            SessionEventsView(
                                title: group.title,
                                subtitle: group.subtitle,
                                events: group.events,
                                sessionID: group.events.first?.sessionID
                            )
                        } label: {
                            sessionCardRow(group)
                        }
                    }

                    Section {
                        Text(DisclaimerCopy.shortNotice)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private var kindFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "Alle", color: .red, isSelected: selectedKind == nil) {
                    selectedKind = nil
                }

                ForEach(EventSessionKind.allCases, id: \.self) { kind in
                    filterChip(
                        title: kind.displayName,
                        color: kind.color,
                        isSelected: selectedKind == kind
                    ) {
                        selectedKind = (selectedKind == kind) ? nil : kind
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .background(Color(.systemBackground))
        .sensoryFeedback(.selection, trigger: selectedKind)
    }

    private func filterChip(title: String, color: Color, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isSelected ? Color.white : color)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? .white : .primary)
            .background(isSelected ? color : Color(.secondarySystemBackground), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func sessionCardRow(_ group: EventSessionGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: group.iconName)
                    .font(.title3)
                    .foregroundStyle(group.color)
                    .frame(width: 34, height: 34)
                    .background(group.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(.subheadline.weight(.semibold))
                    Text(group.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Text("\(group.events.count)")
                    .font(.caption.bold().monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }

            if !group.typeCounts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(group.typeCounts) { item in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(item.type.color)
                                    .frame(width: 6, height: 6)
                                Text("\(item.type.displayName): \(item.count)")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(AppTheme.tileBackground, in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Reusable event row with mini ECG paper preview thumbnail decoded off the main thread.
struct EventRowView: View {
    let record: RhythmEventRecord
    @State private var decodedSnippet: ECGSnippet?
    @State private var hasLoadedSnippet = false

    var body: some View {
        let eventType = record.type
        let color = eventType?.color ?? .secondary
        let icon = eventType?.iconName ?? "waveform.path.ecg"
        let hasSnippetData = record.snippetData != nil

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(color)
                    .frame(width: 30, height: 30)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(eventType?.displayName ?? record.typeRaw)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(AppFormatters.timeWithSeconds(record.start))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text(record.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if let hr = record.heartRate, hr.isFinite {
                    Text("\(Int(hr.rounded()))")
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }

            if let snippet = decodedSnippet, !snippet.samplesUV.isEmpty {
                ECGMiniStripView(
                    snippet: snippet,
                    centerTimestamp: record.start.timeIntervalSince1970,
                    windowSeconds: 4.0,
                    height: 76
                )
            } else if hasSnippetData && !hasLoadedSnippet {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(AppTheme.tileBackground)
                    .frame(height: 76)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path")
                        .font(.caption2)
                    Text("Kein EKG-Ausschnitt (nur RR-Daten)")
                        .font(.caption2)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.vertical, 4)
        .task(id: record.id) {
            guard let data = record.snippetData else {
                decodedSnippet = nil
                hasLoadedSnippet = true
                return
            }
            let decoded = await Task.detached(priority: .userInitiated) {
                try? JSONDecoder().decode(ECGSnippet.self, from: data)
            }.value
            guard !Task.isCancelled else { return }
            decodedSnippet = decoded
            hasLoadedSnippet = true
        }
    }
}
