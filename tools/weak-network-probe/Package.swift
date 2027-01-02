// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WeakNetworkProbe",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.executable(name: "weak-network-probe", targets: ["WeakNetworkProbe"])],
    dependencies: [.package(path: "../../apps/ios/LeafhourCore")],
    targets: [
        .executableTarget(name: "WeakNetworkProbe", dependencies: [.product(name: "LeafhourCore", package: "LeafhourCore")], path: "Sources/WeakNetworkProbe")
    ]
)
