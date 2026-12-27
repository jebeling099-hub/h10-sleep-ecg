import SwiftUI

enum AppTab: Hashable {
    case sleep
    case activity
    case trends
    case live
    case aiCoach
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasAcceptedDisclaimer") private var hasAcceptedDisclaimer = false
    @Bindable private var router = AppRouter.shared
    private let engine = AppEngine.shared

    var body: some View {
        VStack(spacing: 0) {
            if let storageError = engine.storageErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(storageError)
                        .font(.caption)
                        .lineLimit(3)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red)
            }

            TabView(selection: $router.selectedTab) {
                NavigationStack {
                    SleepView()
                }
                .tabItem {
                    Label("Schlaf", systemImage: "moon.stars.fill")
                }
                .tag(AppTab.sleep)

                NavigationStack {
                    ActivityView()
                }
                .tabItem {
                    Label("Aktivität", systemImage: "figure.run")
                }
                .tag(AppTab.activity)

                TrendsHubView()
                    .tabItem {
                        Label("Trends", systemImage: "chart.xyaxis.line")
                    }
                    .tag(AppTab.trends)

                LiveView()
                    .tabItem {
                        Label("Live & EKG", systemImage: "waveform.path.ecg")
                    }
                    .tag(AppTab.live)

                AICoachHubView()
                    .tabItem {
                        Label("KI-Coach", systemImage: "sparkles")
                    }
                    .tag(AppTab.aiCoach)
            }
            .sheet(item: $router.activeSheet) { sheet in
                switch sheet {
                case .settings:
                    SettingsView(isPresentedInSheet: true)
                case .power:
                    SensorPowerSheet()
                }
            }
        }
        .sheet(isPresented: disclaimerPresentedBinding) {
            DisclaimerSheet {
                hasAcceptedDisclaimer = true
            }
            .interactiveDismissDisabled(true)
        }
        .animation(.easeInOut(duration: 0.2), value: AppThemeManager.shared.theme)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                engine.resumeSmartAlarmAudioIfNeededOnForeground()
                AppSyncManager.shared.syncIfConfigured(context: engine.modelContainer.mainContext, silent: true)
            }
        }
    }

    private var disclaimerPresentedBinding: Binding<Bool> {
        Binding(
            get: { !hasAcceptedDisclaimer },
            set: { newValue in
                if !newValue {
                    hasAcceptedDisclaimer = true
                }
            }
        )
    }
}

private struct DisclaimerSheet: View {
    let onAccept: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(AppTheme.liveGradient)
                                .frame(width: 54, height: 54)
                            Image(systemName: "heart.text.square.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(.red)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("H10 Sleep & ECG")
                                .font(.title2.bold())
                            Text("Wichtiger Hinweis")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("Kein Medizinprodukt")
                        .font(.headline)

                    Text(DisclaimerCopy.fullText)
                        .font(.body)
                        .foregroundStyle(.primary)

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Polar H10 Brustgurt vor dem Anlegen leicht befeuchten.", systemImage: "drop.fill")
                        Label("Alle Daten bleiben lokal auf diesem Gerät.", systemImage: "lock.shield.fill")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard(padding: 14)
                }
                .ipadReadableContainer(maxWidth: 620)
                .padding()
            }
            .background(AppThemeManager.shared.screenBackground)
            .navigationTitle("Hinweis")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button(action: onAccept) {
                    Text("Verstanden")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .padding()
                .background(.ultraThinMaterial)
            }
        }
    }
}
