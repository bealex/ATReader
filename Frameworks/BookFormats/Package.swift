// swift-tools-version: 6.0
//
//  Copyright © 2026–2027 Alexander Babaev.
//  Licensed under the MIT License. See LICENSE in the repository root.
//

import PackageDescription

let package = Package(
    name: "BookFormats",
    defaultLocalization: "en",
    platforms: [ .iOS("26.0"), .macOS(.v15) ],
    products: [
        .library(name: "BookFormats", targets: [ "BookFormats" ])
    ],
    dependencies: [
        .package(path: "../BookKit")
    ],
    targets: [
        .target(name: "BookFormats", dependencies: [ "BookKit" ], swiftSettings: [ .swiftLanguageMode(.v6) ]),
        .testTarget(
            name: "BookFormatsTests",
            dependencies: [ "BookFormats", "BookKit" ],
            swiftSettings: [ .swiftLanguageMode(.v6) ]
        ),
    ]
)
