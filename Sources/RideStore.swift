import Foundation

/// One second of a ride.
struct RideSample: Codable {
    var t: Int        // seconds of moving time
    var p: Int        // watts
    var c: Int        // rpm
    var s: Double     // speed, m/s
    var d: Double     // distance, m
    var e: Double     // elevation, m
    var g: Int        // gear (1-based)
}

struct RideSummary: Codable, Identifiable {
    var id: UUID
    var date: Date
    var routeName: String?
    var duration: Double        // moving seconds
    var distance: Double        // metres
    var elevationGain: Double   // metres
    var avgPower: Int
    var maxPower: Int
    var avgCadence: Int
    var energyKJ: Double
    var recovered: Bool = false

    var avgSpeed: Double { duration > 0 ? distance / duration : 0 }
}

enum StatsPeriod: String, CaseIterable, Identifiable {
    case week, month, year, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        case .all: return "All time"
        }
    }
    var explanation: String {
        switch self {
        case .week: return "the last 7 days"
        case .month: return "the last 30 days"
        case .year: return "the last 365 days"
        case .all: return "all your rides"
        }
    }
    /// Start of the period (whole days, today included), or nil for all time.
    func start(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        let days: Int
        switch self {
        case .week: days = 7
        case .month: days = 30
        case .year: days = 365
        case .all: return nil
        }
        return calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now))
    }
}

/// Per-ride averages. Speed, power and cadence count every minute equally, so a short ride doesn't skew them.
struct RideAverages {
    let count: Int
    let totalDistance: Double
    let totalDuration: Double
    let duration: Double
    let distance: Double
    let elevationGain: Double
    let energyKJ: Double
    let speed: Double
    let power: Double
    let cadence: Double

    init(_ rides: [RideSummary]) {
        count = rides.count
        let n = Double(max(1, rides.count))
        totalDistance = rides.reduce(0) { $0 + $1.distance }
        totalDuration = rides.reduce(0) { $0 + $1.duration }
        let energy = rides.reduce(0) { $0 + $1.energyKJ }
        let turns = rides.reduce(0) { $0 + Double($1.avgCadence) * $1.duration }
        let climbed = rides.reduce(0) { $0 + $1.elevationGain }
        let seconds = max(1, totalDuration)
        duration = totalDuration / n
        distance = totalDistance / n
        elevationGain = climbed / n
        energyKJ = energy / n
        speed = totalDistance / seconds
        power = energy * 1000 / seconds
        cadence = turns / seconds
    }
}

private struct StoredRide: Codable {
    var summary: RideSummary
    var samples: [RideSample]
}

/// Saves rides and imported routes as JSON files in the app's Documents folder.
final class RideStore: ObservableObject {
    static let shared = RideStore()

    @Published private(set) var rides: [RideSummary] = []
    @Published private(set) var customRoutes: [Route] = []

    var allRoutes: [Route] { BuiltInRoutes.all + customRoutes }

    private let io = DispatchQueue(label: "zwiftless.io")
    private let fm = FileManager.default
    private let ridesDir: URL
    private let routesDir: URL
    private let indexURL: URL
    private let inProgressURL: URL

    private init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        ridesDir = docs.appendingPathComponent("Rides", isDirectory: true)
        routesDir = docs.appendingPathComponent("Routes", isDirectory: true)
        indexURL = ridesDir.appendingPathComponent("index.json")
        inProgressURL = docs.appendingPathComponent("ride-in-progress.json")
        try? fm.createDirectory(at: ridesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: routesDir, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: indexURL), let list = try? decoder.decode([RideSummary].self, from: data) {
            rides = list.sorted { $0.date > $1.date }
        }
        let files = (try? fm.contentsOfDirectory(at: routesDir, includingPropertiesForKeys: nil)) ?? []
        customRoutes = files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(Route.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        // A ride that was still going when the app was closed: keep what was recorded.
        if let data = try? Data(contentsOf: inProgressURL),
           var stored = try? decoder.decode(StoredRide.self, from: data),
           stored.summary.duration >= 60 {
            stored.summary.recovered = true
            save(summary: stored.summary, samples: stored.samples)
        }
        try? fm.removeItem(at: inProgressURL)
    }

    // MARK: Rides

    func averages(for period: StatsPeriod) -> RideAverages {
        guard let start = period.start() else { return RideAverages(rides) }
        return RideAverages(rides.filter { $0.date >= start })
    }

    func save(summary: RideSummary, samples: [RideSample]) {
        rides.removeAll { $0.id == summary.id }
        rides.insert(summary, at: 0)
        let index = rides
        let url = rideURL(summary.id)
        let indexURL = indexURL
        let inProgressURL = inProgressURL
        io.async {
            let encoder = JSONEncoder()
            if let data = try? encoder.encode(StoredRide(summary: summary, samples: samples)) {
                try? data.write(to: url, options: .atomic)
            }
            if let data = try? encoder.encode(index) {
                try? data.write(to: indexURL, options: .atomic)
            }
            try? FileManager.default.removeItem(at: inProgressURL)
        }
    }

    func saveInProgress(summary: RideSummary, samples: [RideSample]) {
        let url = inProgressURL
        io.async {
            if let data = try? JSONEncoder().encode(StoredRide(summary: summary, samples: samples)) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func clearInProgress() {
        let url = inProgressURL
        io.async { try? FileManager.default.removeItem(at: url) }
    }

    func loadSamples(for id: UUID, completion: @escaping ([RideSample]) -> Void) {
        let url = rideURL(id)
        io.async {
            let samples = (try? Data(contentsOf: url))
                .flatMap { try? JSONDecoder().decode(StoredRide.self, from: $0) }?
                .samples ?? []
            DispatchQueue.main.async { completion(samples) }
        }
    }

    func delete(_ ride: RideSummary) {
        rides.removeAll { $0.id == ride.id }
        let index = rides
        let url = rideURL(ride.id)
        let indexURL = indexURL
        io.async {
            try? FileManager.default.removeItem(at: url)
            if let data = try? JSONEncoder().encode(index) {
                try? data.write(to: indexURL, options: .atomic)
            }
        }
    }

    private func rideURL(_ id: UUID) -> URL {
        ridesDir.appendingPathComponent("\(id.uuidString).json")
    }

    // MARK: Routes

    /// Reads a GPX file the user picked and keeps it as a route.
    func importGPX(from url: URL) throws -> Route {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let route = try GPXParser.route(from: data, fallbackName: url.deletingPathExtension().lastPathComponent)
        let encoded = try JSONEncoder().encode(route)
        try encoded.write(to: routeURL(route.id), options: .atomic)
        customRoutes.append(route)
        customRoutes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return route
    }

    func deleteRoute(_ route: Route) {
        guard !route.builtIn else { return }
        customRoutes.removeAll { $0.id == route.id }
        try? fm.removeItem(at: routeURL(route.id))
    }

    private func routeURL(_ id: String) -> URL {
        routesDir.appendingPathComponent("\(id).json")
    }
}
