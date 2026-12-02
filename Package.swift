// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "BambuController",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BambuControllerCore"),
        .executableTarget(name: "BambuController", dependencies: ["BambuControllerCore"]),
        .testTarget(name: "BambuControllerTests", dependencies: ["BambuControllerCore"]),
    ],
    swiftLanguageModes: [.v5]
)
