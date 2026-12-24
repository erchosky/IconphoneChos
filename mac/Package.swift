// swift-tools-version: 6.0
// Sin paquetes externos a propósito: solo marcos de Apple.
import PackageDescription

let package = Package(
    name: "Iconos",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "IconosCore"),
        .executableTarget(name: "Iconos", dependencies: ["IconosCore"]),
        .testTarget(name: "IconosCoreTests", dependencies: ["IconosCore"]),
    ],
    swiftLanguageModes: [.v5]
)
