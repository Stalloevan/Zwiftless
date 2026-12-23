import SwiftUI
import Charts

struct HistoryView: View {
    @EnvironmentObject var store: RideStore
    @AppStorage("statsPeriod") private var periodRaw = StatsPeriod.week.rawValue
    @State private var demoDetail = BikeController.shared.demoMode && UserDefaults.standard.bool(forKey: "detail")

    private var period: StatsPeriod { StatsPeriod(rawValue: periodRaw) ?? .week }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Period", selection: $periodRaw) {
                        ForEach(StatsPeriod.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    AveragesGrid(averages: store.averages(for: period), period: period)
                } header: {
                    Text("Averages")
                }

                Section("Rides") {
                    if store.rides.isEmpty {
                        Text("No rides yet. Tap Start ride on the Ride tab and your rides will show up here.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.rides) { ride in
                        NavigationLink {
                            RideDetailView(ride: ride)
                        } label: {
                            RideRow(ride: ride)
                        }
                    }
                    .onDelete { offsets in
                        let doomed = offsets.map { store.rides[$0] }
                        doomed.forEach(store.delete)
                    }
                }
            }
            .navigationDestination(isPresented: $demoDetail) {
                if let ride = store.rides.first { RideDetailView(ride: ride) }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct AveragesGrid: View {
    @EnvironmentObject var bike: BikeController
    let averages: RideAverages
    let period: StatsPeriod

    var body: some View {
        if averages.count == 0 {
            Text("No rides in \(period.explanation).").foregroundStyle(.secondary)
        } else {
            VStack(spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    StatTile(value: Fmt.duration(averages.duration), label: "time")
                    StatTile(value: Fmt.distance(averages.distance, metric: bike.useMetric), label: "distance")
                    StatTile(value: Fmt.speedValue(averages.speed, metric: bike.useMetric), label: Fmt.speedUnit(metric: bike.useMetric))
                    StatTile(value: Fmt.elevation(averages.elevationGain, metric: bike.useMetric), label: "climbed")
                    StatTile(value: "\(Int(averages.power.rounded()))", label: "watts")
                    StatTile(value: "\(Int(averages.cadence.rounded()))", label: "rpm")
                    StatTile(value: "\(Int(averages.energyKJ.rounded()))", label: "kcal")
                    StatTile(value: "\(averages.count)", label: averages.count == 1 ? "ride" : "rides")
                }
                Text("Per ride over \(period.explanation). In total: \(Fmt.distance(averages.totalDistance, metric: bike.useMetric)) in \(Fmt.duration(averages.totalDuration)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
        }
    }
}

private struct RideRow: View {
    @EnvironmentObject var bike: BikeController
    let ride: RideSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(ride.routeName ?? "Free ride").font(.headline)
                if ride.recovered {
                    Text("RECOVERED").font(.caption2.weight(.semibold)).foregroundStyle(Brand.orange)
                }
            }
            Text(ride.date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(Fmt.duration(ride.duration)) · \(Fmt.distance(ride.distance, metric: bike.useMetric)) · \(ride.avgPower) W avg")
                .font(.subheadline)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }
}

struct RideDetailView: View {
    @EnvironmentObject var store: RideStore
    @EnvironmentObject var bike: BikeController
    let ride: RideSummary
    @State private var samples: [RideSample] = []
    @State private var loaded = false

    var body: some View {
        FitScreen {
            Card {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                    StatTile(value: Fmt.duration(ride.duration), label: "time")
                    StatTile(value: Fmt.distance(ride.distance, metric: bike.useMetric), label: "distance")
                    StatTile(value: Fmt.speedValue(ride.avgSpeed, metric: bike.useMetric), label: "avg " + Fmt.speedUnit(metric: bike.useMetric))
                    StatTile(value: "\(ride.avgPower) W", label: "avg power")
                    StatTile(value: "\(ride.maxPower) W", label: "max power")
                    StatTile(value: "\(ride.avgCadence)", label: "avg rpm")
                    StatTile(value: Fmt.elevation(ride.elevationGain, metric: bike.useMetric), label: "climbed")
                    StatTile(value: "\(Int(ride.energyKJ.rounded()))", label: "kcal")
                    StatTile(value: "\(Int(ride.energyKJ.rounded())) kJ", label: "work")
                }
            }
            if !samples.isEmpty {
                Card {
                    CardLabel("Power")
                    PowerChart(samples: samples).frame(minHeight: 90, idealHeight: 90, maxHeight: .infinity)
                }
                Card {
                    CardLabel("Elevation")
                    ElevationChart(samples: samples, metric: bike.useMetric)
                        .frame(minHeight: 70, idealHeight: 70, maxHeight: .infinity)
                }
            } else {
                Text(loaded ? "No detailed data for this ride." : "Loading…").foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .navigationTitle(ride.routeName ?? "Free ride")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            store.loadSamples(for: ride.id) { result in
                samples = result.downsampled(to: 400)
                loaded = true
            }
        }
    }
}

private struct PowerChart: View {
    let samples: [RideSample]

    var body: some View {
        Chart {
            ForEach(samples.indices, id: \.self) { i in
                LineMark(
                    x: .value("Minutes", Double(samples[i].t) / 60),
                    y: .value("Watts", samples[i].p)
                )
                .foregroundStyle(Brand.orange)
            }
        }
        .chartXAxisLabel("minutes")
        .chartYAxisLabel("W")
    }
}

private struct ElevationChart: View {
    let samples: [RideSample]
    let metric: Bool

    var body: some View {
        let elevations = samples.map(\.e)
        let low = (elevations.min() ?? 0) - 5
        let high = max((elevations.max() ?? 0) + 5, low + 20)
        Chart {
            ForEach(samples.indices, id: \.self) { i in
                AreaMark(
                    x: .value("Distance", Fmt.distanceUnits(samples[i].d, metric: metric)),
                    yStart: .value("Base", low),
                    yEnd: .value("Elevation", samples[i].e)
                )
                .foregroundStyle(Brand.orange.opacity(0.35))
            }
        }
        .chartYScale(domain: low...high)
        .chartYAxis(.hidden)
        .chartXAxisLabel(metric ? "km" : "mi")
    }
}
