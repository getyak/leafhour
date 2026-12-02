// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LeafhourMac",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LeafhourMac", targets: ["LeafhourMac"])],
    dependencies: [.package(path: "../ios/LeafhourCore")],
    targets: [
        .executableTarget(name: "LeafhourMac", dependencies: ["LeafhourCore"]),
        .testTarget(name: "LeafhourMacTests", dependencies: ["LeafhourMac"])
    ]
)
