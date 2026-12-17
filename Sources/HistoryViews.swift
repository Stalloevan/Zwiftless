import SwiftUI
import Charts

struct HistoryView: View {
    @EnvironmentObject var store: RideStore
    @EnvironmentObject var bike: BikeController

    private var totalDistance: Double { store.rides.reduce(0) { $0 + $1.distance } }
    private var totalTime: Double { store.rides.reduce(0) { $0 + $1.duration } }

    var body: some View {
        List {
            if store.rides.isEmpty {
                Text("No rides yet. Tap Start ride on the main screen and your rides will show up here.")
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    HStack {
                        total("\(store.rides.count)", store.rides.count == 1 ? "ride" : "rides")
                        total(Fmt.distance(totalDistance, metric: bike.useMetric), "total")
                        total(Fmt.duration(totalTime), "riding time")
                    }
                }
                Section {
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
        }
        .navigationTitle("Rides")
    }

    private func total(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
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
                    Text("RECOVERED").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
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
        List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    stat(Fmt.duration(ride.duration), "time")
                    stat(Fmt.distance(ride.distance, metric: bike.useMetric), "distance")
                    stat(Fmt.speedValue(ride.avgSpeed, metric: bike.useMetric) + " " + Fmt.speedUnit(metric: bike.useMetric), "avg speed")
                    stat("\(ride.avgPower) W", "avg power")
                    stat("\(ride.maxPower) W", "max power")
                    stat("\(ride.avgCadence) rpm", "avg cadence")
                    stat(Fmt.elevation(ride.elevationGain, metric: bike.useMetric), "climbed")
                    stat("\(Int(ride.energyKJ.rounded()))", "kcal")
                    stat("\(Int(ride.energyKJ.rounded())) kJ", "work")
                }
                .padding(.vertical, 6)
            }

            if !samples.isEmpty {
                Section("Power") {
                    PowerChart(samples: samples).frame(height: 160)
                }
                Section("Elevation") {
                    ElevationChart(samples: samples, metric: bike.useMetric).frame(height: 120)
                }
            } else if loaded {
                Text("No detailed data for this ride.").foregroundStyle(.secondary)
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

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption).foregroundStyle(.secondary)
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
                .foregroundStyle(Color.orange)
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
                .foregroundStyle(Color.orange.opacity(0.35))
            }
        }
        .chartYScale(domain: low...high)
        .chartYAxis(.hidden)
        .chartXAxisLabel(metric ? "km" : "mi")
    }
}
