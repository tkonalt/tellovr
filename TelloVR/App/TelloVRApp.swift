import SwiftUI

@main
struct TelloVRApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            FlightView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.controllers)
                .environmentObject(model.batteries)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .preferredColorScheme(.dark)
        }
    }
}
