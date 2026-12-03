// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LeafhourMac",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LeafhourMac", targets: ["LeafhourMac"])],
    dependencies: [
        .package(path: "../ios/LeafhourCore"),
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.1")
    ],
    targets: [
        .executableTarget(name: "LeafhourMac", dependencies: [
            "LeafhourCore",
            .product(name: "TTSKit", package: "argmax-oss-swift")
        ]),
        .testTarget(name: "LeafhourMacTests", dependencies: ["LeafhourMac"])
    ]
)
