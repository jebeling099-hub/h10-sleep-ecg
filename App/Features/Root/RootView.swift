import SwiftUI
import SwiftData
import UIKit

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

            // Pure UIKit UIScrollView paging hosting 5 persistent UIHostingControllers:
            // - True 120 Hz ProMotion deceleration with ZERO SwiftUI re-render at the crossing point.
            // - `isDirectionalLockEnabled = true` + Auto Layout frameLayoutGuide ensures every inner
            //   vertical ScrollView (ActivityView, SleepView, Trends, Live, KI-Coach) scrolls freely.
            // - Stacked above `AppBottomTabBar` (instead of `.ignoresSafeArea`) so the bottom of every
            //   page is always 100% visible and never overlapped by the tab bar.
            HorizontalTabPager(selectedTab: $router.selectedTab, modelContainer: engine.modelContainer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .sheet(item: activeSheetBinding) { sheet in
                    switch sheet {
                    case .settings:
                        SettingsView(isPresentedInSheet: true)
                    case .power:
                        SensorPowerSheet()
                    }
                }

            AppBottomTabBar(
                activeTab: router.selectedTab,
                onSelect: { tab in
                    guard router.selectedTab != tab else { return }
                    router.selectedTab = tab
                }
            )
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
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

// MARK: - UIKit 120 Hz Horizontal Tab Pager

private struct HorizontalTabPager: UIViewControllerRepresentable {
    @Binding var selectedTab: AppTab
    let modelContainer: ModelContainer

    func makeUIViewController(context: Context) -> TabPagerViewController {
        let vc = TabPagerViewController(modelContainer: modelContainer, initialTab: selectedTab)
        vc.onTabChanged = { newTab in
            if selectedTab != newTab {
                selectedTab = newTab
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: TabPagerViewController, context: Context) {
        uiViewController.onTabChanged = { newTab in
            if selectedTab != newTab {
                selectedTab = newTab
            }
        }
        uiViewController.scrollTo(tab: selectedTab, animated: true)
    }
}

private final class TabPagerViewController: UIViewController, UIScrollViewDelegate {
    private let modelContainer: ModelContainer
    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private var pages: [UIHostingController<AnyView>] = []
    private var currentTab: AppTab
    private var lastLayoutWidth: CGFloat = 0
    var onTabChanged: ((AppTab) -> Void)?

    init(modelContainer: ModelContainer, initialTab: AppTab) {
        self.modelContainer = modelContainer
        self.currentTab = initialTab
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.isPagingEnabled = true
        scrollView.isDirectionalLockEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.bounces = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        contentView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        scrollView.addSubview(contentView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])

        let tabViews: [AnyView] = [
            AnyView(NavigationStack { SleepView() }.modelContainer(modelContainer)),
            AnyView(NavigationStack { ActivityView() }.modelContainer(modelContainer)),
            AnyView(TrendsHubView().modelContainer(modelContainer)),
            AnyView(LiveView().modelContainer(modelContainer)),
            AnyView(AICoachHubView().modelContainer(modelContainer))
        ]

        var previousLeading = contentView.leadingAnchor
        for rootView in tabViews {
            let host = UIHostingController(rootView: rootView)
            host.view.translatesAutoresizingMaskIntoConstraints = false
            host.view.backgroundColor = .clear
            addChild(host)
            contentView.addSubview(host.view)
            host.didMove(toParent: self)

            NSLayoutConstraint.activate([
                host.view.topAnchor.constraint(equalTo: contentView.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                host.view.leadingAnchor.constraint(equalTo: previousLeading),
                host.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
            ])
            previousLeading = host.view.trailingAnchor
            pages.append(host)
        }
        previousLeading.constraint(equalTo: contentView.trailingAnchor).isActive = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = scrollView.bounds.width
        guard width > 0, abs(width - lastLayoutWidth) > 0.5 else { return }
        lastLayoutWidth = width
        let targetX = CGFloat(currentTab.rawValue) * width
        scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
    }

    func scrollTo(tab: AppTab, animated: Bool) {
        guard currentTab != tab else { return }
        currentTab = tab
        let width = scrollView.bounds.width
        guard width > 0 else { return }
        let targetX = CGFloat(tab.rawValue) * width
        if abs(scrollView.contentOffset.x - targetX) > 1.0 {
            scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
        }
    }

    private func commitCurrentPageFromOffset() {
        let width = scrollView.bounds.width
        guard width > 0 else { return }
        let rawIndex = Int((scrollView.contentOffset.x / width).rounded())
        let clamped = max(0, min(AppTab.allCases.count - 1, rawIndex))
        guard let tab = AppTab(rawValue: clamped), tab != currentTab else { return }
        currentTab = tab
        onTabChanged?(tab)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        commitCurrentPageFromOffset()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            commitCurrentPageFromOffset()
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        commitCurrentPageFromOffset()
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
