import SwiftUI

enum AppTab: Int, Hashable, CaseIterable, Identifiable {
    case sleep = 0
    case activity = 1
    case trends = 2
    case live = 3
    case aiCoach = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .sleep: return "Schlaf"
        case .activity: return "Aktivität"
        case .trends: return "Trends"
        case .live: return "Live & EKG"
        case .aiCoach: return "KI-Coach"
        }
    }

    var iconName: String {
        switch self {
        case .sleep: return "moon.stars.fill"
        case .activity: return "figure.run"
        case .trends: return "chart.xyaxis.line"
        case .live: return "waveform.path.ecg"
        case .aiCoach: return "sparkles"
        }
    }

    /// Signature color matching each tab's content & hero card.
    var accentColor: Color {
        switch self {
        case .sleep: return .indigo
        case .activity: return .orange
        case .trends: return .teal
        case .live: return .red
        case .aiCoach: return .purple
        }
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasAcceptedDisclaimer") private var hasAcceptedDisclaimer = false
    @Bindable private var router = AppRouter.shared
    private let engine = AppEngine.shared
    @State private var scrollPositionTab: AppTab? = AppRouter.shared.selectedTab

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
                        engine.dismissStorageError()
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

            // GeometryReader gives each tab page an exact bounded viewport (width & height)
            // so inner vertical ScrollViews (e.g. ActivityView, SleepView) never lock or clip.
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        NavigationStack {
                            SleepView()
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .id(AppTab.sleep)

                        NavigationStack {
                            ActivityView()
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .id(AppTab.activity)

                        TrendsHubView()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .id(AppTab.trends)

                        LiveView()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .id(AppTab.live)

                        AICoachHubView()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .id(AppTab.aiCoach)
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $scrollPositionTab)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .ignoresSafeArea(edges: .bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AppBottomTabBar(
                    activeTab: scrollPositionTab ?? router.selectedTab,
                    onSelect: { tab in
                        guard (scrollPositionTab ?? router.selectedTab) != tab else { return }
                        withAnimation(.easeOut(duration: 0.24)) {
                            scrollPositionTab = tab
                        }
                    }
                )
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .onChange(of: scrollPositionTab) { _, newValue in
                guard let newValue, router.selectedTab != newValue else { return }
                // Defer Observable router sync by one runloop tick so the UIScrollView snap frame stays 120 Hz smooth.
                Task { @MainActor in
                    if router.selectedTab != newValue {
                        router.selectedTab = newValue
                    }
                }
            }
            .onChange(of: router.selectedTab) { _, newTab in
                if scrollPositionTab != newTab {
                    withAnimation(.easeOut(duration: 0.26)) {
                        scrollPositionTab = newTab
                    }
                }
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

private struct AppBottomTabBar: View {
    let activeTab: AppTab
    let onSelect: (AppTab) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = (activeTab == tab)
                let itemColor = isSelected ? tab.accentColor : tab.accentColor.opacity(0.55)
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 19, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.caption2.weight(isSelected ? .bold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(itemColor)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        Capsule(style: .continuous)
                            .fill(tab.accentColor)
                            .opacity(isSelected ? 0.14 : 0.0)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(.easeOut(duration: 0.15), value: activeTab)
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().opacity(0.35)
        }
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
