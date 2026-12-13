// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PhotoOrganizerCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PhotoOrganizerCore", targets: ["PhotoOrganizerCore"]),
    ],
    targets: [
        .target(name: "PhotoOrganizerCore"),
        .testTarget(name: "PhotoOrganizerCoreTests", dependencies: ["PhotoOrganizerCore"]),
    ]
)
