// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AIStackPolicyKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AIStackPolicyKit", targets: ["AIStackPolicyKit"])
    ],
    targets: [
        .target(name: "AIStackPolicyKit"),
        .testTarget(name: "AIStackPolicyKitTests", dependencies: ["AIStackPolicyKit"])
    ]
)
