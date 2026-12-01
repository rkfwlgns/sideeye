// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SideEyeCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SideEyeCore", targets: ["SideEyeCore"])
    ],
    targets: [
        .target(name: "SideEyeCore"),
        .testTarget(
            name: "SideEyeCoreTests",
            dependencies: ["SideEyeCore"],
            resources: [.copy("Fixtures")]
        )
    ]
)
