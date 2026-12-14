// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Fumes",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FumesCore", resources: [.process("Resources")]),
        .executableTarget(name: "Fumes", dependencies: ["FumesCore"]),
        .testTarget(name: "FumesTests", dependencies: ["FumesCore", "Fumes"])
    ]
)
