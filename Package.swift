// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Dashlink",
    platforms: [
        .iOS(.v13),
        .macOS(.v12),
    ],
    products: [
        .library(name: "Dashlink", targets: ["Dashlink"]),
    ],
    targets: [
        .target(name: "Dashlink", path: "Sources/Dashlink"),
        .testTarget(name: "DashlinkTests", dependencies: ["Dashlink"], path: "Tests/DashlinkTests"),
    ]
)
