import Foundation
import ActivityKit
import UIKit

/// When the Live Activity is shown.
enum LiveActivityMode: String, CaseIterable, Identifiable {
    case off, ride, connected
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .ride: return "During rides"
        case .connected: return "Whenever the trainer is connected"
        }
    }
}

/// Keeps a Live Activity (Lock Screen and Dynamic Island) showing gear, power and ride progress.
/// iOS only lets the app start one while it's on screen; updates also work from the background.
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    static let modeKey = "liveActivityMode"

    private typealias Attributes = ZwiftlessActivityAttributes
    private var activity: Activity<Attributes>?
    private var lastState: Attributes.ContentState?
    private var lastPush = Date.distantPast
    private var lastStartAttempt = Date.distantPast

    private var mode: LiveActivityMode {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: Self.modeKey), let mode = LiveActivityMode(rawValue: raw) { return mode }
        // Version 1.2 had an on/off switch.
        if defaults.object(forKey: "liveActivityEnabled") as? Bool == false { return .off }
        return .ride
    }

    private init() {
        // Pick up an activity left over from an earlier launch.
        activity = Activity<Attributes>.activities.first
    }

    func setMode(_ newMode: LiveActivityMode) {
        UserDefaults.standard.set(newMode.rawValue, forKey: Self.modeKey)
        refresh(urgent: true)
    }

    /// Call on every change; non-urgent updates are sent at most every 2 seconds.
    func refresh(urgent: Bool) {
        let bike = BikeController.shared
        let ride = RideTracker.shared
        let wanted: Bool
        switch mode {
        case .off: wanted = false
        case .ride: wanted = ride.state != .idle
        case .connected: wanted = bike.trainerConnected || ride.state != .idle
        }
        guard wanted else {
            end()
            return
        }
        let state = makeState(bike: bike, ride: ride)

        if let current = activity, current.activityState == .ended || current.activityState == .dismissed {
            activity = nil
        }
        guard let activity else {
            start(state)
            return
        }

        let now = Date()
        let sinceLast = now.timeIntervalSince(lastPush)
        if state == lastState && sinceLast < 60 { return }   // still re-sent each minute so it doesn't look stale
        guard urgent || sinceLast >= 2 else { return }
        lastPush = now
        lastState = state
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(120))
        Task { await activity.update(content) }
    }

    func end() {
        guard let current = activity else { return }
        activity = nil
        lastState = nil
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }

    private func start(_ state: Attributes.ContentState) {
        guard UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled,
              Date().timeIntervalSince(lastStartAttempt) > 5 else { return }
        lastStartAttempt = Date()
        do {
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(120))
            activity = try Activity.request(attributes: Attributes(), content: content, pushType: nil)
            lastState = state
            lastPush = Date()
        } catch {
            BikeController.shared.addLog("Couldn't start the Live Activity: \(error.localizedDescription)")
        }
    }

    func makeState(bike: BikeController, ride: RideTracker) -> ZwiftlessActivityAttributes.ContentState {
        let metric = bike.useMetric
        let onRoute = ride.state != .idle && ride.route != nil
        let next = onRoute ? ride.nextChange : nil
        var progress: Double?
        var remaining: String?
        if onRoute, let route = ride.route, route.length > 0 {
            progress = min(1, max(0, ride.distance / route.length))
            remaining = ride.routeComplete ? "done" : "\(Fmt.distance(ride.distanceLeft, metric: metric)) left"
        }
        return Attributes.ContentState(
            gear: bike.gearIndex + 1,
            gearCount: bike.gearCount,
            power: bike.power,
            cadence: bike.cadence,
            speedValue: Fmt.speedValue(ride.speed, metric: metric),
            speedUnit: Fmt.speedUnit(metric: metric),
            trainerConnected: bike.trainerConnected,
            riding: ride.state != .idle,
            paused: ride.state == .paused || ride.autoPaused,
            elapsed: Fmt.duration(ride.elapsed),
            distance: Fmt.distance(ride.distance, metric: metric),
            routeName: onRoute ? ride.route?.name : nil,
            routeProgress: progress,
            grade: onRoute ? ride.routeGrade : bike.effectiveGrade,
            remaining: remaining,
            nextGrade: next?.grade,
            nextIn: next.map { Fmt.ahead($0.distanceAhead, metric: metric) },
            nextSoon: next.map { $0.distanceAhead <= RideTracker.soonDistance },
            nextHarder: next?.isHarder
        )
    }
}
