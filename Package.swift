// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CartForge",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "CartForge", targets: ["CartForge"]),
        .executable(name: "injector", targets: ["injector-cli"]),
    ],
    dependencies: [
        // In-app updates. Pinned exactly: a Sparkle update is a deliberate change.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "InjectorCore"),
        .executableTarget(
            name: "CartForge",
            dependencies: ["InjectorCore", .product(name: "Sparkle", package: "Sparkle")],
            // A release `swift build` sets no rpath; the app bundle has Sparkle.framework in
            // Contents/Frameworks. (Debug builds add @loader_path themselves, for `swift run`.)
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(name: "injector-cli", dependencies: ["InjectorCore"]),
        .testTarget(name: "InjectorCoreTests", dependencies: ["InjectorCore"]),
        .testTarget(name: "CartForgeTests", dependencies: ["CartForge", "InjectorCore"]),
    ]
)
