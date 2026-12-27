import SwiftUI
import SwiftData
import H10Analysis

struct SessionEventsView: View {
    @Environment(\.modelContext) private var modelContext

    let title: String
    let subtitle: String
    private let fallbackEvents: [RhythmEventRecord]
    private let sessionID: UUID?

    @Query private var queriedEvents: [RhythmEventRecord]
    @State private var deletedIDs: Set<UUID> = []
    @State private var selectedFilter: RhythmEventType? = nil

    init(title: String, subtitle: String, events: [RhythmEventRecord], sessionID: UUID? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.fallbackEvents = events
        let resolvedSessionID = sessionID ?? events.first?.sessionID
        self.sessionID = resolvedSessionID
        if let sid = resolvedSessionID {
            _queriedEvents = Query(
                filter: #Predicate<RhythmEventRecord> { $0.sessionID == sid },
                sort: \RhythmEventRecord.start,
                order: .reverse
            )
        } else {
            _queriedEvents = Query(
                filter: #Predicate<RhythmEventRecord> { $0.sessionID == nil },
                sort: \RhythmEventRecord.start,
                order: .reverse
            )
        }
    }

    private var activeEvents: [RhythmEventRecord] {
        let source = sessionID != nil ? queriedEvents : fallbackEvents
        return source.filter { !$0.isDeleted && $0.modelContext != nil && !deletedIDs.contains($0.id) }
    }

    private var filteredEvents: [RhythmEventRecord] {
        guard let selectedFilter else { return activeEvents }
        return activeEvents.filter { $0.typeRaw == selectedFilter.rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 0.5)

            if filteredEvents.isEmpty {
                ContentUnavailableView(
                    "Keine passenden Ereignisse",
                    systemImage: "line.3.horizontal.decrease.circle",
                    description: Text("Für diesen Filter gibt es in dieser Sitzung keine Einträge.")
                )
                .frame(maxHeight: .infinity)
            } else {
                List {
                    Section(subtitle) {
                        ForEach(filteredEvents) { record in
                            NavigationLink {
                                EventDetailView(record: record) { deletedID in
                                    deletedIDs.insert(deletedID)
                                }
                            } label: {
                                EventRowView(record: record)
                            }
                        }
                        .onDelete { offsets in
                            deleteItems(at: offsets)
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "Alle", color: .red, isSelected: selectedFilter == nil) {
                    selectedFilter = nil
                }

                ForEach(RhythmEventType.allCases, id: \.self) { type in
                    let count = activeEvents.filter { $0.typeRaw == type.rawValue }.count
                    if count > 0 {
                        filterChip(
                            title: "\(type.displayName) (\(count))",
                            color: type.color,
                            isSelected: selectedFilter == type
                        ) {
                            selectedFilter = (selectedFilter == type) ? nil : type
                        }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .background(Color(.systemBackground))
        .sensoryFeedback(.selection, trigger: selectedFilter)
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

    private func deleteItems(at offsets: IndexSet) {
        let targets = offsets.map { filteredEvents[$0] }
        let ids = targets.map(\.id)
        for target in targets {
            deletedIDs.insert(target.id)
            modelContext.delete(target)
        }
        try? modelContext.save()
        for id in ids {
            AppSyncManager.shared.recordDeletedEvent(id, context: modelContext)
        }
    }
}
