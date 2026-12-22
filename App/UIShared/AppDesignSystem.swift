import SwiftUI
import Observation

enum RootSheet: String, Identifiable {
    case settings
    case power
    var id: String { rawValue }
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

enum AppTheme {
    static let cardRadius: CGFloat = 20
    static let tileRadius: CGFloat = 14
    static let ipadMaxWidth: CGFloat = 860

    static let sleepGradient = LinearGradient(
        colors: [Color.indigo.opacity(0.18), Color.purple.opacity(0.06)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let activityGradient = LinearGradient(
        colors: [Color.orange.opacity(0.18), Color.pink.opacity(0.06)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let trendsGradient = LinearGradient(
        colors: [Color.teal.opacity(0.18), Color.mint.opacity(0.06)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let liveGradient = LinearGradient(
        colors: [Color.red.opacity(0.16), Color.orange.opacity(0.05)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let coachGradient = LinearGradient(
        colors: [Color.indigo.opacity(0.18), Color.purple.opacity(0.08)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Unified Card Modifiers

struct AppCardModifier: ViewModifier {
    var accent: Color? = nil
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                    .stroke(
                        accent.map { $0.opacity(0.24) } ?? Color.primary.opacity(0.06),
                        lineWidth: 1
                    )
            )
    }
}

struct AppHeroCardModifier: ViewModifier {
    let gradient: LinearGradient
    let accent: Color
    var padding: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                    RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                        .fill(gradient)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                    .stroke(accent.opacity(0.26), lineWidth: 1)
            )
    }
}

extension View {
    func appCard(accent: Color? = nil, padding: CGFloat = 16) -> some View {
        modifier(AppCardModifier(accent: accent, padding: padding))
    }

    func appHeroCard(gradient: LinearGradient, accent: Color, padding: CGFloat = 18) -> some View {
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

            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            if let sub = subtitle, !sub.isEmpty {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(
            Color(.tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous)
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
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.14), in: Capsule())
    }
}

/// Compact Polar H10 status + Settings toolbar controls shared across all 5 primary tabs.
struct AppToolbarUtilities: ToolbarContent {
    private let engine = AppEngine.shared
    private let router = AppRouter.shared

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                if engine.connection == .connected {
                    router.showPowerSheet = true
                } else if !engine.connection.isActiveOrBusy {
                    engine.connect()
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(engine.connection.color)
                        .frame(width: 8, height: 8)

                    if let hr = engine.heartRate, engine.connection == .connected {
                        Text("\(hr) bpm")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                    } else {
                        Text(engine.connection == .connected ? "H10" : "Verbinden")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(engine.connection == .connected ? .primary : .secondary)
                    }

                    if let pct = engine.preciseBatteryPercent ?? engine.batteryLevel.map(Double.init),
                       engine.connection == .connected {
                        Text("· \(Int(pct.rounded()))%")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(pct < 25 ? .red : .secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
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
            }
            .accessibilityLabel("Einstellungen")
        }
    }
}
