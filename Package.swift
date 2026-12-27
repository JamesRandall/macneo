// swift-tools-version: 6.2
import PackageDescription

// The core is Rust: scripts/build-core.sh makes build/lib/libneo.a first
// (scripts/build-app.sh does everything).
let package = Package(
    name: "MacNeo",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "macneo-mcp", targets: ["macneo-mcp"]),
        .executable(name: "MacNeo", targets: ["MacNeo"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .systemLibrary(name: "CNeo", path: "ffi/include"),
        .target(name: "NeoKit", dependencies: ["CNeo"], path: "Apps/NeoKit",
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/build/lib"])]),
        .target(name: "NeoAgent", dependencies: ["NeoKit"], path: "Tools/NeoAgent"),
        .executableTarget(name: "macneo-mcp", dependencies: ["NeoAgent"], path: "Tools/macneo-mcp"),
        .executableTarget(
            name: "MacNeo",
            dependencies: ["NeoKit", "NeoAgent", .product(name: "Sparkle", package: "Sparkle")],
            path: "Apps/MacNeo",
            exclude: ["Info.plist", "Resources"],
            // Sparkle.framework is embedded in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "NeoAgentTests", dependencies: ["NeoAgent"], path: "Tests/NeoAgentTests"),
    ],
    swiftLanguageModes: [.v5]
)
