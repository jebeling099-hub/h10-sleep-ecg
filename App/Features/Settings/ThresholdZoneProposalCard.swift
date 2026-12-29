import SwiftUI
import H10Analysis

/// Calm opt-in card presenting a direct before/after comparison of all 5 HR zones
/// when a valid DFA-α1 threshold test yields plausible LT1 & LT2 values.
struct ThresholdZoneProposalCard: View {
    let proposal: ThresholdZoneProposal
    let currentConfig: HRZoneConfiguration
    let onAccept: () -> Void
    let onDecline: () -> Void

    @State private var hapticAccept = 0
    @State private var hapticDecline = 0

    private var proposedConfig: HRZoneConfiguration {
        var next = currentConfig
        next.mode = .physiologicalLT
        next.physiologicalAnchors = proposal.anchors
        return next
    }

    var body: some View {
        let artPct = String(format: "%.1f %%", proposal.avgArtifactFraction * 100.0)
            .replacingOccurrences(of: ".", with: ",")
        let r2Str = String(format: "%.2f", proposal.rSquared)
            .replacingOccurrences(of: ".", with: ",")

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "waveform.path.ecg.rectangle.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Neuer Zonen-Vorschlag (LT1/LT2)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("LT1 \(proposal.anchors.lt1BPM) · LT2 \(proposal.anchors.lt2BPM) bpm · \(AppFormatters.shortDate(proposal.anchors.testDate))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("Qualität: R² = \(r2Str) · Artefakte \(artPct) · \(proposal.sampleCount) Punkte")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            VStack(spacing: 6) {
                HStack {
                    Text("Zone")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Aktuell")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 78, alignment: .trailing)
                    Image(systemName: "arrow.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text("Neu (LT1/2)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .frame(width: 82, alignment: .trailing)
                }

                Divider()

                ForEach(HeartRateZone.allCases) { zone in
                    let oldRange = zone.bpmRange(configuration: currentConfig)
                    let newRange = zone.bpmRange(configuration: proposedConfig)
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(zone.color)
                                .frame(width: 7, height: 7)
                            Text(zone.shortName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(zone.color)
                        }
                        Spacer(minLength: 4)
                        Text("\(oldRange.lowerBound)–\(oldRange.upperBound)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(width: 78, alignment: .trailing)
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text("\(newRange.lowerBound)–\(newRange.upperBound) bpm")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(oldRange == newRange ? Color.secondary : Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .frame(width: 82, alignment: .trailing)
                    }
                }
            }
            .padding(10)
            .background(AppTheme.tileBackground, in: RoundedRectangle(cornerRadius: AppTheme.tileRadius, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    hapticDecline += 1
                    onDecline()
                } label: {
                    Text("Ablehnen")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .sensoryFeedback(.selection, trigger: hapticDecline)

                Button {
                    hapticAccept += 1
                    onAccept()
                } label: {
                    Label("Zonen übernehmen", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .sensoryFeedback(.success, trigger: hapticAccept)
            }
        }
        .padding(12)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .stroke(Color.green.opacity(0.28), lineWidth: 1)
        )
    }
}
