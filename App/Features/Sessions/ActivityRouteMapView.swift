import SwiftUI
import MapKit
import H10Analysis

enum RouteColorMode: String, CaseIterable, Identifiable {
    case hrZone = "HR-Zone"
    case pace = "Pace"
    case altitude = "Höhe"
    var id: String { rawValue }
}

struct ColoredRouteSegment: Identifiable {
    let id: Int
    let coords: [CLLocationCoordinate2D]
    let color: Color
}

enum RouteSegmentBuilder {
    static func build(
        routePoints: [RoutePoint],
        maxHR: Double,
        restingHR: Double? = nil,
        zoneConfiguration: HRZoneConfiguration? = nil,
        colorMode: RouteColorMode
    ) -> [ColoredRouteSegment] {
        guard routePoints.count >= 2 else { return [] }
        // Group consecutive points into ~120 segments max for smooth MapKit rendering,
        // breaking strictly on ANY consecutive point-to-point GPS teleport jump (> 300 m).
        let strideStep = max(1, routePoints.count / 120)
        let alts = routePoints.map(\.alt).filter(\.isFinite)
        let minAlt = alts.min() ?? 0
        let altSpan = max(1.0, (alts.max() ?? 1) - minAlt)

        var out: [ColoredRouteSegment] = []
        var i = 0
        var segId = 0
        while i + 1 < routePoints.count {
            let maxEnd = min(routePoints.count - 1, i + strideStep)
            var endIdx = i
            while endIdx < maxEnd {
                let p1 = routePoints[endIdx]
                let p2 = routePoints[endIdx + 1]
                let stepDist = WorkoutAnalytics.haversineMeters(lat1: p1.lat, lon1: p1.lon, lat2: p2.lat, lon2: p2.lon)
                if !stepDist.isFinite || stepDist > 300.0 {
                    break
                }
                endIdx += 1
            }

            if endIdx == i {
                // Jump occurred right at (i, i+1) — skip the jump cleanly
                i += 1
                continue
            }

            let slice = routePoints[i...endIdx]
            let color: Color
            switch colorMode {
            case .hrZone:
                let validHRs = slice.compactMap(\.hr).filter { $0 > 30 }
                if !validHRs.isEmpty {
                    let avgHR = Double(validHRs.reduce(0, +)) / Double(validHRs.count)
                    if let cfg = zoneConfiguration {
                        color = HeartRateZone.zone(forHeartRate: avgHR, configuration: cfg).color
                    } else {
                        color = HeartRateZone.zone(forHeartRate: avgHR, maxHR: maxHR, restingHR: restingHR).color
                    }
                } else {
                    color = .orange
                }
            case .pace:
                let validSpds = slice.map(\.speed).filter { $0.isFinite && $0 >= 0 }
                let spd = validSpds.isEmpty ? 0.0 : (validSpds.reduce(0, +) / Double(validSpds.count))
                if spd >= 3.8 { color = .green }       // < 4:23 /km
                else if spd >= 3.0 { color = .teal }   // < 5:33 /km
                else if spd >= 2.2 { color = .orange } // < 7:34 /km
                else { color = .red }
            case .altitude:
                let validAlts = slice.map(\.alt).filter(\.isFinite)
                let avgAlt = validAlts.isEmpty ? minAlt : (validAlts.reduce(0, +) / Double(validAlts.count))
                let frac = (avgAlt - minAlt) / altSpan
                if frac < 0.33 { color = .blue }
                else if frac < 0.66 { color = .green }
                else { color = .orange }
            }

            let coords = slice.map {
                CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)
            }
            out.append(ColoredRouteSegment(id: segId, coords: coords, color: color))
            segId += 1
            i = endIdx
        }
        return out
    }
}

/// Live GPS map displayed during an active outdoor workout (supports optional GPX guidance route).
struct LiveActivityMapView: View {
    let routePoints: [RoutePoint]
    let guidanceRoute: [RoutePoint]

    @State private var cameraPosition: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @State private var useSatellite: Bool = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Map(position: $cameraPosition) {
                UserAnnotation()

                if guidanceRoute.count >= 2 {
                    let coords = guidanceRoute.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                    MapPolyline(coordinates: coords)
                        .stroke(Color.blue.opacity(0.45), style: StrokeStyle(lineWidth: 4, dash: [6, 5]))
                }

                if routePoints.count >= 2 {
                    let coords = routePoints.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                    MapPolyline(coordinates: coords)
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
            }
            .mapStyle(useSatellite ? .hybrid : .standard(elevation: .realistic))
            .frame(height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 14))

            HStack(spacing: 8) {
                Button {
                    useSatellite.toggle()
                } label: {
                    Image(systemName: useSatellite ? "map.fill" : "globe.europe.africa.fill")
                        .font(.subheadline.bold())
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel(useSatellite ? "Standardkarte anzeigen" : "Satellitenkarte anzeigen")

                Button {
                    cameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
                } label: {
                    Image(systemName: "location.fill")
                        .font(.subheadline.bold())
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Auf eigene Position zentrieren")
            }
            .padding(8)
        }
    }
}

/// Interactive post-workout route map with color-coded segments (HR Zone / Pace / Altitude),
/// optional VES/SVES pins on the route, and a live scrubbing cursor synchronized with charts.
struct ActivityReportMapView: View {
    let routePoints: [RoutePoint]
    let maxHR: Double
    let colorMode: RouteColorMode
    let rhythmPins: [(id: UUID, label: String, color: Color, coord: CLLocationCoordinate2D)]
    let highlightedPoint: RoutePoint?
    var precomputedSegments: [ColoredRouteSegment]? = nil

    @State private var useSatellite: Bool = false

    private var activeSegments: [ColoredRouteSegment] {
        if let precomputedSegments {
            return precomputedSegments
        }
        return RouteSegmentBuilder.build(
            routePoints: routePoints,
            maxHR: maxHR,
            restingHR: AppEngine.shared.zoneRestingHR,
            zoneConfiguration: AppEngine.shared.activeZoneConfiguration,
            colorMode: colorMode
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Map {
                    ForEach(activeSegments) { seg in
                        MapPolyline(coordinates: seg.coords)
                            .stroke(seg.color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }

                    if let first = routePoints.first {
                        Annotation("Start", coordinate: CLLocationCoordinate2D(latitude: first.lat, longitude: first.lon)) {
                            Circle()
                                .fill(.green)
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }

                    if let last = routePoints.last, routePoints.count > 1 {
                        Annotation("Ziel", coordinate: CLLocationCoordinate2D(latitude: last.lat, longitude: last.lon)) {
                            Circle()
                                .fill(.red)
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }

                    ForEach(rhythmPins, id: \.id) { pin in
                        Annotation(pin.label, coordinate: pin.coord) {
                            Image(systemName: "bolt.heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(pin.color, in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        }
                    }

                    if let hl = highlightedPoint {
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: hl.lat, longitude: hl.lon)) {
                            Circle()
                                .fill(.indigo)
                                .frame(width: 16, height: 16)
                                .overlay(Circle().stroke(.white, lineWidth: 3))
                                .shadow(radius: 3)
                        }
                    }
                }
                .mapStyle(useSatellite ? .hybrid : .standard(elevation: .realistic))
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                Button {
                    useSatellite.toggle()
                } label: {
                    Image(systemName: useSatellite ? "map.fill" : "globe.europe.africa.fill")
                        .font(.subheadline.bold())
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel(useSatellite ? "Standardkarte anzeigen" : "Satellitenkarte anzeigen")
                .padding(8)
            }

            routeColorLegend
        }
    }

    private var routeColorLegend: some View {
        let items: [(label: String, color: Color)] = {
            switch colorMode {
            case .hrZone:
                return HeartRateZone.allCases.map { ($0.shortName, $0.color) }
            case .pace:
                return [
                    ("Schnell", .green),
                    ("Zügig", .teal),
                    ("Moderat", .orange),
                    ("Locker", .red)
                ]
            case .altitude:
                return [
                    ("Tief", .blue),
                    ("Mittel", .green),
                    ("Hoch", .orange)
                ]
            }
        }()

        return HStack(spacing: 10) {
            ForEach(items, id: \.label) { item in
                HStack(spacing: 4) {
                    Circle()
                        .fill(item.color)
                        .frame(width: 7, height: 7)
                    Text(item.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }
}
