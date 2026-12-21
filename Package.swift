// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "NSUIMac",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "NSUIMac", targets: ["NSUIMac"]),
        .executable(name: "injector", targets: ["injector-cli"]),
    ],
    targets: [
        .target(name: "InjectorCore"),
        .executableTarget(name: "NSUIMac", dependencies: ["InjectorCore"]),
        .executableTarget(name: "injector-cli", dependencies: ["InjectorCore"]),
        .testTarget(name: "InjectorCoreTests", dependencies: ["InjectorCore"]),
    ]
)
