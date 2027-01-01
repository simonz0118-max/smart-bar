// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SmartBar",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SmartBar", targets: ["SmartBar"])
    ],
    targets: [
        .executableTarget(
            name: "SmartBar",
            path: "Sources/SmartBar"
        ),
        .testTarget(
            name: "SmartBarTests",
            dependencies: ["SmartBar"],
            path: "Tests/SmartBarTests"
        )
    ]
)
