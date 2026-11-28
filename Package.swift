// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "QuadroKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "QuadroKit", targets: ["QuadroKit"]),
    ],
    targets: [
        .target(name: "QuadroKit"),
    ],
    swiftLanguageModes: [.v6]
)
