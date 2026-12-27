// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GloseKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "GloseKit", targets: ["GloseKit"])],
    targets: [
        .target(name: "GloseKit"),
        .testTarget(name: "GloseKitTests", dependencies: ["GloseKit"]),
    ]
)
