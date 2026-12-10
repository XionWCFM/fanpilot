import FanPilotCore
import SwiftUI

@main
struct FanPilotBarApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            Image(systemName: model.liveOverride != nil ? "fan.fill" : "fan")
            Text(model.menuBarTitle)
        }
        .menuBarExtraStyle(.window)

        Window(L("FanPilot Settings", "FanPilot 설정"), id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}
