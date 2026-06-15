// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "StrattonKit",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        .library(name: "StrattonKit", targets: ["StrattonKit"]),
    ],
    targets: [
        .target(name: "StrattonKit"),
        .testTarget(name: "StrattonKitTests", dependencies: ["StrattonKit"]),
    ]
)
