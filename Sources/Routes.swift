import Foundation

struct RoutePoint: Codable {
    var d: Double   // distance from start, metres
    var e: Double   // elevation, metres
}

struct GradeChange: Equatable {
    var grade: Double           // percent, after the change
    var distanceAhead: Double   // metres
    var isHarder: Bool
}

/// A course: elevation sampled every `Route.step` metres from the start.
struct Route: Codable, Identifiable, Hashable {
    static let step = 10.0

    var id: String
    var name: String
    var builtIn: Bool
    var points: [RoutePoint]

    static func == (a: Route, b: Route) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var length: Double { points.last?.d ?? 0 }

    var totalClimb: Double {
        var climb = 0.0
        for i in points.indices.dropFirst() where points[i].e > points[i - 1].e {
            climb += points[i].e - points[i - 1].e
        }
        return climb
    }

    func elevation(at distance: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if distance <= 0 { return first.e }
        if distance >= last.d { return last.e }
        let x = distance / Route.step
        let i = min(Int(x), points.count - 2)
        let f = x - Double(i)
        return points[i].e + (points[i + 1].e - points[i].e) * f
    }

    /// Grade in percent around `distance`, measured over 40 m.
    func grade(at distance: Double) -> Double {
        guard length > 0 else { return 0 }
        let a = max(0, distance - 20)
        let b = min(length, distance + 20)
        guard b - a > 1 else { return 0 }
        return (elevation(at: b) - elevation(at: a)) / (b - a) * 100
    }

    /// Average grade in percent between two distances.
    private func averageGrade(from a: Double, to b: Double) -> Double {
        let end = min(length, b)
        guard end - a > 1 else { return 0 }
        return (elevation(at: end) - elevation(at: a)) / (end - a) * 100
    }

    /// The next place the hill clearly changes (by 1.5 points or more), or nil if it holds to the end.
    func nextGradeChange(after distance: Double) -> GradeChange? {
        let current = grade(at: distance)
        var x = distance + Route.step
        while x < length - 60 {
            if abs(averageGrade(from: x, to: x + 100) - current) >= 1.5 {
                // The 100 m look-ahead notices the hill early: find where the road itself is halfway there.
                let target = averageGrade(from: x + 80, to: x + 230)
                guard abs(target - current) >= 1.5 else { x += Route.step; continue }
                var y = x
                while y < min(length, x + 230), abs(grade(at: y) - current) < abs(target - current) / 2 {
                    y += Route.step
                }
                // Measure the new hill just past the change, clear of the lead-up.
                let settled = averageGrade(from: y + 50, to: y + 130)
                return GradeChange(grade: settled, distanceAhead: y - distance, isHarder: target > current)
            }
            x += Route.step
        }
        return nil
    }

    /// Builds a route from raw (distance, elevation) pairs: resampled every 10 m, then smoothed.
    static func make(id: String, name: String, builtIn: Bool, raw: [RoutePoint], smoothing: Int) -> Route? {
        guard raw.count >= 2, let total = raw.last?.d, total >= 100 else { return nil }
        var resampled: [Double] = []
        var j = 0
        var d = 0.0
        while d <= total {
            while j < raw.count - 2 && raw[j + 1].d < d { j += 1 }
            let p0 = raw[j], p1 = raw[j + 1]
            let span = p1.d - p0.d
            let f = span > 0 ? min(max((d - p0.d) / span, 0), 1) : 0
            resampled.append(p0.e + (p1.e - p0.e) * f)
            d += step
        }
        var smoothed = resampled
        if smoothing > 0 {
            for i in resampled.indices {
                let lo = max(0, i - smoothing)
                let hi = min(resampled.count - 1, i + smoothing)
                var sum = 0.0
                for k in lo...hi { sum += resampled[k] }
                smoothed[i] = sum / Double(hi - lo + 1)
            }
        }
        let points = smoothed.enumerated().map { RoutePoint(d: Double($0.offset) * step, e: $0.element) }
        return Route(id: id, name: name, builtIn: builtIn, points: points)
    }

    /// Builds a route from (kilometres, grade %) segments.
    static func fromSegments(id: String, name: String, _ segments: [(km: Double, grade: Double)]) -> Route {
        var raw = [RoutePoint(d: 0, e: 100)]
        var d = 0.0
        var e = 100.0
        for segment in segments {
            let metres = segment.km * 1000
            d += metres
            e += metres * segment.grade / 100
            raw.append(RoutePoint(d: d, e: e))
        }
        return make(id: id, name: name, builtIn: true, raw: raw, smoothing: 4)!
    }
}

struct RouteGroup: Identifiable {
    let name: String
    let routes: [Route]
    var id: String { name }
}

enum BuiltInRoutes {
    static let groups: [RouteGroup] = [
        RouteGroup(name: "Rolling hills", routes: [
            Route.fromSegments(id: "builtin.rollers.short", name: "Lunch Rollers", [
                (0.8, 0), (0.6, 3), (0.6, -3), (0.5, 4), (0.5, -4), (0.8, 2), (0.8, -2), (0.4, 5), (0.5, -4), (0.7, 0),
            ]),
            Route.fromSegments(id: "builtin.rolling", name: "Rolling Hills", [
                (1.5, 0), (1, 3), (1, -2), (0.6, 5), (0.8, -4), (1.5, 1), (1, 4), (1.2, -3),
                (2, 0.5), (0.8, 6), (1, -5), (1.5, 2), (1.5, -2), (1, 3), (1.5, -1.5), (2, 0),
            ]),
            Route.fromSegments(id: "builtin.rollers.gentle", name: "Gentle Rollers", [
                (1.5, 0), (1.2, 2), (1.2, -2), (1, 2.5), (1.2, -2), (1.5, 1.5), (1.5, -1.5),
                (1, 3), (1.2, -2.5), (1.5, 0), (1.2, 2), (1.2, -2), (1.3, 0),
            ]),
            Route.fromSegments(id: "builtin.rollers.farm", name: "Farm Road Rollers", [
                (1, 0), (0.5, 4), (0.5, -3), (0.7, 5), (0.6, -5), (1.2, 0), (0.6, 6), (0.8, -4), (0.4, 7), (0.6, -5),
                (1, 1), (0.8, 4), (0.8, -4), (0.5, 6), (0.6, -5), (1.4, 0), (0.7, 5), (0.7, -5), (1.6, 0),
            ]),
            Route.fromSegments(id: "builtin.rollers.coast", name: "Coastal Undulations", [
                (2, 0), (1.5, 2), (1, -3), (1, 4), (1.5, -2), (2, 0.5), (0.8, 5), (1, -4), (2, 1), (1.2, 3), (1.5, -3),
                (2, 0), (1, 4), (1.2, -4), (1.5, 2), (1.5, -1.5), (2, 0), (0.8, 5), (1, -4), (3.5, 0),
            ]),
            Route.fromSegments(id: "builtin.rollers.steep", name: "Sawtooth", [
                (1, 0), (0.4, 8), (0.4, -8), (0.5, 9), (0.5, -8), (0.4, 10), (0.5, -8), (0.8, 0), (0.6, 8), (0.6, -8),
                (0.4, 11), (0.5, -9), (0.5, 9), (0.5, -8), (0.8, 0), (0.4, 10), (0.4, -9), (0.8, 0),
            ]),
            Route.fromSegments(id: "builtin.rollers.long", name: "Hundred Hills", [
                (2, 0), (1, 3), (1, -3), (1.5, 4), (1.5, -3), (0.8, 6), (1, -5), (2, 1), (1.2, 4), (1.2, -4),
                (2, 0), (1, 5), (1.2, -4), (0.7, 7), (1, -5), (2, 1), (1.5, 3), (1.5, -3), (1, 5), (1.2, -5),
                (2, 0), (1.5, 4), (1.5, -4), (0.8, 6), (1, -5), (2, 0.5), (1, 4), (1.2, -3), (1.7, 0),
            ]),
        ]),
        RouteGroup(name: "Flat", routes: [
            Route.fromSegments(id: "builtin.flat", name: "Flat Spin", [
                (2, 0), (1.5, 1), (1.5, -1), (3, 0.5), (2, -0.5), (1.5, 1.5), (1.5, -1.5), (2, 0),
            ]),
            Route.fromSegments(id: "builtin.flat.short", name: "Quick Spin", [
                (2, 0), (1, 1), (1, -1), (2, 0),
            ]),
            Route.fromSegments(id: "builtin.flat.long", name: "River Path", [
                (5, 0), (3, 0.5), (4, 0), (3, -0.5), (1, 1.5), (1, -1.5), (6, 0), (3, 0.5), (3, -0.5), (6, 0),
            ]),
        ]),
        RouteGroup(name: "Climbs", routes: [
            Route.fromSegments(id: "builtin.climb.short", name: "Lookout Hill", [
                (1, 0), (0.8, 4), (1, 6), (0.6, 8), (0.6, 5), (1, -6), (1, -5), (1, 0),
            ]),
            Route.fromSegments(id: "builtin.climb", name: "The Big Climb", [
                (1, 0), (1, 4), (1.5, 6), (1, 8), (1.5, 6.5), (1, 7.5), (1, 5), (0.5, 9), (1, 2), (2, -5),
            ]),
            Route.fromSegments(id: "builtin.climb.steps", name: "Staircase", [
                (1, 0), (0.8, 7), (0.6, 1), (0.8, 8), (0.6, 1), (0.8, 9), (0.6, 1), (0.8, 10), (0.6, 1),
                (0.6, 11), (0.5, 0), (3, -6), (2, -5), (1, 0),
            ]),
            Route.fromSegments(id: "builtin.climb.steady", name: "Steady Five", [
                (1.5, 0), (8, 5), (1, 1), (4, -5), (3, -4), (1.5, 0),
            ]),
            Route.fromSegments(id: "builtin.climb.twin", name: "Twin Peaks", [
                (2, 0), (2, 5), (1.5, 7), (0.5, 9), (2, -6), (1.5, -5), (2, 0.5),
                (1.5, 6), (1.5, 8), (0.5, 10), (2, -7), (2, -5), (2, 0),
            ]),
            Route.fromSegments(id: "builtin.pass", name: "Mountain Pass", [
                (3, 0.5), (2, 3), (3, 6), (2, 7.5), (3, 6), (2, 8), (1, 4), (2, 1),
                (4, -6), (3, -3), (3, 0),
            ]),
        ]),
        RouteGroup(name: "Intervals", routes: [
            Route.fromSegments(id: "builtin.repeats", name: "Hill Repeats", [
                (2, 0),
                (0.8, 7), (0.8, -7), (0.8, 7), (0.8, -7), (0.8, 7), (0.8, -7),
                (0.8, 7), (0.8, -7), (0.8, 7), (0.8, -7),
                (2, 0),
            ]),
            Route.fromSegments(id: "builtin.intervals.sprint", name: "Sprint Ramps", [
                (2, 0),
                (0.3, 10), (0.7, -3), (0.8, 0), (0.3, 10), (0.7, -3), (0.8, 0), (0.3, 11), (0.7, -3), (0.8, 0),
                (0.3, 11), (0.7, -3), (0.8, 0), (0.3, 12), (0.7, -3), (0.8, 0), (0.3, 12), (0.7, -3),
                (2, 0),
            ]),
            Route.fromSegments(id: "builtin.intervals.pyramid", name: "Pyramid", [
                (1.5, 0), (0.5, 3), (0.5, -3), (0.6, 5), (0.6, -5), (0.7, 7), (0.7, -7), (0.8, 9), (0.8, -9),
                (0.7, 7), (0.7, -7), (0.6, 5), (0.6, -5), (0.5, 3), (0.5, -3), (1.5, 0),
            ]),
        ]),
    ]

    static let all: [Route] = groups.flatMap(\.routes)
}

// MARK: - GPX

enum GPXError: LocalizedError {
    case unreadable, noPoints, noElevation, tooShort

    var errorDescription: String? {
        switch self {
        case .unreadable: return "That file couldn't be read as GPX."
        case .noPoints: return "The GPX file has no track or route points."
        case .noElevation: return "The GPX file has no elevation data, so it has no hills to ride."
        case .tooShort: return "The route is too short."
        }
    }
}

final class GPXParser: NSObject, XMLParserDelegate {
    private struct Point { var lat: Double; var lon: Double; var ele: Double? }

    private var trackPoints: [Point] = []
    private var routePoints: [Point] = []
    private var current: Point?
    private var currentIsRoute = false
    private var text = ""
    private var inEle = false
    private(set) var name: String?
    private var inName = false

    static func route(from data: Data, fallbackName: String) throws -> Route {
        let delegate = GPXParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else { throw GPXError.unreadable }
        let points = delegate.trackPoints.isEmpty ? delegate.routePoints : delegate.trackPoints
        guard points.count >= 2 else { throw GPXError.noPoints }
        let withEle = points.filter { $0.ele != nil }
        guard withEle.count >= 2 else { throw GPXError.noElevation }

        var raw: [RoutePoint] = []
        var distance = 0.0
        var previous: Point?
        for p in withEle {
            if let prev = previous { distance += haversine(prev.lat, prev.lon, p.lat, p.lon) }
            // Skip points that don't move, so the distance stays strictly increasing.
            if let last = raw.last, distance - last.d < 0.5 { previous = p; continue }
            raw.append(RoutePoint(d: distance, e: p.ele ?? 0))
            previous = p
        }
        let title = (delegate.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        guard let route = Route.make(id: "gpx." + UUID().uuidString, name: title, builtIn: false, raw: raw, smoothing: 3) else {
            throw GPXError.tooShort
        }
        return route
    }

    static func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let tag = elementName.lowercased()
        switch tag {
        case "trkpt", "rtept":
            if let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) {
                current = Point(lat: lat, lon: lon, ele: nil)
                currentIsRoute = tag == "rtept"
            }
        case "ele":
            inEle = current != nil
            text = ""
        case "name":
            inName = name == nil && current == nil
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inEle || inName { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.lowercased()
        switch tag {
        case "ele":
            if inEle { current?.ele = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
            inEle = false
        case "name":
            if inName { name = text }
            inName = false
        case "trkpt", "rtept":
            if let point = current {
                if currentIsRoute { routePoints.append(point) } else { trackPoints.append(point) }
            }
            current = nil
        default:
            break
        }
    }
}
