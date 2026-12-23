import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Elevation profile of a route, with an optional marker where you are.
struct ElevationProfile: View {
    let route: Route
    var position: Double?
    var detail = 240
    var showsAxes = false
    var metric = true

    var body: some View {
        let points = route.points.downsampled(to: detail)
        let elevations = points.map(\.e)
        let low = (elevations.min() ?? 0) - 5
        let high = max((elevations.max() ?? 0) + 5, low + 20)
        Chart {
            ForEach(points.indices, id: \.self) { i in
                AreaMark(
                    x: .value("Distance", Fmt.distanceUnits(points[i].d, metric: metric)),
                    yStart: .value("Base", low),
                    yEnd: .value("Elevation", points[i].e)
                )
                .foregroundStyle(Brand.orange.opacity(0.35))
                LineMark(
                    x: .value("Distance", Fmt.distanceUnits(points[i].d, metric: metric)),
                    y: .value("Elevation", points[i].e)
                )
                .foregroundStyle(Brand.orange)
            }
            if let position {
                RuleMark(x: .value("You", Fmt.distanceUnits(position, metric: metric)))
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
        }
        .chartYScale(domain: low...high)
        .chartXScale(domain: 0...max(Fmt.distanceUnits(route.length, metric: metric), 0.01))
        .chartXAxis(showsAxes ? .automatic : .hidden)
        .chartYAxis(.hidden)
        .accessibilityLabel("Elevation profile of \(route.name)")
    }
}

struct TerrainStepper: View {
    @EnvironmentObject var bike: BikeController

    var body: some View {
        Stepper(value: $bike.grade, in: -5...15, step: 0.5) {
            VStack(alignment: .leading, spacing: 2) {
                CardLabel("Terrain")
                Text(bike.grade == 0 ? "Flat road" : "\(Brand.grade(bike.grade)) grade")
                    .font(.headline)
                    .monospacedDigit()
            }
        }
    }
}

/// The main screen. Everything fits without scrolling: the gear number and the hill profile
/// take whatever height is left over.
struct RideView: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker
    @EnvironmentObject var floating: StatsWindow
    @State private var confirmFinish = false

    var body: some View {
        NavigationStack {
            FitScreen {
                DeviceBar()
                GearCard()
                Card {
                    HStack {
                        StatTile(value: "\(bike.power)", label: "watts", large: true)
                        StatTile(value: "\(bike.cadence)", label: "rpm", large: true)
                        StatTile(value: Fmt.speedValue(tracker.speed, metric: bike.useMetric),
                                 label: Fmt.speedUnit(metric: bike.useMetric), large: true)
                    }
                }
                if tracker.state == .idle {
                    RouteCard()
                    Button { tracker.start() } label: { Label("Start ride", systemImage: "play.fill") }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    ProgressCard()
                    HStack(spacing: 10) {
                        if tracker.state == .riding {
                            Button { tracker.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                                .buttonStyle(SecondaryButtonStyle())
                        } else {
                            Button { tracker.resume() } label: { Label("Resume", systemImage: "play.fill") }
                                .buttonStyle(PrimaryButtonStyle())
                        }
                        Button { confirmFinish = true } label: { Label("Finish", systemImage: "stop.fill") }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            .navigationTitle("Zwiftless")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if floating.isSupported {
                        Button {
                            if floating.isFloating { floating.stop() } else { floating.start() }
                        } label: {
                            Image(systemName: floating.isFloating ? "pip.exit" : "pip.enter")
                        }
                        .disabled(!floating.isFloating && !floating.isPossible)
                        .accessibilityLabel(floating.isFloating ? "Close floating stats" : "Float stats")
                    }
                }
            }
            .confirmationDialog("Finish this ride?", isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Save ride") { tracker.finish(save: true) }
                Button("Discard ride", role: .destructive) { tracker.finish(save: false) }
            }
        }
    }
}

private struct GearCard: View {
    @EnvironmentObject var bike: BikeController

    var body: some View {
        Card {
            HStack(spacing: 10) {
                shiftButton(.down, systemImage: "minus", label: "Easier")
                VStack(spacing: 0) {
                    CardLabel("Gear")
                    Text("\(bike.gearIndex + 1)")
                        .font(.system(size: 120, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Brand.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.3)
                        .frame(minHeight: 60, idealHeight: 60, maxHeight: 140)
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.15), value: bike.gearIndex)
                    Text("of \(bike.gearCount) · ratio \(bike.gearRatio, specifier: "%.2f")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                shiftButton(.up, systemImage: "plus", label: "Harder")
            }
        }
    }

    private func shiftButton(_ direction: Shift, systemImage: String, label: String) -> some View {
        Button {
            bike.shift(direction)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.title.weight(.bold)).frame(height: 28)
                Text(label).font(.caption.weight(.semibold))
            }
            .foregroundStyle(Brand.orange)
            .frame(minWidth: 84, maxWidth: 84, minHeight: 90, idealHeight: 90, maxHeight: 190)
            .background(Brand.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// Before a ride: which route, or the hill for a free ride.
private struct RouteCard: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker

    var body: some View {
        Card {
            NavigationLink {
                RoutePickerView()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        CardLabel("Route")
                        Text(tracker.route?.name ?? "Free ride").font(.headline).lineLimit(1)
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Brand.orange)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let route = tracker.route {
                ElevationProfile(route: route, metric: bike.useMetric)
                    .frame(minHeight: 50, idealHeight: 50, maxHeight: 200)
            } else {
                Divider()
                TerrainStepper()
            }
        }
    }

    private var subtitle: String {
        guard let route = tracker.route else { return "Set the hill yourself, or tap to pick a route" }
        return "\(Fmt.distance(route.length, metric: bike.useMetric)) · \(Fmt.elevation(route.totalClimb, metric: bike.useMetric)) climbing"
    }
}

/// During a ride: progress, the hill now and the next one.
private struct ProgressCard: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker

    var body: some View {
        Card {
            HStack {
                Label(statusText, systemImage: tracker.state == .riding && !tracker.autoPaused ? "record.circle" : "pause.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Brand.orange)
                Spacer()
                Text(tracker.route?.name ?? "Free ride").font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)

            HStack {
                StatTile(value: Fmt.duration(tracker.elapsed), label: "time")
                StatTile(value: Fmt.distance(tracker.distance, metric: bike.useMetric), label: "distance")
                StatTile(value: Fmt.elevation(tracker.elevationGain, metric: bike.useMetric), label: "climbed")
                StatTile(value: "\(Int(tracker.energyKJ.rounded()))", label: "kcal")
            }

            if let route = tracker.route {
                ElevationProfile(route: route, position: tracker.distance, metric: bike.useMetric)
                    .frame(minHeight: 44, idealHeight: 44, maxHeight: 200)
                if tracker.routeComplete {
                    Label("Route complete! Keep riding or finish.", systemImage: "flag.checkered")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Brand.orange)
                } else {
                    gradeRow
                }
            } else {
                Divider()
                TerrainStepper()
            }
        }
    }

    private var gradeRow: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                CardLabel("Now")
                Text(Brand.grade(tracker.routeGrade)).font(.headline)
            }
            Spacer(minLength: 0)
            if let next = tracker.nextChange {
                let soon = next.distanceAhead <= RideTracker.soonDistance
                HStack(spacing: 6) {
                    Image(systemName: next.isHarder ? "arrow.up.right" : "arrow.down.right")
                    Text("\(Brand.grade(next.grade)) in \(Fmt.ahead(next.distanceAhead, metric: bike.useMetric))")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(soon ? Color.white : Brand.orange)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(soon ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Brand.orange.opacity(0.16)), in: Capsule())
                .accessibilityLabel("Next hill \(Brand.grade(next.grade)) in \(Fmt.ahead(next.distanceAhead, metric: bike.useMetric))")
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                CardLabel("Left")
                Text(Fmt.distance(tracker.distanceLeft, metric: bike.useMetric)).font(.headline)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private var statusText: String {
        if tracker.state == .paused { return "PAUSED" }
        return tracker.autoPaused ? "AUTO-PAUSED" : "RECORDING"
    }
}

struct RoutePickerView: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker
    @EnvironmentObject var store: RideStore
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var importError: String?

    private var gpxTypes: [UTType] {
        var types: [UTType] = [.xml]
        if let gpx = UTType("com.topografix.gpx") { types.insert(gpx, at: 0) }
        if let gpx = UTType(filenameExtension: "gpx") { types.insert(gpx, at: 0) }
        return types
    }

    var body: some View {
        List {
            Section {
                Button {
                    tracker.select(nil)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("Free ride").font(.headline)
                            Text("No route; set the hill yourself").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if tracker.route == nil { Image(systemName: "checkmark").foregroundStyle(Brand.orange) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Section {
                if store.customRoutes.isEmpty {
                    Text("Tap Import to add a GPX file from Strava, RideWithGPS, Garmin Connect or Komoot.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.customRoutes) { route in routeRow(route) }
                    .onDelete { offsets in
                        let doomed = offsets.map { store.customRoutes[$0] }
                        for route in doomed {
                            if tracker.route?.id == route.id { tracker.select(nil) }
                            store.deleteRoute(route)
                        }
                    }
            } header: {
                Text("Your routes")
            }

            ForEach(BuiltInRoutes.groups) { group in
                Section(group.name) {
                    ForEach(group.routes) { route in routeRow(route) }
                }
            }
        }
        .navigationTitle("Choose a route")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    importing = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: gpxTypes) { result in
            switch result {
            case .success(let url):
                do {
                    let route = try store.importGPX(from: url)
                    tracker.select(route)
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert("Couldn't import that file", isPresented: Binding(
            get: { importError != nil },
            set: { if !$0 { importError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importError ?? "")
        }
    }

    private func routeRow(_ route: Route) -> some View {
        Button {
            tracker.select(route)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.name).font(.headline).lineLimit(2)
                    Text("\(Fmt.distance(route.length, metric: bike.useMetric)) · \(Fmt.elevation(route.totalClimb, metric: bike.useMetric)) climbing")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                ElevationProfile(route: route, detail: 60, metric: bike.useMetric)
                    .frame(width: 90, height: 36)
                if tracker.route?.id == route.id {
                    Image(systemName: "checkmark").foregroundStyle(Brand.orange)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
