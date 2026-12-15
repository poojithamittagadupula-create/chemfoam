// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ChemFoamHost",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "chemfoam-host", targets: ["ChemFoamHost"]),
        .executable(name: "chemfoam-hotkeys", targets: ["ChemFoamHotkeys"])
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "ChemFoamHost",
            dependencies: [],
            path: "Sources"
        ),
        .executableTarget(
            name: "ChemFoamHotkeys",
            dependencies: [],
            path: "HotkeyApp"
        )
    ]
)
