import Foundation

enum Physics {
    static let crr = 0.004
    static let cdA = 0.32
    static let airDensity = 1.225

    /// Steady road speed (m/s) for a given power, grade (%) and total mass, like a game would show.
    static func speed(power: Double, gradePercent: Double, mass: Double) -> Double {
        let theta = atan(gradePercent / 100)
        let a = 0.5 * airDensity * cdA
        let b = mass * 9.81 * (sin(theta) + crr * cos(theta))
        if power <= 0 && b >= 0 { return 0 }
        // f(v) = a v³ + b v − P has exactly one positive root; bisect for it.
        var lo = 0.0
        var hi = 40.0
        for _ in 0..<50 {
            let mid = (lo + hi) / 2
            if a * mid * mid * mid + b * mid - power > 0 { hi = mid } else { lo = mid }
        }
        return (lo + hi) / 2
    }
}

/// Records the current ride and steers the trainer along the chosen route.
final class RideTracker: ObservableObject {
    static let shared = RideTracker()
    /// A hill change this close (metres) is highlighted.
    static let soonDistance = 100.0

    enum State { case idle, riding, paused }

    @Published private(set) var state: State = .idle
    @Published private(set) var route: Route?
    @Published private(set) var elapsed: Double = 0          // moving seconds
    @Published private(set) var distance: Double = 0         // metres
    @Published private(set) var speed: Double = 0            // m/s
    @Published private(set) var elevationGain: Double = 0    // metres
    @Published private(set) var energyKJ: Double = 0
    @Published private(set) var routeGrade: Double = 0       // real grade where you are now
    @Published private(set) var nextChange: GradeChange?     // next clear change of hill on a route
    @Published private(set) var routeComplete = false
    @Published private(set) var autoPaused = false

    /// How much of a route's real grade the trainer applies (Zwift's "trainer difficulty").
    @Published var hillDifficulty: Double {
        didSet {
            UserDefaults.standard.set(hillDifficulty, forKey: "hillDifficulty")
            steerTrainer()
        }
    }

    private var bike: BikeController { BikeController.shared }
    private var samples: [RideSample] = []
    private var rideID = UUID()
    private var startDate = Date()
    private var lastUpdate: Date?
    private var lastSampleSecond = -1
    private var freeElevation = 100.0
    private var cadenceTotal = 0.0
    private var maxPower = 0

    private init() {
        hillDifficulty = UserDefaults.standard.object(forKey: "hillDifficulty") as? Double ?? 0.5
    }

    var elevation: Double { route?.elevation(at: distance) ?? freeElevation }
    var distanceLeft: Double { max(0, (route?.length ?? 0) - distance) }

    // MARK: Controls

    func select(_ newRoute: Route?) {
        guard state == .idle else { return }
        route = newRoute
        routeGrade = newRoute?.grade(at: 0) ?? 0
        nextChange = nil
    }

    func start() {
        guard state == .idle else { return }
        rideID = UUID()
        startDate = Date()
        samples = []
        elapsed = 0
        distance = 0
        elevationGain = 0
        energyKJ = 0
        cadenceTotal = 0
        maxPower = 0
        freeElevation = 100
        lastSampleSecond = -1
        routeComplete = false
        autoPaused = false
        state = .riding
        steerTrainer()
        StatsDisplays.refresh(urgent: true)
    }

    func pause() {
        if state == .riding { state = .paused }
        StatsDisplays.refresh(urgent: true)
    }

    func resume() {
        if state == .paused { state = .riding }
        StatsDisplays.refresh(urgent: true)
    }

    /// Ends the ride; saves it unless `save` is false.
    func finish(save: Bool) {
        guard state != .idle else { return }
        if save && elapsed >= 10 {
            RideStore.shared.save(summary: summary(), samples: samples)
        } else {
            RideStore.shared.clearInProgress()
        }
        state = .idle
        samples = []
        elapsed = 0
        distance = 0
        elevationGain = 0
        energyKJ = 0
        routeComplete = false
        autoPaused = false
        routeGrade = route?.grade(at: 0) ?? 0
        nextChange = nil
        bike.setRouteGrade(nil)
        StatsDisplays.refresh(urgent: true)
    }

    // MARK: Updates

    /// Called with each trainer update (also in the background) and every second in the foreground.
    func update(power: Int, cadence: Int, now: Date = Date()) {
        let dt = min(max(now.timeIntervalSince(lastUpdate ?? now), 0), 3)
        lastUpdate = now
        guard dt > 0 else { return }

        let grade = route != nil ? routeGrade : bike.grade
        let target = Physics.speed(power: Double(power), gradePercent: grade, mass: bike.riderKg + bike.bikeKg)
        speed += (target - speed) * min(1, dt / 2.5)
        if speed < 0.1 && target == 0 { speed = 0 }

        guard state == .riding else { return }
        let moving = power > 0 || cadence > 0 || speed > 0.5
        autoPaused = !moving
        guard moving else { return }

        let before = elevation
        elapsed += dt
        distance += speed * dt
        if route == nil { freeElevation += speed * dt * bike.grade / 100 }
        if let route, distance > route.length { distance = route.length }
        let after = elevation
        if after > before { elevationGain += after - before }
        energyKJ += Double(power) * dt / 1000
        cadenceTotal += Double(cadence) * dt
        maxPower = max(maxPower, power)

        let second = Int(elapsed)
        if second != lastSampleSecond {
            lastSampleSecond = second
            samples.append(RideSample(t: second, p: power, c: cadence, s: speed, d: distance,
                                      e: after, g: bike.gearIndex + 1))
            if second > 0 && second % 60 == 0 {
                RideStore.shared.saveInProgress(summary: summary(), samples: samples)
            }
        }
        steerTrainer()
    }

    /// Sends the route's grade at the current position to the trainer.
    private func steerTrainer() {
        guard state != .idle, let route else { return }
        if distance >= route.length - 1 {
            routeComplete = true
            routeGrade = 0
            nextChange = nil
            bike.setRouteGrade(0)
            return
        }
        routeGrade = route.grade(at: distance)
        nextChange = route.nextGradeChange(after: distance)
        bike.setRouteGrade(min(max(routeGrade * hillDifficulty, -5), 16))
    }

    private func summary() -> RideSummary {
        RideSummary(
            id: rideID,
            date: startDate,
            routeName: route?.name,
            duration: elapsed,
            distance: distance,
            elevationGain: elevationGain,
            avgPower: elapsed > 0 ? Int((energyKJ * 1000 / elapsed).rounded()) : 0,
            maxPower: maxPower,
            avgCadence: elapsed > 0 ? Int((cadenceTotal / elapsed).rounded()) : 0,
            energyKJ: energyKJ
        )
    }
}
