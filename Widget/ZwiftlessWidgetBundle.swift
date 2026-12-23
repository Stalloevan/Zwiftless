import SwiftUI
import WidgetKit
import ActivityKit

@main
struct ZwiftlessWidgetBundle: WidgetBundle {
    var body: some Widget {
        ZwiftlessLiveActivity()
    }
}

private typealias RideState = ZwiftlessActivityAttributes.ContentState

private func gradeText(_ grade: Double) -> String {
    String(format: "%+.1f%%", grade)
}

struct ZwiftlessLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ZwiftlessActivityAttributes.self) { context in
            LockScreenView(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("GEAR").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text("\(context.state.gear)")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(Brand.orange)
                            .monospacedDigit()
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(context.state.power) W").font(.title3.weight(.bold)).monospacedDigit()
                        Text("\(context.state.cadence) rpm · \(context.state.speedValue) \(context.state.speedUnit)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RideDetailRow(state: context.state, stale: context.isStale)
                }
            } compactLeading: {
                HStack(spacing: 3) {
                    Image(systemName: "bicycle").foregroundStyle(Brand.orange)
                    Text("\(context.state.gear)").fontWeight(.bold).monospacedDigit()
                }
            } compactTrailing: {
                Text("\(context.state.power)W").monospacedDigit()
            } minimal: {
                Text("\(context.state.gear)").fontWeight(.bold).foregroundStyle(Brand.orange).monospacedDigit()
            }
            .keylineTint(Brand.orange)
        }
    }
}

private struct LockScreenView: View {
    let state: RideState
    let stale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(spacing: 0) {
                    Text("GEAR").font(.caption2.weight(.semibold)).foregroundStyle(Color.white.opacity(0.6))
                    Text("\(state.gear)")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.orange)
                        .monospacedDigit()
                }
                .frame(minWidth: 64)
                metric("\(state.power)", "watts")
                metric("\(state.cadence)", "rpm")
                metric(state.speedValue, state.speedUnit)
            }
            RideDetailRow(state: state, stale: stale)
        }
        .padding()
        .foregroundStyle(.white)
    }

    private func metric(_ value: String, _ unit: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(unit).font(.caption2).foregroundStyle(Color.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Route progress or ride time, plus a warning when updates stop.
private struct RideDetailRow: View {
    let state: RideState
    let stale: Bool

    private var routeText: String {
        if let nextGrade = state.nextGrade, let nextIn = state.nextIn {
            return gradeText(state.grade) + " → " + gradeText(nextGrade) + " in " + nextIn
        }
        if let remaining = state.remaining { return gradeText(state.grade) + " · " + remaining }
        return gradeText(state.grade)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let progress = state.routeProgress {
                ProgressView(value: progress).tint(Brand.orange)
            }
            if state.riding {
                HStack(spacing: 10) {
                    Label(state.elapsed, systemImage: state.paused ? "pause.fill" : "timer")
                    Text(state.distance)
                    Spacer(minLength: 4)
                    if state.routeName != nil {
                        Text(routeText).minimumScaleFactor(0.7)
                    }
                }
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
            } else {
                Text(state.grade == 0 ? "Free ride · flat" : "Free ride · \(gradeText(state.grade))")
                    .font(.caption.weight(.medium))
                    .opacity(0.7)
            }
            if stale {
                Text("Open Zwiftless to resume updates").font(.caption2).foregroundStyle(Brand.orange)
            } else if !state.trainerConnected {
                Text("Trainer disconnected; reconnecting when it's back").font(.caption2).foregroundStyle(Brand.orange)
            }
        }
    }
}
