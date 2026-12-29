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
    @State private var currentWindowScene: UIWindowScene?
    @State private var isPressingToExit: Bool = false
    @State private var exitHoldProgress: CGFloat = 0.0
    @State private var exitHapticTrigger: Int = 0
    @State private var showExitHint: Bool = false

    let onRequestFinishNight: () -> Void

    var body: some View {
        let externalLampOnly = SmartLightController.shared.isEnabled && !SmartLightController.shared.config.alsoUseScreenSunrise
        let fade = (engine.smartAlarmConfig.sunriseEnabled && !externalLampOnly) ? engine.smartAlarmFadeProgress : 0.0
        let isBright = fade > 0.78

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

                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .stroke(isBright ? Color.black.opacity(0.20) : Color.white.opacity(0.22), lineWidth: 2.5)
                                .frame(width: 24, height: 24)
                            Circle()
                                .trim(from: 0, to: exitHoldProgress)
                                .stroke(isBright ? Color.black.opacity(0.75) : Color.orange, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .frame(width: 24, height: 24)
                            Image(systemName: "xmark")
                                .font(.caption2.bold())
                                .foregroundStyle(isBright ? Color.black.opacity(0.75) : Color.white.opacity(0.65))
                        }
                        Text(isPressingToExit ? "Halten…" : (showExitHint ? "1 Sek. halten" : "Halten"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isBright ? Color.black.opacity(0.65) : Color.white.opacity(0.45))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) { showExitHint = true }
                    }
                    .onLongPressGesture(minimumDuration: 1.0, maximumDistance: 36, pressing: { pressing in
                        isPressingToExit = pressing
                        if pressing {
                            showExitHint = false
                            withAnimation(.linear(duration: 1.0)) {
                                exitHoldProgress = 1.0
                            }
                        } else {
                            withAnimation(.easeOut(duration: 0.2)) {
                                exitHoldProgress = 0.0
                            }
                        }
                    }, perform: {
                        exitHapticTrigger += 1
                        if engine.isSmartAlarmDemoActive {
                            engine.stopSmartAlarmDemo()
                        }
                        dismiss()
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Nachttisch-Modus beenden")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Nachttisch-Modus beenden") {
                        exitHapticTrigger += 1
                        if engine.isSmartAlarmDemoActive {
                            engine.stopSmartAlarmDemo()
                        }
                        dismiss()
                    }
                    .sensoryFeedback(.success, trigger: exitHapticTrigger)
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                Spacer()

                // Large bedside clock
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    Text(AppFormatters.time(context.date))
                        .font(.system(size: 92, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 16)
                        .foregroundStyle(isBright ? Color.black.opacity(0.88) : Color.white.opacity(engine.isSmartAlarmRinging ? 0.95 : 0.65))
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
            captureScreenBrightnessIfNeeded()
            applyBrightness(for: fade)
        }
        .onChange(of: fade) { _, newFade in
            if scenePhase == .active {
                applyBrightness(for: newFade)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            // Atomically restore original brightness when leaving foreground so device is never stuck at 0% black screen.
            if newPhase == .active {
                captureScreenBrightnessIfNeeded()
                applyBrightness(for: fade)
            } else {
                restoreScreenBrightnessAtomically()
            }
        }
        .onDisappear {
            exitHoldTask?.cancel()
            exitHoldTask = nil
            UIApplication.shared.isIdleTimerDisabled = false
            restoreScreenBrightnessAtomically()
            if engine.isSmartAlarmDemoActive {
                engine.stopSmartAlarmDemo()
            }
        }
    }

    private func activeWindowScene() -> UIWindowScene? {
        if let scene = currentWindowScene, scene.activationState != .unattached {
            return scene
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let chosen = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first
        currentWindowScene = chosen
        return chosen
    }

    private func captureScreenBrightnessIfNeeded() {
        guard originalBrightness == nil, let screen = activeWindowScene()?.screen else { return }
        originalBrightness = screen.brightness
    }

    private func restoreScreenBrightnessAtomically() {
        guard let orig = originalBrightness else { return }
        originalBrightness = nil
        if let screen = activeWindowScene()?.screen {
            screen.brightness = orig
        }
    }

    private func applyBrightness(for fadeProgress: Double) {
        guard let screen = activeWindowScene()?.screen else { return }
        let externalLampOnly = SmartLightController.shared.isEnabled && !SmartLightController.shared.config.alsoUseScreenSunrise
        if engine.smartAlarmConfig.sunriseEnabled && !externalLampOnly {
            // 0% brightness overnight (black LCD), ramping smoothly up to 95% on sunrise wake
            let p = min(1.0, max(0.0, fadeProgress))
            screen.brightness = CGFloat(p * 0.95)
        } else {
            screen.brightness = 0.0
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
                Label("Schlummert bis \(AppFormatters.time(until))", systemImage: "zzz")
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
                "Weckfenster \(AppFormatters.time(winStart)) – \(AppFormatters.time(target))",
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
        // Warmer sunrise color curve: 0.0 = pure black → 0.35 = deep red → 0.70 = amber → 1.0 = warm gold
        let topColor: Color
        let botColor: Color
        if p <= 0.35 {
            let t = p / 0.35
            topColor = Color(red: t * 0.24, green: t * 0.02, blue: t * 0.01)
            botColor = Color(red: t * 0.48, green: t * 0.06, blue: t * 0.02)
        } else if p <= 0.70 {
            let t = (p - 0.35) / 0.35
            topColor = Color(red: 0.24 + t * 0.44, green: 0.02 + t * 0.28, blue: 0.01 + t * 0.04)
            botColor = Color(red: 0.48 + t * 0.40, green: 0.06 + t * 0.42, blue: 0.02 + t * 0.06)
        } else {
            let t = (p - 0.70) / 0.30
            topColor = Color(red: 0.68 + t * 0.28, green: 0.30 + t * 0.44, blue: 0.05 + t * 0.24)
            botColor = Color(red: 0.88 + t * 0.11, green: 0.48 + t * 0.36, blue: 0.08 + t * 0.30)
        }

        return LinearGradient(
            colors: [topColor, botColor],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
