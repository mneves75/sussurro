// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Sussurro",
    platforms: [
        .macOS("26.0"),
        .iOS("26.0")
    ],
    products: [
        .library(name: "SussurroCore", targets: ["SussurroCore"]),
        .executable(name: "Sussurro", targets: ["SussurroApp"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/BradleyFarquharson/cohere-metal.git",
            revision: "3ff826a9d4ffd43a42632aed550627dab60c6408"
        )
    ],
    targets: [
        .target(
            name: "SussurroCore",
            dependencies: [
                .product(name: "CohereMetal", package: "cohere-metal")
            ],
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
        .executableTarget(
            name: "SussurroApp",
            dependencies: ["SussurroCore"],
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
        .testTarget(
            name: "SussurroCoreTests",
            dependencies: ["SussurroCore"],
            swiftSettings: [
                .enableUpcomingFeature("NonisolatedNonsendingByDefault")
            ]
        ),
    ]
)
