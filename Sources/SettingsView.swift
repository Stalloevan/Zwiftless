import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var bike: BikeController
    @EnvironmentObject var tracker: RideTracker
    @State private var confirmForget = false
    @AppStorage(StatsWindow.autoKey) private var autoFloat = true
    @AppStorage(LiveActivityManager.modeKey) private var liveActivityMode = LiveActivityMode.ride.rawValue

    private var weightBinding: Binding<Double> {
        Binding(
            get: { bike.useMetric ? bike.riderKg : (bike.riderKg * 2.20462).rounded() },
            set: { bike.riderKg = bike.useMetric ? $0 : $0 / 2.20462 }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: weightBinding, in: bike.useMetric ? 30...200 : 66...440, step: 1) {
                        Text("Your weight: \(Int(weightBinding.wrappedValue)) \(bike.useMetric ? "kg" : "lb")")
                    }
                    Toggle("Metric units", isOn: $bike.useMetric)
                } header: {
                    Text("Rider")
                } footer: {
                    Text("Used to work out how hard each gear feels on hills.")
                }

                Section {
                    Picker("Shifting method", selection: $bike.mode) {
                        ForEach(TrainerMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Toggle("Swap shift buttons", isOn: $bike.swapButtons)
                } header: {
                    Text("Shifting")
                } footer: {
                    Text("Automatic uses the KICKR's built-in Zwift shifting when it has it, and power targets otherwise. On the Click, + and Y shift harder; B and – shift easier.")
                }

                Section {
                    VStack(alignment: .leading) {
                        Text("Hill difficulty: \(Int((tracker.hillDifficulty * 100).rounded()))%")
                        Slider(value: $tracker.hillDifficulty, in: 0.25...1, step: 0.05)
                    }
                } header: {
                    Text("Routes")
                } footer: {
                    Text("How much of a route's real steepness you feel, like Zwift's trainer difficulty. At 50% an 8% climb feels like 4%. Speed and distance still use the real grade.")
                }

                Section {
                    Toggle("Open when I leave during a ride", isOn: $autoFloat)
                        .onChange(of: autoFloat) { _ in StatsWindow.shared.updateAutoStart() }
                } header: {
                    Text("Floating stats")
                } footer: {
                    Text("During a ride, your stats float over other apps in a small window. Its back button shifts easier and its forward button shifts harder. Keep your video in its own app, not in picture-in-picture: iOS only shows one floating window at a time.")
                }

                Section {
                    Picker("Show on Lock Screen", selection: $liveActivityMode) {
                        ForEach(LiveActivityMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .onChange(of: liveActivityMode) { raw in
                        LiveActivityManager.shared.setMode(LiveActivityMode(rawValue: raw) ?? .ride)
                    }
                } header: {
                    Text("Live Activity")
                } footer: {
                    Text("Shows your gear, power, cadence and ride progress on the Lock Screen and in the Dynamic Island. By default it appears when you start a ride and goes away when you finish.")
                }

                Section {
                    ForEach(bike.controllers) { controller in
                        HStack {
                            Text(controller.name)
                            Spacer()
                            Text(controller.connected ? "Connected" : "Asleep")
                                .foregroundStyle(controller.connected ? AnyShapeStyle(Brand.orange) : AnyShapeStyle(.secondary))
                        }
                    }
                    Button("Search for devices") { bike.startScan() }
                        .disabled(bike.isScanning)
                    Button("Forget paired devices", role: .destructive) { confirmForget = true }
                } header: {
                    Text("Devices")
                } footer: {
                    if bike.controllers.contains(where: \.lockedToZwift) {
                        Text("Zwift may block the left side of the Click. The right side always works.")
                    }
                }

                Section("Troubleshooting") {
                    NavigationLink("Connection log") { LogView().environmentObject(bike) }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Forget your trainer and Click?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget and search again", role: .destructive) { bike.forgetDevices() }
            } message: {
                Text("Zwiftless will disconnect and look for devices again.")
            }
        }
    }
}

struct LogView: View {
    @EnvironmentObject var bike: BikeController

    var body: some View {
        List(Array(bike.log.enumerated().reversed()), id: \.offset) { item in
            Text(item.element)
                .font(.caption.monospaced())
        }
        .navigationTitle("Connection log")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Copy") {
                    UIPasteboard.general.string = bike.log.joined(separator: "\n")
                }
            }
        }
    }
}
