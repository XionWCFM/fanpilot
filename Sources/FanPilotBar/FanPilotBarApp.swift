import FanPilotCore
import SwiftUI

@MainActor
final class BarLabel: ObservableObject {
    @Published private(set) var text = "--°"
    @Published private(set) var active = false

    func set(_ t: String, _ a: Bool) {
        if text != t { text = t }
        if active != a { active = a }
    }
}

struct BarLabelView: View {
    @ObservedObject var label: BarLabel

    var body: some View {
        Image(systemName: label.active ? "fan.fill" : "fan")
        Text(label.text)
    }
}

@main
struct FanPilotBarApp: App {
    private let model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            BarLabelView(label: model.label)
        }
        .menuBarExtraStyle(.window)

        Window(L("FanPilot Settings", "FanPilot 설정"), id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}
