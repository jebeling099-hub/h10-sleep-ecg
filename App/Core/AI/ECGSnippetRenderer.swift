import Foundation
import UIKit
import H10Analysis

/// Renders an `ECGSnippet` onto authentic 25 mm/s, 10 mm/mV millimeter ECG paper as PNG data
/// for multimodal Gemini Vision analysis (so the AI can visually inspect P-waves, QRS width, and baseline).
enum ECGSnippetRenderer {
    static func renderPNG(snippet: ECGSnippet, maxDurationSeconds: Double = 10.0) -> Data? {
        guard !snippet.samplesUV.isEmpty,
              snippet.sampleRate.isFinite, snippet.sampleRate > 1.0,
              maxDurationSeconds.isFinite, maxDurationSeconds > 0 else { return nil }

        let sr = snippet.sampleRate
        let totalSamples = snippet.samplesUV.count
        let maxSamples = max(1, min(totalSamples, Int(round(maxDurationSeconds * sr))))

        // Center slice around middle of snippet (where the event occurred)
        let startIdx = max(0, (totalSamples - maxSamples) / 2)
        let slice = Array(snippet.samplesUV[startIdx..<(startIdx + maxSamples)])
        let sliceStartTime = snippet.start + Double(startIdx) / sr
        let durationSec = max(1.0, Double(slice.count) / sr)

        // Layout: 1200 x 380 px @1x (crisp, ~40-70 KB PNG)
        let width: CGFloat = 1200
        let height: CGFloat = 380
        let headerH: CGFloat = 34
        let plotRect = CGRect(x: 16, y: headerH, width: width - 32, height: height - headerH - 18)

        // Keep paper calibration at least 6.0 s wide so short snippets (1-3 s) do not over-zoom
        // vertically and flat-clip normal 1.5-2.5 mV QRS complexes sent to Gemini Vision.
        let paperDurationSec = max(durationSec, min(maxDurationSeconds, 6.0))
        let pxPerSec = plotRect.width / CGFloat(paperDurationSec)
        let pxPerMM = pxPerSec / 25.0 // 25 mm/s
        let pxPerMV = pxPerMM * 10.0  // 10 mm/mV

        // Center baseline on median uV
        let sortedUV = slice.sorted()
        let baselineUV = Double(sortedUV[sortedUV.count / 2])
        let midY = plotRect.midY

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext

            // Paper background
            UIColor(red: 1.0, green: 0.985, blue: 0.985, alpha: 1.0).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))

            // Header caption
            let headerAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: UIColor.darkGray
            ]
            let headerText = String(
                format: "Polar H10 · 1-Kanal-EKG · %.1f s · 25 mm/s · 10 mm/mV · %.0f Hz",
                durationSec, sr
            )
            (headerText as NSString).draw(at: CGPoint(x: 16, y: 9), withAttributes: headerAttrs)

            // Clip to plot rect
            cg.saveGState()
            cg.clip(to: plotRect)

            // 1 mm minor grid (0.04 s x 0.1 mV)
            if pxPerMM >= 3.0 {
                cg.setStrokeColor(UIColor(red: 0.96, green: 0.78, blue: 0.78, alpha: 0.55).cgColor)
                cg.setLineWidth(0.6)
                var x = plotRect.minX
                while x <= plotRect.maxX {
                    cg.move(to: CGPoint(x: x, y: plotRect.minY))
                    cg.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                    x += pxPerMM
                }
                var y = midY
                while y >= plotRect.minY {
                    cg.move(to: CGPoint(x: plotRect.minX, y: y))
                    cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                    y -= pxPerMM
                }
                y = midY + pxPerMM
                while y <= plotRect.maxY {
                    cg.move(to: CGPoint(x: plotRect.minX, y: y))
                    cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                    y += pxPerMM
                }
                cg.strokePath()
            }

            // 5 mm major grid (0.20 s x 0.5 mV)
            let majorStep = pxPerMM * 5.0
            if majorStep >= 6.0 {
                cg.setStrokeColor(UIColor(red: 0.90, green: 0.58, blue: 0.58, alpha: 0.80).cgColor)
                cg.setLineWidth(1.1)
                var x = plotRect.minX
                while x <= plotRect.maxX {
                    cg.move(to: CGPoint(x: x, y: plotRect.minY))
                    cg.addLine(to: CGPoint(x: x, y: plotRect.maxY))
                    x += majorStep
                }
                var y = midY
                while y >= plotRect.minY {
                    cg.move(to: CGPoint(x: plotRect.minX, y: y))
                    cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                    y -= majorStep
                }
                y = midY + majorStep
                while y <= plotRect.maxY {
                    cg.move(to: CGPoint(x: plotRect.minX, y: y))
                    cg.addLine(to: CGPoint(x: plotRect.maxX, y: y))
                    y += majorStep
                }
                cg.strokePath()
            }

            // ECG waveform
            cg.setStrokeColor(UIColor(red: 0.08, green: 0.08, blue: 0.12, alpha: 1.0).cgColor)
            cg.setLineWidth(1.8)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)

            for i in 0..<slice.count {
                let x = plotRect.minX + CGFloat(Double(i) / sr) * pxPerSec
                let mV = (Double(slice[i]) - baselineUV) / 1000.0
                let y = midY - CGFloat(mV) * pxPerMV
                let clampedY = max(plotRect.minY + 2, min(plotRect.maxY - 2, y))
                if i == 0 {
                    cg.move(to: CGPoint(x: x, y: clampedY))
                } else {
                    cg.addLine(to: CGPoint(x: x, y: clampedY))
                }
            }
            cg.strokePath()

            // Beat markers & RR labels
            let sliceEndTime = sliceStartTime + durationSec
            let visibleBeats = snippet.beats
                .filter { $0.t >= sliceStartTime && $0.t <= sliceEndTime }
                .sorted { $0.t < $1.t }
            let rrAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: UIColor(red: 0.2, green: 0.2, blue: 0.35, alpha: 0.9)
            ]

            for (idx, beat) in visibleBeats.enumerated() {
                let bx = plotRect.minX + CGFloat(beat.t - sliceStartTime) * pxPerSec
                let markerColor: UIColor
                let label: String
                switch beat.cls {
                case .ves:
                    markerColor = .systemOrange; label = "VES"
                case .sves:
                    markerColor = .systemYellow; label = "SVES"
                case .artifact:
                    markerColor = .systemGray; label = "ART"
                default:
                    markerColor = .systemBlue; label = "N"
                }

                cg.setFillColor(markerColor.cgColor)
                cg.fillEllipse(in: CGRect(x: bx - 3.5, y: plotRect.minY + 6, width: 7, height: 7))

                if beat.cls == .ves || beat.cls == .sves {
                    let bAttrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.boldSystemFont(ofSize: 11),
                        .foregroundColor: markerColor
                    ]
                    let labelSize = (label as NSString).size(withAttributes: bAttrs)
                    let clampedX = min(plotRect.maxX - labelSize.width - 2, max(plotRect.minX + 2, bx - labelSize.width / 2))
                    (label as NSString).draw(at: CGPoint(x: clampedX, y: plotRect.minY + 15), withAttributes: bAttrs)
                }

                if idx > 0,
                   beat.cls != .artifact,
                   visibleBeats[idx - 1].cls != .artifact,
                   let rr = beat.rrMs, rr > 200 && rr < 4000 {
                    let prevBeat = visibleBeats[idx - 1]
                    let actualDtMs = (beat.t - prevBeat.t) * 1000.0
                    if abs(actualDtMs - rr) <= 150.0 {
                        let prevX = plotRect.minX + CGFloat(prevBeat.t - sliceStartTime) * pxPerSec
                        let midX = (prevX + bx) * 0.5
                        let rrStr = "\(Int(rr.rounded()))ms" as NSString
                        let sz = rrStr.size(withAttributes: rrAttrs)
                        let clampedRRX = min(plotRect.maxX - sz.width - 2, max(plotRect.minX + 2, midX - sz.width / 2))
                        rrStr.draw(at: CGPoint(x: clampedRRX, y: plotRect.maxY - 18), withAttributes: rrAttrs)
                    }
                }
            }

            cg.restoreGState()

            // Outer border
            cg.setStrokeColor(UIColor(red: 0.85, green: 0.6, blue: 0.6, alpha: 0.9).cgColor)
            cg.setLineWidth(1.0)
            cg.stroke(plotRect)
        }

        return image.pngData()
    }
}
