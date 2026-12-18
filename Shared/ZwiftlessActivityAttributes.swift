import Foundation
import ActivityKit

/// Shared by the app and the widget extension: what the Live Activity shows.
struct ZwiftlessActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var gear: Int
        var gearCount: Int
        var power: Int
        var cadence: Int
        var speedValue: String
        var speedUnit: String
        var trainerConnected: Bool
        var riding: Bool
        var paused: Bool
        var elapsed: String
        var distance: String
        var routeName: String?
        var routeProgress: Double?
        var grade: Double
        var remaining: String?
    }
}
