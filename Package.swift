// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CartForge",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "CartForge", targets: ["CartForge"]),
        .executable(name: "injector", targets: ["injector-cli"]),
    ],
    targets: [
        .target(name: "InjectorCore"),
        .executableTarget(name: "CartForge", dependencies: ["InjectorCore"]),
        .executableTarget(name: "injector-cli", dependencies: ["InjectorCore"]),
        .testTarget(name: "InjectorCoreTests", dependencies: ["InjectorCore"]),
    ]
)
