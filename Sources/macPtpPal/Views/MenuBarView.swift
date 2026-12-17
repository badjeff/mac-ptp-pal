// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import SwiftUI

@MainActor
struct MenuBarView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var hid = HIDDeviceManager.shared
    @ObservedObject private var devices = DeviceCoordinator.shared
    @ObservedObject private var pipeline = EventPipeline.shared
    private let injector = InputInjector.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.and.hand.point.up.left.fill")
                    .font(.title2)
                Text("mac-ptp-pal").font(.headline)
                Spacer()
            }

            HStack {
                Text(devices.attachedName).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Circle()
                    .fill(pipeline.isEnabled && hid.accessStatus == .granted
                          ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
            }

            HStack {
                Text("Enabled")
                Spacer()
                Toggle("", isOn: Binding(
                    get: { pipeline.isEnabled },
                    set: { pipeline.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            if hid.accessStatus != .granted {
                VStack {
                    Divider()
                    Text("Input Monitoring is required to read touch reports.")
                        .font(.callout)
                        .foregroundStyle(Color(red: 0.55, green: 0.08, blue: 0.08))
                    Button {
                        if hid.accessStatus == .denied { hid.openInputMonitoringSettings() }
                        else { hid.requestInputMonitoringAccess() }
                    } label: {
                        Text(hid.accessStatus == .denied ? "Open System Settings…" : "Grant Access…")
                            .padding(3)
                    }
                    .controlSize(.small)
                }
            }

            if !injector.isTrusted {
                VStack {
                    Divider()
                    Text("Accessibility is required to move the cursor and click.")
                        .font(.callout)
                        .foregroundStyle(Color(red: 0.55, green: 0.08, blue: 0.08))
                    Button {
                        injector.requestAccess()
                    } label: {
                        Text("Grant Access…").padding(3)
                    }
                    .controlSize(.small)
                }
            }

            Divider()

            HStack {
                Button {
                    dismiss()
                    SettingsWindowController.shared.show()
                } label: {
                    Label("Settings", systemImage: "gearshape").padding(4)
                }
                Spacer()
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Label("Quit", systemImage: "power").padding(4)
                }
            }
        }
        .padding(14)
        .frame(width: 210)
    }
}
