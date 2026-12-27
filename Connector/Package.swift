// swift-tools-version:5.9
import PackageDescription

// The helper that desktop AI apps start to read shared packages. It's a package of its own,
// so that the app itself has no dependencies.
let package = Package(
    name: "WifiConnector",
    platforms: [.macOS("27.0")],
    products: [.executable(name: "WifiConnector", targets: ["WifiConnector"])],
    dependencies: [
        .package(name: "WifiMonitor", path: ".."),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", .upToNextMajor(from: "1.0.0")),
    ],
    targets: [
        .executableTarget(name: "WifiConnector", dependencies: [.product(name: "WifiCore", package: "WifiMonitor"), .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "WifiConnectorTests", dependencies: ["WifiConnector", .product(name: "WifiCore", package: "WifiMonitor")]),
    ]
)
