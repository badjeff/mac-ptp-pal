// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI

@main
struct MacPtpPalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("mac-ptp-pal", systemImage: "rectangle.and.hand.point.up.left.fill") {
            MenuBarView()
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        EventPipeline.shared.start()
        DeviceCoordinator.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        EventPipeline.shared.stop()
        DeviceCoordinator.shared.stop()
        HIDDeviceManager.shared.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
