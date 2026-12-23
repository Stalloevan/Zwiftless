import SwiftUI

@main
struct ZwiftlessApp: App {
    // Created at launch, including when iOS relaunches the app in the background for Bluetooth.
    @StateObject private var bike = BikeController.shared
    @StateObject private var tracker = RideTracker.shared
    @StateObject private var store = RideStore.shared
    @StateObject private var floating = StatsWindow.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bike)
                .onAppear { bike.startDemo() }
                .environmentObject(tracker)
                .environmentObject(store)
                .environmentObject(floating)
        }
    }
}
