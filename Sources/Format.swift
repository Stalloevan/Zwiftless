import Foundation

enum Fmt {
    static func distance(_ metres: Double, metric: Bool) -> String {
        metric ? String(format: "%.1f km", metres / 1000) : String(format: "%.1f mi", metres / 1609.344)
    }

    /// Short distances ahead, rounded so the number is steady to read.
    static func ahead(_ metres: Double, metric: Bool) -> String {
        if metric {
            return metres < 1000 ? "\(Int((metres / 10).rounded()) * 10) m" : String(format: "%.1f km", metres / 1000)
        }
        let feet = metres * 3.28084
        return feet < 1000 ? "\(Int((feet / 50).rounded()) * 50) ft" : String(format: "%.1f mi", metres / 1609.344)
    }

    static func elevation(_ metres: Double, metric: Bool) -> String {
        metric ? "\(Int(metres.rounded())) m" : "\(Int((metres * 3.28084).rounded())) ft"
    }

    static func speedValue(_ mps: Double, metric: Bool) -> String {
        String(format: "%.1f", mps * (metric ? 3.6 : 2.23694))
    }

    static func speedUnit(metric: Bool) -> String { metric ? "km/h" : "mph" }

    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func grade(_ percent: Double) -> String {
        String(format: "%+.1f%%", percent)
    }

    /// Distance in the display unit (km or mi), for chart axes.
    static func distanceUnits(_ metres: Double, metric: Bool) -> Double {
        metric ? metres / 1000 : metres / 1609.344
    }
}

extension Array {
    /// At most `count` evenly spaced elements, always keeping the last one.
    func downsampled(to count: Int) -> [Element] {
        guard self.count > count, count > 1 else { return self }
        let stride = Double(self.count - 1) / Double(count - 1)
        return (0..<count).map { self[Int((Double($0) * stride).rounded())] }
    }
}
