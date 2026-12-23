import SwiftUI
import CoreBluetooth

enum AppTab: String { case ride, history, settings }

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = AppTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .ride

    var body: some View {
        ZStack {
            // The floating window's picture lives behind the tabs, so it's there whichever tab is open.
            if !UserDefaults.standard.bool(forKey: "front") { StatsSource()
                .aspectRatio(16 / 9, contentMode: .fit)
                .accessibilityHidden(true) }
            TabView(selection: $tab) {
                RideView()
                    .tabItem { Label("Ride", systemImage: "bicycle") }
                    .tag(AppTab.ride)
                HistoryView()
                    .tabItem { Label("History", systemImage: "chart.bar.fill") }
                    .tag(AppTab.history)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                    .tag(AppTab.settings)
            }
        }
        .overlay { if UserDefaults.standard.bool(forKey: "front") { StatsSource().frame(width: 480, height: 270) } }
        .tint(Brand.orange)
        .onChange(of: scenePhase) { phase in
            // iOS only allows starting a Live Activity while the app is on screen.
            if phase == .active { LiveActivityManager.shared.refresh(urgent: true) }
            StatsWindow.shared.scenePhaseChanged(phase)
        }
    }
}

/// Trainer and Click connection, in one line.
struct DeviceBar: View {
    @EnvironmentObject var bike: BikeController

    var body: some View {
        Card {
            if bike.bluetoothState != .poweredOn {
                Label(bluetoothMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Brand.orange)
            } else {
                HStack(spacing: 14) {
                    device(bike.trainerName ?? "Trainer", on: bike.trainerConnected)
                    device(clickLabel, on: bike.controllers.contains { $0.connected })
                    Spacer(minLength: 0)
                    if bike.isScanning {
                        ProgressView()
                    } else if bike.trainerName == nil || bike.controllers.isEmpty {
                        Button("Search") { bike.startScan() }
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
        }
    }

    private var clickLabel: String {
        let connected = bike.controllers.filter(\.connected).count
        return connected > 1 ? "Click ×\(connected)" : "Click"
    }

    private func device(_ name: String, on: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: on ? "checkmark.circle.fill" : "circle.dotted")
                .foregroundStyle(on ? AnyShapeStyle(Brand.orange) : AnyShapeStyle(.secondary))
            Text(name)
                .foregroundStyle(on ? .primary : .secondary)
                .lineLimit(1)
        }
        .font(.subheadline.weight(.medium))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(on ? "connected" : "not connected")")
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
