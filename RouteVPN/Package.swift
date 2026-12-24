// swift-tools-version:5.7
import PackageDescription

// The plain-Swift logic of the RouteVPN app, as a package only so that `swift test` can run its
// tests without the Go engine or a simulator. The iOS target compiles the files in Core/ directly.
let package = Package(
    name: "RouteVPNCore",
    platforms: [.macOS(.v12), .iOS(.v15)],
    products: [.library(name: "RouteVPNCore", targets: ["RouteVPNCore"])],
    targets: [
        .target(name: "RouteVPNCore", path: "Core"),
        .testTarget(name: "RouteVPNCoreTests", dependencies: ["RouteVPNCore"], path: "CoreTests")
    ]
)
