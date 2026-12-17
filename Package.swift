// swift-tools-version:5.9

// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import PackageDescription

let package = Package(
    name: "mac-ptp-pal",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "mac-ptp-pal", targets: ["macPtpPal"])
    ],
    targets: [
        .target(name: "PTPCore", path: "Sources/PTPCore"),
        .executableTarget(
            name: "macPtpPal",
            dependencies: ["PTPCore"],
            path: "Sources/macPtpPal",
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags([
                "-Xlinker", "-sectcreate",
                "-Xlinker", "__TEXT",
                "-Xlinker", "__info_plist",
                "-Xlinker", "Sources/macPtpPal/Info.plist",
            ])]
        ),
    ]
)
