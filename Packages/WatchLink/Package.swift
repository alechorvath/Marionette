// swift-tools-version: 6.2
// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import PackageDescription

let package = Package(
    name: "WatchLink",
    // watchOS 10 is the last system for the Apple Watch Series 4, Series 5 and the first SE.
    platforms: [.iOS(.v26), .macOS(.v26), .visionOS(.v26), .watchOS(.v10)],
    products: [
        .library(name: "WatchLink", targets: ["WatchLink"]),
    ],
    targets: [
        .target(name: "WatchLink"),
        .testTarget(name: "WatchLinkTests", dependencies: ["WatchLink"]),
    ],
    swiftLanguageModes: [.v6]
)
