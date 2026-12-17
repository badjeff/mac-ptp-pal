// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import Foundation

extension Notification.Name {
    static let macPtpPalConfigChanged = Notification.Name("macPtpPalConfigChanged")
}

struct AppConfig: Codable {
    var glideEnabled = true
    var glideDecay = 0.93
    var glideStartVelocity = 60.0
    var glideMaxDuration = 2.95
    var enableMagnify = true
    var smartZoomEnabled = true
    var enableRotate = true
    var swipeUp3Action = 1
    var swipeDown3Action = 2
    var notificationCenterEnabled = true
    var pinch4Action = 4
    var spread4Action = 5
    var tapDragEnabled = true
    var tap1Action = 1
    var tap2Action = 2
    var tap3Action = 0
    var tap4Action = 0
    var twoFingerScrollEnabled = true
    var cursorPxPerMM = 25.0
    var scrollPixelsPerMM = 3.0

    private enum CodingKeys: String, CodingKey {
        case glideEnabled, glideDecay, glideStartVelocity, glideMaxDuration
        case enableMagnify, smartZoomEnabled, enableRotate
        case swipeUp3Action, swipeDown3Action, notificationCenterEnabled
        case pinch4Action, spread4Action, tapDragEnabled
        case tap1Action, tap2Action, tap3Action, tap4Action
        case twoFingerScrollEnabled, cursorPxPerMM, scrollPixelsPerMM
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        glideEnabled = try c.decodeIfPresent(Bool.self, forKey: .glideEnabled) ?? true
        glideDecay = try c.decodeIfPresent(Double.self, forKey: .glideDecay) ?? 0.93
        glideStartVelocity = try c.decodeIfPresent(Double.self, forKey: .glideStartVelocity) ?? 60.0
        glideMaxDuration = try c.decodeIfPresent(Double.self, forKey: .glideMaxDuration) ?? 2.95
        enableMagnify = try c.decodeIfPresent(Bool.self, forKey: .enableMagnify) ?? true
        smartZoomEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartZoomEnabled) ?? true
        enableRotate = try c.decodeIfPresent(Bool.self, forKey: .enableRotate) ?? true
        swipeUp3Action = try c.decodeIfPresent(Int.self, forKey: .swipeUp3Action) ?? 1
        swipeDown3Action = try c.decodeIfPresent(Int.self, forKey: .swipeDown3Action) ?? 2
        notificationCenterEnabled = try c.decodeIfPresent(
            Bool.self, forKey: .notificationCenterEnabled) ?? true
        pinch4Action = try c.decodeIfPresent(Int.self, forKey: .pinch4Action) ?? 4
        spread4Action = try c.decodeIfPresent(Int.self, forKey: .spread4Action) ?? 5
        tapDragEnabled = try c.decodeIfPresent(Bool.self, forKey: .tapDragEnabled) ?? true
        tap1Action = try c.decodeIfPresent(Int.self, forKey: .tap1Action) ?? 1
        tap2Action = try c.decodeIfPresent(Int.self, forKey: .tap2Action) ?? 2
        tap3Action = try c.decodeIfPresent(Int.self, forKey: .tap3Action) ?? 0
        tap4Action = try c.decodeIfPresent(Int.self, forKey: .tap4Action) ?? 0
        twoFingerScrollEnabled = try c.decodeIfPresent(
            Bool.self, forKey: .twoFingerScrollEnabled) ?? true
        cursorPxPerMM = try c.decodeIfPresent(Double.self, forKey: .cursorPxPerMM) ?? 25.0
        scrollPixelsPerMM = try c.decodeIfPresent(Double.self, forKey: .scrollPixelsPerMM) ?? 3.0
    }
}

@MainActor
final class ConfigStore: ObservableObject {
    static let shared = ConfigStore()

    @Published var config: AppConfig {
        didSet {
            save()
            NotificationCenter.default.post(name: .macPtpPalConfigChanged, object: nil)
        }
    }

    private let url: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory,
                                           in: .userDomainMask).first!
        url = dir.appendingPathComponent("mac-ptp-pal/config.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            config = decoded
        } else {
            config = AppConfig()
        }
    }

    func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(config) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
