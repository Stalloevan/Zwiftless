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
                .foregroundStyle(Color.orange.opacity(0.35))
                LineMark(
                    x: .value("Distance", Fmt.distanceUnits(points[i].d, metric: metric)),
                    y: .value("Elevation", points[i].e)
                )
                .foregroundStyle(Color.orange)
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
            VStack(alignment: .leading) {
                Text("Terrain").font(.headline)
                Text(bike.grade == 0 ? "Flat road" : "\(Fmt.grade(bike.grade)) grade")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

struct RideCard: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker
    @State private var confirmFinish = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tracker.state == .idle {
                idleContent
            } else {
                activeContent
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .confirmationDialog("Finish this ride?", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("Save ride") { tracker.finish(save: true) }
            Button("Discard ride", role: .destructive) { tracker.finish(save: false) }
        }
    }

    // MARK: Before the ride

    @ViewBuilder private var idleContent: some View {
        NavigationLink {
            RoutePickerView()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ROUTE").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(tracker.route?.name ?? "Free ride").font(.headline)
                    if let route = tracker.route {
                        Text("\(Fmt.distance(route.length, metric: bike.useMetric)) · \(Fmt.elevation(route.totalClimb, metric: bike.useMetric)) climbing")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Set the hill yourself").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if let route = tracker.route {
            ElevationProfile(route: route, position: 0, metric: bike.useMetric)
                .frame(height: 80)
        } else {
            TerrainStepper()
        }

        Button {
            tracker.start()
        } label: {
            Label("Start ride", systemImage: "play.fill")
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)
    }

    // MARK: During the ride

    @ViewBuilder private var activeContent: some View {
        HStack {
            Text(statusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tracker.state == .paused || tracker.autoPaused ? Color.orange : Color.green)
            Spacer()
            if let route = tracker.route {
                Text(route.name).font(.caption).foregroundStyle(.secondary)
            }
        }

        HStack {
            metric(Fmt.duration(tracker.elapsed), "time")
            metric(Fmt.distance(tracker.distance, metric: bike.useMetric), "distance")
            metric(Fmt.elevation(tracker.elevationGain, metric: bike.useMetric), "climbed")
            metric("\(Int(tracker.energyKJ.rounded()))", "kcal")
        }

        if let route = tracker.route {
            ElevationProfile(route: route, position: tracker.distance, metric: bike.useMetric)
                .frame(height: 100)
            if tracker.routeComplete {
                Label("Route complete! Keep riding or finish.", systemImage: "flag.checkered")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                HStack {
                    Text("\(Fmt.grade(tracker.routeGrade)) grade").monospacedDigit()
                    Spacer()
                    Text("\(Fmt.distance(tracker.distanceLeft, metric: bike.useMetric)) to go").monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        } else {
            TerrainStepper()
        }

        HStack(spacing: 12) {
            if tracker.state == .riding {
                Button {
                    tracker.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    tracker.resume()
                } label: {
                    Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            }
            Button {
                confirmFinish = true
            } label: {
                Label("Finish", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.red)
        }
    }

    private var statusText: String {
        if tracker.state == .paused { return "PAUSED" }
        if tracker.autoPaused { return "AUTO-PAUSED · start pedaling" }
        return "RECORDING"
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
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
                        if tracker.route == nil { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Section("Built-in routes") {
                ForEach(BuiltInRoutes.all) { route in routeRow(route) }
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
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
