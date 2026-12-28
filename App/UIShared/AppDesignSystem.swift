import SwiftUI
import Observation

enum RootSheet: String, Identifiable {
    case settings
    case power
    var id: String { rawValue }
}

enum AppDesignTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case classic
    case clinicalOLED
    case nordicCalm

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classic: return "Klassisch (Standard)"
        case .clinicalOLED: return "Klinisch-Präzise (OLED Studio)"
        case .nordicCalm: return "Nordic Calm (Warm & Organisch)"
        }
    }

    var shortDescription: String {
        switch self {
        case .classic:
            return "Das bisherige iOS-Design mit klaren Karten und kräftigen Akzenten."
        case .clinicalOLED:
            return "Tiefschwarzer OLED-Kontrast, scharfe Linien & Cyan/Smaragd-Akzente – ideal für EKG, HRV und Datenanalyse."
        case .nordicCalm:
            return "Sanfte, augenschonende Sand- & Salbei-Töne mit weicheren Formen – ideal für Schlaf & Erholung."
        }
    }

    var previewColors: [Color] {
        switch self {
        case .classic:
            return [.indigo, .orange, .red, .teal]
        case .clinicalOLED:
            return [.black, .cyan, .mint, .yellow]
        case .nordicCalm:
            return [Color(red: 0.72, green: 0.62, blue: 0.50), Color(red: 0.36, green: 0.64, blue: 0.54), Color(red: 0.85, green: 0.48, blue: 0.32), Color(red: 0.52, green: 0.48, blue: 0.68)]
        }
    }
}

@MainActor
@Observable
final class AppThemeManager {
    static let shared = AppThemeManager()

    private let key = "h10.designTheme"

    var theme: AppDesignTheme {
        didSet {
            guard theme != oldValue else { return }
            UserDefaults.standard.set(theme.rawValue, forKey: key)
        }
    }

    private init() {
        if let raw = UserDefaults.standard.string(forKey: key),
           let loaded = AppDesignTheme(rawValue: raw) {
            self.theme = loaded
        } else {
            self.theme = .classic
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch theme {
        case .classic, .nordicCalm: return nil
        case .clinicalOLED: return .dark
        }
    }

    var accentTint: Color {
        switch theme {
        case .classic: return .indigo
        case .clinicalOLED: return .cyan
        case .nordicCalm: return Color(red: 0.28, green: 0.58, blue: 0.48)
        }
    }

    var cardRadius: CGFloat {
        switch theme {
        case .classic: return 20
        case .clinicalOLED: return 13
        case .nordicCalm: return 24
        }
    }

    var tileRadius: CGFloat {
        switch theme {
        case .classic: return 14
        case .clinicalOLED: return 10
        case .nordicCalm: return 18
        }
    }

    var screenBackground: Color {
        switch theme {
        case .classic:
            return Color(.systemGroupedBackground)
        case .clinicalOLED:
            return Color.black
        case .nordicCalm:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.09, green: 0.09, blue: 0.08, alpha: 1.0)
                    : UIColor(red: 0.96, green: 0.94, blue: 0.91, alpha: 1.0)
            })
        }
    }

    var cardBackground: Color {
        switch theme {
        case .classic:
            return Color(.secondarySystemGroupedBackground)
        case .clinicalOLED:
            return Color(red: 0.07, green: 0.09, blue: 0.12)
        case .nordicCalm:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.14, green: 0.14, blue: 0.125, alpha: 1.0)
                    : UIColor(red: 0.995, green: 0.99, blue: 0.975, alpha: 1.0)
            })
        }
    }

    var tileBackground: Color {
        switch theme {
        case .classic:
            return Color(.tertiarySystemGroupedBackground)
        case .clinicalOLED:
            return Color(red: 0.11, green: 0.14, blue: 0.18)
        case .nordicCalm:
            return Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(red: 0.18, green: 0.175, blue: 0.16, alpha: 1.0)
                    : UIColor(red: 0.945, green: 0.925, blue: 0.895, alpha: 1.0)
            })
        }
    }

    func cardStroke(accent: Color?) -> Color {
        switch theme {
        case .classic:
            return accent.map { $0.opacity(0.24) } ?? Color.primary.opacity(0.06)
        case .clinicalOLED:
            return accent.map { $0.opacity(0.45) } ?? Color.cyan.opacity(0.18)
        case .nordicCalm:
            return accent.map { $0.opacity(0.22) } ?? Color(red: 0.55, green: 0.48, blue: 0.40).opacity(0.16)
        }
    }

    var cardStrokeWidth: CGFloat {
        theme == .clinicalOLED ? 1.15 : 1.0
    }
}

/// Central UI router for top-level navigation and universal Settings / Sensor Power sheets.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()

    var selectedTab: AppTab = .sleep
    var activeSheet: RootSheet?

    var showSettings: Bool {
        get { activeSheet == .settings }
        set {
            if newValue {
                activeSheet = .settings
            } else if activeSheet == .settings {
                activeSheet = nil
            }
        }
    }

    var showPowerSheet: Bool {
        get { activeSheet == .power }
        set {
            if newValue {
                activeSheet = .power
            } else if activeSheet == .power {
                activeSheet = nil
            }
        }
    }

    private init() {}
}

@MainActor
enum AppSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
}

@MainActor
enum AppTheme {
    static var cardRadius: CGFloat { AppThemeManager.shared.cardRadius }
    static var tileRadius: CGFloat { AppThemeManager.shared.tileRadius }
    static var screenBackground: Color { AppThemeManager.shared.screenBackground }
    static var cardBackground: Color { AppThemeManager.shared.cardBackground }
    static var tileBackground: Color { AppThemeManager.shared.tileBackground }
    static let ipadMaxWidth: CGFloat = 860

    static var sleepGradient: LinearGradient {
        switch AppThemeManager.shared.theme {
        case .classic:
            return LinearGradient(colors: [Color.indigo.opacity(0.18), Color.purple.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .clinicalOLED:
            return LinearGradient(colors: [Color.cyan.opacity(0.16), Color.blue.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .nordicCalm:
            return LinearGradient(colors: [Color(red: 0.45, green: 0.48, blue: 0.68).opacity(0.20), Color(red: 0.36, green: 0.64, blue: 0.54).opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    static var activityGradient: LinearGradient {
        switch AppThemeManager.shared.theme {
        case .classic:
            return LinearGradient(colors: [Color.orange.opacity(0.18), Color.pink.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .clinicalOLED:
            return LinearGradient(colors: [Color.yellow.opacity(0.14), Color.orange.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .nordicCalm:
            return LinearGradient(colors: [Color(red: 0.85, green: 0.48, blue: 0.32).opacity(0.20), Color(red: 0.78, green: 0.64, blue: 0.42).opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    static var trendsGradient: LinearGradient {
        switch AppThemeManager.shared.theme {
        case .classic:
            return LinearGradient(colors: [Color.teal.opacity(0.18), Color.mint.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .clinicalOLED:
            return LinearGradient(colors: [Color.mint.opacity(0.16), Color.cyan.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .nordicCalm:
            return LinearGradient(colors: [Color(red: 0.32, green: 0.62, blue: 0.52).opacity(0.20), Color(red: 0.56, green: 0.68, blue: 0.54).opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    static var liveGradient: LinearGradient {
        switch AppThemeManager.shared.theme {
        case .classic:
            return LinearGradient(colors: [Color.red.opacity(0.16), Color.orange.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .clinicalOLED:
            return LinearGradient(colors: [Color.cyan.opacity(0.15), Color.red.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .nordicCalm:
            return LinearGradient(colors: [Color(red: 0.78, green: 0.38, blue: 0.34).opacity(0.18), Color(red: 0.85, green: 0.60, blue: 0.40).opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    static var coachGradient: LinearGradient {
        switch AppThemeManager.shared.theme {
        case .classic:
            return LinearGradient(colors: [Color.indigo.opacity(0.18), Color.purple.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .clinicalOLED:
            return LinearGradient(colors: [Color.cyan.opacity(0.18), Color.mint.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .nordicCalm:
            return LinearGradient(colors: [Color(red: 0.36, green: 0.60, blue: 0.54).opacity(0.20), Color(red: 0.55, green: 0.50, blue: 0.65).opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - Unified Card Modifiers

struct AppCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private let themeManager = AppThemeManager.shared
    var accent: Color? = nil
    var padding: CGFloat = AppSpacing.lg

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark || themeManager.theme == .clinicalOLED
        content
            .padding(padding)
            .background(
                themeManager.cardBackground,
                in: RoundedRectangle(cornerRadius: themeManager.cardRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: themeManager.cardRadius, style: .continuous)
                    .stroke(
                        isDark ? themeManager.cardStroke(accent: accent) : (accent.map { $0.opacity(0.22) } ?? Color.primary.opacity(0.05)),
                        lineWidth: isDark ? themeManager.cardStrokeWidth : 0.6
                    )
            )
            .shadow(color: isDark ? .clear : Color.black.opacity(0.04), radius: 8, y: 2)
    }
}

struct AppHeroCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private let themeManager = AppThemeManager.shared
    let gradient: LinearGradient
    let accent: Color
    var padding: CGFloat = AppSpacing.xl

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark || themeManager.theme == .clinicalOLED
        content
            .padding(padding)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: themeManager.cardRadius, style: .continuous)
                        .fill(themeManager.cardBackground)
                    RoundedRectangle(cornerRadius: themeManager.cardRadius, style: .continuous)
                        .fill(gradient)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: themeManager.cardRadius, style: .continuous)
                    .stroke(
                        isDark ? themeManager.cardStroke(accent: accent) : accent.opacity(0.22),
                        lineWidth: isDark ? themeManager.cardStrokeWidth : 0.7
                    )
            )
            .shadow(color: isDark ? .clear : Color.black.opacity(0.05), radius: 10, y: 3)
    }
}

extension View {
    func appCard(accent: Color? = nil, padding: CGFloat = AppSpacing.lg) -> some View {
        modifier(AppCardModifier(accent: accent, padding: padding))
    }

    func appHeroCard(gradient: LinearGradient, accent: Color, padding: CGFloat = AppSpacing.xl) -> some View {
        modifier(AppHeroCardModifier(gradient: gradient, accent: accent, padding: padding))
    }

    /// Keeps wide iPad screens balanced and readable while staying full-width on iPhone.
    func ipadReadableContainer(maxWidth: CGFloat = AppTheme.ipadMaxWidth) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Shared Visual Components

struct AppSectionHeader: View {
    let title: String
    let icon: String
    let color: Color
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                if let sub = subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
        }
    }
}

struct AppMetricTile: View {
    private let themeManager = AppThemeManager.shared
    let title: String
    let value: String
    let icon: String
    let color: Color
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            if let sub = subtitle, !sub.isEmpty {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.md)
        .background(
            themeManager.tileBackground,
            in: RoundedRectangle(cornerRadius: themeManager.tileRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: themeManager.tileRadius, style: .continuous)
                .stroke(themeManager.theme == .clinicalOLED ? Color.cyan.opacity(0.12) : Color.clear, lineWidth: 0.75)
        )
    }
}

struct AppBadgePill: View {
    let text: String
    var icon: String? = nil
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
            }
            Text(text)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, AppSpacing.xs)
        .background(color.opacity(0.14), in: Capsule())
    }
}

/// Compact Polar H10 status + Settings toolbar controls shared across all 5 primary tabs.
struct AppToolbarUtilities: ToolbarContent {
    private let engine = AppEngine.shared
    private let router = AppRouter.shared
    private let themeManager = AppThemeManager.shared

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                if engine.connection == .connected {
                    router.showPowerSheet = true
                } else if !engine.connection.isActiveOrBusy {
                    engine.connect()
                }
            } label: {
                let isBusyConnecting = engine.connection == .scanning || engine.connection == .connecting || engine.connection == .reconnecting
                HStack(spacing: AppSpacing.xs + 2) {
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 8, height: 8)
                        .symbolEffect(.pulse, isActive: isBusyConnecting)

                    if let hr = engine.heartRate, engine.connection == .connected {
                        Text("\(hr) bpm")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text(engine.connection == .connected ? "H10" : "Verbinden")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(engine.connection == .connected ? .primary : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    if let pct = engine.preciseBatteryPercent ?? engine.batteryLevel.map(Double.init),
                       engine.connection == .connected {
                        HStack(spacing: 2) {
                            Image(systemName: UIStyle.batteryIconName(for: Int(pct.rounded())))
                                .font(.caption2)
                            Text("\(Int(pct.rounded()))%")
                                .font(.footnote.weight(.medium).monospacedDigit())
                        }
                        .foregroundStyle(pct < 25 ? .red : .secondary)
                        .lineLimit(1)
                    }
                }
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, 6)
                .frame(minHeight: 36)
                .background(themeManager.tileBackground, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Polar H10 Status")
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                router.showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.body.weight(.medium))
                    .frame(minWidth: 36, minHeight: 36)
            }
            .accessibilityLabel("Einstellungen")
        }
    }
}

/// Inline page header placed inside a tab's `ScrollView` so the H10 status pill,
/// Settings gear, and large title all scroll cleanly away when scrolling down
/// (instead of staying pinned at the top edge).
struct AppInlinePageHeader: View {
    let title: String
    var onNewChat: (() -> Void)? = nil
    var newChatDisabled: Bool = false

    private let engine = AppEngine.shared
    private let router = AppRouter.shared
    private let themeManager = AppThemeManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    if engine.connection == .connected {
                        router.showPowerSheet = true
                    } else if !engine.connection.isActiveOrBusy {
                        engine.connect()
                    }
                } label: {
                    let isBusyConnecting = engine.connection == .scanning || engine.connection == .connecting || engine.connection == .reconnecting
                    HStack(spacing: AppSpacing.xs + 2) {
                        Circle()
                            .fill(engine.connection.color)
                            .frame(width: 8, height: 8)
                            .symbolEffect(.pulse, isActive: isBusyConnecting)

                        if let hr = engine.heartRate, engine.connection == .connected {
                            Text("\(hr) bpm")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .contentTransition(.numericText())
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        } else {
                            Text(engine.connection == .connected ? "H10" : "Verbinden")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(engine.connection == .connected ? .primary : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        if let pct = engine.preciseBatteryPercent ?? engine.batteryLevel.map(Double.init),
                           engine.connection == .connected {
                            HStack(spacing: 2) {
                                Image(systemName: UIStyle.batteryIconName(for: Int(pct.rounded())))
                                    .font(.caption2)
                                Text("\(Int(pct.rounded()))%")
                                    .font(.footnote.weight(.medium).monospacedDigit())
                            }
                            .foregroundStyle(pct < 25 ? .red : .secondary)
                            .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, AppSpacing.md)
                    .padding(.vertical, 6)
                    .frame(minHeight: 36)
                    .background(themeManager.tileBackground, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Polar H10 Status")

                Spacer()

                if let onNewChat {
                    Button(action: onNewChat) {
                        Image(systemName: "square.and.pencil")
                            .font(.body.weight(.medium))
                            .frame(minWidth: 36, minHeight: 36)
                    }
                    .disabled(newChatDisabled)
                    .accessibilityLabel("Neuer Chat")
                }

                Button {
                    router.showSettings = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.body.weight(.medium))
                        .frame(minWidth: 36, minHeight: 36)
                }
                .accessibilityLabel("Einstellungen")
            }

            Text(title)
                .font(.largeTitle.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, 2)
    }
}
