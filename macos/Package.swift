// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PrismLauncherMac",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "PrismCore", targets: ["PrismCore"]),
        .library(name: "PrismUI", targets: ["PrismUI"]),
        .executable(name: "PrismLauncher", targets: ["PrismLauncher"])
    ],
    targets: [
        .target(
            name: "PrismCore",
            dependencies: [],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "PrismUI",
            dependencies: ["PrismCore"]
        ),
        .executableTarget(
            name: "PrismLauncher",
            dependencies: ["PrismUI", "PrismCore"]
        ),
        .testTarget(
            name: "PrismCoreTests",
            dependencies: ["PrismCore"]
        ),
        .testTarget(
            name: "PrismUITests",
            dependencies: ["PrismUI", "PrismCore"]
        )
    ]
)
