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
                HStack(spacing: AppSpacing.md) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Speicherhinweis")
                            .font(.caption.weight(.bold))
                        Text(storageError)
                            .font(.caption2)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Button {
                        engine.storageErrorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.2), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hinweis schließen")
                }
                .foregroundStyle(.white)
                .padding(.horizontal, AppSpacing.lg)
                .padding(.vertical, AppSpacing.sm)
                .background(Color.red.gradient, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))
                .padding(.horizontal, AppSpacing.lg)
                .padding(.top, AppSpacing.xs)
                .padding(.bottom, AppSpacing.xs)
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
            .sheet(item: activeSheetBinding) { sheet in
                switch sheet {
                case .settings:
                    SettingsView(isPresentedInSheet: true)
                case .power:
                    SensorPowerSheet()
                }
            }
        }
        .sheet(isPresented: .constant(!hasAcceptedDisclaimer)) {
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

    private var activeSheetBinding: Binding<RootSheet?> {
        Binding(
            get: { hasAcceptedDisclaimer ? router.activeSheet : nil },
            set: { router.activeSheet = $0 }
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

                    VStack(alignment: .leading, spacing: AppSpacing.md) {
                        disclaimerRow(
                            icon: "cross.case.fill",
                            color: .red,
                            title: "Keine medizinische Diagnose",
                            detail: "Diese App ist kein Medizinprodukt und nicht für medizinische Diagnosen oder Notfallüberwachung zugelassen."
                        )
                        disclaimerRow(
                            icon: "waveform.path.ecg",
                            color: .orange,
                            title: "Heuristische Auswertung",
                            detail: "Rhythmus-Hinweise (VES, SVES, Pausen, VHF-Verdacht) und Schlafphasen können falsch-positive oder falsch-negative Ergebnisse liefern."
                        )
                        disclaimerRow(
                            icon: "phone.fill",
                            color: .indigo,
                            title: "Im Zweifel ärztlich abklären",
                            detail: "Bei Beschwerden, Schwindel, Brustschmerzen oder Atemnot wende dich bitte sofort an eine Ärztin, einen Arzt oder den Notruf."
                        )
                    }
                    .appCard(padding: AppSpacing.lg)

                    VStack(alignment: .leading, spacing: AppSpacing.sm) {
                        Label("Polar H10 Brustgurt vor dem Anlegen leicht befeuchten.", systemImage: "drop.fill")
                        Label("Alle Daten bleiben lokal auf diesem Gerät.", systemImage: "lock.shield.fill")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appCard(padding: AppSpacing.lg)
                }
                .ipadReadableContainer(maxWidth: 620)
                .padding()
            }
            .background(AppThemeManager.shared.screenBackground)
            .navigationTitle("Hinweis")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Button(action: onAccept) {
                    Text("Verstanden & Fortfahren")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, AppSpacing.md)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .padding()
                .background(.ultraThinMaterial)
            }
        }
    }

    private func disclaimerRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.md) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
