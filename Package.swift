// swift-tools-version:5.9
import PackageDescription

// WifiCore holds all measurement analysis and has no Apple-only dependencies, so
// it builds and tests on Linux too. The app itself needs CoreWLAN and SwiftUI.
var products: [Product] = [.library(name: "WifiCore", targets: ["WifiCore"])]
var targets: [Target] = [
    .target(name: "WifiCore"),
    // Writes the demo home as packages, to check what an AI makes of them.
    .executableTarget(name: "DemoPackages", dependencies: ["WifiCore"]),
    .testTarget(name: "WifiCoreTests", dependencies: ["WifiCore"]),
]

#if os(macOS)
products.append(.executable(name: "WifiMonitor", targets: ["WifiMonitor"]))
targets.append(.executableTarget(name: "WifiMonitor", dependencies: ["WifiCore"]))
#endif

let package = Package(
    name: "WifiMonitor",
    platforms: [.macOS("27.0")],
    products: products,
    targets: targets
)
