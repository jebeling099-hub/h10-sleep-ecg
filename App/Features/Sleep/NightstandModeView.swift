import SwiftUI
import UIKit
import H10Analysis

/// Fullscreen dark nightstand display for iPad/iPhone next to the bed.
/// Supports gradual warm sunrise lighting synchronized with the Smart Alarm fade-in,
/// large drowsy-safe Wake / Smart Snooze controls, and subtle live H10 status.
struct NightstandModeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var engine = AppEngine.shared
    @State private var originalBrightness: CGFloat?

    let onRequestFinishNight: () -> Void

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        let externalLampOnly = SmartLightController.shared.isEnabled && !SmartLightController.shared.config.alsoUseScreenSunrise
        let fade = (engine.smartAlarmConfig.sunriseEnabled && !externalLampOnly) ? engine.smartAlarmFadeProgress : 0.0
        let isBright = fade > 0.55

        ZStack {
            sunriseBackground(progress: fade)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 1.0), value: fade)

            VStack(spacing: 24) {
                // Top bar
                HStack {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(engine.connection.color)
                            .frame(width: 9, height: 9)
                        if let hr = engine.heartRate {
                            Label("\(hr) bpm", systemImage: "heart.fill")
                                .font(.subheadline.monospacedDigit())
                        } else {
                            Text(engine.connection.displayName)
                                .font(.subheadline)
                        }
                    }
                    .foregroundStyle(isBright ? Color.black.opacity(0.65) : Color.white.opacity(0.45))

                    Spacer()

                    Button {
                        if engine.isSmartAlarmDemoActive {
                            engine.stopSmartAlarmDemo()
                        }
                        dismiss()
                    } label: {
                        Label("Schließen", systemImage: "xmark.circle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isBright ? Color.black.opacity(0.65) : Color.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                Spacer()

                // Large bedside clock
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    Text(Self.clockFormatter.string(from: context.date))
                        .font(.system(size: 88, weight: .thin, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isBright ? Color.black.opacity(0.88) : Color.white.opacity(engine.isSmartAlarmRinging ? 0.95 : 0.55))
                }

                // Alarm status / window info
                alarmStatusLabel(isBright: isBright)

                Spacer()

                // Action controls
                if engine.isSmartAlarmDemoActive {
                    VStack(spacing: 14) {
                        Label("Wecker-Test (Sonnenaufgang 0 % → 95 %)", systemImage: "sun.max.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                (isBright ? Color.black.opacity(0.12) : Color.orange.opacity(0.25)),
                                in: Capsule()
                            )
                            .foregroundStyle(isBright ? .black : .orange)

                        Button {
                            engine.stopSmartAlarmDemo()
                            dismiss()
                        } label: {
                            Label("Test beenden", systemImage: "checkmark.circle.fill")
                                .font(.title3.bold())
                                .frame(maxWidth: 420)
                                .padding(.vertical, 16)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 32)
                } else if engine.isSmartAlarmRinging {
                    VStack(spacing: 14) {
                        if let reason = engine.smartAlarmTriggerReason {
                            Label(reason.displayName, systemImage: "sun.horizon.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(
                                    (isBright ? Color.black.opacity(0.12) : Color.orange.opacity(0.25)),
                                    in: Capsule()
                                )
                                .foregroundStyle(isBright ? .black : .orange)
                        }

                        Button {
                            // Dismiss Nightstand immediately so screen brightness restores & SleepView shows analysis progress
                            onRequestFinishNight()
                            dismiss()
                        } label: {
                            Label("Wach – Nacht jetzt auswerten", systemImage: "sun.max.fill")
                                .font(.title3.bold())
                                .frame(maxWidth: 420)
                                .padding(.vertical, 16)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)

                        Button {
                            engine.snoozeSmartAlarm()
                        } label: {
                            VStack(spacing: 2) {
                                Text("Schlummern (\(engine.smartAlarmConfig.snoozeMinutes) Min.)")
                                    .font(.headline)
                                if engine.smartAlarmConfig.smartSnoozeEnabled {
                                    Text("Smart-Snooze überwacht deinen Puls")
                                        .font(.caption2)
                                        .opacity(0.8)
                                }
                            }
                            .frame(maxWidth: 420)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(isBright ? .black : .white)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 32)
                } else if engine.isSmartAlarmSnoozing {
                    VStack(spacing: 12) {
                        Button {
                            // Dismiss Nightstand immediately so screen brightness restores & SleepView shows analysis progress
                            onRequestFinishNight()
                            dismiss()
                        } label: {
                            Label("Doch aufstehen & Nacht auswerten", systemImage: "sun.max.fill")
                                .font(.headline)
                                .frame(maxWidth: 380)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 32)
                } else {
                    Text("Nachttisch-Modus · Bildschirm bleibt sanft gedimmt")
                        .font(.caption)
                        .foregroundStyle(isBright ? Color.black.opacity(0.5) : Color.white.opacity(0.30))
                        .padding(.bottom, 28)
                }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            originalBrightness = UIScreen.main.brightness
            applyBrightness(for: fade)
        }
        .onChange(of: fade) { _, newFade in
            if scenePhase == .active {
                applyBrightness(for: newFade)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Restore original brightness when leaving the app so device is never stuck at 0% black screen,
            // and clear cached brightness so external brightness adjustments are respected upon return.
            if newPhase == .active {
                if originalBrightness == nil {
                    originalBrightness = UIScreen.main.brightness
                }
                applyBrightness(for: fade)
            } else if let orig = originalBrightness {
                UIScreen.main.brightness = orig
                originalBrightness = nil
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let orig = originalBrightness {
                UIScreen.main.brightness = orig
                originalBrightness = nil
            }
            if engine.isSmartAlarmDemoActive {
                engine.stopSmartAlarmDemo()
            }
        }
    }

    private func applyBrightness(for fadeProgress: Double) {
        let externalLampOnly = SmartLightController.shared.isEnabled && !SmartLightController.shared.config.alsoUseScreenSunrise
        if engine.smartAlarmConfig.sunriseEnabled && !externalLampOnly {
            // 0% brightness overnight (black LCD), ramping smoothly up to 95% on sunrise wake
            let p = min(1.0, max(0.0, fadeProgress))
            UIScreen.main.brightness = CGFloat(p * 0.95)
        } else {
            UIScreen.main.brightness = 0.0
        }
    }

    @ViewBuilder
    private func alarmStatusLabel(isBright: Bool) -> some View {
        let secondaryColor = isBright ? Color.black.opacity(0.65) : Color.white.opacity(0.45)

        if engine.isSmartAlarmRinging {
            let pct = Int((engine.smartAlarmFadeProgress * 100.0).rounded())
            if engine.smartAlarmConfig.sunriseEnabled && !engine.smartAlarmSoundActive {
                Text("Sonnenaufgang (lautlos · Licht \(pct) %)")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isBright ? Color.black.opacity(0.85) : Color.orange)
            } else {
                Text(engine.smartAlarmConfig.sunriseEnabled ? "Sanfter Wecker aktiv (Licht \(pct) %)" : "Sanfter Wecker aktiv")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isBright ? Color.black.opacity(0.85) : Color.orange)
            }
        } else if engine.isSmartAlarmSnoozing, let until = engine.smartAlarmSnoozeUntil {
            VStack(spacing: 4) {
                Label("Schlummert bis \(Self.clockFormatter.string(from: until))", systemImage: "zzz")
                    .font(.headline)
                    .foregroundStyle(.orange)
                if engine.smartAlarmConfig.smartSnoozeEnabled {
                    Text("Weckt früher, falls dein Puls wieder tief abfällt")
                        .font(.caption)
                        .foregroundStyle(secondaryColor)
                }
            }
        } else if engine.isSmartAlarmArmed, let target = engine.smartAlarmTargetDate {
            let winStart = target.addingTimeInterval(-Double(engine.smartAlarmConfig.windowMinutes) * 60.0)
            Label(
                "Weckfenster \(Self.clockFormatter.string(from: winStart)) – \(Self.clockFormatter.string(from: target))",
                systemImage: "alarm"
            )
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(secondaryColor)
        } else {
            Label("Schlafaufzeichnung läuft", systemImage: "moon.zzz.fill")
                .font(.subheadline)
                .foregroundStyle(secondaryColor)
        }
    }

    private func sunriseBackground(progress: Double) -> some View {
        let p = min(1.0, max(0.0, progress))
        // 0.0 = pure black, 0.45 = deep warm amber, 1.0 = soft golden sunrise
        let topR = p < 0.5 ? (p * 2.0) * 0.35 : 0.35 + ((p - 0.5) * 2.0) * 0.55
        let topG = p < 0.5 ? (p * 2.0) * 0.12 : 0.12 + ((p - 0.5) * 2.0) * 0.58
        let topB = p < 0.5 ? (p * 2.0) * 0.04 : 0.04 + ((p - 0.5) * 2.0) * 0.34

        let botR = p < 0.5 ? (p * 2.0) * 0.62 : 0.62 + ((p - 0.5) * 2.0) * 0.36
        let botG = p < 0.5 ? (p * 2.0) * 0.24 : 0.24 + ((p - 0.5) * 2.0) * 0.60
        let botB = p < 0.5 ? (p * 2.0) * 0.05 : 0.05 + ((p - 0.5) * 2.0) * 0.44

        return LinearGradient(
            colors: [
                Color(red: topR, green: topG, blue: topB),
                Color(red: botR, green: botG, blue: botB)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
