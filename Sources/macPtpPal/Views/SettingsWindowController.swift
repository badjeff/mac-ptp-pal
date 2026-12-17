// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI

final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    static let shared = SettingsWindowController()

    private enum Pane: String {
        case general
        case gestures
        case about

        var title: String {
            switch self {
            case .general: return "General"
            case .gestures: return "Gestures"
            case .about: return "About"
            }
        }

        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .gestures: return "hand.raised"
            case .about: return "info.circle"
            }
        }

        var contentSize: NSSize {
            switch self {
            case .general: return NSSize(width: 500, height: 600)
            case .gestures: return NSSize(width: 500, height: 440)
            case .about: return NSSize(width: 420, height: 320)
            }
        }

        var identifier: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier(rawValue: rawValue)
        }
    }

    private var window: NSWindow?
    private var pane: Pane = .general
    private lazy var generalController = NSHostingController(rootView: GeneralSettingsPane())
    private lazy var gesturesController = NSHostingController(rootView: GesturesSettingsPane())
    private lazy var aboutController = NSHostingController(rootView: AboutSettingsPane())

    @MainActor
    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Pane.general.contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 360)
        window.delegate = self

        let toolbar = NSToolbar(identifier: "MacPtpPalSettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        window.toolbar = toolbar
        window.toolbarStyle = .preference

        window.center()

        self.window = window
        selectPane(.general)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in
            self?.window?.toolbar?.selectedItemIdentifier = Pane.general.identifier
        }
    }

    @MainActor
    private func selectPane(_ newPane: Pane, resize: Bool = true) {
        guard let window else { return }
        pane = newPane
        switch newPane {
        case .general: window.contentViewController = generalController
        case .gestures: window.contentViewController = gesturesController
        case .about: window.contentViewController = aboutController
        }
        window.toolbar?.selectedItemIdentifier = newPane.identifier
        if resize {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                window.animator().setContentSize(newPane.contentSize)
            }
        }
    }

    @objc private func selectToolbarItem(_ sender: NSToolbarItem) {
        guard let selected = Pane(rawValue: sender.itemIdentifier.rawValue) else { return }
        Task { @MainActor in self.selectPane(selected) }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = Pane(rawValue: itemIdentifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = pane.title
        item.toolTip = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol,
                             accessibilityDescription: pane.title)
        item.target = self
        item.action = #selector(selectToolbarItem(_:))
        return item
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Pane.general.identifier, Pane.gestures.identifier, Pane.about.identifier]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Pane.general.identifier, Pane.gestures.identifier, Pane.about.identifier]
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Pane.general.identifier, Pane.gestures.identifier, Pane.about.identifier]
    }

    func windowWillClose(_ notification: Notification) {
        window?.orderOut(nil)
        Task { @MainActor in TouchPreviewState.shared.setActive(false) }
    }
}
