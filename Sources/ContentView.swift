import SwiftUI
import CoreBluetooth

struct ContentView: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker
    @EnvironmentObject var store: RideStore
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    StatusCard()
                    GearCard()
                    StatsRow()
                    RideCard()
                    FloatingStatsCard()
                    Text("Zwiftless keeps shifting while you watch videos in other apps. Just don't swipe it away in the app switcher.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Zwiftless")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    NavigationLink {
                        HistoryView()
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("Ride history")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .onChange(of: scenePhase) { phase in
                // iOS only allows starting a Live Activity while the app is on screen.
                if phase == .active { LiveActivityManager.shared.refresh(urgent: true) }
                StatsWindow.shared.scenePhaseChanged(phase)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(bike)
                    .environmentObject(tracker)
                    .environmentObject(store)
            }
        }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct StatusDot: View {
    let on: Bool
    var body: some View {
        Circle()
            .fill(on ? Color.green : Color.orange)
            .frame(width: 10, height: 10)
    }
}

private struct StatusCard: View {
    @EnvironmentObject var bike: BikeController

    var body: some View {
        Card {
            if bike.bluetoothState != .poweredOn {
                Label(bluetoothMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                StatusDot(on: bike.trainerConnected)
                VStack(alignment: .leading) {
                    Text(bike.trainerName ?? "Looking for your trainer…").font(.headline)
                    if bike.trainerConnected {
                        Text(bike.activeMode.label).font(.subheadline).foregroundStyle(.secondary)
                    } else if bike.trainerName != nil {
                        Text("Waiting for it to wake up").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if bike.controllers.isEmpty {
                HStack {
                    StatusDot(on: false)
                    Text("Looking for your Click… press a button on it to wake it.")
                        .font(.subheadline)
                }
            }
            ForEach(bike.controllers) { controller in
                HStack {
                    StatusDot(on: controller.connected)
                    VStack(alignment: .leading) {
                        Text(controller.name).font(.headline)
                        if controller.lockedToZwift {
                            Text("Zwift may block this side; the right side always works")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if bike.isScanning {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Searching…").font(.subheadline).foregroundStyle(.secondary)
                }
            } else if bike.trainerName == nil || bike.controllers.isEmpty {
                Button("Search for devices") { bike.startScan() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var bluetoothMessage: String {
        switch bike.bluetoothState {
        case .poweredOff: return "Bluetooth is off"
        case .unauthorized: return "Allow Bluetooth for Zwiftless in Settings"
        case .unsupported: return "This device has no Bluetooth LE"
        default: return "Starting Bluetooth…"
        }
    }
}

private struct GearCard: View {
    @EnvironmentObject var bike: BikeController

    var body: some View {
        Card {
            VStack(spacing: 4) {
                Text("GEAR").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(bike.gearIndex + 1)")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.15), value: bike.gearIndex)
                Text("of \(bike.gearCount) · ratio \(bike.gearRatio, specifier: "%.2f")")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 12) {
                shiftButton(.down, systemImage: "minus", label: "Easier")
                shiftButton(.up, systemImage: "plus", label: "Harder")
            }
        }
    }

    private func shiftButton(_ direction: Shift, systemImage: String, label: String) -> some View {
        Button {
            bike.shift(direction)
        } label: {
            Label(label, systemImage: systemImage)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.borderedProminent)
        .tint(direction == .up ? .orange : .blue)
    }
}

private struct StatsRow: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker

    var body: some View {
        HStack(spacing: 12) {
            stat("\(bike.power)", "watts")
            stat("\(bike.cadence)", "rpm")
            stat(Fmt.speedValue(tracker.speed, metric: bike.useMetric), Fmt.speedUnit(metric: bike.useMetric))
        }
    }

    private func stat(_ value: String, _ unit: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}
