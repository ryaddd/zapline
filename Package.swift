// swift-tools-version: 5.9
import PackageDescription

var packageDependencies: [Package.Dependency] = []
var uiDependencies: [Target.Dependency] = ["ZapCore", "VLCImages"]

// VLC n'existe que pour les plateformes Apple. Sous Linux on ne compile que le moteur et ses tests.
#if os(macOS)
packageDependencies.append(.package(url: "https://github.com/tylerjonesio/vlckit-spm", exact: "3.6.0"))
uiDependencies.append(.product(name: "VLCKitSPM", package: "vlckit-spm"))
#endif

let package = Package(
    name: "Zapline",
    defaultLocalization: "fr",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "ZapUI", targets: ["ZapUI"]),
    ],
    dependencies: packageDependencies,
    targets: [
        .systemLibrary(name: "CZlib"),
        .target(name: "ZapCore", dependencies: ["CZlib"]),
        .target(name: "VLCImages"),
        .target(name: "ZapUI", dependencies: uiDependencies),
        .testTarget(name: "ZapCoreTests", dependencies: ["ZapCore"]),
    ]
)
