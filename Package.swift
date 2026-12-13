// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "Orbit",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Orbit", targets: ["OrbitApp"])],
    targets: [
        .target(name: "OrbitCore"),
        .executableTarget(name: "OrbitApp", dependencies: ["OrbitCore"]),
        .testTarget(name: "OrbitCoreTests", dependencies: ["OrbitCore"])
    ]
)
