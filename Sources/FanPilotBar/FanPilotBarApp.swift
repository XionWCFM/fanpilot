import AppKit
import FanPilotCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock 아이콘 없이 메뉴바에만 표시 (번들 Info.plist의 LSUIElement와 동일)
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct FanPilotBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            Image(systemName: model.overrideActive ? "fan.fill" : "fan")
            Text(model.menuBarTitle)
        }
        .menuBarExtraStyle(.window)

        Window(L("FanPilot Settings", "FanPilot 설정"), id: "settings") {
            SettingsView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }
}
