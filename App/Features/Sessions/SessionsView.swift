import SwiftUI

enum SessionTabSegment: String, CaseIterable, Identifiable {
    case sleep = "Schlaf"
    case activity = "Aktivität"

    var id: String { rawValue }
}

struct SessionsView: View {
    @State private var selectedSegment: SessionTabSegment = .sleep

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Bereich", selection: $selectedSegment) {
                    ForEach(SessionTabSegment.allCases) { segment in
                        Text(segment.rawValue).tag(segment)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, AppSpacing.lg)
                .padding(.vertical, AppSpacing.sm)
                .background(.bar)
                .overlay(alignment: .bottom) {
                    Divider().opacity(0.4)
                }

                switch selectedSegment {
                case .sleep:
                    SleepView()
                case .activity:
                    ActivityView()
                }
            }
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}
