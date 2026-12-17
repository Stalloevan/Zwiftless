import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var bike: BikeController
    @Environment(\.dismiss) private var dismiss
    @State private var confirmForget = false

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

                Section("Devices") {
                    Button("Search for devices") { bike.startScan() }
                        .disabled(bike.isScanning)
                    Button("Forget paired devices", role: .destructive) { confirmForget = true }
                }

                Section("Troubleshooting") {
                    NavigationLink("Connection log") { LogView().environmentObject(bike) }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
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
