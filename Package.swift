// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Candy",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CandyKit", targets: ["CandyKit"]),
        .executable(name: "Candy", targets: ["Candy"]),
    ],
    targets: [
        .target(
            name: "CandyKit",
            path: "Sources/CandyKit"
        ),
        .executableTarget(
            name: "Candy",
            dependencies: ["CandyKit"],
            path: "Sources/Candy",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CandyKitTests",
            dependencies: ["CandyKit"],
            path: "Tests/CandyKitTests"
        ),
    ]
)
