// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Crateloft",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Crateloft", targets: ["Crateloft"])],
    targets: [
        .target(name: "CrateloftKit"),
        .executableTarget(name: "Crateloft", dependencies: ["CrateloftKit"]),
        .executableTarget(name: "CrateloftHelper", dependencies: ["CrateloftKit"]),
        .testTarget(name: "CrateloftKitTests", dependencies: ["CrateloftKit"]),
    ]
)
