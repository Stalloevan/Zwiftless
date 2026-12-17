import SwiftUI

@main
struct ZwiftlessApp: App {
    // Created at launch, including when iOS relaunches the app in the background for Bluetooth.
    @StateObject private var bike = BikeController.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bike)
        }
    }
}
