// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI

private let labelWidth: CGFloat = 180

struct GeneralSettingsPane: View {
    @ObservedObject private var store = ConfigStore.shared
    @ObservedObject private var preview = TouchPreviewState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                Text("Cursor").font(.headline)
                SettingsRows.row("Cursor gain: \(Int(store.config.cursorPxPerMM)) px/mm") {
                    Slider(value: $store.config.cursorPxPerMM, in: 5 ... 80, step: 1)
                }
                SettingsRows.row("Scroll gain: \(String(format: "%.1f", store.config.scrollPixelsPerMM)) px/mm") {
                    Slider(value: $store.config.scrollPixelsPerMM, in: 1 ... 12, step: 0.5)
                }
            }

            Divider()

            Group {
                HStack {
                    Text("Inertial Glide").font(.headline)
                    Spacer()
                    Toggle("", isOn: $store.config.glideEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
                SettingsRows.row("Decay per tick: \(String(format: "%.2f", store.config.glideDecay))") {
                    Slider(value: $store.config.glideDecay, in: 0.80 ... 0.99, step: 0.01)
                }
                SettingsRows.row("Min launch velocity: \(Int(store.config.glideStartVelocity)) mm/s") {
                    Slider(value: $store.config.glideStartVelocity, in: 0 ... 300, step: 10)
                }
            }

            Divider()

            Text("Live Preview").font(.headline)
            TouchPreviewView(preview: preview)
                .frame(maxWidth: .infinity)
                .onAppear { preview.setActive(true) }
                .onDisappear { preview.setActive(false) }
        }
        .padding(16)
        .frame(width: 500)
    }
}

struct GesturesSettingsPane: View {
    @ObservedObject private var store = ConfigStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                Text("Tap Action").font(.headline)
                SettingsRows.actionRow("One finger", selection: $store.config.tap1Action)
                SettingsRows.actionRow("Two fingers", selection: $store.config.tap2Action)
                SettingsRows.actionRow("Three fingers", selection: $store.config.tap3Action)
                SettingsRows.actionRow("Four fingers", selection: $store.config.tap4Action)
            }

            Divider()

            Group {
                Text("One Finger Gestures").font(.headline)
                SettingsRows.toggle("Tap and retap to drag", isOn: $store.config.tapDragEnabled)
            }

            Divider()

            Group {
                Text("Two Fingers Gestures").font(.headline)
                SettingsRows.toggle("Natural scrolling", isOn: $store.config.twoFingerScrollEnabled)
                SettingsRows.toggle("Notification Center swipe", isOn: $store.config.notificationCenterEnabled)
                SettingsRows.toggle("Pinch to zoom", isOn: $store.config.enableMagnify)
                SettingsRows.toggle("Smart zoom (double-tap)", isOn: $store.config.smartZoomEnabled)
                SettingsRows.toggle("Rotate", isOn: $store.config.enableRotate)
            }

            Divider()

            Group {
                Text("More Gestures").font(.headline)
                SettingsRows.gestureRow("Three fingers swipe up", selection: $store.config.swipeUp3Action)
                SettingsRows.gestureRow("Three fingers swipe down", selection: $store.config.swipeDown3Action)
                SettingsRows.gestureRow("Four fingers pinch", selection: $store.config.pinch4Action)
                SettingsRows.gestureRow("Four fingers spread", selection: $store.config.spread4Action)
            }
        }
        .padding(16)
        .frame(width: 500)
    }
}

struct AboutSettingsPane: View {
    private let version = Bundle.main.object(
        forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"

    var body: some View {
        VStack(spacing: 10) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 96, height: 96)
            }
            Text("mac-ptp-pal").font(.title2).bold()
            Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
            Link("github.com/badjeff/mac-ptp-pal",
                 destination: URL(string: "https://github.com/badjeff/mac-ptp-pal")!)
            Divider()
            Text("Copyright © 2026 badjeff").font(.caption).foregroundStyle(.secondary)
            Text("MIT License").font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 420, height: 320)
    }
}

enum SettingsRows {
    static func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label).frame(width: labelWidth, alignment: .leading)
            content()
        }
    }

    static func actionRow(_ label: String, selection: Binding<Int>) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label).frame(width: labelWidth, alignment: .leading)
            Picker("", selection: selection) {
                Text("Left Click").tag(1)
                Text("Right Click").tag(2)
                Text("Middle Click").tag(3)
                Text("Off").tag(0)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func gestureRow(_ label: String, selection: Binding<Int>) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label).frame(width: labelWidth, alignment: .leading)
            Picker("", selection: selection) {
                Text("Off").tag(0)
                Text("Mission Control").tag(1)
                Text("App Exposé").tag(2)
                Text("Notification Center").tag(3)
                Text("Launchpad").tag(4)
                Text("Show Desktop").tag(5)
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func toggle(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label).frame(width: labelWidth, alignment: .leading)
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }
}
